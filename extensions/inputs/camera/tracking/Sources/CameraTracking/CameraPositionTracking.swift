import Foundation
import SaberCore
import HeadTrackingCore
import TrackingStability

/// Independent latest head/hand positions. Detection failures never stop the other sources.
public struct CameraPositionTracking {
    private var gameMapping = CameraGameMapping()

    /// Call on the same tracking queue after making the image-space preview.
    public mutating func gamePacket(from preview: CameraPacket, now: Double) -> CameraPacket {
        gameMapping.map(preview, now: now)
    }
    private enum Source { case body, hand }
    private struct Geometry: Equatable {
        var session: String
        var size: ImageSize
        var orientation: Int
    }
    private struct Track {
        var filter = AdaptivePointFilter()
        var beforeLatest: AdaptivePointFilter?
        var point: Point2?
        var time = -Double.infinity
        var generation: UInt64 = 0
        var source = Source.body
        var handIdentity: UInt64?
        var isGrip = false
    }
    private var geometry: Geometry?
    private var geometryTime = -Double.infinity
    private var tracks: [HandSide: Track] = [:]
    private var lastBodyFrame: HandObservationFrame?
    private var lastHandFrame: HandObservationFrame?
    private var head: HeadTrackingFrame?
    private var heldHead: HeadTrackingFrame?
    private var sequence: UInt64 = 0
    private var generation: UInt64 = 0
    private var spaceEpoch: UInt64 = 0
    private var faceScale = FaceScaleTracker()
    private var handEstimator = HandPositionEstimator()
    private var bodyGripOffsets: [HandSide: Point2] = [:]
    private var bodyGripIdentities: [HandSide: UInt64] = [:]
    private var pendingContinuityReset: Set<HandSide> = []
    public private(set) var gripGuides: [CameraGripGuide] = []
    public private(set) var bodyCoincidentFrames = 0
    public private(set) var handAmbiguousFrames = 0
    public init() {}

    private mutating func adopt(session: String, size: ImageSize, orientation: Int, time: Double, allowNewSession: Bool = false) -> Bool {
        let next = Geometry(session: session, size: size, orientation: orientation)
        if geometry != next {
            if let geometry, geometry.session != session && !allowNewSession { return false }
            // Do not let an older asynchronous result turn the coordinate system back.
            if geometry?.session == session && time <= geometryTime { return false }
            geometry = next; geometryTime = time
            tracks = [:]; head = nil; heldHead = nil; lastBodyFrame = nil; lastHandFrame = nil
            faceScale = FaceScaleTracker(); handEstimator = HandPositionEstimator()
            bodyGripOffsets = [:]; bodyGripIdentities = [:]; pendingContinuityReset = []
            gripGuides = []; generation += 1; spaceEpoch += 1
        }
        geometryTime = max(geometryTime, time)
        return true
    }

    private func selectedBody(_ frame: HandObservationFrame) -> [BodyLandmark] {
        func points(_ body: [BodyLandmark]) -> [String: Point2] {
            Dictionary(uniqueKeysWithValues: body.compactMap { joint in
                guard let point = joint.point, (joint.confidence ?? 0) >= 0.30 else { return nil }
                return (joint.name, Point2(x: point.x * frame.imageSize.aspect, y: point.y))
            })
        }
        let previous = lastBodyFrame?.bodies.first.map(points) ?? [:]
        let face = heldHead.flatMap { value -> Point2? in
            guard abs(frame.captureTime-value.metadata.capturePTSSeconds) <= 0.35,
                  let center = value.selected?.detection.boundingBox.center else { return nil }
            return .init(x: center.x * frame.imageSize.aspect, y: center.y)
        }
        func score(_ body: [BodyLandmark]) -> Double {
            let observed = points(body)
            if let face, let nose = observed["nose"] { return nose.distance(to: face) }
            let common = observed.compactMap { name, point in previous[name].map { point.distance(to: $0) } }
            if !common.isEmpty { return common.reduce(0, +) / Double(common.count) }
            guard !observed.isEmpty else { return .infinity }
            let center = observed.values.reduce(Point2(x: 0, y: 0), +) * (1 / Double(observed.count))
            return center.distance(to: .init(x: 0.5 * frame.imageSize.aspect, y: 0.5))
        }
        return frame.bodies.min { score($0) < score($1) } ?? []
    }

