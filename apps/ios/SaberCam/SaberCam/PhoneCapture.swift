import AVFoundation
import Vision
import ImageIO
import Foundation
import CameraTracking
import HeadTrackingApple
import HeadTrackingCore
import SaberCore
import TrackingStability

/// The camera callback only hands off image buffers. Body, hands, face and network
/// delivery have independent background owners and bounded pending work.
final class PhoneCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private struct Frame {
        let pixel: CVPixelBuffer
        let sequence: UInt64
        let session: UUID
        let captureTime: Double
        let callbackTime: Double
        let orientation: CGImagePropertyOrientation
    }
    private let session = AVCaptureSession()
    private let captureQueue = DispatchQueue(label:"sabercam.capture",qos:.userInitiated)
    private let trackingQueue = DispatchQueue(label:"sabercam.tracking",qos:.userInitiated)
    private let lock = NSLock()
    private var activeSession: UUID?
    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var currentOrientation: CGImagePropertyOrientation?
    private var sequence: UInt64 = 0
    private var pendingObservation: (HandObservationFrame,Double)?
    private var pendingHandObservation: (HandObservationFrame,Double)?
    private var pendingHead: HeadTrackingFrame?
    private var scheduled = false
    private var latest: (CameraPacket,Double,Double)?
    private var previewPointsEnabled = false // protected by lock
    private var latestOverlay: CameraPreviewOverlay?
    private var rawBody: HandObservationFrame?
    private var rawHands: HandObservationFrame?
    private var rawHead: HeadTrackingFrame?
    private var previewRotation = 90.0
    private var tracking = CameraPositionTracking() // tracking queue only
    private let diagnostics = ProcessInfo.processInfo.environment["OPENSABER_CAMERA_DIAGNOSTICS"] == "1"
    private var capturedFrames = 0, droppedFrames = 0 // protected by lock
    private struct Metrics {
        var started = ProcessInfo.processInfo.systemUptime
        var bodies = 0, rejected = 0, noLeftWrist = 0, noRightWrist = 0, leftHeld = 0, rightHeld = 0
        var inference = 0.0, bodyAge = 0.0, bodyQueueWait = 0.0
        var hands = 0, handRejected = 0, noHands = 0
        var handInference = 0.0, handAge = 0.0
        var faces = 0, headTracked = 0, noFace = 0, ambiguousFace = 0, headFailed = 0
        var headAge = 0.0
        var width = 0, height = 0
        var previousBodyCoincident = 0, previousHandAmbiguous = 0
        var previousHandLabelDisagreements = 0
        var previousHandDuplicates = 0, previousArmEstimatedPoints = 0
    }
    private var metrics = Metrics() // tracking queue only; no coordinates or identifiers
    private lazy var estimator = VisionObservation(detectHands:false)
    private lazy var handEstimator = VisionObservation(detectHands:true, detectBody:false)
    private lazy var worker = LatestFrameWorker<Frame,(HandObservationFrame,Double)?>(
        label:"sabercam.body", process:{ [weak self] in self?.estimate($0) }, deliver:{ [weak self] item in
            guard let self, let item else { return }
            self.lock.lock()
            let accept = self.activeSession?.uuidString == item.0.sessionID
            if accept { self.pendingObservation = item }
            self.lock.unlock()
            if accept { self.schedule() }
        })
    private lazy var handWorker = LatestFrameWorker<Frame,(HandObservationFrame,Double)?>(
        label:"sabercam.hands", process:{ [weak self] in self?.estimateHands($0) }, deliver:{ [weak self] item in
            guard let self, let item else { return }
            self.lock.lock()
            let accept = self.activeSession?.uuidString == item.0.sessionID
            if accept { self.pendingHandObservation = item }
            self.lock.unlock()
            if accept { self.schedule() }
        })
    private lazy var head = VisionHeadPipeline(maximumFPS: Double(CameraCapturePlan.framesPerSecond), selectionPolicy: .automaticTarget) { [weak self] frame in
        guard let self else { return }
        self.lock.lock()
        let accept = self.activeSession == frame.metadata.sessionID
        if accept { self.pendingHead = frame }
        self.lock.unlock()
        if accept { self.schedule() }
    }
    var onPacket: ((CameraPacket) -> Void)?
    var onFailure: ((UUID,String) -> Void)?
    var previewSession: AVCaptureSession { session }
    func setPreviewPointsEnabled(_ enabled: Bool) {
        lock.lock(); defer { lock.unlock() }
        previewPointsEnabled = enabled
        if !enabled { rawBody = nil; rawHands = nil; rawHead = nil; latestOverlay = nil }
    }
    func previewDetails() -> (overlay: CameraPreviewOverlay?, rotation: Double) {
        lock.lock(); let overlay = latestOverlay, rotation = previewRotation; lock.unlock()
        return (overlay?.fresh(at: ProcessInfo.processInfo.systemUptime), rotation)
    }
    func snapshot() -> (CameraPacket,Double)? {
        lock.lock(); defer { lock.unlock() }
        guard let latest, let preview = latest.0.preview(after: ProcessInfo.processInfo.systemUptime-latest.2) else { return nil }
        return (preview,latest.1)
    }
    @MainActor func start(id: UUID) {
        lock.lock(); activeSession = id; latest = nil; pendingObservation = nil; pendingHandObservation = nil; pendingHead = nil
        rawBody = nil; rawHands = nil; rawHead = nil; latestOverlay = nil
        capturedFrames = 0; droppedFrames = 0; lock.unlock()
        trackingQueue.async { self.tracking = CameraPositionTracking(); self.metrics = Metrics() }
        worker.start(); handWorker.start(); head.start(sessionID:id)
        captureQueue.async { self.configure() }
    }
    @MainActor func stop() {
        lock.lock(); activeSession = nil; latest = nil; pendingObservation = nil; pendingHandObservation = nil; pendingHead = nil
        rawBody = nil; rawHands = nil; rawHead = nil; latestOverlay = nil; lock.unlock()
        worker.stop(); handWorker.stop(); head.stop()
        captureQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }
    private var currentSession: UUID? { lock.lock(); defer { lock.unlock() }; return activeSession }
    private func fail(_ message: String) {
        lock.lock(); let id = activeSession; activeSession = nil; lock.unlock()
        if let id { onFailure?(id,message) }
    }
    private func configure() {
        guard currentSession != nil else { return }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.front),
              let input = try? AVCaptureDeviceInput(device:device) else { fail("无法使用前置摄像头。"); return }
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }; session.outputs.forEach { session.removeOutput($0) }
        guard session.canAddInput(input) else { session.commitConfiguration(); fail("无法启动摄像头。"); return }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self,queue:captureQueue)
        guard session.canAddOutput(output) else { session.commitConfiguration(); fail("无法启动摄像头。"); return }
        session.addOutput(output)
        guard let connection = output.connection(with:.video), connection.isVideoRotationAngleSupported(0) else {
            session.commitConfiguration(); fail("摄像头方向不可用。"); return
        }
        connection.videoRotationAngle = 0
        if connection.isVideoMirroringSupported { connection.automaticallyAdjustsVideoMirroring = false; connection.isVideoMirrored = false }
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
        let formats = device.formats
        let capabilities = formats.map { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return CameraCapturePlan.Format(width: Int(size.width), height: Int(size.height),
                frameRateRanges: format.videoSupportedFrameRateRanges.map { $0.minFrameRate...$0.maxFrameRate })
        }
        guard let plan = CameraCapturePlan.select(from: capabilities) else {
            session.commitConfiguration(); fail("前置摄像头没有支持 60 FPS 的视频格式。"); return
        }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            // Selecting activeFormat gives the device control of capture timing
            // (inputPriority). Do not apply another session preset afterwards.
            device.activeFormat = formats[plan.formatIndex]
            let duration = CMTime(value: 1, timescale: Int32(CameraCapturePlan.framesPerSecond))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        } catch {
            session.commitConfiguration(); fail("无法配置摄像头的 60 FPS 采集。"); return
        }
        output.automaticallyConfiguresOutputBufferDimensions = false
        output.deliversPreviewSizedOutputBuffers = false
        var settings: [String: Any] = [kCVPixelBufferWidthKey as String: plan.outputWidth,
                                      kCVPixelBufferHeightKey as String: plan.outputHeight]
        // Prefer native 8-bit YUV; conversion to BGRA is unnecessary for Vision.
        if let pixelFormat = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                              kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange].first(where: {
            output.availableVideoPixelFormatTypes.contains($0)
        }) { settings[kCVPixelBufferPixelFormatTypeKey as String] = pixelFormat }
        output.videoSettings = settings
        if diagnostics {
            let format = capabilities[plan.formatIndex]
            print("SABER_CAM_CAPTURE format_width=\(format.width) format_height=\(format.height) requested_width=\(plan.outputWidth) requested_height=\(plan.outputHeight) target_fps=\(CameraCapturePlan.framesPerSecond)")
        }
        let coordinator = AVCaptureDevice.RotationCoordinator(device:device,previewLayer:nil)
        self.coordinator = coordinator; currentOrientation = nil; sequence = 0
        session.commitConfiguration()
        guard currentSession != nil else { return }
        session.startRunning()
        if !session.isRunning { fail("无法启动摄像头。") }
    }
    private static func orientation(for angle: CGFloat) -> CGImagePropertyOrientation? {
        CameraOrientation.nearestQuarterTurn(degrees:Double(angle))
    }
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if diagnostics { lock.lock(); droppedFrames += 1; lock.unlock() }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let received = ProcessInfo.processInfo.systemUptime
        guard let id = currentSession, let pixel = CMSampleBufferGetImageBuffer(sampleBuffer),
              let clock = session.synchronizationClock, let coordinator,
              let orientation = Self.orientation(for:coordinator.videoRotationAngleForHorizonLevelCapture) else { return }
        if currentOrientation != orientation {
            currentOrientation = orientation
            let rotations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
            lock.lock(); previewRotation = Double(rotations.firstIndex(of: orientation) ?? 0)*90; lock.unlock()
        }
        let time = CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(sampleBuffer),from:clock,to:CMClockGetHostTimeClock()).seconds
        guard time.isFinite, time >= 0 else { return }
        sequence += 1
        if diagnostics { lock.lock(); capturedFrames += 1; lock.unlock() }
        head.submit(sampleBuffer:sampleBuffer,sessionID:id,sequence:sequence,orientation:orientation,
                    receivedUptime:received,mappedCaptureTime:time)
        let frame = Frame(pixel:pixel,sequence:sequence,session:id,captureTime:time,callbackTime:received,orientation:orientation)
        worker.submit(frame); handWorker.submit(frame)
    }
    private func estimateHands(_ frame: Frame) -> (HandObservationFrame,Double)? {
        precondition(!Thread.isMainThread)
        // An optional hand pass may fail without stopping body, head, networking or IMU.
        guard var result = try? handEstimator.estimate(pixelBuffer:frame.pixel,orientation:frame.orientation,
            sessionID:frame.session.uuidString,sequence:frame.sequence,captureTimestamp:frame.captureTime,source:.iPhoneCamera) else { return nil }
        result.callbackTime = frame.callbackTime
        return (result,ProcessInfo.processInfo.systemUptime)
    }
    private func estimate(_ frame: Frame) -> (HandObservationFrame,Double)? {
        precondition(!Thread.isMainThread)
        do {
            var result = try estimator.estimate(pixelBuffer:frame.pixel,orientation:frame.orientation,
                sessionID:frame.session.uuidString,sequence:frame.sequence,captureTimestamp:frame.captureTime,source:.iPhoneCamera)
            result.callbackTime = frame.callbackTime
            return (result,ProcessInfo.processInfo.systemUptime)
        } catch { return nil } // Retry on the next image; face, hands and sharing continue.
    }
    private func schedule() {
        lock.lock(); let launch = activeSession != nil && !scheduled; if launch { scheduled = true }; lock.unlock()
        if launch { trackingQueue.async { [weak self] in self?.publish() } }
    }
    private var aspect = 4.0/3.0
    private func publish() {
        dispatchPrecondition(condition:.onQueue(trackingQueue))
        lock.lock(); scheduled = false
        guard let id = activeSession else { lock.unlock(); return }
        let observation = pendingObservation, handObservation = pendingHandObservation, headFrame = pendingHead
        if previewPointsEnabled {
            if let observation, observation.0.sessionID == id.uuidString { rawBody = observation.0 }
            if let handObservation, handObservation.0.sessionID == id.uuidString { rawHands = handObservation.0 }
            if let headFrame, headFrame.metadata.sessionID == id { rawHead = headFrame }
        }
        let previewInputs = previewPointsEnabled ? (rawBody, rawHands, rawHead) : nil
        pendingObservation = nil; pendingHandObservation = nil; pendingHead = nil; lock.unlock()
        var acceptedBody: Bool?, acceptedHand: Bool?
        if let observation, observation.0.sessionID == id.uuidString {
            aspect = observation.0.imageSize.aspect
            acceptedBody = tracking.ingest(observation.0,arrival:observation.1)
        }
        if let handObservation, handObservation.0.sessionID == id.uuidString {
            acceptedHand = tracking.ingestHands(handObservation.0,arrival:handObservation.1)
        }
        if let headFrame, headFrame.metadata.sessionID == id { tracking.ingestHead(headFrame) }
        if let inputs = previewInputs {
            // Include the actual estimator's MCP fit and grip offset, never a
            // separate UI estimate or a new network direction.
            let overlay = CameraPreviewOverlay(body: inputs.0, hands: inputs.1, head: inputs.2, grips: tracking.gripGuides)
            lock.lock()
            if activeSession == id && previewPointsEnabled { latestOverlay = overlay }
            lock.unlock()
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let packet = tracking.packet(now:now,wallTime:0) else { return }
        lock.lock(); let stillCurrent = activeSession == id
        if stillCurrent { latest = (packet,packet.body_space?.aspect ?? aspect,now) }
        lock.unlock()
        if stillCurrent { onPacket?(tracking.gamePacket(from:packet,now:now)) }
        if stillCurrent && diagnostics {
            report(observation: observation, acceptedBody: acceptedBody, handObservation: handObservation,
                   acceptedHand: acceptedHand, head: headFrame, packet: packet, now: now)
        }
    }

    private func report(observation: (HandObservationFrame,Double)?, acceptedBody: Bool?,
                        handObservation: (HandObservationFrame,Double)?, acceptedHand: Bool?,
                        head: HeadTrackingFrame?, packet: CameraPacket, now: Double) {
        if let (body, arrival) = observation, let acceptedBody {
            metrics.bodies += 1
            metrics.width = body.imageSize.width; metrics.height = body.imageSize.height
            if !acceptedBody { metrics.rejected += 1 }
            metrics.inference += body.inferenceDuration
            metrics.bodyAge += max(0, arrival-body.captureTime)
            metrics.bodyQueueWait += max(0, arrival-body.inferenceDuration-body.callbackTime)
            let joints = body.bodies.count == 1 ? body.bodies[0] : []
            func hasWrist(_ side: String) -> Bool {
                joints.contains { $0.name == side+"Wrist" && $0.point != nil && ($0.confidence ?? 0) >= 0.30 }
            }
            if !hasWrist("left") { metrics.noLeftWrist += 1 }
            if !hasWrist("right") { metrics.noRightWrist += 1 }
            if packet.left?.eligible == false { metrics.leftHeld += 1 }
            if packet.right?.eligible == false { metrics.rightHeld += 1 }
        }
        if let (hand, arrival) = handObservation, let acceptedHand {
            metrics.hands += 1
            if !acceptedHand { metrics.handRejected += 1 }
            if hand.hands.isEmpty { metrics.noHands += 1 }
            metrics.handInference += hand.inferenceDuration
            metrics.handAge += max(0, arrival-hand.captureTime)
        }
        if let head {
            metrics.faces += 1
            metrics.headAge += max(0, head.finishedUptimeSeconds-head.metadata.capturePTSSeconds)
            if head.state == .tracking { metrics.headTracked += 1 }
            if head.candidates.isEmpty { metrics.noFace += 1 }
            if head.candidates.count > 1 { metrics.ambiguousFace += 1 }
            if head.state == .inferenceFailed { metrics.headFailed += 1 }
        }
        let elapsed = now-metrics.started
        guard elapsed >= 5 else { return }
        lock.lock(); let captured = capturedFrames, dropped = droppedFrames
        capturedFrames = 0; droppedFrames = 0; lock.unlock()
        let bodies = Double(max(1, metrics.bodies)), faces = Double(max(1, metrics.faces))
        let hands = Double(max(1, metrics.hands))
        print(String(format: "SABER_CAM_HAND_PERF hand_fps=%.1f hand_inference_mean_ms=%.1f hand_age_mean_ms=%.1f hand_rejected=%d no_hands=%d",
            Double(metrics.hands)/elapsed, metrics.handInference*1000/hands, metrics.handAge*1000/hands,
            metrics.handRejected, metrics.noHands))
        print("SABER_CAM_ASSOCIATION body_coincident=\(tracking.bodyCoincidentFrames-metrics.previousBodyCoincident) hand_ambiguous=\(tracking.handAmbiguousFrames-metrics.previousHandAmbiguous) hand_label_disagreements=\(tracking.handLabelDisagreements-metrics.previousHandLabelDisagreements) hand_duplicates=\(tracking.handDuplicateObservations-metrics.previousHandDuplicates) arm_estimated_points=\(tracking.armEstimatedPoints-metrics.previousArmEstimatedPoints)")
        print(String(format: "SABER_CAM_PERF target_fps=%d head_limit_fps=%.1f camera_fps=%.1f body_fps=%.1f head_fps=%.1f body_inference_mean_ms=%.1f body_age_mean_ms=%.1f body_queue_mean_ms=%.1f capture_dropped=%d body_rejected=%d no_left_wrist=%d no_right_wrist=%d left_held=%d right_held=%d face_frames=%d head_tracked=%d no_face=%d ambiguous_face=%d head_failed=%d head_age_mean_ms=%.1f width=%d height=%d",
            CameraCapturePlan.framesPerSecond, self.head.maximumFPS, Double(captured)/elapsed, Double(metrics.bodies)/elapsed, Double(metrics.faces)/elapsed, metrics.inference*1000/bodies,
            metrics.bodyAge*1000/bodies, metrics.bodyQueueWait*1000/bodies, dropped, metrics.rejected,
            metrics.noLeftWrist, metrics.noRightWrist, metrics.leftHeld, metrics.rightHeld,
            metrics.faces, metrics.headTracked, metrics.noFace, metrics.ambiguousFace, metrics.headFailed,
            metrics.headAge*1000/faces, metrics.width, metrics.height))
        metrics = Metrics(width: metrics.width, height: metrics.height,
                          previousBodyCoincident: tracking.bodyCoincidentFrames, previousHandAmbiguous: tracking.handAmbiguousFrames,
                          previousHandLabelDisagreements: tracking.handLabelDisagreements,
                          previousHandDuplicates: tracking.handDuplicateObservations,
                          previousArmEstimatedPoints: tracking.armEstimatedPoints)
    }
}
