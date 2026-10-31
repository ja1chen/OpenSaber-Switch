import Foundation
import SaberCore

/// Position only. The four MCPs define a fitted grip axis, independently of IMU orientation.
struct HandPositionEstimator {
    struct Sample {
        var point: Point2 // x is scaled by image aspect
        var confidence: Double
        var identity: UInt64
        var wrist: Point2
        var guide: CameraGripGuide?
        var isGrip: Bool
        var resetContinuity: Bool
    }
    private var association = HandAssociation()
    private var grips: [HandSide: KnuckleGripEstimator] = [:]
    private(set) var ambiguous = false

    mutating func measure(_ frame: HandObservationFrame) -> [HandSide: Sample] {
        // Association predicts only to compare identities. Published positions
        // always come from this image, never from an extrapolated trajectory.
        var policy = AssociationPolicy()
        policy.minimumGate = 0.12; policy.maximumGate = 0.30
        let matches = association.associate(frame, time: frame.captureTime, policy: policy, minimumConfidence: 0.30, allowCloseIdentities: true)
        ambiguous = association.ambiguous
        var result: [HandSide: Sample] = [:]
        for match in matches {
            guard let hand = frame.hands.first(where: { $0.index == match.index }) else { continue }
            var grip = grips[match.side] ?? KnuckleGripEstimator()
            let value = grip.measure(hand, frame: frame, side: match.side, identity: match.trackID)
            grips[match.side] = grip
            if let value {
                result[match.side] = Sample(point: value.point, confidence: value.confidence, identity: match.trackID,
                    wrist: value.wrist, guide: value.guide, isGrip: true, resetContinuity: value.resetContinuity)
            } else if let wrist = hand.joint(.wrist, minimum: 0.30),
                      let confidence = hand.joints.first(where: { $0.name == .wrist })?.confidence {
                let point = Point2(x: wrist.x*frame.imageSize.aspect, y: wrist.y)
                result[match.side] = Sample(point: point, confidence: confidence, identity: match.trackID,
                    wrist: point, guide: nil, isGrip: false, resetContinuity: false)
            }
        }
        return result
    }

}
