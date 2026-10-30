import Foundation

/// Filtered output ready for a future sender. No image joints or trail history are required remotely.
public struct ProcessedSaberPose: Codable, Equatable, Sendable {
    public var side: HandSide
    public var root: Point2
    public var direction: Point2
    public var bladeLength: Double
    public var confidence: Double
    public var directionSource: DirectionSource
}

/// A separate versioned envelope distinguishes filtered game-plane output from Vision observations.
/// The fixed plane and heuristic direction MUST NOT be interpreted as physical 3D pose.
public struct ProcessedPoseFrame: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var messageType: String
    public var sourceID: String
    public var sessionID: String
    public var sequence: UInt64
    public var timestampSeconds: Double
    public var captureClock: CaptureClock
    public var source: PoseSource
    public var imageSize: ImageSize
    public var quality: FrameQuality
    public var coordinateSpace: String
    public var positionUnits: String
    public var fixedZ: Double
    public var orientationMeaning: String
    public var processingStage: String
    public var poses: [ProcessedSaberPose]

    /// Call once after TrackingEngine.process, on the producing Mac/iPhone. Receiver need not re-filter.
    public init(observation: PoseFrame, filtered: SaberFrame) throws {
        try observation.validate()
        guard observation.sessionID == filtered.sessionID,
              observation.timestampSeconds == filtered.timestampSeconds,
              observation.imageSize == filtered.imageSize else { throw PoseError.invalidFrame }
        schemaVersion = 1; messageType = "processedSaberPose"
        sourceID = observation.sourceID; sessionID = observation.sessionID; sequence = observation.sequence
        timestampSeconds = observation.timestampSeconds; captureClock = observation.captureClock
        source = observation.source; imageSize = observation.imageSize; quality = observation.quality
        coordinateSpace = "syntheticGamePlaneYUp"; positionUnits = "arbitraryGameUnits"; fixedZ = 0
        orientationMeaning = "projectedHeuristicNot6DoF"; processingStage = "filtered"
        poses = filtered.sabers.map {
            .init(side: $0.side, root: $0.root, direction: $0.direction,
                  bladeLength: $0.root.distance(to: $0.tip), confidence: $0.confidence,
                  directionSource: $0.directionSource)
        }
        try validate()
    }
    public func validate() throws {
        guard schemaVersion == 1 else { throw PoseError.unsupportedVersion(schemaVersion) }
        let header = PoseFrame(sessionID: sessionID, sequence: sequence, timestampSeconds: timestampSeconds,
                               source: source, imageSize: imageSize, quality: quality, hands: [],
                               sourceID: sourceID, captureClock: captureClock)
        try header.validate()
        guard messageType == "processedSaberPose", coordinateSpace == "syntheticGamePlaneYUp",
              positionUnits == "arbitraryGameUnits", fixedZ == 0,
              orientationMeaning == "projectedHeuristicNot6DoF", processingStage == "filtered",
              poses.count <= 2, Set(poses.map(\.side)).count == poses.count else { throw PoseError.invalidFrame }
        if quality != .singlePerson && quality != .synthetic && !poses.isEmpty { throw PoseError.invalidFrame }
        for pose in poses {
            guard pose.root.isFinite, abs(pose.root.x) <= 32768, abs(pose.root.y) <= 32768,
                  pose.direction.isFinite, (0.9...1.1).contains(pose.direction.length),
                  pose.bladeLength.isFinite, (0...10).contains(pose.bladeLength),
                  pose.confidence.isFinite, (0...1).contains(pose.confidence) else { throw PoseError.invalidFrame }
        }
    }
}

public enum ProcessedPoseCodec {
    public static func encode(_ frame: ProcessedPoseFrame) throws -> Data {
        try frame.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(frame)
        guard data.count <= PoseCodec.maximumPayloadBytes else { throw PoseError.payloadTooLarge }
        return data
    }
    public static func decode(_ data: Data) throws -> ProcessedPoseFrame {
        guard data.count <= PoseCodec.maximumPayloadBytes else { throw PoseError.payloadTooLarge }
        let frame = try JSONDecoder().decode(ProcessedPoseFrame.self, from: data)
        try frame.validate(); return frame
    }
}
