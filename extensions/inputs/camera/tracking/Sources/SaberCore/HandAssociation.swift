import Foundation

/// Sole identity owner in the new pipeline. Exhaustive one-to-one assignment, including dummies.
public struct HandAssociation: Sendable {
    public struct Match: Equatable, Sendable { public var side: HandSide; public var index: Int; public var trackID: UInt64; public var confirmed: Bool }
    private struct Track: Sendable {
        var wrist: Point2; var palm: Point2; var velocity: Point2
        var width: Double; var time: Double; var first: Double; var count: Int; var id: UInt64
    }
    private var tracks: [HandSide: Track] = [:]
    private var nextID: UInt64 = 1
    public private(set) var ambiguous = false
    public init() {}
    public mutating func reset() { tracks.removeAll(); ambiguous=false }
    public mutating func associate(_ frame: HandObservationFrame, time: Double, policy: AssociationPolicy = .init(), acquisitionSpan: Double = 0.08,
                                  minimumConfidence: Double = 0.45, trackingConfidence: Double = 0.30) -> [Match] {
        ambiguous=false
        guard frame.bodies.count <= 1, frame.quality != .multiplePeople else { reset(); ambiguous=true; return [] }
        func u(_ p: Point2) -> Point2 { .init(x:p.x*frame.imageSize.aspect,y:p.y) }
        struct Candidate { var index: Int; var wrist: Point2; var palm: Point2; var width: Double; var side: HandSide?;var observedWrist:Bool }
        let candidates: [Candidate]=frame.hands.compactMap { hand in
            let previous=hand.chirality.flatMap { tracks[$0] }
            let continuing=previous.map { $0.count>=3 && time-$0.first>=acquisitionSpan && time-$0.time<=policy.candidateGap } ?? false
            let threshold=continuing ? min(minimumConfidence,trackingConfidence):minimumConfidence
            let measuredWrist=hand.joint(.wrist,minimum:threshold).map(u)
            let m=HandJoint.mcps.compactMap { hand.joint($0,minimum:threshold) }.map(u)
            guard measuredWrist != nil || (continuing && m.count>=3 && previous != nil) else { return nil }
            let palm=m.isEmpty ? measuredWrist! : m.reduce(Point2(x:0,y:0),+)*(1/Double(m.count))
            // Association-only proxy; never emitted as a wrist observation or used as a grip.
            let wrist=measuredWrist ?? (previous!.wrist+palm-previous!.palm)
            let width=hand.joint(.indexMCP).flatMap { i in hand.joint(.littleMCP).map { u(i).distance(to:u($0)) } } ?? 0.04
            return Candidate(index:hand.index,wrist:wrist,palm:palm,width:width,side:hand.chirality,observedWrist:measuredWrist != nil)
        }
        let body=frame.bodies.first ?? []
        func bodyWrist(_ side: HandSide) -> Point2? {
            body.first { $0.name == side.rawValue+"Wrist" && ($0.confidence ?? 0) >= 0.45 }?.point.map(u)
        }
        let sides=HandSide.allCases
        func cost(_ side: HandSide, _ c: Candidate) -> Double {
            if let classified=c.side, classified != side { return .infinity }
            let b=c.observedWrist ? bodyWrist(side):nil
            if let b, b.distance(to:c.wrist)>policy.bodyWristGate { return .infinity }
            if let prev=tracks[side], time-prev.time <= policy.trackExpiry {
                let dt=max(0,time-prev.time), gate=min(policy.maximumGate,max(policy.minimumGate,2*prev.width))
                let prediction=prev.wrist+prev.velocity*min(dt,0.08)
                let distance=prediction.distance(to:c.wrist)
                if distance > gate+min(0.8,dt*5) { return .infinity }
                let widened=gate+min(0.4,dt*2)
                let palmPrediction=prev.palm+prev.velocity*min(dt,0.08)
                return (0.55*distance/widened+0.25*palmPrediction.distance(to:c.palm)/widened+(b.map { 0.2*$0.distance(to:c.wrist)/gate } ?? 0))/(b == nil ? 0.8:1)
            }
            guard b != nil || c.side == side else { return .infinity }
            return b.map { $0.distance(to:c.wrist)/0.15 } ?? 0.2
        }
        let choices=[-1]+Array(candidates.indices)
        var assignments: [(Double,[Int])] = []
        for l in choices { for r in choices where l == -1 || l != r {
            let selected=[l,r]; var total=0.0
            for j in 0..<2 { total += selected[j] < 0 ? 1 : cost(sides[j],candidates[selected[j]]) }
            total += Double(candidates.count-selected.filter { $0 >= 0 }.count)
            if total.isFinite { assignments.append((total,selected)) }
        } }
        assignments.sort { $0.0 == $1.0 ? $0.1.lexicographicallyPrecedes($1.1) : $0.0 < $1.0 }
        guard let best=assignments.first else { return [] }
        if assignments.count>1, assignments[1].0-best.0 < policy.ambiguousMargin,
           best.1.contains(where: { $0 >= 0 }) { ambiguous=true; return [] }
        // Overlapping wrists with conflicting/unknown topology cannot swap controller ownership.
        if candidates.count == 2, candidates[0].wrist.distance(to:candidates[1].wrist)<policy.overlapDistance {
            ambiguous=true; return []
        }
        var result: [Match]=[]
        for j in 0..<2 where best.1[j] >= 0 {
            let side=sides[j], c=candidates[best.1[j]]
            var track=tracks[side]
            if track == nil || time-track!.time > policy.trackExpiry {
                track = .init(wrist:c.wrist,palm:c.palm,velocity:.init(x:0,y:0),width:c.width,time:time,first:time,count:0,id:nextID)
                nextID &+= 1
            }
            var t=track!
            let dt=time-t.time
            if dt > policy.candidateGap { t.first=time; t.count=0 }
            if dt > 1e-6 { t.velocity=(c.wrist-t.wrist)*(1/dt) }
            t.wrist=c.wrist; t.palm=c.palm; t.width=c.width; t.time=time; t.count += 1
            tracks[side]=t
            result.append(.init(side:side,index:c.index,trackID:t.id,confirmed:t.count >= 3 && time-t.first >= acquisitionSpan-1e-9))
        }
        return result
    }
}
