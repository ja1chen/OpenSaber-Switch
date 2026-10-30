import Foundation

/// Coordinates AFTER EXIF orientation, BEFORE preview mirroring/cropping; bottom-left origin.
public struct HeadPoint2D: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public var isNormalized: Bool { x.isFinite && y.isFinite && (0...1).contains(x) && (0...1).contains(y) }
    public func distance(to other: Self) -> Double { hypot(x - other.x, y - other.y) }
}

public struct HeadRect2D: Equatable, Sendable {
    public let x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var isNormalized: Bool {
        [x, y, width, height].allSatisfy { $0.isFinite } && x >= 0 && y >= 0 &&
        width > 0 && height > 0 && x + width <= 1 && y + height <= 1
    }
    public var center: HeadPoint2D { .init(x: x + width / 2, y: y + height / 2) }
    public var area: Double { width * height }
    public func contains(_ p: HeadPoint2D) -> Bool {
        p.x >= x && p.x <= x + width && p.y >= y && p.y <= y + height
    }
    public func intersectionOverUnion(with other: Self) -> Double {
        let w = max(0, min(x + width, other.x + other.width) - max(x, other.x))
        let h = max(0, min(y + height, other.y + other.height) - max(y, other.y))
        let intersection = w * h
        let union = area + other.area - intersection
        return union > 0 ? intersection / union : 0
    }
}

public struct HeadImageSize: Equatable, Sendable {
    public let width: Int, height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
    public var isValid: Bool { width > 0 && height > 0 }
}

/// These are region centroids, NOT an anatomically exact nose tip or pupil center.
public struct HeadLandmarks2D: Equatable, Sendable {
    public let noseRegionCenter: HeadPoint2D?
    public let leftEyeRegionCenter: HeadPoint2D?
    public let rightEyeRegionCenter: HeadPoint2D?
    public init(noseRegionCenter: HeadPoint2D? = nil, leftEyeRegionCenter: HeadPoint2D? = nil,
                rightEyeRegionCenter: HeadPoint2D? = nil) {
        self.noseRegionCenter = noseRegionCenter?.isNormalized == true ? noseRegionCenter : nil
        self.leftEyeRegionCenter = leftEyeRegionCenter?.isNormalized == true ? leftEyeRegionCenter : nil
        self.rightEyeRegionCenter = rightEyeRegionCenter?.isNormalized == true ? rightEyeRegionCenter : nil
    }
}

public struct HeadFaceDetection: Equatable, Sendable {
    public let boundingBox: HeadRect2D
    public let confidence: Double // Face observation confidence; not a calibrated location error.
    public let landmarks: HeadLandmarks2D
    public init(boundingBox: HeadRect2D, confidence: Double, landmarks: HeadLandmarks2D = .init()) {
        self.boundingBox = boundingBox; self.confidence = confidence; self.landmarks = landmarks
    }
}

/// No z in this phase. A future metric point MUST be a separate measured-depth contract:
/// calibrated camera frame + synchronized depth timestamp + meters + sensor/calibration identity.
/// Face size, yaw, pseudo-depth, or a constant z must NEVER populate a real-depth result.
public struct HeadObservation: Equatable, Sendable {
    public let trackID: UUID // Local continuity ID, not a biometric person identity.
    public let detection: HeadFaceDetection
    /// Filtered tracking position, independent of the detector box's size and edge clipping.
    public let stabilizedFaceCenter: HeadPoint2D?
    public var faceCenterProxy: HeadPoint2D { stabilizedFaceCenter ?? detection.boundingBox.center }
    public init(trackID: UUID, detection: HeadFaceDetection, stabilizedFaceCenter: HeadPoint2D? = nil) {
        self.trackID=trackID;self.detection=detection
        self.stabilizedFaceCenter=stabilizedFaceCenter?.isNormalized == true ? stabilizedFaceCenter:nil
    }
}

public enum HeadTrackingState: String, Equatable, Sendable {
    case tracking, noFace, temporarilyLost, waitingForSelection, inferenceFailed
}

public enum HeadInputOrientation: String, Equatable, Sendable { case up, right, down, left }

