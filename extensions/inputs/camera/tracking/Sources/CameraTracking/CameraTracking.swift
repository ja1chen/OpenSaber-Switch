import Foundation
import SaberCore
import HeadTrackingCore

public struct CameraHand: Codable, Sendable {
    public var position: [Double]
    public var direction: [Double]?
    public var age_ms: Double
    public var eligible: Bool
    public var continuity: String
}
public struct CameraHead: Codable, Sendable {
    public var position: [Double]
    public var age_ms: Double
}
/// Optional v3 extension. Image points stay unchanged for point-only previews.
public struct CameraBodySpace: Codable, Sendable {
    public var aspect: Double
    public var epoch: UInt64
    public var head_height: Double?
    public var age_ms: Double?
    public var continuity: String?
}
/// v4 positions are mirrored, distance-normalized game-plane coordinates.
public struct CameraGameSpace: Codable, Sendable {
    public var epoch: UInt64
    public var revision: UInt64
}
public struct CameraPacket: Codable, Sendable {
    public var version = 2
    public var mode = "visual"
    public var session: String
    public var sequence: UInt64
    public var sent_at: Double
    public var state_time: Double
    public var left: CameraHand?
    public var right: CameraHand?
    public var head: CameraHead?
    public var body_space: CameraBodySpace?
    public var game_space: CameraGameSpace?

    public func preview(after elapsed: Double) -> Self? { aged(after: elapsed) }

    /// UI and transport queues age all measurements without refreshing capture time.
    public func aged(after elapsed: Double) -> Self? {
        guard elapsed.isFinite, elapsed >= 0, elapsed <= 0.35 else { return nil }
        var result = self
        func aged(_ value: CameraHand?) -> CameraHand? {
            guard var value else { return nil }
            value.age_ms += elapsed * 1000
            guard value.age_ms.isFinite, (0...350).contains(value.age_ms) else { return nil }
            value.eligible = value.eligible && value.age_ms <= 250
            return value
        }
        result.left = aged(left); result.right = aged(right)
        if var head {
            head.age_ms += elapsed * 1000
            result.head = head.age_ms.isFinite && (0...350).contains(head.age_ms) ? head : nil
        }
        if var space = body_space, let age = space.age_ms {
            space.age_ms = age + elapsed * 1000
            if space.age_ms! > 350 {
                space.head_height = nil; space.age_ms = nil; space.continuity = nil
            }
            result.body_space = space
        }
        return result
    }
}

/// One serial owner; the panel and game receive the very same presentation sample.
public struct CameraTracking {
    private var engine: GripFusionEngine
    private var renderer = GripRendering()
    private var latest: HandObservationFrame?
    private var headFrames: [HeadTrackingFrame] = []
    private var lastSequence: UInt64?
    private var packetSequence: UInt64 = 0
    private var lastPresentationTime = 0.0
    private var blocked = false
    public private(set) var displayDelay = 0.0
    public init() {
        var config = FusionConfiguration()
        config.imuEnabled = false
        // 2D arcade controls tolerate local camera processing up to 250 ms;
        // predicted/weak/ambiguous samples still never qualify for collision.
        config.maximumHitAge = 0.250
        engine = GripFusionEngine(configuration: config)
    }
    @discardableResult public mutating func ingest(_ frame: HandObservationFrame, arrival: Double) -> Bool {
        guard (try? frame.validate()) != nil, arrival.isFinite, arrival >= frame.captureTime,
              arrival-frame.captureTime <= 0.35 else { return false }
        if let latest, latest.sessionID == frame.sessionID, let lastSequence,
           (frame.sequence <= lastSequence || frame.captureTime <= latest.captureTime) { return false }
        let identityChanged = latest.map { $0.sessionID != frame.sessionID || $0.imageSize != frame.imageSize } ?? false
        if identityChanged { engine.clear(); renderer.reset(); headFrames=[]; lastPresentationTime=0 }
        let ambiguous = frame.quality == .multiplePeople || frame.bodies.count > 1
        if ambiguous || blocked { engine.clear(); renderer.reset() }
        blocked = ambiguous
        latest = frame; lastSequence = frame.sequence
        if ambiguous { return true }
        return engine.ingest(.visual(frame, .init(sourceID: frame.sourceID, sessionID: frame.sessionID,
            sequence: frame.sequence, frameEpoch: frame.frameEpoch, sourceTime: frame.captureTime,
            hostCaptureTime: frame.captureTime, hostArrivalTime: arrival,
            timeUncertainty: 0.005, timestampQuality: .captureMapped)))
    }
    public mutating func ingestHead(_ frame: HeadTrackingFrame) {
        if let last = headFrames.last {
            if last.metadata.sessionID != frame.metadata.sessionID { headFrames=[] }
            else if frame.metadata.sequence <= last.metadata.sequence { return }
        }
        headFrames.append(frame)
        headFrames = Array(headFrames.suffix(32))
    }
    public mutating func packet(now: Double, wallTime: Double) -> CameraPacket? {
        guard let latest, now.isFinite else { return nil }
        packetSequence += 1
        var output = CameraPacket(session: latest.sessionID, sequence: packetSequence, sent_at: wallTime, state_time: lastPresentationTime)
        guard !blocked, now-latest.captureTime <= 0.35,
              let snapshot = engine.snapshot(now: now) else { return output }
        guard snapshot.stateTime >= lastPresentationTime else { return output }
        lastPresentationTime = snapshot.stateTime
        output.state_time = snapshot.stateTime
        displayDelay = now-snapshot.stateTime
        let display = renderer.frame(snapshot, configuration: engine.configuration)
        for pose in display.sabers {
            guard let centre = pose.grip,
                  let state = snapshot.grips.first(where: { $0.side == pose.side }),
                  let positionTime = state.lastPositionObservationTime,
                  let directionTime = state.lastOrientationObservationTime else { continue }
            let age = max(0, now-min(positionTime, directionTime))
            guard age <= 0.35 else { continue }
            let point = [centre.x / (2 * snapshot.imageSize.aspect) + 0.5, centre.y / 2 + 0.5]
            guard point.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { continue }
            // A newer missing/weak observation revokes cuts immediately, even while
            // the delayed display can still legitimately show the preceding hand.
            let current = snapshot.latestHandLandmarks.first { $0.side == pose.side && $0.captureTime >= latest.captureTime-1e-9 }
            let strong = current.map { hand in
                hand.joints.contains { $0.name == .wrist && $0.point != nil && ($0.confidence ?? 0) >= 0.45 }
                && hand.joints.filter { HandJoint.mcps.contains($0.name) && $0.point != nil && ($0.confidence ?? 0) >= 0.45 }.count >= 2
            } ?? false
            let hand = CameraHand(position: point, direction: [pose.direction.x, pose.direction.y], age_ms: age*1000,
                eligible: state.hitEligible && strong && age <= 0.25,
                continuity: "\(state.frameEpoch)/\(state.handTrackID)/\(state.continuityID)")
            if pose.side == .left { output.left = hand } else { output.right = hand }
        }
        // Face identity is independent of body-pose wrists; never substitute a nose.
        if let head = headFrames.last(where: { $0.metadata.capturePTSSeconds <= snapshot.stateTime }),
           head.metadata.sessionID.uuidString == latest.sessionID,
           head.state == .tracking, let point = head.selected?.faceCenterProxy {
            let age = now-head.metadata.capturePTSSeconds
            if age >= 0 && age <= 0.35 {
                output.head = CameraHead(position: [point.x, point.y], age_ms: age*1000)
            }
        }
        return output
    }
}
