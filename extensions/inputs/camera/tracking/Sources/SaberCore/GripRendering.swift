import Foundation

/// Presentation owns trails and bounded display correction. Nothing feeds back into estimation.
public struct GripRendering {
    private struct DisplayCorrection {
        var target:Point2;var velocity:Point2;var offset:Point2
        var stateTime:Double;var publishedAt:Double;var predicted:Bool
    }
    private var trails: [HandSide:[(Double,Point2)]]=[:]
    private var continuities: [HandSide:UInt64]=[:]
    private var lastTime: [HandSide:Double]=[:]
    private var corrections:[HandSide:DisplayCorrection]=[:]
    private var sessionID:String?
    public init() {}
    public mutating func reset() { trails=[:]; continuities=[:]; lastTime=[:];corrections=[:];sessionID=nil }
    public mutating func frame(_ snapshot: RenderSnapshot, configuration: FusionConfiguration) -> SaberFrame {
        if sessionID != snapshot.sessionID { reset();sessionID=snapshot.sessionID }
        var sabers:[SaberPose]=[]
        for grip in snapshot.grips {
            if continuities[grip.side] != grip.continuityID { trails[grip.side]=[];corrections[grip.side]=nil; continuities[grip.side]=grip.continuityID }
            let planarSemantic=grip.planarPositionSemantic ?? grip.positionQuality.semantic
            guard planarSemantic != .wristImageProxy, planarSemantic != .legacyWristSurface, let measured=grip.position2D,
                  grip.projectedDirection != nil || grip.orientationC_G != nil || grip.displayAxisEstimateC != nil else { trails[grip.side]=[];corrections[grip.side]=nil; continue }
            let predicted=grip.positionPredictionHorizon>0
            var correction=Point2(x:0,y:0),velocity=Point2(x:0,y:0)
            if let previous=corrections[grip.side],snapshot.publishedAt>=previous.publishedAt,snapshot.publishedAt-previous.publishedAt<0.2 {
                let dt=max(0,snapshot.stateTime-previous.stateTime)
                correction=previous.offset*exp(-(snapshot.publishedAt-previous.publishedAt)/0.045)
                velocity=previous.velocity
                let revised=dt<1e-9 || (previous.predicted && !predicted)
                if revised {
                    correction=correction+(previous.target+velocity*dt-measured)
                    if correction.length>0.15 { correction=correction.normalized()*0.15 }
                    if correction.length>0.02 { trails[grip.side]=[] }
                } else if dt>1e-6 {
                    let step=(measured-previous.target)*(1/dt)
                    velocity=step.length>8 ? step.normalized()*8:step
                }
            }
            corrections[grip.side] = .init(target:measured,velocity:velocity,offset:correction,stateTime:snapshot.stateTime,publishedAt:snapshot.publishedAt,predicted:predicted)
            let centre=measured+correction
            let scale=grip.visualScale,half=configuration.handleForwardMetres*scale*configuration.bladeLengthPlane/configuration.bladeLengthMetres
            let spatial=SaberPerspective.project(grip,centre:centre,imageSize:snapshot.imageSize,geometry:snapshot.cameraGeometry,configuration:configuration)
            var direction=grip.projectedDirection ?? .init(x:0,y:1)
            let root=spatial?.blade.first?.centre ?? centre+direction*half
            let tip=spatial?.blade.last?.centre ?? root
            if tip.distance(to:root)>1e-6 { direction=(tip-root).normalized() }
            let observed=grip.positionPredictionHorizon == 0 && grip.orientationPredictionHorizon == 0 && grip.trackingMode == .tracking && correction.length<0.005
            if observed, snapshot.stateTime>(lastTime[grip.side] ?? -.infinity) {
                trails[grip.side,default:[]].append((snapshot.stateTime,tip)); lastTime[grip.side]=snapshot.stateTime
            }
            trails[grip.side]=Array((trails[grip.side] ?? []).filter { snapshot.stateTime-$0.0<=0.22 }.suffix(18))
            let held=grip.positionPredictionHorizon>0 || grip.orientationPredictionHorizon>0
            // Prediction between normal camera frames is not loss. The estimator already
            // enforces expiry; fading every interval made a stationary sword strobe.
            let opacity=1.0
            sabers.append(SaberPose(side:grip.side,root:root,tip:tip,direction:direction,confidence:1,
                isHeld:held,displayOpacity:opacity,usesController:grip.orientationQuality.semantic == .displayRecentered || grip.orientationQuality.semantic == .fullThreeAxisAligned || grip.orientationQuality.semantic == .controllerOnlyAligned,
                visualScale:scale,hiltHalfLength:half,handOcclusionHalfLength:grip.palmWidthPlane.map { min(half*0.78,$0*0.55) },spatial:spatial,
                grip:centre,trail:trails[grip.side]?.map(\.1) ?? [],directionSource:.palm))
        }
        return SaberFrame(sessionID:snapshot.sessionID,timestampSeconds:snapshot.stateTime,imageSize:snapshot.imageSize,sabers:sabers)
    }
}

/// Demo collision contract only: no scoring, sounds or haptics. Monotonic commits, never history replay.
public struct CollisionCommitState {
    public private(set) var committedUntil = -Double.infinity
    private var previous: GripOutput?
    private var emitted: Set<String>=[]
    public init() {}
    public mutating func commit(_ grip: GripOutput, correctedStart: GripOutput?) -> Bool {
        guard grip.stateTime>committedUntil else { return false }
        defer { committedUntil=grip.stateTime; previous=grip }
        guard grip.hitEligible, let previous, previous.hitEligible, let correctedStart,
              previous.continuityID == grip.continuityID, correctedStart.continuityID == grip.continuityID,
              previous.frameEpoch == grip.frameEpoch else { return false }
        if let old=previous.positionC, let new=correctedStart.positionC { if (old-new).length>0.02 { return false } }
        else if let old=previous.position2D, let new=correctedStart.position2D { if old.distance(to:new)>0.02 { return false } }
        else { return false }
        if let old=previous.orientationC_G, let new=correctedStart.orientationC_G, old.angle(to:new)>3*Double.pi/180 { return false }
        return true
    }
    public mutating func emitOnce(gameplayEpoch: String, target: String, swing: String) -> Bool {
        emitted.insert(gameplayEpoch+"/"+target+"/"+swing).inserted
    }
}
