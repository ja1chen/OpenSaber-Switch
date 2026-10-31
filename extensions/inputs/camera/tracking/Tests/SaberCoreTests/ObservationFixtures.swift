import SaberCore
import Foundation

public enum ObservationFixtures {
    /// Known synthetic landmarks; no private camera material. The sword axis is deliberately radial.
    public static func hand(side:HandSide,centre:Point2,time:Double=0) -> ObservedHand {
        let angle=0.35*sin(time*2), radial=Point2(x:cos(angle),y:sin(angle)), distal=Point2(x:-radial.y,y:radial.x)
        let wrist=centre-distal*0.036
        let m=wrist+distal*0.08
        return .init(index:side == .left ? 0:1,chirality:side,joints:[
            .init(.wrist,wrist,0.99), .init(.indexMCP,m+radial*0.04,0.99),
            .init(.middleMCP,m+radial*0.012,0.99), .init(.ringMCP,m-radial*0.012,0.99), .init(.littleMCP,m-radial*0.04,0.99)])
    }
    public static func frame(sequence:UInt64,time:Double,sessionID:String="synthetic-grip",metric:Bool=false) -> HandObservationFrame {
        let phase=time.truncatingRemainder(dividingBy:10)
        var hands=HandSide.allCases.compactMap { side -> ObservedHand? in
            if side == .right && phase>=7 && phase<8 { return nil }
            let sign:Double=side == .left ? -1:1
            return hand(side:side,centre:.init(x:0.5+sign*0.22+0.06*sin(time),y:0.5+0.1*sin(time*1.4)),time:time)
        }
        if metric {
            for i in hands.indices {
                hands[i].surfaces=hands[i].joints.compactMap { j in
                    guard let p=j.point else { return nil }
                    return .init(name:j.name,positionC:.init(x:p.x-0.5,y:p.y-0.5,z:-1-0.2*sin(time)),sampledPixel:.init(x:100.5,y:100.5),validFraction:1,madMetres:0)
                }
            }
        }
        var f=HandObservationFrame(sessionID:sessionID,sourceID:"synthetic",sequence:sequence,captureTime:time,callbackTime:time,
                                   imageSize:.init(width:640,height:640),quality:.synthetic,hands:hands)
        f.captureUncertainty=0
        if metric { f.depthStatus = .paired; f.calibrationID="fixture-geometry"; f.depthDelta=0 }
        return f
    }
    public static func legacy(_ f:DepthPoseFrame) -> HandObservationFrame {
        let hands=(f.imagePose?.hands ?? []).enumerated().map { index,hand -> ObservedHand in
            var h=ObservedHand(index:index,chirality:hand.side,joints:[.init(.wrist,hand.wrist,hand.confidence)])
            if let depth=f.hands.first(where: { $0.side == hand.side }) {
                h.surfaces=[.init(name:.wrist,positionC:CameraBasis.canonical(depth.position),sampledPixel:.init(x:0,y:0),validFraction:depth.validDepthFraction,madMetres:depth.depthMADMetres)]
            }
            return h
        }
        var raw=HandObservationFrame(sessionID:f.sessionID,sourceID:f.sourceID,sequence:f.sequence,captureTime:f.captureUptimeSeconds,
            callbackTime:f.captureUptimeSeconds,imageSize:f.imageSize,quality:f.quality,hands:hands)
        raw.calibrationID=f.calibrationID;raw.depthStatus = .paired;raw.depthDelta=0;raw.modelRevision="legacyV2-wrist-only"
        return raw
    }
}
