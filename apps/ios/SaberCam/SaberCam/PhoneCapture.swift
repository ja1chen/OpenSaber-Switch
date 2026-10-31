import AVFoundation
import Vision
import ImageIO
import Foundation
import CameraTracking
import HeadTrackingApple
import HeadTrackingCore
import SaberCore
import TrackingStability

/// The camera callback only hands off image buffers. Body, face and network
/// delivery have independent background owners and bounded pending work.
final class PhoneCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private struct Frame {
        let pixel: CVPixelBuffer
        let sequence: UInt64
        let session: UUID
        let captureTime: Double
        let orientation: CGImagePropertyOrientation
    }
    private let session = AVCaptureSession()
    private let captureQueue = DispatchQueue(label:"sabercam.capture",qos:.userInitiated)
    private let trackingQueue = DispatchQueue(label:"sabercam.tracking",qos:.userInitiated)
    private let lock = NSLock()
    private var activeSession: UUID?
    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var initialOrientation: CGImagePropertyOrientation?
    private var sequence: UInt64 = 0
    private var pendingObservation: (HandObservationFrame,Double)?
    private var pendingHead: HeadTrackingFrame?
    private var scheduled = false
    private var latest: (CameraPacket,Double,Double)?
    private var tracking = CameraPositionTracking() // tracking queue only
    private lazy var estimator = VisionObservation(detectHands:false)
    private lazy var worker = LatestFrameWorker<Frame,(HandObservationFrame,Double)?>(
        label:"sabercam.body", process:{ [weak self] in self?.estimate($0) }, deliver:{ [weak self] item in
            guard let self, let item else { return }
            self.lock.lock()
            let accept = self.activeSession?.uuidString == item.0.sessionID
            if accept { self.pendingObservation = item }
            self.lock.unlock()
            if accept { self.schedule() }
        })
    private lazy var head = VisionHeadPipeline { [weak self] frame in
        guard let self else { return }
        self.lock.lock()
        let accept = self.activeSession == frame.metadata.sessionID
        if accept { self.pendingHead = frame }
        self.lock.unlock()
        if accept { self.schedule() }
    }
    var onPacket: ((CameraPacket) -> Void)?
    var onFailure: ((UUID,String) -> Void)?
    func snapshot() -> (CameraPacket,Double)? {
        lock.lock(); defer { lock.unlock() }
        guard let latest, ProcessInfo.processInfo.systemUptime-latest.2 <= 0.35 else { return nil }
        return (latest.0,latest.1)
    }
    @MainActor func start(id: UUID) {
        lock.lock(); activeSession = id; latest = nil; pendingObservation = nil; pendingHead = nil; lock.unlock()
        trackingQueue.async { self.tracking = CameraPositionTracking() }
        worker.start(); head.start(sessionID:id)
        captureQueue.async { self.configure() }
    }
    @MainActor func stop() {
        lock.lock(); activeSession = nil; latest = nil; pendingObservation = nil; pendingHead = nil; lock.unlock()
        worker.stop(); head.stop()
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
        session.sessionPreset = session.canSetSessionPreset(.vga640x480) ? .vga640x480 : .medium
        output.videoSettings = nil
        guard let connection = output.connection(with:.video), connection.isVideoRotationAngleSupported(0) else {
            session.commitConfiguration(); fail("摄像头方向不可用。"); return
        }
        connection.videoRotationAngle = 0
        if connection.isVideoMirroringSupported { connection.automaticallyAdjustsVideoMirroring = false; connection.isVideoMirrored = false }
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
        let coordinator = AVCaptureDevice.RotationCoordinator(device:device,previewLayer:nil)
        self.coordinator = coordinator; initialOrientation = nil; sequence = 0
        session.commitConfiguration()
        guard currentSession != nil else { return }
        session.startRunning()
        if !session.isRunning { fail("无法启动摄像头。") }
    }
    private static func orientation(for angle: CGFloat) -> CGImagePropertyOrientation? {
        CameraOrientation.nearestQuarterTurn(degrees:Double(angle))
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let id = currentSession, let pixel = CMSampleBufferGetImageBuffer(sampleBuffer),
              let clock = session.synchronizationClock, let coordinator,
              let orientation = Self.orientation(for:coordinator.videoRotationAngleForHorizonLevelCapture) else { return }
        if let initialOrientation {
            guard orientation == initialOrientation else { fail("手机方向已改变，请固定后重新连接。"); return }
        } else {
            initialOrientation = orientation
        }
        let time = CMSyncConvertTime(CMSampleBufferGetPresentationTimeStamp(sampleBuffer),from:clock,to:CMClockGetHostTimeClock()).seconds
        guard time.isFinite, time >= 0 else { return }
        sequence += 1
        head.submit(sampleBuffer:sampleBuffer,sessionID:id,sequence:sequence,orientation:orientation,
                    receivedUptime:ProcessInfo.processInfo.systemUptime,mappedCaptureTime:time)
        worker.submit(Frame(pixel:pixel,sequence:sequence,session:id,captureTime:time,orientation:orientation))
    }
    private func estimate(_ frame: Frame) -> (HandObservationFrame,Double)? {
        precondition(!Thread.isMainThread)
        do {
            let result = try estimator.estimate(pixelBuffer:frame.pixel,orientation:frame.orientation,
                sessionID:frame.session.uuidString,sequence:frame.sequence,captureTimestamp:frame.captureTime,source:.iPhoneCamera)
            return (result,ProcessInfo.processInfo.systemUptime)
        } catch { fail("追踪暂不可用，请重新连接。"); return nil }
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
        let observation = pendingObservation, headFrame = pendingHead
        pendingObservation = nil; pendingHead = nil; lock.unlock()
        if let observation, observation.0.sessionID == id.uuidString {
            aspect = observation.0.imageSize.aspect
            _ = tracking.ingest(observation.0,arrival:observation.1)
        }
        if let headFrame, headFrame.metadata.sessionID == id { tracking.ingestHead(headFrame) }
        let now = ProcessInfo.processInfo.systemUptime
        guard let packet = tracking.packet(now:now,wallTime:0) else { return }
        lock.lock(); let stillCurrent = activeSession == id
        if stillCurrent { latest = (packet,aspect,now) }
        lock.unlock()
        if stillCurrent { onPacket?(packet) }
    }
}