    @discardableResult public mutating func ingest(_ input: HandObservationFrame, arrival: Double) -> Bool {
        guard (try? input.validate()) != nil, arrival.isFinite, arrival >= input.captureTime,
              arrival-input.captureTime <= 0.35 else { return false }
        if let old = lastBodyFrame, old.sessionID == input.sessionID {
            guard input.sequence > old.sequence, input.captureTime > old.captureTime else { return false }
        }
        guard adopt(session: input.sessionID, size: input.imageSize,
                    orientation: input.orientationQuarterTurns, time: input.captureTime, allowNewSession: true) else { return false }
        var frame = input
        let body = selectedBody(frame)
        frame.bodies = body.isEmpty ? [] : [body]
        frame.quality = body.isEmpty ? .noPerson : .singlePerson
        lastBodyFrame = frame
        var measured: [HandSide: (Point2, Double, Bool)] = [:]
        for side in HandSide.allCases {
            guard let joint = body.first(where: { $0.name == side.rawValue+"Wrist" }),
                  let point = joint.point, let confidence = joint.confidence, confidence >= 0.30 else { continue }
            let wrist = Point2(x: point.x * frame.imageSize.aspect, y: point.y)
            let offset = bodyGripOffsets[side]
            measured[side] = (bounded(wrist + (offset ?? .init(x: 0, y: 0)), aspect: frame.imageSize.aspect), confidence, offset != nil)
        }
        if let l = measured[.left]?.0, let r = measured[.right]?.0,
           l.distance(to: r)*Double(frame.imageSize.height) <= 2 { bodyCoincidentFrames += 1 }
        // Close labelled wrists are still observations; their proximity does not stop either source.
        update(measured, frame: frame, source: .body)
        return true
    }

    @discardableResult public mutating func ingestHands(_ input: HandObservationFrame, arrival: Double) -> Bool {
        guard (try? input.validate()) != nil, arrival.isFinite, arrival >= input.captureTime,
              arrival-input.captureTime <= 0.35 else { return false }
        if let old = lastHandFrame, old.sessionID == input.sessionID {
            guard input.sequence > old.sequence, input.captureTime > old.captureTime else { return false }
        }
        guard adopt(session: input.sessionID, size: input.imageSize,
                    orientation: input.orientationQuarterTurns, time: input.captureTime) else { return false }
        lastHandFrame = input
        var frame = input
        frame.bodies = []
        if let body = lastBodyFrame, abs(body.captureTime-frame.captureTime) < 0.005 { frame.bodies = body.bodies }
        frame.quality = frame.bodies.isEmpty ? .noPerson : .singlePerson
        let hands = handEstimator.measure(frame)
        if handEstimator.ambiguous { handAmbiguousFrames += 1 }
        gripGuides = hands.values.compactMap(\.guide)
        var measured: [HandSide: (Point2, Double, Bool)] = [:]
        for (side, hand) in hands {
            let changedIdentity = bodyGripIdentities[side].map { $0 != hand.identity } ?? false
            if changedIdentity { bodyGripOffsets[side] = nil }
            bodyGripIdentities[side] = hand.identity
            if changedIdentity || hand.resetContinuity { pendingContinuityReset.insert(side) }
            // A slower hand model can teach a grip offset without rewinding a newer body position.
            if hand.isGrip { bodyGripOffsets[side] = hand.point-hand.wrist }
            let offset = bodyGripOffsets[side]
            let point = hand.isGrip ? hand.point : hand.wrist + (offset ?? .init(x: 0, y: 0))
            measured[side] = (bounded(point, aspect: frame.imageSize.aspect), hand.confidence, hand.isGrip || offset != nil)
        }
        update(measured, frame: frame, source: .hand, hands: hands)
        return true
    }

    private func bounded(_ point: Point2, aspect: Double) -> Point2 {
        .init(x: min(aspect, max(0, point.x)), y: min(1, max(0, point.y)))
    }

