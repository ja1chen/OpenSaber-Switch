import Foundation

public struct Point2: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public var isFinite: Bool { x.isFinite && y.isFinite }
    public var length: Double { (x * x + y * y).squareRoot() }
    public func normalized(or fallback: Point2 = .init(x: 0, y: 1)) -> Point2 {
        let n = length
        return n > 0.000001 && n.isFinite ? self * (1 / n) : fallback
    }
    public static func + (a: Point2, b: Point2) -> Point2 { .init(x: a.x + b.x, y: a.y + b.y) }
    public static func - (a: Point2, b: Point2) -> Point2 { .init(x: a.x - b.x, y: a.y - b.y) }
    public static func * (a: Point2, b: Double) -> Point2 { .init(x: a.x * b, y: a.y * b) }
    public func distance(to other: Point2) -> Double { (self - other).length }
}

public enum HandSide: String, Codable, CaseIterable, Sendable { case left, right }
public enum CaptureClock: String, Codable, Sendable { case avFoundationPresentationTime, replayRelativeSeconds }
public enum PoseSource: String, Codable, Sendable { case macCamera, iPhoneCamera, synthetic }
public enum DirectionSource: String, Codable, Sendable { case forearm, palm }
public enum FrameQuality: String, Codable, Sendable { case singlePerson, noPerson, multiplePeople, inferenceFailed, synthetic }

public struct ImageSize: Codable, Equatable, Sendable {
    public var width: Int
    public var height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
    public var aspect: Double { Double(width) / Double(max(height, 1)) }
}

/// Anatomical side, never screen-space left/right. Points are unmirrored, bottom-left origin.
public struct HandPose: Codable, Equatable, Sendable {
    public var side: HandSide
    public var wrist: Point2
    public var elbow: Point2?
    /// Unit vector in the aspect-corrected 2D image plane; not a measured 3D orientation.
    public var direction: Point2
    public var confidence: Double
    public var directionSource: DirectionSource
    /// Optional visual grip and apparent body scale; not metric depth.
    public var grip: Point2?
    public var apparentScale: Double?
    public init(side: HandSide, wrist: Point2, elbow: Point2? = nil, direction: Point2,
                confidence: Double, directionSource: DirectionSource = .forearm) {
        self.side = side; self.wrist = wrist; self.elbow = elbow; self.direction = direction
        self.confidence = confidence; self.directionSource = directionSource
    }
}

/// Wire contract v1. timestampSeconds is capture time in the sender's monotonic clock domain.
/// Every start/replay creates a new sessionID; clocks are NOT comparable between devices.
public struct PoseFrame: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let processSourceID = UUID().uuidString
    public var schemaVersion: Int
    public var sessionID: String
    public var sourceID: String
    public var captureClock: CaptureClock
    public var sequence: UInt64
    public var timestampSeconds: Double
    /// Inference duration only; never substitutes for capture timestamp.
    public var processingDurationSeconds: Double?
    public var source: PoseSource
    public var coordinateSpace: String
    public var imageSize: ImageSize
    public var quality: FrameQuality
    public var hands: [HandPose]
    public var diagnostics: [String: String]?
    public var bodyDurationSeconds: Double?
    public var handDurationSeconds: Double?
    public var configuredCameraFPS: Double?
    public var captureDroppedFrames: Int?
    public init(sessionID: String, sequence: UInt64, timestampSeconds: Double, source: PoseSource,
                imageSize: ImageSize, quality: FrameQuality, hands: [HandPose],
                sourceID: String = PoseFrame.processSourceID, captureClock: CaptureClock = .avFoundationPresentationTime) {
        self.schemaVersion = Self.currentSchemaVersion; self.sessionID = sessionID
        self.sourceID = sourceID; self.captureClock = captureClock
        self.sequence = sequence; self.timestampSeconds = timestampSeconds; self.source = source
        self.processingDurationSeconds = nil
        self.coordinateSpace = "imageNormalizedBottomLeftUnmirrored"
        self.imageSize = imageSize; self.quality = quality; self.hands = hands
    }

    public func validate() throws {
        guard schemaVersion == Self.currentSchemaVersion else { throw PoseError.unsupportedVersion(schemaVersion) }
        guard !sessionID.isEmpty, sessionID.count <= 128, !sourceID.isEmpty, sourceID.count <= 128, timestampSeconds.isFinite, timestampSeconds >= 0,
              imageSize.width > 0, imageSize.height > 0,
              imageSize.width <= 16384, imageSize.height <= 16384,
              coordinateSpace == "imageNormalizedBottomLeftUnmirrored", hands.count <= 2,
              Set(hands.map(\.side)).count == hands.count else { throw PoseError.invalidFrame }
        for duration in [processingDurationSeconds, bodyDurationSeconds, handDurationSeconds].compactMap({ $0 }) {
            guard duration.isFinite, duration >= 0 else { throw PoseError.invalidFrame }
        }
        if let rate = configuredCameraFPS {
            guard rate.isFinite, (0...240).contains(rate) else { throw PoseError.invalidFrame }
        }
        if let dropped = captureDroppedFrames, dropped < 0 { throw PoseError.invalidFrame }
        for hand in hands {
            if let grip = hand.grip {
                guard grip.isFinite, (0...1).contains(grip.x), (0...1).contains(grip.y) else { throw PoseError.invalidFrame }
            }
            if let scale = hand.apparentScale {
                guard scale.isFinite, (0.2...3).contains(scale) else { throw PoseError.invalidFrame }
            }
            guard hand.wrist.isFinite, (0...1).contains(hand.wrist.x), (0...1).contains(hand.wrist.y),
                  hand.direction.isFinite, hand.direction.length.isFinite, (0.9...1.1).contains(hand.direction.length),
                  hand.confidence.isFinite, (0...1).contains(hand.confidence) else { throw PoseError.invalidFrame }
            if let elbow = hand.elbow {
                guard elbow.isFinite, (0...1).contains(elbow.x), (0...1).contains(elbow.y) else { throw PoseError.invalidFrame }
            }
        }
        if quality != .singlePerson && quality != .synthetic && !hands.isEmpty { throw PoseError.invalidFrame }
    }
}

public enum PoseError: Error, Equatable { case unsupportedVersion(Int), invalidFrame, payloadTooLarge }

public enum PoseCodec {
    public static let maximumPayloadBytes = 16_384
    public static func encode(_ frame: PoseFrame) throws -> Data {
        try frame.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(frame)
        guard data.count <= maximumPayloadBytes else { throw PoseError.payloadTooLarge }
        return data
    }
    public static func decode(_ data: Data) throws -> PoseFrame {
        guard data.count <= maximumPayloadBytes else { throw PoseError.payloadTooLarge }
        let frame = try JSONDecoder().decode(PoseFrame.self, from: data)
        try frame.validate()
        return frame
    }
}

/// Legacy processed-v1 adapter seam; this protocol opens no socket itself.
/// The optional iPhone v2 receiver is implemented separately in AppleTracking.
/// Implementations must bound queues and prefer the newest pose, never buffer stale motion.
public protocol PoseTransport: AnyObject {
    func start() async throws
    func send(_ frame: ProcessedPoseFrame) async throws
    func stop() async
}
