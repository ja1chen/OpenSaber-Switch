import Foundation

/// A line fitted in anatomical index-to-little order, in aspect-corrected image units.
/// Its centre always represents rank 1.5, including when an endpoint is missing.
public struct KnuckleLine: Sendable {
    public let center: Point2
    public let step: Point2
    public let points: [HandJoint: Point2]
    public let confidence: Double
    public var width: Double { step.length * 3 }
    public var axis: Point2 { step * (1 / step.length) }

    public static func fit(_ hand: ObservedHand, size: ImageSize, minimumConfidence: Double = 0.45,
                           minimumSpanPixels: Double = 8) -> Self? {
        let joints = HandJoint.mcps.enumerated().compactMap { rank, name -> (HandJoint, Double, Point2, Double)? in
            guard let point = hand.joint(name, minimum: minimumConfidence),
                  let confidence = hand.joints.first(where: { $0.name == name })?.confidence else { return nil }
            return (name, Double(rank), .init(x: point.x * size.aspect, y: point.y), confidence)
        }
        guard size.height > 0, joints.count >= 2 else { return nil }
        let weight = joints.reduce(0) { $0 + $1.3 }
        guard weight > 0 else { return nil }
        let rank = joints.reduce(0) { $0 + $1.1 * $1.3 } / weight
        let mean = joints.reduce(Point2(x: 0, y: 0)) { $0 + $1.2 * ($1.3 / weight) }
        let variance = joints.reduce(0) { $0 + pow($1.1 - rank, 2) * $1.3 }
        guard variance > 1e-9 else { return nil }
        let step = joints.reduce(Point2(x: 0, y: 0)) { $0 + ($1.2 - mean) * (($1.1 - rank) * $1.3 / variance) }
        guard step.length > 1e-9 else { return nil }
        let axis = step * (1 / step.length), width = step.length * 3
        let along = joints.map { $0.2.x * axis.x + $0.2.y * axis.y }
        // Check the actually visible baseline, not the extrapolated four-point span.
        guard (along.max()! - along.min()!) * Double(size.height) >= minimumSpanPixels else { return nil }
        let residual = joints.map { $0.2.distance(to: mean + step * ($0.1 - rank)) }.max()!
        guard residual <= max(3 / Double(size.height), width * 0.2) else { return nil }
        return .init(center: mean + step * (1.5 - rank), step: step,
                     points: Dictionary(uniqueKeysWithValues: joints.map { ($0.0, $0.2) }),
                     confidence: joints.map(\.3).min()!)
    }
}
