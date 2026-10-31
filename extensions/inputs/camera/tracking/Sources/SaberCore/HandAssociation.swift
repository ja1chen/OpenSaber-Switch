import Foundation

/// Sole identity owner in the new pipeline. Exhaustive one-to-one assignment, including dummies.
public struct HandAssociation: Sendable {
    public struct Match: Equatable, Sendable { public var side: HandSide; public var index: Int; public var trackID: UInt64; public var confirmed: Bool }
    private struct Track: Sendable {
        var wrist: Point2; var palm: Point2; var velocity: Point2
        var width: Double; var time: Double; var first: Double; var count: Int; var id: UInt64
        var labelConflict = 0.0
    }
    private var tracks: [HandSide: Track] = [:]
    private var nextID: UInt64 = 1
    public private(set) var ambiguous = false
    public init() {}
    public mutating func reset() { tracks.removeAll(); ambiguous=false }
    public mutating func associate(_ frame: HandObservationFrame, time: Double, policy: AssociationPolicy = .init(), acquisitionSpan: Double = 0.08,
                                  minimumConfidence: Double = 0.45, trackingConfidence: Double = 0.30,
                                  allowCloseIdentities: Bool = false, requiredSides: [Int:HandSide] = [:]) -> [Match] {
        ambiguous=false
        if !allowCloseIdentities && (frame.bodies.count > 1 || frame.quality == .multiplePeople) {
            reset(); ambiguous=true; return []
        }
        func u(_ p: Point2) -> Point2 { .init(x:p.x*frame.imageSize.aspect,y:p.y) }
        struct Candidate { var index: Int; var wrist: Point2; var palm: Point2; var width: Double; var side: HandSide?; var observedWrist: Bool; var fittedKnuckles: Bool }
        let candidates: [Candidate]=frame.hands.compactMap { hand in
            let previous=hand.chirality.flatMap { tracks[$0] }
            let continuing=previous.map { (allowCloseIdentities || ($0.count>=3 && time-$0.first>=acquisitionSpan)) && time-$0.time <= (allowCloseIdentities ? policy.trackExpiry : policy.candidateGap) } ?? false
            let threshold=continuing ? min(minimumConfidence,trackingConfidence):minimumConfidence
            let measuredWrist=hand.joint(.wrist,minimum:threshold).map(u)
            let m=HandJoint.mcps.compactMap { hand.joint($0,minimum:threshold) }.map(u)
            let row=allowCloseIdentities ? KnuckleLine.fit(hand,size:frame.imageSize,minimumConfidence:threshold):nil
            guard measuredWrist != nil || (continuing && previous != nil && (allowCloseIdentities ? row != nil:m.count>=3)) else { return nil }
            let palm=row?.center ?? (m.isEmpty ? measuredWrist! : m.reduce(Point2(x:0,y:0),+)*(1/Double(m.count)))
            // Association-only proxy; never emitted as a wrist observation or used as a grip.
            let wrist=measuredWrist ?? (previous!.wrist+palm-previous!.palm)
            let width=row?.width ?? hand.joint(.indexMCP).flatMap { i in hand.joint(.littleMCP).map { u(i).distance(to:u($0)) } } ?? 0.04
            return Candidate(index:hand.index,wrist:wrist,palm:palm,width:width,side:hand.chirality,
                             observedWrist:measuredWrist != nil,fittedKnuckles:row != nil)
        }
        let body=frame.bodies.count == 1 ? frame.bodies[0] : []
        func bodyWrist(_ side: HandSide) -> Point2? {
            body.first { $0.name == side.rawValue+"Wrist" && ($0.confidence ?? 0) >= 0.45 }?.point.map(u)
        }
        let sides=HandSide.allCases
        func cost(_ side: HandSide, _ c: Candidate) -> Double {
            let owner = requiredSides[c.index]
            if let owner, owner != side { return .infinity }
            let continuing = tracks[side].map { time-$0.time <= policy.trackExpiry } ?? false
            let differentLabel = c.side.map { $0 != side } ?? false
            // A per-frame chirality error must not exchange established hands.
            // Position mode treats it as a cue alongside trajectory, not an identity command.
            if owner == nil && differentLabel && (!allowCloseIdentities || !continuing) { return .infinity }
            let b=c.observedWrist ? bodyWrist(side):nil
            if !allowCloseIdentities, let b, b.distance(to:c.wrist)>policy.bodyWristGate { return .infinity }
            if let prev=tracks[side], time-prev.time <= policy.trackExpiry {
                let wrist = allowCloseIdentities && !c.observedWrist ? prev.wrist+c.palm-prev.palm : c.wrist
                let dt=max(0,time-prev.time), gate=min(policy.maximumGate,max(policy.minimumGate,2*prev.width))
                // MCP geometry is the position anchor. A noisy wrist must not
                // exchange two otherwise stationary, well-observed knuckle rows.
                let anchor = allowCloseIdentities ? c.palm : wrist
                let previousAnchor = allowCloseIdentities ? prev.palm : prev.wrist
                let prediction=previousAnchor+prev.velocity*min(dt,0.08)
                let distance=prediction.distance(to:anchor)
                if !allowCloseIdentities, distance > gate+min(0.8,dt*5) { return .infinity }
                let widened=gate+min(0.4,dt*2)
                // Position mode combines predicted anchor motion with the last
                // observed anchor, so a stop at overlap does not extrapolate one
                // hand through the other. This prediction is for association only.
                let palmReference=allowCloseIdentities ? prev.palm : prev.palm+prev.velocity*min(dt,0.08)
                let bodyCue = allowCloseIdentities && c.fittedKnuckles ? nil : b
                let score = (0.55*distance/widened+0.25*palmReference.distance(to:c.palm)/widened+(bodyCue.map { 0.2*$0.distance(to:wrist)/gate } ?? 0))/(bodyCue == nil ? 0.8:1)
                if !allowCloseIdentities { return score }
                // A small transient label error is a weak cue. Sustained label
                // evidence can repair an initially wrong binding instead of
                // letting geometric continuity lock it in forever. This changes
                // assignment cost continuously; observations never wait for confirmation.
                let labelWeight = c.side == nil ? 0 : pow(prev.labelConflict,3)
                return (1-labelWeight)*score/(1+score)+(differentLabel ? 0.05+0.95*labelWeight:0)
            }
            guard owner == side || b != nil || c.side == side else { return .infinity }
            let score = b.map { $0.distance(to:c.wrist)/0.15 } ?? 0.2
            return allowCloseIdentities ? score/(1+score) : score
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
        var selection = best.1
        if assignments.count>1, assignments[1].0-best.0 < policy.ambiguousMargin,
           best.1.contains(where: { $0 >= 0 }) {
            ambiguous=true
            if !allowCloseIdentities { return [] }
            // Established position tracks use the best one-to-one trajectory
            // assignment immediately, even at overlap. Do not pause both hands
            // while waiting for future frames to resolve a close score.
            // Initial acquisition retains the existing identity requirement.
            for alternative in assignments.dropFirst() where alternative.0-best.0 < policy.ambiguousMargin {
                for j in 0..<2 where alternative.1[j] != best.1[j] {
                    if tracks[sides[j]].map({ time-$0.time <= policy.trackExpiry }) != true { selection[j] = -1 }
                }
            }
        }
        // Position mode can keep two distinct, identified hands close together.
        // Proximity alone is not evidence that their identities became ambiguous.
        // The visual-direction mode retains its more conservative default.
        if !allowCloseIdentities, candidates.count == 2,
           candidates[0].wrist.distance(to:candidates[1].wrist)<policy.overlapDistance {
            ambiguous=true; return []
        }
        var result: [Match]=[]
        for j in 0..<2 where selection[j] >= 0 {
            let side=sides[j], c=candidates[selection[j]]
            var track=tracks[side]
            if track == nil || time-track!.time > policy.trackExpiry {
                track = .init(wrist:c.wrist,palm:c.palm,velocity:.init(x:0,y:0),width:c.width,time:time,first:time,count:0,id:nextID)
                nextID &+= 1
            }
            var t=track!
            let wrist = allowCloseIdentities && !c.observedWrist ? t.wrist+c.palm-t.palm : c.wrist
            let dt=time-t.time
            if dt > policy.candidateGap { t.first=time; t.count=0 }
            if dt > 1e-6 {
                t.velocity = (allowCloseIdentities ? c.palm-t.palm : wrist-t.wrist)*(1/dt)
                if allowCloseIdentities, let label = c.side {
                    let alpha = 1-exp(-dt/0.35)
                    t.labelConflict += ((label == side ? 0.0:1.0)-t.labelConflict)*alpha
                }
            }
            t.wrist=wrist; t.palm=c.palm; t.width=c.width; t.time=time; t.count += 1
            tracks[side]=t
            result.append(.init(side:side,index:c.index,trackID:t.id,confirmed:t.count >= 3 && time-t.first >= acquisitionSpan-1e-9))
        }
        return result
    }
}
