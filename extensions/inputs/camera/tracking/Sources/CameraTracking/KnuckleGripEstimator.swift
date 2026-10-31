import Foundation
import SaberCore

/// Approximate proportions, not measured hand thickness or metric controller tracking.
public struct KnuckleGripConfiguration: Sendable {
    public var handThicknessRatio = 0.18
    // The reference demo models a 13.5 mm handle radius and an 80 mm MCP span.
    public var handleRadiusRatio = 0.0135 / 0.08
    public init() {}
}

/// Local geometry for preview and future visual correction. Never a v3 blade direction.
public struct CameraGripGuide: Sendable {
    public let side: HandSide
    public let sessionID: String
    public let imageSize: ImageSize
    public let orientationQuarterTurns: Int
    public let captureTime: Double
    public let rowStart: Point2
    public let rowEnd: Point2
    public let gripStart: Point2
    public let gripEnd: Point2
    /// Aspect-corrected index-to-little direction. A 2D axis has a 180-degree ambiguity.
    public let projectedAxis: Point2
    public let observedJointCount: Int
}

struct KnuckleGripEstimator {
    struct Measurement {
        let point: Point2
        let wrist: Point2
        let confidence: Double
        let guide: CameraGripGuide
        let resetContinuity: Bool
    }
    private struct Reference {
        var identity: UInt64
        var session: String
        var size: ImageSize
        var orientation: Int
        var time: Double
        var width: Double
        var normalSign: Double
        var offsetSide: Double
        var wristLocal: Point2
        var joints: [HandJoint: Point2]
    }
    private var reference: Reference?
    private let configuration: KnuckleGripConfiguration
    init(configuration: KnuckleGripConfiguration = .init()) { self.configuration = configuration }

    mutating func measure(_ hand: ObservedHand, frame: HandObservationFrame, side: HandSide,
                          identity: UInt64) -> Measurement? {
        let time = frame.captureTime, aspect = frame.imageSize.aspect
        if let old = reference, old.identity != identity || old.session != frame.sessionID ||
            old.size != frame.imageSize || old.orientation != frame.orientationQuarterTurns || time - old.time > 0.5 {
            reference = nil
        }
        guard time.isFinite, reference.map({ time > $0.time }) ?? true,
              let row = KnuckleLine.fit(hand, size: frame.imageSize) else { return nil }
        let wrist = hand.joint(.wrist).map { Point2(x: $0.x * aspect, y: $0.y) }
        var center = row.center, axis = row.axis, width = row.width
        // Partial observations transport the saved named shape instead of
        // shifting its centre to the surviving landmarks.
        if row.points.count < 4, let old = reference {
            let pairs = HandJoint.mcps.compactMap { name -> (Point2, Point2, Double)? in
                guard let p = old.joints[name], let q = row.points[name],
                      let weight = hand.joints.first(where: { $0.name == name })?.confidence else { return nil }
                return (p, q, weight)
            }
            guard pairs.count >= 2 else { return nil }
            let total = pairs.reduce(0) { $0 + $1.2 }
            let p = pairs.reduce(Point2(x: 0, y: 0)) { $0 + $1.0 * ($1.2 / total) }
            let q = pairs.reduce(Point2(x: 0, y: 0)) { $0 + $1.1 * ($1.2 / total) }
            let variance = pairs.reduce(0) { $0 + pow(($1.0 - p).length, 2) * $1.2 }
            guard variance > 1e-9 else { return nil }
            let a = pairs.reduce(0) { value, pair in
                let x = pair.0 - p, y = pair.1 - q
                return value + (x.x * y.x + x.y * y.y) * pair.2 / variance
            }
            let b = pairs.reduce(0) { value, pair in
                let x = pair.0 - p, y = pair.1 - q
                return value + (x.x * y.y - x.y * y.x) * pair.2 / variance
            }
            func transform(_ v: Point2) -> Point2 { .init(x: a * v.x - b * v.y, y: b * v.x + a * v.y) }
            width = hypot(a, b)
            guard width > 1e-9 else { return nil }
            center = q - transform(p); axis = .init(x: a / width, y: b / width)
            let residual = pairs.map { (center + transform($0.0)).distance(to: $0.1) }.max()!
            guard residual <= max(3 / Double(frame.imageSize.height), width * 0.2) else { return nil }
        } else if reference == nil && (row.points.count < 2 || wrist == nil) { return nil }
        let normal = Point2(x: -axis.y, y: axis.x)
        func local(_ point: Point2) -> Point2 {
            let delta = point - center
            return .init(x: (delta.x * axis.x + delta.y * axis.y) / width,
                         y: (delta.x * normal.x + delta.y * normal.y) / width)
        }
        func plane(_ point: Point2) -> Point2 { center + (axis * point.x + normal * point.y) * width }
        let wristLocal = wrist.map(local)
        let observedSign = wristLocal.flatMap { value -> Double? in
            abs(value.y) >= 0.15 && value.length <= 2.5 ? (value.y > 0 ? 1 : -1) : nil
        }
        let resetContinuity = observedSign.map { sign in reference.map { sign != $0.normalSign } ?? false } ?? false
        guard let sign = observedSign ?? reference?.normalSign,
              let learnedWrist = (observedSign != nil ? wristLocal : nil) ?? reference?.wristLocal else { return nil }
        let offset = configuration.handThicknessRatio + configuration.handleRadiusRatio
        guard offset.isFinite, (0...1).contains(offset) else { return nil }
        // Stabilize the local offset independently of the moving MCP centre.
        // A noisy wrist-side estimate must not flip the entire handle offset
        // in one frame. Translation, row rotation and scale still update now.
        let offsetSide = reference.map { previous in
            previous.offsetSide+(sign-previous.offsetSide)*(1-exp(-(time-previous.time)/0.08))
        } ?? sign
        let grip = center + normal * (offsetSide * width * offset)
        guard grip.isFinite, (0...aspect).contains(grip.x), (0...1).contains(grip.y) else { return nil }
        var joints = reference?.joints ?? [:]
        // Full observations update the shape; a partial observation can only fill
        // previously unknown names, never redefine the centre from its visible subset.
        for (name, point) in row.points where row.points.count == 4 || joints[name] == nil { joints[name] = local(point) }
        reference = .init(identity: identity, session: frame.sessionID, size: frame.imageSize,
            orientation: frame.orientationQuarterTurns, time: time, width: width, normalSign: sign,offsetSide:offsetSide,
            wristLocal: learnedWrist, joints: joints)
        func image(_ p: Point2) -> Point2 { .init(x: p.x / aspect, y: p.y) }
        let half = axis * (width / 2)
        let guide = CameraGripGuide(side: side, sessionID: frame.sessionID, imageSize: frame.imageSize,
            orientationQuarterTurns: frame.orientationQuarterTurns, captureTime: time,
            rowStart: image(center - half), rowEnd: image(center + half),
            gripStart: image(grip - half), gripEnd: image(grip + half),
            projectedAxis: axis, observedJointCount: row.points.count)
        return .init(point: grip, wrist: plane(learnedWrist), confidence: row.confidence,
                     guide: guide, resetContinuity: resetContinuity)
    }
}
