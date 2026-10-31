import Foundation
import AVFoundation
import Vision
import ImageIO
import CoreVideo
import HeadTrackingCore

/// One active Vision request + one replaceable pending frame; delivery stays on the worker.
/// This owns NO AVCaptureSession and does not depend on any saber/controller/collision code.
/// Configure callbacks before starting; call start/stop from the main queue.
public final class VisionHeadPipeline: @unchecked Sendable {
    private struct Input {
        let runToken: UUID
        let pixelBuffer: CVPixelBuffer // Strong reference keeps the camera pixel buffer alive.
        let metadata: HeadFrameMetadata
        let orientation: CGImagePropertyOrientation
    }
    private struct Output {
        let runToken: UUID
        let frame: HeadTrackingFrame
    }
    private let lock = NSLock()
    private let worker = DispatchQueue(label: "head-tracking.vision.latest-only", qos: .userInitiated)
    /// Requested scheduling ceiling; actual throughput depends on capture and Vision.
    public let maximumFPS: Double
    private let includeLandmarks: Bool
    private let onFrame: (HeadTrackingFrame) -> Void // Called on the Vision worker; must not block.
    private let detectorOverride: ((CVPixelBuffer, CGImagePropertyOrientation) throws -> [HeadFaceDetection])?
    private var activeSession: UUID?
    private var activeRunToken: UUID?
    private var previousSubmittedSequence: UInt64?
    private var pending: Input?
    private var workerScheduled = false
    private var pendingSelection: HeadPoint2D?
    // Worker-queue-only state:
    private var tracker = HeadSelectionTracker()
    private var stabilizer = HeadPointStabilizer()
    private var trackerRunToken: UUID?
    private var previousStartUptime = -Double.infinity

