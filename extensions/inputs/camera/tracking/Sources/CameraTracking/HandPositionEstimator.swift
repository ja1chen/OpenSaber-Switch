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
    private(set) var labelDisagreements = 0
    private(set) var duplicateObservations = 0

    private func armOwner(_ hand: ObservedHand, frame: HandObservationFrame) -> HandSide? {
        guard frame.bodies.count == 1, let wrist = hand.joint(.wrist) else { return nil }
        let aspect = frame.imageSize.aspect, body = frame.bodies[0]
        let point = Point2(x:wrist.x*aspect,y:wrist.y)
        let width = KnuckleLine.fit(hand,size:frame.imageSize)?.width ?? 0.04
        let tolerance = max(3/Double(frame.imageSize.height),width)
        let supported = HandSide.allCases.filter { side in
            CameraArmBasis(side:side,body:body,aspect:aspect) != nil &&
            CameraArmBasis.joint(side.rawValue+"Wrist",body:body,aspect:aspect)
                .map { point.distance(to:$0.0) <= tolerance } == true
        }
        return supported.count == 1 ? supported[0]:nil
    }
    private func duplicate(_ a: ObservedHand, _ b: ObservedHand, size: ImageSize) -> Bool {
        guard let ar = KnuckleLine.fit(a,size:size), let br = KnuckleLine.fit(b,size:size) else { return false }
        let tolerance = max(3/Double(size.height),min(ar.width,br.width)*0.2)
        let distances = HandJoint.allCases.compactMap { name -> Double? in
            guard let p = a.joint(name), let q = b.joint(name) else { return nil }
            return Point2(x:(p.x-q.x)*size.aspect,y:p.y-q.y).length
        }
        return distances.count >= 3 && distances.allSatisfy { $0 <= tolerance }
    }

    mutating func measure(_ frame: HandObservationFrame) -> [HandSide: Sample] {
        // Association predicts only to compare identities. Published positions
        // always come from this image, never from an extrapolated trajectory.
        var policy = AssociationPolicy()
        policy.minimumGate = 0.12; policy.maximumGate = 0.30
        var observations = frame, owners: [Int:HandSide] = [:]
        duplicateObservations = 0
        if frame.hands.count == 2, duplicate(frame.hands[0],frame.hands[1],size:frame.imageSize),
           let side = armOwner(frame.hands[0],frame:frame), armOwner(frame.hands[1],frame:frame) == side {
            // Two detector entries can describe the same visible hand. Only
            // a complete, uniquely supporting arm makes this an ownership decision.
            let chosen = frame.hands.first { $0.chirality == side } ?? frame.hands[0]
            observations.hands = [chosen]; owners[chosen.index] = side; duplicateObservations = 1
        } else if frame.hands.count == 1, let side = armOwner(frame.hands[0],frame:frame) {
            owners[frame.hands[0].index] = side
        }
        let matches = association.associate(observations, time: frame.captureTime, policy: policy,
            minimumConfidence: 0.30, allowCloseIdentities: true, requiredSides:owners)
        ambiguous = association.ambiguous
        labelDisagreements = 0
        var result: [HandSide: Sample] = [:]
        for match in matches {
            guard let hand = frame.hands.first(where: { $0.index == match.index }) else { continue }
            if let label = hand.chirality, label != match.side { labelDisagreements += 1 }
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
