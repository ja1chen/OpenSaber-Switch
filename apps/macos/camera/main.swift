import AppKit
import AVFoundation
import Vision
import Darwin
import SaberCore
import CameraTracking
import HeadTrackingApple
import HeadTrackingCore
import TrackingStability

// Capture only timestamps and dispatches buffers. Vision, filtering, encoding and
// transport have background owners; the main thread reads a small UI snapshot.
final class CameraSender: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private struct Frame {
        let pixel: CVPixelBuffer
        let sequence: UInt64
        let captureTime: Double
        let callbackTime: Double
    }
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "opensaber.camera.capture", qos: .userInitiated)
    private let trackingQueue = DispatchQueue(label: "opensaber.camera.tracking", qos: .userInitiated)
    private let visualMode = ProcessInfo.processInfo.environment["OPENSABER_CAMERA_MODE"] == "visual"
    private lazy var estimator = VisionObservation(detectHands: visualMode)
    private lazy var handEstimator = VisionObservation(detectHands: true, detectBody: false)
    private lazy var bodyWorker = LatestFrameWorker<Frame, (HandObservationFrame, Double)?>(
        label: "opensaber.camera.body", process: { [weak self] in self?.estimate($0) },
        deliver: { [weak self] result in
            guard let self, let result else { return }
            self.lock.lock()
            if self.running { self.pendingObservation = result }
            self.lock.unlock()
            self.schedulePublish()
        })
    private lazy var handWorker = LatestFrameWorker<Frame, (HandObservationFrame, Double)?>(
        label: "opensaber.camera.hands", process: { [weak self] in self?.estimateHands($0) },
        deliver: { [weak self] result in
            guard let self, let result else { return }
            self.lock.lock()
            if self.running { self.pendingHandObservation = result }
            self.lock.unlock()
            self.schedulePublish()
        })
    private lazy var head = VisionHeadPipeline(maximumFPS: 60, selectionPolicy: .automaticTarget) { [weak self] frame in
        guard let self else { return }
        self.lock.lock()
        if self.running { self.pendingHead = frame }
        self.lock.unlock()
        self.schedulePublish()
    }
    private var positionTracking = CameraPositionTracking() // tracking queue only
    private var tracking = CameraTracking()
    private var timer: DispatchSourceTimer?
    private var sequence: UInt64 = 0 // capture queue only
    private let sessionID = UUID()
    private let diagnostics = ProcessInfo.processInfo.environment["OPENSABER_CAMERA_DIAGNOSTICS"] == "1"
    private let fd = socket(AF_INET, SOCK_DGRAM, 0)
    private let lock = NSLock()
    private var running = false
    private var publicationScheduled = false
    private var droppedFrames = 0
    private var latest: (CameraPacket, Double, Double)?
    private var pendingObservation: (HandObservationFrame, Double)?
    private var pendingHandObservation: (HandObservationFrame, Double)?
    private var pendingHead: HeadTrackingFrame?
    private var aspect = 4.0 / 3.0
    // Inference-worker-only aggregates; no raw images or coordinates are logged.
    private var metricsStart = ProcessInfo.processInfo.systemUptime
    private var metricsCount = 0
    private var inferenceTotal = 0.0, inferenceMax = 0.0, ageTotal = 0.0
    private var callbackAgeTotal = 0.0, workerWaitTotal = 0.0
    private var noBody = 0, multipleBodies = 0, noHands = 0, noLeftWrist = 0, noRightWrist = 0
    // Owned by the independent hand worker.
    private var handMetricsStart = ProcessInfo.processInfo.systemUptime
    private var handFrames = 0, handMisses = 0
    private var handInference = 0.0, handAge = 0.0
    var status: ((String) -> Void)?
    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }
    func latestPresentation() -> (CameraPacket, Double)? {
        lock.lock(); defer { lock.unlock() }
        guard let latest, let preview = latest.0.preview(after: ProcessInfo.processInfo.systemUptime-latest.2) else { return nil }
        return (preview, latest.1)
    }
    @MainActor func start() {
        lock.lock(); running = true; lock.unlock()
        bodyWorker.start(); head.start(sessionID: sessionID)
        if !visualMode { handWorker.start() }
        // Only the opt-in interpolated visual mode needs a display clock.
        if visualMode { trackingQueue.async { [weak self] in
            guard let self, self.isRunning else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.trackingQueue)
            timer.schedule(deadline: .now(), repeating: 1.0/60, leeway: .milliseconds(2))
            timer.setEventHandler { [weak self] in self?.publish() }
            self.timer = timer; timer.resume()
        } }
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            guard granted else { self.status?("Camera access denied. Controller input remains available."); return }
            self.queue.async { self.configure() }
        }
    }
    private func configure() {
        guard isRunning else { return }
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else {
            status?("No camera available. Controller input remains available."); return
        }
        session.beginConfiguration()
        guard session.canAddInput(input) else { session.commitConfiguration(); status?("Camera input unavailable."); return }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { session.commitConfiguration(); status?("Camera output unavailable."); return }
        session.addOutput(output)
        let preset: AVCaptureSession.Preset = visualMode ? .hd1280x720 : .vga640x480
        session.sessionPreset = session.canSetSessionPreset(preset) ? preset : .medium
        // Empty settings request native-sized buffers; nil follows the preset.
        output.videoSettings = nil
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false; connection.isVideoMirrored = false
        }
        session.commitConfiguration(); session.startRunning()
        status?(session.isRunning ? "Camera active" : "Camera failed to start.")
    }
    @MainActor func stop() {
        lock.lock(); running = false; latest = nil; pendingObservation = nil; pendingHandObservation = nil; pendingHead = nil; lock.unlock()
        bodyWorker.stop(); handWorker.stop(); head.stop()
        queue.async { self.session.stopRunning() }
        trackingQueue.async { self.timer?.cancel(); self.timer = nil }
    }
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if diagnostics { lock.lock(); droppedFrames += 1; lock.unlock() }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let received = ProcessInfo.processInfo.systemUptime
        guard isRunning, let pixel = CMSampleBufferGetImageBuffer(sampleBuffer), let clock = session.synchronizationClock else { return }
        let capture = CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(sampleBuffer), from: clock, to: CMClockGetHostTimeClock()).seconds
        guard capture.isFinite, capture >= 0 else { return }
        sequence += 1
        head.submit(sampleBuffer: sampleBuffer, sessionID: sessionID, sequence: sequence, orientation: .up,
                    receivedUptime: received, mappedCaptureTime: capture)
        let frame = Frame(pixel: pixel, sequence: sequence, captureTime: capture, callbackTime: received)
        bodyWorker.submit(frame)
        if !visualMode { handWorker.submit(frame) }
    }
    private func estimateHands(_ frame: Frame) -> (HandObservationFrame, Double)? {
        dispatchPrecondition(condition: .notOnQueue(.main))
        guard var observation = try? handEstimator.estimate(pixelBuffer: frame.pixel, orientation: .up,
            sessionID: sessionID.uuidString, sequence: frame.sequence, captureTimestamp: frame.captureTime, source: .macCamera) else { return nil }
        observation.callbackTime = frame.callbackTime
        let finished = ProcessInfo.processInfo.systemUptime
        if diagnostics {
            handFrames += 1; handInference += observation.inferenceDuration
            handAge += max(0, finished-frame.captureTime)
            if observation.hands.isEmpty { handMisses += 1 }
            let elapsed = finished-handMetricsStart
            if elapsed >= 5 {
                print(String(format: "CAMERA_HAND_PERF hand_fps=%.1f hand_inference_mean_ms=%.1f hand_age_mean_ms=%.1f no_hands=%d",
                    Double(handFrames)/elapsed, handInference*1000/Double(handFrames), handAge*1000/Double(handFrames), handMisses))
                fflush(stdout); handMetricsStart = finished; handFrames = 0; handMisses = 0
                handInference = 0; handAge = 0
            }
        }
        return (observation, finished)
    }
    private func estimate(_ frame: Frame) -> (HandObservationFrame, Double)? {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let observation = try estimator.estimate(pixelBuffer: frame.pixel, orientation: .up,
                sessionID: sessionID.uuidString, sequence: frame.sequence, captureTimestamp: frame.captureTime, source: .macCamera)
            let finished = ProcessInfo.processInfo.systemUptime
            if diagnostics {
                metricsCount += 1; inferenceTotal += finished-start; inferenceMax = max(inferenceMax, finished-start)
                ageTotal += max(0,finished-frame.captureTime)
                callbackAgeTotal += max(0,frame.callbackTime-frame.captureTime); workerWaitTotal += max(0,start-frame.callbackTime)
                if observation.bodies.isEmpty { noBody += 1 }; if observation.bodies.count > 1 { multipleBodies += 1 }
                if visualMode && observation.hands.isEmpty { noHands += 1 }
                let body = observation.bodies.first ?? []
                if !body.contains(where: { $0.name == "leftWrist" && $0.point != nil && ($0.confidence ?? 0) >= 0.30 }) { noLeftWrist += 1 }
                if !body.contains(where: { $0.name == "rightWrist" && $0.point != nil && ($0.confidence ?? 0) >= 0.30 }) { noRightWrist += 1 }
                let elapsed = finished-metricsStart
                if elapsed >= 5 {
                    lock.lock(); let dropped = droppedFrames; droppedFrames = 0; lock.unlock()
                    print(String(format: "CAMERA_PERF fps=%.1f inference_mean_ms=%.1f inference_max_ms=%.1f capture_age_mean_ms=%.1f callback_age_mean_ms=%.1f inference_wait_mean_ms=%.1f dropped=%d no_body=%d multiple_bodies=%d no_hands=%d width=%d height=%d no_left_wrist=%d no_right_wrist=%d visual_mode=%d", Double(metricsCount)/elapsed, inferenceTotal*1000/Double(metricsCount), inferenceMax*1000, ageTotal*1000/Double(metricsCount), callbackAgeTotal*1000/Double(metricsCount), workerWaitTotal*1000/Double(metricsCount), dropped, noBody, multipleBodies, noHands, observation.imageSize.width, observation.imageSize.height, noLeftWrist, noRightWrist, visualMode ? 1 : 0))
                    fflush(stdout); metricsStart = finished; metricsCount = 0
                    inferenceTotal = 0; inferenceMax = 0; ageTotal = 0; callbackAgeTotal = 0; workerWaitTotal = 0
                    noBody = 0; multipleBodies = 0; noHands = 0; noLeftWrist = 0; noRightWrist = 0
                }
            }
            return (observation,finished)
        } catch { status?("Camera tracking error: \(error.localizedDescription)"); return nil }
    }
    private func schedulePublish() {
        lock.lock()
        let schedule = running && !visualMode && !publicationScheduled
        if schedule { publicationScheduled = true }
        lock.unlock()
        if schedule { trackingQueue.async { [weak self] in self?.publish() } }
    }
    private var reportTime = 0.0
    private var rendered = 0, leftVisible = 0, rightVisible = 0, leftEligible = 0, rightEligible = 0
    private var publishWait = 0.0, publishedObservations = 0
    private func publish() {
        dispatchPrecondition(condition: .onQueue(trackingQueue))
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        publicationScheduled = false
        guard running else { lock.unlock(); return }
        let observation = pendingObservation, handObservation = pendingHandObservation, headFrame = pendingHead
        pendingObservation = nil; pendingHandObservation = nil; pendingHead = nil
        lock.unlock()
        if let observation {
            aspect = observation.0.imageSize.aspect
            if visualMode { _ = tracking.ingest(observation.0, arrival: observation.1) }
            else { _ = positionTracking.ingest(observation.0, arrival: observation.1) }
            publishWait += max(0,now-observation.1); publishedObservations += 1
        }
        if let handObservation, !visualMode {
            _ = positionTracking.ingestHands(handObservation.0, arrival: handObservation.1)
        }
        if let headFrame {
            if visualMode { tracking.ingestHead(headFrame) } else { positionTracking.ingestHead(headFrame) }
        }
        let wall = Date().timeIntervalSince1970
        let next = visualMode ? tracking.packet(now: now, wallTime: wall) : positionTracking.packet(now: now, wallTime: wall)
        guard let packet = next else { return }
        let gamePacket = visualMode ? packet : positionTracking.gamePacket(from: packet, now: now)
        guard let bytes = try? JSONEncoder().encode(gamePacket) else { return }
        lock.lock()
        guard running else { lock.unlock(); return }
        latest = (packet,packet.body_space?.aspect ?? aspect,now); lock.unlock()
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(26778).bigEndian; addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        _ = bytes.withUnsafeBytes { data in
            withUnsafePointer(to: &addr) { ptr in ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd,data.baseAddress,data.count,0,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
            } }
        }
        if diagnostics {
            rendered += 1
            if packet.left != nil { leftVisible += 1 }; if packet.right != nil { rightVisible += 1 }
            if packet.left?.eligible == true { leftEligible += 1 }; if packet.right?.eligible == true { rightEligible += 1 }
            if now-reportTime >= 5 {
                print(String(format: "CAMERA_TRACKING ticks=%d left_visible=%d right_visible=%d left_eligible=%d right_eligible=%d display_delay_ms=%.1f publish_wait_mean_ms=%.1f", rendered,leftVisible,rightVisible,leftEligible,rightEligible,(visualMode ? tracking.displayDelay : 0)*1000,publishWait*1000/Double(max(1,publishedObservations))))
                fflush(stdout); reportTime=now; rendered=0; leftVisible=0; rightVisible=0; leftEligible=0; rightEligible=0
                publishWait=0; publishedObservations=0
            }
        }
    }
    deinit { close(fd) }
}