public struct HeadFrameMetadata: Equatable, Sendable {
    public let sessionID: UUID // Change on camera restart, device, orientation, or input clock change.
    public let sequence: UInt64
    public let capturePTSSeconds: Double // Capture clock, comparable only inside this session.
    public let receivedUptimeSeconds: Double // Host monotonic uptime at capture callback ingress.
    public let imageSize: HeadImageSize // Upright, unmirrored image dimensions.
    public let inputOrientation: HeadInputOrientation // EXIF transform applied exactly once by Vision.
    public var coordinateSpace: String { "upright-unmirrored-normalized-bottom-left" }
    public init(sessionID: UUID, sequence: UInt64, capturePTSSeconds: Double,
                receivedUptimeSeconds: Double, imageSize: HeadImageSize,
                inputOrientation: HeadInputOrientation = .up) {
        self.sessionID = sessionID; self.sequence = sequence; self.capturePTSSeconds = capturePTSSeconds
        self.receivedUptimeSeconds = receivedUptimeSeconds; self.imageSize = imageSize
        self.inputOrientation = inputOrientation
    }
    public var isValid: Bool {
        capturePTSSeconds.isFinite && receivedUptimeSeconds.isFinite &&
        receivedUptimeSeconds >= 0 && imageSize.isValid
    }
}

public struct HeadTrackingFrame: Equatable, Sendable {
    public let metadata: HeadFrameMetadata
    public let state: HeadTrackingState
    public let selected: HeadObservation? // nil immediately on missing/ambiguous/error frames.
    public let candidates: [HeadFaceDetection] // Current frame only; candidate order is NOT identity.
    public let lastTrackID: UUID?
    public let finishedUptimeSeconds: Double
    public let diagnostic: String?
    public func isFresh(nowUptime: Double, maxAge: Double = 0.35) -> Bool {
        let age = nowUptime - metadata.receivedUptimeSeconds
        return age.isFinite && age >= 0 && maxAge >= 0 && age <= maxAge
    }
}

/// Single-queue value type. Explicitly conservative: never jump to a new largest face.
/// Detection-only continuity cannot disambiguate all crossings/occlusions; allow manual reselect.
public struct HeadSelectionTracker {
    public struct Configuration: Sendable {
        public var minimumConfidence = 0.5
        public var reacquireWindowSeconds = 0.6
        public var maxCenterDistance = 0.12
        public var minimumIoU = 0.10
        public var minimumAreaRatio = 0.5
        public var maximumAreaRatio = 2.0
        public var ambiguityScoreGap = 0.08
        public init() {}
    }
    private struct Lock {
        var id: UUID
        var box: HeadRect2D
        var lastSeenPTS: Double
    }
    private let configuration: Configuration
    private var activeSession: UUID?
    private var previousSequence: UInt64?
    private var previousPTS: Double?
    private var selectedLock: Lock?
    private var requiresManualSelection = false
    public init(configuration: Configuration = .init()) { self.configuration = configuration }
    public mutating func reset() {
        activeSession = nil; previousSequence = nil; previousPTS = nil
        selectedLock = nil; requiresManualSelection = false
    }

