import Foundation

public enum FusionInput: Codable, Equatable, Sendable {
    case visual(HandObservationFrame, ObservationHeader)
    case controller(ControllerMotionSample, ObservationHeader)
    case recenter(HandSide, ObservationHeader)
    case alignment(HandSide, ControllerAlignment, ObservationHeader)
    case invalidate(HandSide, ObservationHeader)
    case boundary(ObservationHeader)
    public var header: ObservationHeader {
        switch self { case .visual(_,let h), .controller(_,let h), .recenter(_,let h), .alignment(_,_,let h), .invalidate(_,let h), .boundary(let h): return h }
    }
    var priority: Int { if case .controller = self { return 0 }; return 1 }
}
/// Serializable events + pure bounded replay. Publishing side effects live outside replay state.
public struct GripFusionEngine: Sendable {
    private struct HandState: Sendable {
        var trackID: UInt64=0
        var planar=PositionTrack(); var metric=PositionTrack()
        var geometry=RawGripObservation()
        var header: ObservationHeader?
        var visualDirection: Point2?
        var rawVisualDirection: Point2?
        var directionHeader: ObservationHeader?
        var displayAxisEstimateC:Vector3?
        var visualOrientation:Quaternion?
        var visualOrientationTime:Double?
        var scale=GripScaleState()
        var landmarkStabilizer=HandLandmarkStabilizer()
        var palmReference:PalmGripReference?
        var identityConfirmed=false
        var alignment: ControllerAlignment?
        var latestController: ControllerMotionSample?
        var boundary="start"
        var identityReason: String?
    }
    private struct State: Sendable {
        var association=HandAssociation()
        var hands: [HandSide:HandState]=[:]
        var cameraGeometry:SparseDepthGeometry?
        var calibrationID:String?
        var handLandmarks:[TrackedHandLandmarks]=[]
        var visualHeader:ObservationHeader?
    }
    private struct Node: Sendable { var time: Double; var state: State }
    public var configuration: FusionConfiguration
    private var events: [FusionInput]=[]
    private var base=State()
    private var baseTime = -Double.infinity
    private var nodes: [Node]=[]
    private var identity: String?
    private var retired: Set<String>=[]
    private var controllerSessions: [HandSide:String]=[:]
    private var retiredControllers: Set<String>=[]
    private var currentFrame: HandObservationFrame?
    private var publishedKeys: [HandSide:String]=[:]
    private var continuity: [HandSide:UInt64]=[:]
    private var rejected=0
    private var lastReject: String?
    private var revision: UInt64=0
    private var needsReplay=false
    private var presentationClock=VisualPresentationClock()
    public init(configuration: FusionConfiguration = .init()) { self.configuration=configuration }
    public mutating func reset() {
        if let identity { retired.insert(identity) }
        events=[]; base=State(); nodes=[]; baseTime = -.infinity; identity=nil; currentFrame=nil; publishedKeys=[:]
        presentationClock=VisualPresentationClock()
    }
    public mutating func clear() { self=Self(configuration:configuration) }
    public var eventCount: Int { events.count }
    @discardableResult public mutating func ingest(_ input: FusionInput) -> Bool {
        guard (try? configuration.validate()) != nil else { return reject("invalidConfiguration") }
        let h=input.header
        guard (try? h.validate()) != nil else { return reject("invalidTime") }
        guard h.effectiveTime>=baseTime else { return reject("tooLateForReplay") }
        guard h.hostArrivalTime-h.effectiveTime<=configuration.historySeconds else { return reject("tooLateForReplay") }
        if case .visual(let frame,_) = input {
            guard (try? frame.validate()) != nil, frame.sessionID == h.sessionID, frame.sourceID == h.sourceID,
                  frame.sequence == h.sequence, frame.frameEpoch == h.frameEpoch else { return reject("invalidObservation") }
            let key="\(frame.sourceID)/\(frame.sessionID)/\(frame.frameEpoch)/\(frame.imageSize.width)x\(frame.imageSize.height)/\(frame.orientationQuarterTurns)/\(h.timeEpoch)"
            guard !retired.contains(key) else { return reject("epochMismatch") }
            if identity != key {
                guard retired.count<128 else { return reject("epochCapacity") }
                if identity != nil { reset() }
                identity=key
            }
            if currentFrame == nil || frame.captureTime>currentFrame!.captureTime { currentFrame=frame.withoutPreview }
        }
        if case .controller(let sample,_) = input {
            guard sample.isValid else { return reject("invalidQuaternion") }
            guard !retiredControllers.contains(sample.controllerID) else { return reject("controllerEpochMismatch") }
            if let old=controllerSessions[sample.side],old != sample.controllerID {
                guard retiredControllers.count<128 else { return reject("epochCapacity") };retiredControllers.insert(old)
            }
            controllerSessions[sample.side]=sample.controllerID
        }
        if case .alignment(_,let alignment,_) = input {
            guard alignment.eCameraReference.isValid, alignment.xDeviceGrip.isValid,
                  alignment.cameraEpoch == h.frameEpoch, h.frameEpoch == currentFrame?.frameEpoch, alignment.semantic == .fullThreeAxisAligned else { return reject("badAlignment") }
        }
        if let duplicate=events.first(where: { $0.header.key == h.key }) {
            return reject(duplicate == input ? "duplicateEvent":"conflictingDuplicate")
        }
        // A same-source equal-time event has exactly one deterministic winner.
        if let i=events.firstIndex(where: { $0.header.sourceID == h.sourceID && $0.header.sessionID == h.sessionID && $0.header.effectiveTime == h.effectiveTime && $0.priority == input.priority }) {
            guard events[i].header.sequence<h.sequence else { return reject("duplicateEffectiveTime") }
            events.remove(at:i)
        }
        events.append(input)
        events.sort { a,b in
            if a.header.effectiveTime != b.header.effectiveTime { return a.header.effectiveTime<b.header.effectiveTime }
            if a.priority != b.priority { return a.priority<b.priority }
            if a.header.sourceID != b.header.sourceID { return a.header.sourceID<b.header.sourceID }
            return a.header.sequence<b.header.sequence
        }
        let newest=events.last!.header.effectiveTime
        while let first=events.first, newest-first.header.effectiveTime>configuration.historySeconds {
            apply(first,to:&base); baseTime=first.header.effectiveTime; events.removeFirst()
        }
        let count=events.filter { $0.header.sourceID == h.sourceID }.count
        if count>configuration.eventCapacity {
            // Explicit break, not silent history loss.
            let excess=count-configuration.eventCapacity
            let cutoff=events.filter { $0.header.sourceID == h.sourceID }[excess-1].header.effectiveTime
            while let first=events.first, first.header.effectiveTime<=cutoff {
                apply(first,to:&base); baseTime=first.header.effectiveTime; events.removeFirst()
            }
            for side in HandSide.allCases { base.hands[side]?.boundary="overflow/\(h.key)"; base.hands[side]?.planar=PositionTrack(); base.hands[side]?.metric=PositionTrack() }
            rejected += excess; lastReject="historyOverflow"
        }
        needsReplay=true; revision &+= 1; return true
    }
    private mutating func reject(_ reason: String) -> Bool { rejected += 1; lastReject=reason; return false }
    private mutating func replay() {
        var state=base; nodes=[]
        for event in events { apply(event,to:&state); nodes.append(.init(time:event.header.effectiveTime,state:state)) }
    }
    private func apply(_ event: FusionInput, to state: inout State) {
        let h=event.header, t=h.effectiveTime
        switch event {
        case .controller(let sample,_):
            var hand=state.hands[sample.side] ?? HandState()
            if let old=hand.latestController, old.controllerID != sample.controllerID {
                hand.alignment=nil; hand.boundary=h.key
            }
            hand.latestController=sample
            if sample.attitude == nil { hand.alignment=nil; hand.boundary=h.key }
            state.hands[sample.side]=hand
        case .recenter(let side,_):
            guard var hand=state.hands[side], let sample=hand.latestController,
                  t-sample.captureUptimeSeconds>=0, t-sample.captureUptimeSeconds<=0.2 else { return }
            let d=hand.visualDirection.flatMap { direction -> Vector3? in
                guard let time=hand.directionHeader?.effectiveTime, t-time<=0.1 else { return nil }
                return .init(x:direction.x,y:direction.y,z:0)
            } ?? .init(x:0,y:1,z:0)
            hand.alignment=ControllerAlignment.displayRecenter(sample:sample,direction:d,epoch:h.frameEpoch,id:h.key)
            hand.boundary=h.key; state.hands[side]=hand
        case .alignment(let side,let alignment,_):
            guard state.hands[side]?.latestController?.controllerID == alignment.controllerID,
                  alignment.cameraEpoch == h.frameEpoch else { return }
            state.hands[side]?.alignment=alignment;state.hands[side]?.boundary=h.key
        case .invalidate(let side,_):
            state.hands[side]?.alignment=nil; state.hands[side]?.latestController=nil; state.hands[side]?.boundary=h.key
        case .boundary:
            for side in HandSide.allCases { state.hands[side]?.boundary=h.key }
        case .visual(let frame,_):
            state.handLandmarks=[];state.visualHeader=h
            if state.calibrationID != frame.calibrationID { state.cameraGeometry=nil;state.calibrationID=frame.calibrationID }
            if let geometry=frame.depthGeometry { state.cameraGeometry=geometry }
            var associationFrame=frame
            // Body wrists are position-only fallbacks, never fabricated palm landmarks/axes.
            if frame.bodies.count == 1 {
                for side in HandSide.allCases where !associationFrame.hands.contains(where: { $0.chirality == side }) && associationFrame.hands.count < 2 {
                    guard let joint=frame.bodies[0].first(where: { $0.name == side.rawValue+"Wrist" && ($0.confidence ?? 0)>=0.45 }),let point=joint.point else { continue }
                    let available=(0...1).first { index in !associationFrame.hands.contains { $0.index == index } }!
                    var fallback=ObservedHand(index:available,chirality:side,joints:[.init(.wrist,point,joint.confidence)])
                    fallback.origin = .bodyWristFallback;associationFrame.hands.append(fallback)
                }
            }
            let matches:[HandAssociation.Match]
            if configuration.identityEnabled { matches=state.association.associate(associationFrame,time:t,policy:configuration.association,acquisitionSpan:configuration.acquisitionSpan,
                minimumConfidence:configuration.geometry.minimumConfidence,trackingConfidence:configuration.geometry.effectiveTrackingConfidence) }
            else { matches=associationFrame.hands.compactMap { hand in hand.chirality.map { .init(side:$0,index:hand.index,trackID:$0 == .left ? 1:2,confirmed:true) } } }
            if state.association.ambiguous {
                for side in HandSide.allCases {
                    var hand=state.hands[side] ?? HandState()
                    hand.planar=PositionTrack(); hand.metric=PositionTrack(); hand.identityConfirmed=false
                    hand.visualDirection=nil;hand.rawVisualDirection=nil;hand.directionHeader=nil;hand.displayAxisEstimateC=nil
                    hand.visualOrientation=nil;hand.visualOrientationTime=nil
                    hand.scale=GripScaleState();hand.landmarkStabilizer = .init();hand.palmReference=nil
                    hand.identityReason="identityAmbiguous"; hand.boundary=h.key; state.hands[side]=hand
                }
                return
            }
            for match in matches {
                guard var observed=associationFrame.hands.first(where: { $0.index == match.index }) else { continue }
                var hand=state.hands[match.side] ?? HandState()
                if hand.trackID != match.trackID {
                    hand.planar=PositionTrack(); hand.metric=PositionTrack(); hand.boundary=h.key
                    hand.visualDirection=nil;hand.rawVisualDirection=nil;hand.directionHeader=nil;hand.displayAxisEstimateC=nil
                    hand.visualOrientation=nil;hand.visualOrientationTime=nil
                    hand.scale=GripScaleState();hand.landmarkStabilizer = .init();hand.palmReference=nil
                }
                hand.trackID=match.trackID; hand.identityConfirmed=match.confirmed; hand.identityReason=nil
                if configuration.depthEnabled, frame.depthStatus == .paired, let geometry=frame.depthGeometry,!observed.patches.isEmpty {
                    observed.surfaces=observed.patches.compactMap { geometry.surface($0,policy:configuration.geometry) }
                }
                let profile=configuration.profiles.first { $0.side == match.side } ?? .init(side:match.side)
                let continuing=hand.identityConfirmed && hand.planar.lastAccepted.map { t-$0<=configuration.association.candidateGap } == true
                if observed.origin == .visionHand {
                    let stabilized=hand.landmarkStabilizer.update(observed,time:t,imageSize:frame.imageSize,
                        minimumConfidence:configuration.geometry.effectiveTrackingConfidence)
                    if match.confirmed {
                        state.handLandmarks.append(.init(side:match.side,trackID:match.trackID,sequence:frame.sequence,captureTime:t,joints:stabilized.joints))
                    }
                }
                var raw=GripPoseEstimator.estimate(observed,size:frame.imageSize,profile:profile,depth:configuration.depthEnabled,policy:configuration.geometry,
                    minimumPlanarConfidence:continuing ? configuration.geometry.effectiveTrackingConfidence:nil,
                    palmReference:continuing ? hand.palmReference:nil)
                if let q=raw.orientationC_G, let previous=hand.geometry.orientationC_G, let last=hand.header?.effectiveTime,
                   t>last, q.angle(to:previous)/(t-last)>configuration.geometry.maximumAngularRate {
                    raw.orientationC_G=nil; raw.reason="angularOutlier"
                }
                if let direction=raw.direction2D,let previous=hand.rawVisualDirection,let last=hand.directionHeader?.effectiveTime,t>last {
                    let angle=abs(atan2(previous.x*direction.y-previous.y*direction.x,previous.x*direction.x+previous.y*direction.y))
                    if angle>configuration.geometry.maximumAngularRate*(t-last)+0.15 { raw.direction2D=nil;raw.reason="angularOutlier" }
                }
                let semantic="\(match.trackID)/\(profile.id)"
                let sigma=0.015*(1+2*(1-raw.confidence))
                if let p=raw.position2D {
                    let key=semantic+raw.position2DSemantic.rawValue
                    if raw.position2DSemantic == .wristImageProxy, !hand.planar.axes.isEmpty,
                       hand.planar.semanticKey != key {
                        // Keep the accepted grip through a brief palm dropout. Feeding a wrist
                        // into its filter changes the anchor and restarts acquisition every time.
                        hand.planar.reason="missingPalm"
                    } else {
                        hand.planar.ingest([p.x,p.y],time:t,sigma:sigma,uncertainty:h.timeUncertainty,key:h.key,
                                           semantic:key,metric:false,config:configuration)
                    }
                }
                if let p=raw.positionC {
                    let noise=max(0.025,1.4826*raw.depthMAD)*(1+2*(1-raw.confidence))/sqrt(max(0.25,raw.depthFraction))
                    hand.metric.ingest([p.x,p.y,p.z],time:t,sigma:noise,uncertainty:h.timeUncertainty,key:h.key,
                                       semantic:semantic+raw.positionSemantic.rawValue+raw.landmarkSetID,metric:true,config:configuration)
                } else if configuration.depthEnabled {
                    // Current RGB is independent. Never combine it with yesterday's Z.
                    hand.metric=PositionTrack()
                }
                if hand.planar.lastAccepted == t {
                    if let q=raw.orientationC_G {
                        if let old=hand.visualOrientation,let last=hand.visualOrientationTime,t-last<0.15,
                           raw.landmarkSetID == hand.geometry.landmarkSetID {
                            hand.visualOrientation=Quaternion.slerp(old,q,1-exp(-max(0,t-last)/0.045))
                        } else { hand.visualOrientation=q }
                        hand.visualOrientationTime=t
                    }
                    hand.geometry=raw; hand.header=h
                    if let reference=raw.palmReference { hand.palmReference=reference }
                    if let direction=raw.direction2D {
                        var filtered=direction
                        if let previous=hand.visualDirection,let last=hand.directionHeader?.effectiveTime,t-last<=configuration.positionPrediction {
                            let delta=atan2(previous.x*direction.y-previous.y*direction.x,previous.x*direction.x+previous.y*direction.y)
                            let angle=atan2(previous.y,previous.x)+delta*(1-exp(-max(0,t-last)/0.035))
                            filtered = .init(x:cos(angle),y:sin(angle))
                        }
                        if var estimate=raw.displayAxisEstimateC {
                            // A measured palm can disambiguate the model's depth sign.
                            // Subsequent RGB estimates retain that branch without claiming a measurement.
                            let mirrored=Vector3(x:estimate.x,y:estimate.y,z:-estimate.z)
                            if let reference=raw.orientationC_G?.rotate(.init(x:0,y:1,z:0)) ?? hand.displayAxisEstimateC,
                               mirrored.dot(reference)>estimate.dot(reference) { estimate=mirrored }
                            if let old=hand.displayAxisEstimateC,let last=hand.directionHeader?.effectiveTime,t-last<=configuration.positionPrediction {
                                hand.displayAxisEstimateC=(old+(estimate-old)*(1-exp(-max(0,t-last)/0.055))).normalized()
                            } else { hand.displayAxisEstimateC=estimate }
                        } else { hand.displayAxisEstimateC=nil }
                        hand.visualDirection=filtered;hand.rawVisualDirection=direction;hand.directionHeader=h
                    }
                    hand.scale.ingest(raw,geometry:frame.depthStatus == .paired ? frame.depthGeometry:nil,imageSize:frame.imageSize,
                        direction:hand.visualDirection,header:h,semantic:semantic+"/depth-scale/"+(frame.calibrationID ?? "none"),configuration:configuration)
                }
                state.hands[match.side]=hand
            }
        }
    }
    public mutating func snapshot(now: Double) -> RenderSnapshot? {
        guard now.isFinite, let frame=currentFrame else { return nil }
        if needsReplay { replay(); needsReplay=false }
        let visualHeaders=events.compactMap { event -> ObservationHeader? in
            if case .visual = event { return event.header };return nil
        }
        let t=presentationClock.time(now:now,observations:visualHeaders,configuration:configuration)
        let previous=nodes.last { $0.time<=t }
        let state=previous?.state ?? base
        var outputs:[GripOutput]=[],cameraEvidence:[CameraGripEvidence]=[]
        for side in HandSide.allCases {
            let hand=state.hands[side] ?? HandState()
            let next=nodes.first { n in n.time>t && n.state.hands[side]?.planar.lastAccepted == n.time }
            func position(_ track: PositionTrack, metric: Bool) -> (value:[Double]?, evidence:EvidenceKind, horizon:Double) {
                if let next, let after=next.state.hands[side], let a=track.value {
                    let b=metric ? after.metric:after.planar
                    if let value=b.value, b.segment == track.segment, b.semanticKey == track.semanticKey,
                       b.time>track.time, b.time-track.time<=configuration.positionInterpolationGap,
                       after.trackID == hand.trackID, after.boundary == hand.boundary {
                        let f=(t-track.time)/(b.time-track.time)
                        return (zip(a,value).map { $0+($1-$0)*f },.interpolated,0)
                    }
                }
                let horizon=max(0,t-(track.lastAccepted ?? t))
                return (track.at(t,config:configuration,metric:metric),horizon>1e-9 ? .predicted:.observed,horizon)
            }
            let planar=position(hand.planar,metric:false), metric=position(hand.metric,metric:true)
            var out=GripOutput(handTrackID:hand.trackID,side:side,stateTime:t,publishedAtHostTime:now,frameEpoch:frame.frameEpoch,continuityID:0)
            out.planarPositionSemantic=hand.geometry.position2DSemantic
            out.rawPosition2D=hand.planar.raw.map { Point2(x:$0[0],y:$0[1]) }
            out.visualScale=hand.scale.visualScale;out.scaleSource=hand.scale.source
            out.displayDepthMetres=hand.scale.distance;out.palmWidthPlane=hand.scale.palmWidth
            out.innovationScore=hand.planar.innovation
            out.candidateCount=hand.planar.candidates.count
            out.candidateSpan=(hand.planar.candidates.last?.time ?? 0)-(hand.planar.candidates.first?.time ?? 0)
            let identityOK=hand.identityConfirmed && hand.identityReason == nil
            if identityOK {
                out.position2D=planar.value.map { .init(x:$0[0],y:$0[1]) }
                out.positionC=configuration.depthEnabled ? metric.value.map { .init(x:$0[0],y:$0[1],z:$0[2]) }:nil
            }
            if identityOK,out.position2D != nil,hand.geometry.position2DSemantic == .projectedGrip,
               let accepted=hand.planar.lastAccepted,let header=hand.header {
                let mapping=header.clockMapping.map { $0.uncertaintySeconds+0.0002*max(0,now-$0.measuredAtHostUptime) }
                cameraEvidence.append(.init(side:side,sourceID:header.sourceID,sessionID:header.sessionID,frameEpoch:header.frameEpoch,
                    clockEpoch:header.timeEpoch,continuityID:"\(hand.trackID)/\(hand.planar.segment)/\(hand.planar.semanticKey)",
                    captureTime:accepted,uncertainty:header.timeUncertainty,mappingUncertainty:mapping,quality:header.timestampQuality))
            }
            let track=out.positionC != nil ? hand.metric:hand.planar
            let pos=out.positionC != nil ? metric:planar
            out.trackingMode=out.position2D == nil && out.positionC == nil ? (track.axes.isEmpty ? track.mode:.lost):(pos.evidence == .predicted ? .predicting:track.mode)
            out.lastPositionObservationTime=track.lastAccepted
            out.positionPredictionHorizon=pos.horizon
            out.positionQuality = .init(evidence:out.position2D == nil && out.positionC == nil ? .invalid:pos.evidence,
                                        sourceID:hand.header?.sourceID ?? frame.sourceID,
                                        semantic:out.positionC != nil ? hand.geometry.positionSemantic:hand.geometry.position2DSemantic,
                                        errorScale:track.errorScale,age:track.lastAccepted.map { max(0,now-$0) },
                                        timeUncertainty:hand.header?.timeUncertainty,timeQuality:hand.header?.timestampQuality ?? .callbackApproximate,
                                        rejectReason:hand.identityReason ?? track.reason ?? (pos.value == nil && track.lastAccepted != nil ? "positionExpired":nil))
            if let direction=hand.visualDirection,let directionHeader=hand.directionHeader,
               t-directionHeader.effectiveTime<=configuration.positionPrediction+1e-9,
               t>=directionHeader.effectiveTime-1e-9, out.position2D != nil || out.positionC != nil {
                let held=directionHeader.effectiveTime<(hand.header?.effectiveTime ?? 0)-1e-9
                out.projectedDirection=direction
                out.displayAxisEstimateC=hand.displayAxisEstimateC
                out.orientationC_G=out.positionC != nil && !held && hand.geometry.orientationC_G != nil ? hand.visualOrientation:nil
                out.lastOrientationObservationTime=directionHeader.effectiveTime
                out.orientationPredictionHorizon=held ? max(0,t-directionHeader.effectiveTime):0
                out.orientationQuality = .init(evidence:held ? .predicted:.observed,sourceID:directionHeader.sourceID,
                    semantic:out.orientationC_G != nil ? hand.geometry.orientationSemantic:.projectedGrip,
                    age:now-directionHeader.effectiveTime,timeUncertainty:directionHeader.timeUncertainty,
                    timeQuality:directionHeader.timestampQuality,rejectReason:held ? (hand.geometry.reason ?? "missingPalmAxis"):nil)
                if !held,let next,let after=next.state.hands[side],let end=after.visualDirection,
                   after.directionHeader?.effectiveTime == next.time,after.trackID == hand.trackID,after.boundary == hand.boundary,
                   after.planar.segment == hand.planar.segment,next.time-directionHeader.effectiveTime<=configuration.positionInterpolationGap {
                    let fraction=(t-directionHeader.effectiveTime)/(next.time-directionHeader.effectiveTime)
                    let delta=atan2(direction.x*end.y-direction.y*end.x,direction.x*end.x+direction.y*end.y)
                    let angle=atan2(direction.y,direction.x)+delta*fraction
                    out.projectedDirection = .init(x:cos(angle),y:sin(angle))
                    if let start=hand.displayAxisEstimateC,let end=after.displayAxisEstimateC {
                        out.displayAxisEstimateC=(start+(end-start)*fraction).normalized()
                    }
                    if let start=out.orientationC_G,let end=after.visualOrientation,
                       after.visualOrientationTime == next.time,after.geometry.orientationC_G != nil,
                       hand.geometry.landmarkSetID == after.geometry.landmarkSetID {
                        out.orientationC_G=Quaternion.slerp(start,end,fraction)
                    }
                    out.orientationQuality.evidence = .interpolated
                }
            }
            if out.projectedDirection == nil {
                out.orientationQuality.rejectReason=hand.geometry.reason ?? (hand.directionHeader != nil ? "directionExpired":"missingPalmAxis")
            } else if hand.geometry.weakPlanarObservation {
                out.orientationQuality.rejectReason=hand.geometry.usesPalmReference ? "palmOnlyGrip":"lowConfidencePalm"
            }
            if configuration.imuEnabled, let alignment=hand.alignment, alignment.cameraEpoch == frame.frameEpoch,
               let latest=hand.latestController, latest.controllerID == alignment.controllerID {
                var samples=events.compactMap { e -> ControllerMotionSample? in
                    guard case .controller(let s,_) = e, s.side == side, s.controllerID == alignment.controllerID else { return nil }; return s
                }
                if let s=base.hands[side]?.latestController, s.controllerID == alignment.controllerID { samples.insert(s,at:0) }
                if let q=AttitudeHistory.at(t,samples:samples,config:configuration), let oriented=alignment.orientation(q.q) {
                    out.orientationC_G=oriented
                    let axis=oriented.rotate(.init(x:0,y:1,z:0)), projected=Point2(x:axis.x,y:axis.y)
                    out.projectedDirection=projected.length>=0.15 ? projected.normalized():nil
                    out.lastOrientationObservationTime=q.lastTime; out.orientationPredictionHorizon=q.horizon
                    out.orientationQuality = .init(evidence:q.evidence,sourceID:alignment.controllerID,semantic:alignment.semantic,
                        age:now-q.lastTime,timeUncertainty:q.uncertainty,timeQuality:latest.timestampQuality == "hardwareMapped" ? .captureMapped:.callbackApproximate,
                        rejectReason:q.uncertainty == nil ? "unknownTimeUncertainty":nil)
                }
            }
            if out.positionC != nil { out.capability=out.orientationC_G == nil ? .metricPositionOnly:.metricPositionAndOrientation3D }
            else if out.orientationC_G != nil { out.capability = .relativeOrientation3D }
            else if out.position2D != nil { out.capability = .projected2D }
            else { out.projectedDirection=nil }
            let source=out.orientationQuality.sourceID+out.orientationQuality.semantic.rawValue
            let key="\(identity ?? "none")/\(hand.trackID)/\(track.segment)/\(hand.boundary)/\(source)/\(out.capability.rawValue)"
            let changed=publishedKeys[side] != key
            if changed { continuity[side,default:0] &+= 1; publishedKeys[side]=key }
            out.continuityID=continuity[side,default:0]
            let imu=out.orientationQuality.semantic == .displayRecentered || out.orientationQuality.semantic == .fullThreeAxisAligned
            out.hitEligible = !changed && identityOK && out.trackingMode == .tracking && pos.horizon<=1e-9
                && out.orientationPredictionHorizon<=1e-9 && (out.positionQuality.age ?? 1)<=configuration.maximumHitAge
                && out.projectedDirection != nil && out.positionQuality.timeUncertainty != nil
                && out.orientationQuality.timeUncertainty != nil
                && !hand.geometry.weakPlanarObservation
                && out.positionQuality.semantic != .wristImageProxy && out.positionQuality.semantic != .legacyWristSurface
                && (!imu || (configuration.imuHitTesting && out.orientationQuality.semantic == .fullThreeAxisAligned))
                && (out.positionC == nil || configuration.metricHitTesting)
            outputs.append(out)
        }
        let freshHands=state.handLandmarks.filter { t >= $0.captureTime && t-$0.captureTime<=configuration.positionPrediction+1e-9 && now-$0.captureTime<=0.35 }
        let latestHands=nodes.last { node in
            guard node.time<=now,let h=node.state.visualHeader else { return false }
            return h.effectiveTime == node.time && h.hostArrivalTime<=now
        }?.state.handLandmarks.filter { now >= $0.captureTime && now-$0.captureTime<=0.35 } ?? []
        return .init(sessionID:frame.sessionID,imageSize:frame.imageSize,stateTime:t,publishedAt:now,grips:outputs,
                     rejectedEvents:rejected,lastRejectReason:lastReject,historyCount:events.count,controllers:HandSide.allCases.compactMap { state.hands[$0]?.latestController },cameraGeometry:state.cameraGeometry,cameraGripEvidence:cameraEvidence,handLandmarks:freshHands,latestHandLandmarks:latestHands,visualSequence:state.visualHeader?.sequence)
    }
}
