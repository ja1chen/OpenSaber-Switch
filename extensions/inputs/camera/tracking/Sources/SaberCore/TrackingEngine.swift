import Foundation

public struct SaberPose: Equatable, Sendable {
    public var side: HandSide
    /// Projected display endpoints; image height spans 2 plane units.
    public var root: Point2
    public var tip: Point2
    public var direction: Point2
    public var confidence: Double
    public var isHeld: Bool = false
    public var displayOpacity: Double = 1
    public var usesController: Bool = false
    public var visualScale: Double = 1
    /// Distance from palm centre to emitter in the aspect-corrected image plane.
    public var hiltHalfLength: Double = 0.13
    public var handOcclusionHalfLength: Double? = nil
    public var spatial:SaberSpatialProjection? = nil
    public var grip: Point2? = nil
    public var trail: [Point2]
    public var directionSource: DirectionSource
}
public struct SaberFrame: Equatable, Sendable {
    public var sessionID: String
    public var timestampSeconds: Double
    public var imageSize: ImageSize
    public var sabers: [SaberPose]
}

/// Single-consumer value type. Keep on one queue/actor; do not share concurrent mutations.
public struct TrackingEngine {
    public struct Configuration: Sendable {
        public var minimumConfidence: Double = 0.35
        public var smoothingTimeConstant: Double = 0.055
        public var discontinuitySeconds: Double = 0.20
        public var maximumJump: Double = 0.65
        public var bladeLength: Double = 0.65
        public var trailDurationSeconds: Double = 0.22
        public var maximumTrailPoints: Int = 18
        public init() {}
    }
    private struct Sample { var time: Double; var point: Point2 }
    private struct State {
        var root: Point2; var direction: Point2; var time: Double; var samples: [Sample]
        var scale: Double
        var hiltHalfLength: Double
        var directionSource: DirectionSource
    }
    public var configuration: Configuration
    private var states: [HandSide: State] = [:]
    private var lastSession: String?
    private var lastSequence: UInt64?
    private var lastTime: Double?
    private var lastSize: ImageSize?
    public init(configuration: Configuration = .init()) { self.configuration = configuration }
    public mutating func reset() {
        states.removeAll(); lastSession = nil; lastSequence = nil; lastTime = nil; lastSize = nil
    }

    public mutating func clearTrails() {
        for side in Array(states.keys) { states[side]?.samples.removeAll() }
    }

    /// nil means malformed/out-of-order frame. Missing/low-confidence hands immediately clear trails.
    public mutating func process(_ frame: PoseFrame) -> SaberFrame? {
        guard (try? frame.validate()) != nil else { return nil }
        if frame.sessionID != lastSession || frame.imageSize != lastSize { reset() }
        if let sequence = lastSequence, frame.sequence <= sequence { return nil }
        if let time = lastTime, frame.timestampSeconds <= time { return nil }
        lastSession = frame.sessionID; lastSequence = frame.sequence
        lastTime = frame.timestampSeconds; lastSize = frame.imageSize
        let accepted = frame.hands.filter { $0.confidence >= configuration.minimumConfidence }
        let visibleSides = Set(accepted.map(\.side))
        for side in HandSide.allCases where !visibleSides.contains(side) { states.removeValue(forKey: side) }
        var sabers: [SaberPose] = []
        for hand in accepted.sorted(by: { $0.side.rawValue < $1.side.rawValue }) {
            var scale = hand.apparentScale ?? 1
            if let prior = states[hand.side] {
                let dt = frame.timestampSeconds - prior.time
                if dt <= configuration.discontinuitySeconds {
                    scale = prior.scale + (scale - prior.scale) * (1 - exp(-dt / 0.18))
                }
            }
            let anchor = hand.grip ?? hand.wrist
            let palm = Point2(x: (anchor.x - 0.5) * 2 * frame.imageSize.aspect, y: (anchor.y - 0.5) * 2)
            let wrist = Point2(x: (hand.wrist.x - 0.5) * 2 * frame.imageSize.aspect, y: (hand.wrist.y - 0.5) * 2)
            // Leave the fist inside the hilt; the emitter must clear the front of the hand.
            var hiltHalfLength = max(0.13 * scale, min(0.22 * scale, palm.distance(to: wrist) * 1.25))
            if let prior = states[hand.side], frame.timestampSeconds - prior.time <= configuration.discontinuitySeconds {
                let alpha = 1 - exp(-(frame.timestampSeconds - prior.time) / 0.12)
                hiltHalfLength = prior.hiltHalfLength + (hiltHalfLength - prior.hiltHalfLength) * alpha
            }
            let rawRoot = palm + hand.direction * (hand.grip == nil ? 0 : hiltHalfLength)
            let rawDirection = hand.direction.normalized()
            var root = rawRoot
            var direction = rawDirection
            var samples: [Sample] = []
            if let prior = states[hand.side] {
                let dt = frame.timestampSeconds - prior.time
                let directionDot = prior.direction.x * rawDirection.x + prior.direction.y * rawDirection.y
                if dt <= configuration.discontinuitySeconds && rawRoot.distance(to: prior.root) <= configuration.maximumJump
                    && prior.directionSource == hand.directionSource && directionDot > 0 {
                    let tau = max(0.0001, configuration.smoothingTimeConstant)
                    let alpha = 1 - exp(-dt / tau)
                    root = prior.root + (rawRoot - prior.root) * alpha
                    direction = (prior.direction * (1 - alpha) + rawDirection * alpha).normalized(or: rawDirection)
                    samples = prior.samples.filter { frame.timestampSeconds - $0.time <= configuration.trailDurationSeconds }
                }
            }
            let tip = root + direction * (configuration.bladeLength * scale)
            samples.append(.init(time: frame.timestampSeconds, point: tip))
            samples = Array(samples.suffix(max(1, configuration.maximumTrailPoints)))
            states[hand.side] = .init(root: root, direction: direction, time: frame.timestampSeconds, samples: samples, scale: scale, hiltHalfLength: hiltHalfLength, directionSource: hand.directionSource)
            sabers.append(.init(side: hand.side, root: root, tip: tip, direction: direction,
                                confidence: hand.confidence, visualScale: scale, hiltHalfLength: hiltHalfLength,
                                grip: hand.grip.map { Point2(x: ($0.x - 0.5) * 2 * frame.imageSize.aspect, y: ($0.y - 0.5) * 2) },
                                trail: samples.map(\.point), directionSource: hand.directionSource))
        }
        return .init(sessionID: frame.sessionID, timestampSeconds: frame.timestampSeconds,
                     imageSize: frame.imageSize, sabers: sabers)
    }
}