    /// Invalid or out-of-order input is ignored (nil), NOT treated as a fresh detection.
    /// selectionPoint belongs to this same unmirrored normalized space; a successful tap creates a new ID.
    public mutating func process(metadata: HeadFrameMetadata, detections: [HeadFaceDetection],
                                 finishedUptime: Double, selectionPoint: HeadPoint2D? = nil,
                                 inferenceError: String? = nil) -> HeadTrackingFrame? {
        guard metadata.isValid, finishedUptime.isFinite,
              finishedUptime >= metadata.receivedUptimeSeconds else { return nil }
        if activeSession != metadata.sessionID {
            reset(); activeSession = metadata.sessionID
        }
        if let seq = previousSequence, metadata.sequence <= seq { return nil }
        if let pts = previousPTS, metadata.capturePTSSeconds <= pts { return nil }
        previousSequence = metadata.sequence; previousPTS = metadata.capturePTSSeconds
        let candidates = detections.filter {
            $0.boundingBox.isNormalized && $0.confidence.isFinite &&
            $0.confidence >= configuration.minimumConfidence && $0.confidence <= 1
        }
        func frame(_ state: HeadTrackingState, _ selected: HeadObservation? = nil,
                   _ diagnostic: String? = nil) -> HeadTrackingFrame {
            HeadTrackingFrame(metadata: metadata, state: state, selected: selected,
                              candidates: candidates, lastTrackID: selectedLock?.id,
                              finishedUptimeSeconds: finishedUptime, diagnostic: diagnostic)
        }
        if let error = inferenceError { return frame(.inferenceFailed, nil, error) }

        // A long gap invalidates continuity even when a face appears in the next analyzed frame.
        if let current = selectedLock,
           metadata.capturePTSSeconds - current.lastSeenPTS > configuration.reacquireWindowSeconds {
            selectedLock = nil; requiresManualSelection = true
        }

        var chosen: HeadFaceDetection?
        var newIdentity = false
        if let p = selectionPoint, p.isNormalized {
            let touched = candidates.filter { $0.boundingBox.contains(p) }
            // Overlapping face boxes are ambiguous: require a less ambiguous click, not guess.
            if touched.count == 1 { chosen = touched[0]; newIdentity = true }
            else { return frame(.waitingForSelection, nil, "No unique face box at selection point") }
        } else if let current = selectedLock {
            let ranked: [(HeadFaceDetection, Double)] = candidates.compactMap { detection in
                let box = detection.boundingBox
                let distance = box.center.distance(to: current.box.center)
                let iou = box.intersectionOverUnion(with: current.box)
                let ratio = box.area / current.box.area
                guard ratio >= configuration.minimumAreaRatio, ratio <= configuration.maximumAreaRatio,
                      distance <= configuration.maxCenterDistance || iou >= configuration.minimumIoU
                else { return nil }
                return (detection, iou - distance)
            }.sorted { $0.1 > $1.1 }
            if ranked.count >= 2 && ranked[0].1 - ranked[1].1 < configuration.ambiguityScoreGap {
                return frame(.temporarilyLost, nil, "Ambiguous face association; selection retained but no point emitted")
            }
            chosen = ranked.first?.0
            if chosen == nil { return frame(.temporarilyLost) }
        } else if !requiresManualSelection && candidates.count == 1 {
            chosen = candidates[0]; newIdentity = true
        } else {
            return frame(candidates.isEmpty && !requiresManualSelection ? .noFace : .waitingForSelection)
        }

        guard let detection = chosen else { return frame(.noFace) }
        let id = newIdentity ? UUID() : (selectedLock?.id ?? UUID())
        selectedLock = Lock(id: id, box: detection.boundingBox, lastSeenPTS: metadata.capturePTSSeconds)
        requiresManualSelection = false
        return frame(.tracking, HeadObservation(trackID: id, detection: detection))
    }
}

public enum HeadPreviewGravity: Equatable, Sendable { case aspectFit, aspectFill }

/// Full-frame, square-pixel geometry. Use preview-layer conversion for clean-aperture/ROI transforms.
/// Input bottom-left normalized -> output top-left view points; mirror exactly once in this layer.
public struct HeadPreviewProjector: Sendable {
    public let image: HeadImageSize
    public let viewWidth: Double, viewHeight: Double
    public let gravity: HeadPreviewGravity
    public let mirrored: Bool
    public init(image: HeadImageSize, viewWidth: Double, viewHeight: Double,
                gravity: HeadPreviewGravity, mirrored: Bool) {
        self.image = image; self.viewWidth = viewWidth; self.viewHeight = viewHeight
        self.gravity = gravity; self.mirrored = mirrored
    }
    private var transform: (scale: Double, ox: Double, oy: Double)? {
        guard image.isValid, viewWidth.isFinite, viewHeight.isFinite, viewWidth > 0, viewHeight > 0 else { return nil }
        let sx = viewWidth / Double(image.width), sy = viewHeight / Double(image.height)
        let scale = gravity == .aspectFill ? max(sx, sy) : min(sx, sy)
        return (scale, (viewWidth - Double(image.width) * scale) / 2,
                (viewHeight - Double(image.height) * scale) / 2)
    }
    public func project(_ normalized: HeadPoint2D) -> HeadPoint2D? {
        guard normalized.isNormalized, let t = transform else { return nil }
        let x = mirrored ? 1 - normalized.x : normalized.x
        return .init(x: t.ox + x * Double(image.width) * t.scale,
                     y: t.oy + (1 - normalized.y) * Double(image.height) * t.scale)
    }
    public func unproject(_ viewPoint: HeadPoint2D) -> HeadPoint2D? {
        guard viewPoint.x.isFinite, viewPoint.y.isFinite, let t = transform else { return nil }
        let x = (viewPoint.x - t.ox) / (Double(image.width) * t.scale)
        let point = HeadPoint2D(x: mirrored ? 1 - x : x,
                               y: 1 - (viewPoint.y - t.oy) / (Double(image.height) * t.scale))
        return point.isNormalized ? point : nil // Reject aspect-fit letterbox taps.
    }
}