    private mutating func update(_ measured: [HandSide: (Point2, Double, Bool)], frame: HandObservationFrame,
                                 source: Source, hands: [HandSide: HandPositionEstimator.Sample] = [:]) {
        for side in HandSide.allCases {
            // Missing observations leave the other source and the last accepted time alone.
            guard let (point, confidence, isGrip) = measured[side], confidence >= 0.30 else { continue }
            var track = tracks[side] ?? Track()
            guard frame.captureTime >= track.time else { continue }
            let sameImageCorrection = source == .hand && track.source == .body && frame.captureTime == track.time
            guard frame.captureTime > track.time || sameImageCorrection else { continue }
            let changedIdentity = source == .hand && track.handIdentity != nil && track.handIdentity != hands[side]?.identity
            let boundary = track.point == nil || changedIdentity || frame.captureTime-track.time > 0.35 ||
                (!track.isGrip && isGrip) || pendingContinuityReset.contains(side)
            if boundary { generation += 1; track.generation = generation; track.filter = AdaptivePointFilter() }
            // Same-image refinement is valid even when body and hand estimates disagree.
            if sameImageCorrection && !boundary, let previous = track.beforeLatest { track.filter = previous }
            let previous = track.filter
            guard let filtered = track.filter.update(x: point.x, y: point.y, time: frame.captureTime) else { continue }
            track.beforeLatest = previous
            track.point = .init(x: filtered.x/frame.imageSize.aspect, y: filtered.y)
            track.time = frame.captureTime; track.source = source; track.isGrip = isGrip
            if isGrip { track.handIdentity = bodyGripIdentities[side] }
            else if let hand = hands[side] { track.handIdentity = hand.identity }
            pendingContinuityReset.remove(side)
            tracks[side] = track
        }
    }

    public mutating func ingestHead(_ frame: HeadTrackingFrame) {
        guard frame.metadata.isValid else { return }
        if let head, head.metadata.sessionID == frame.metadata.sessionID,
           (frame.metadata.sequence <= head.metadata.sequence || frame.metadata.capturePTSSeconds <= head.metadata.capturePTSSeconds) { return }
        let orientations: [HeadInputOrientation] = [.up, .right, .down, .left]
        guard let orientation = orientations.firstIndex(of: frame.metadata.inputOrientation),
              adopt(session: frame.metadata.sessionID.uuidString,
                    size: .init(width: frame.metadata.imageSize.width, height: frame.metadata.imageSize.height),
                    orientation: orientation, time: frame.metadata.capturePTSSeconds) else { return }
        faceScale.update(frame)
        if frame.state == .tracking, frame.selected != nil { heldHead = frame }
        // A miss or inference error does not erase the target; its real age still expires it.
        head = frame
    }

    public mutating func packet(now: Double, wallTime: Double) -> CameraPacket? {
        guard let geometry, now.isFinite else { return nil }
        sequence += 1
        var output = CameraPacket(version: 3, mode: "position", session: geometry.session, sequence: sequence,
                                  sent_at: wallTime, state_time: geometryTime)
        output.body_space = CameraBodySpace(aspect: geometry.size.aspect, epoch: spaceEpoch)
        for side in HandSide.allCases {
            guard let track = tracks[side], let point = track.point else { continue }
            let age = now-track.time
            guard age >= 0, age <= 0.35 else { continue }
            // Keep the existing wire flag for compatibility; position mode no longer uses it as a movement gate.
            let value = CameraHand(position: [point.x, point.y], direction: nil, age_ms: age*1000,
                                   eligible: age <= 0.25, continuity: "position/\(track.generation)")
            if side == .left { output.left = value } else { output.right = value }
        }
        if let head = heldHead, let point = head.selected?.faceCenterProxy {
            let age = now-head.metadata.capturePTSSeconds
            if age >= 0 && age <= 0.35 { output.head = CameraHead(position: [point.x,point.y], age_ms: age*1000) }
        }
        if let scale = faceScale.sample, heldHead?.selected?.trackID == scale.track,
           now >= scale.time, now-scale.time <= 0.35 {
            output.body_space?.head_height = scale.height
            output.body_space?.age_ms = (now-scale.time)*1000
            output.body_space?.continuity = scale.track.uuidString
        }
        return output
    }
}