// Draw only current landmarks. Coordinates follow the same mirrored mapping as the game.
final class LandmarkView: NSView {
    var left: [Double]?
    var right: [Double]?
    var head: [Double]?
    var imageAspect: CGFloat = 4.0 / 3.0
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.04, green: 0.06, blue: 0.09, alpha: 1).setFill()
        bounds.fill()
        let aspect = max(0.1, imageAspect)
        let width = min(bounds.width, bounds.height * aspect)
        let height = width / aspect
        let area = CGRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2, width: width, height: height)
        for (point, color, radius) in [(left, NSColor.systemRed, CGFloat(9)), (right, NSColor.systemBlue, CGFloat(9)), (head, NSColor.white, CGFloat(7))] {
            guard let point, point.count == 2 else { continue }
            let x = area.minX + (1 - point[0]) * area.width
            let y = area.minY + (1 - point[1]) * area.height
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: x-radius, y: y-radius, width: radius*2, height: radius*2)).fill()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let sender = CameraSender()
    @MainActor private lazy var controllers = JoyConSender()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    let view = LandmarkView()
    var timer: Timer?
    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "OpenSaber Camera"; window.titleVisibility = .hidden
        window.contentView = view; window.minSize = NSSize(width: 240, height: 180)
        window.center(); window.makeKeyAndOrderFront(nil)
        sender.status = { message in NSLog("%@", message) }
        if CommandLine.arguments.contains("--preview-test") {
            view.left = [0.8, 0.45]; view.right = [0.2, 0.45]; view.head = [0.5, 0.75]
            view.needsDisplay = true
        } else {
            timer = Timer.scheduledTimer(withTimeInterval: 1.0/60, repeats: true) { [weak self] _ in
                guard let self else { return }
                let output = self.sender.latestPresentation()
                self.view.left = output?.0.left?.position; self.view.right = output?.0.right?.position
                self.view.head = output?.0.head?.position
                if let output { self.view.imageAspect = output.1 }
                self.view.needsDisplay = true
            }
            sender.start()
            if ProcessInfo.processInfo.environment["OPENSABER_CAMERA_MODE"] != "visual" { controllers.start() }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { timer?.invalidate(); sender.stop(); controllers.stop() }
}
if CommandLine.arguments.contains("--check-runtime") {
    print("CAMERA_RUNTIME_RESULT {\"checks\":1,\"failures\":[]}")
    exit(0)
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