    public convenience init(maximumFPS: Double = 60, includeLandmarks: Bool = false,
                            selectionPolicy: HeadSelectionTracker.SelectionPolicy = .automaticTarget,
                            onFrame: @escaping (HeadTrackingFrame) -> Void) {
        self.init(maximumFPS:maximumFPS,includeLandmarks:includeLandmarks,
                  selectionPolicy:selectionPolicy,detectorOverride:nil,onFrame:onFrame)
    }
    init(maximumFPS: Double, includeLandmarks: Bool,
         selectionPolicy: HeadSelectionTracker.SelectionPolicy = .automaticTarget,
         detectorOverride: ((CVPixelBuffer, CGImagePropertyOrientation) throws -> [HeadFaceDetection])?,
         onFrame: @escaping (HeadTrackingFrame) -> Void) {
        self.maximumFPS = maximumFPS.isFinite ? min(60, max(1, maximumFPS)) : 60
        self.includeLandmarks = includeLandmarks; self.onFrame = onFrame; self.detectorOverride=detectorOverride
        var configuration = HeadSelectionTracker.Configuration()
        configuration.selectionPolicy = selectionPolicy
        tracker = HeadSelectionTracker(configuration: configuration)
    }
    @MainActor public func start(sessionID: UUID) {
        dispatchPrecondition(condition: .onQueue(.main))
        lock.lock()
        activeSession = sessionID; activeRunToken = UUID(); previousSubmittedSequence = nil
        pending = nil; pendingSelection = nil
        lock.unlock()
    }
    @MainActor public func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        lock.lock()
        activeSession = nil; activeRunToken = nil; previousSubmittedSequence = nil
        pending = nil; pendingSelection = nil
        lock.unlock()
        // Running synchronous Vision work cannot be forcibly interrupted here.
        // Its token is now invalid; completion is discarded before UI delivery.
    }
    public func select(at unmirroredImagePoint: HeadPoint2D, sessionID: UUID) {
        guard unmirroredImagePoint.isNormalized else { return }
        lock.lock()
        if activeSession == sessionID { pendingSelection = unmirroredImagePoint }
        lock.unlock()
    }

    /// Invoke at capture ingress, independently of the body inference worker.
    /// Buffers must be physically unmirrored; don't merely strip a mirrored EXIF orientation.
    /// This never performs Vision or waits for Vision on the capture queue.
    @discardableResult
    public func submit(sampleBuffer: CMSampleBuffer, sessionID: UUID, sequence: UInt64,
                       orientation: CGImagePropertyOrientation,
                       receivedUptime: Double = ProcessInfo.processInfo.systemUptime,
                       mappedCaptureTime: Double? = nil) -> Bool {
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer),
              let inputOrientation = Self.unmirroredOrientation(orientation) else { return false }
        let pts = mappedCaptureTime ?? CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        let w = CVPixelBufferGetWidth(pixel), h = CVPixelBufferGetHeight(pixel)
        let swapped = orientation == .left || orientation == .right
        let metadata = HeadFrameMetadata(sessionID: sessionID, sequence: sequence,
            capturePTSSeconds: pts, receivedUptimeSeconds: receivedUptime,
            imageSize: .init(width: swapped ? h : w, height: swapped ? w : h),
            inputOrientation: inputOrientation)
        guard metadata.isValid else { return false }
        lock.lock()
        guard activeSession == sessionID, let token = activeRunToken,
              previousSubmittedSequence.map({ sequence > $0 }) ?? true else {
            lock.unlock(); return false
        }
        previousSubmittedSequence = sequence
        pending = Input(runToken: token, pixelBuffer: pixel, metadata: metadata, orientation: orientation)
        let schedule = !workerScheduled
        workerScheduled = true
        lock.unlock()
        if schedule { worker.async { [weak self] in self?.drain() } }
        return true
    }

    private func drain() {
        let now = ProcessInfo.processInfo.systemUptime
        let delay = max(0, 1 / maximumFPS - (now - previousStartUptime))
        if delay > 0 {
            worker.asyncAfter(deadline: .now() + delay) { [weak self] in self?.drain() }
            return
        }
        lock.lock()
        guard let input = pending else { workerScheduled = false; lock.unlock(); return }
        pending = nil
        let selection = pendingSelection; pendingSelection = nil
        let isActive = activeRunToken == input.runToken
        lock.unlock()
        guard isActive else { worker.async { [weak self] in self?.drain() }; return }
        previousStartUptime = ProcessInfo.processInfo.systemUptime
        if trackerRunToken != input.runToken { tracker.reset(); stabilizer.reset(); trackerRunToken = input.runToken }
        autoreleasepool {
            let detections: [HeadFaceDetection]
            let errorMessage: String?
            do { detections = try detect(input); errorMessage = nil }
            catch { detections = []; errorMessage = error.localizedDescription }
            if let frame = tracker.process(metadata: input.metadata, detections: detections,
                finishedUptime: ProcessInfo.processInfo.systemUptime, selectionPoint: selection,
                inferenceError: errorMessage) {
                publish(Output(runToken: input.runToken, frame: stabilizer.process(frame)))
            }
        }
        worker.async { [weak self] in self?.drain() }
    }

    private func detect(_ input: Input) throws -> [HeadFaceDetection] {
        if let detectorOverride { return try detectorOverride(input.pixelBuffer,input.orientation) }
        let handler = VNImageRequestHandler(cvPixelBuffer: input.pixelBuffer,
                                           orientation: input.orientation, options: [:])
        let faces: [VNFaceObservation]
        if includeLandmarks {
            // This request itself detects faces; don't run a redundant rectangles request as well.
            let request = VNDetectFaceLandmarksRequest()
            try handler.perform([request]); faces = request.results ?? []
        } else {
            let request = VNDetectFaceRectanglesRequest()
            try handler.perform([request]); faces = request.results ?? []
        }
        return faces.map { face in
            let rect = face.boundingBox
            let box = HeadRect2D(x: Double(rect.minX), y: Double(rect.minY),
                                 width: Double(rect.width), height: Double(rect.height))
            func centroid(_ region: VNFaceLandmarkRegion2D?) -> HeadPoint2D? {
                guard let points = region?.normalizedPoints, !points.isEmpty else { return nil }
                let x = points.reduce(0.0) { $0 + Double($1.x) } / Double(points.count)
                let y = points.reduce(0.0) { $0 + Double($1.y) } / Double(points.count)
                let point = HeadPoint2D(x: box.x + x * box.width, y: box.y + y * box.height)
                return point.isNormalized ? point : nil
            }
            return HeadFaceDetection(boundingBox: box, confidence: Double(face.confidence),
                landmarks: .init(noseRegionCenter: centroid(face.landmarks?.nose),
                                 leftEyeRegionCenter: centroid(face.landmarks?.leftEye),
                                 rightEyeRegionCenter: centroid(face.landmarks?.rightEye)))
        }
    }

    private func publish(_ output: Output) {
        lock.lock(); let current = activeRunToken == output.runToken; lock.unlock()
        if current { onFrame(output.frame) }
    }
    private static func unmirroredOrientation(_ orientation: CGImagePropertyOrientation) -> HeadInputOrientation? {
        switch orientation {
        case .up: return .up
        case .right: return .right
        case .down: return .down
        case .left: return .left
        default: return nil
        }
    }
}
