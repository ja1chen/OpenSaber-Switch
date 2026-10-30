import XCTest
@testable import SaberCore

final class GripAnchorStabilityTests:XCTestCase {
    private func event(_ n:Int,fps:Double,offset:Double=0,noise:Double=0)->FusionInput {
        let time=10+Double(n)/fps
        var frame=ObservationFixtures.frame(sequence:UInt64(n),time:0)
        frame.captureTime=time;frame.callbackTime=time
        for i in frame.hands.indices {
            for j in frame.hands[i].joints.indices { frame.hands[i].joints[j].point!.x += offset+noise }
        }
        return .visual(frame,.init(sourceID:frame.sourceID,sessionID:frame.sessionID,sequence:frame.sequence,
            sourceTime:time,hostCaptureTime:time,hostArrivalTime:time,timeUncertainty:0,timestampQuality:.synthetic))
    }

    func testRenderedAnchorSuppressesStationaryNoiseAtCameraAndDisplayRates() throws {
        for fps in [15.0,30.0,60.0] {
            var engine=GripFusionEngine(),renderer=GripRendering(),next=0,count=0
            var anchorEnergy=0.0,pointEnergy=0.0,rawEnergy=0.0
            let reference=ObservationFixtures.hand(side:.left,centre:.init(x:0.28,y:0.5))
            let baseline=try XCTUnwrap(GripPoseEstimator.estimate(reference,size:.init(width:640,height:640),profile:.init(side:.left),depth:false).position2D)
            for tick in 0..<360 {
                let now=10+Double(tick)/60
                while 10+Double(next)/fps<=now+1e-9 {
                    let noise=(next%2 == 0 ? 1.0:-1.0)*0.003
                    XCTAssertTrue(engine.ingest(event(next,fps:fps,noise:noise)));next += 1
                }
                let snapshot=try XCTUnwrap(engine.snapshot(now:now))
                let frame=renderer.frame(snapshot,configuration:engine.configuration)
                guard tick>60 else { continue }
                for side in HandSide.allCases {
                    let anchor=try XCTUnwrap(frame.sabers.first(where:{$0.side == side})?.grip)
                    let wrist=try XCTUnwrap(snapshot.handLandmarks.first(where:{$0.side == side})?.joints.first(where:{$0.name == .wrist})?.point)
                    let baseX=side == .left ? baseline.x:baseline.x+0.88
                    let wristX=side == .left ? 0.28:0.72
                    anchorEnergy += pow(anchor.x-baseX,2)
                    pointEnergy += pow((wrist.x-wristX)*2,2)
                    rawEnergy += pow(0.006,2);count += 1
                }
            }
            XCTAssertGreaterThan(count,500)
            XCTAssertLessThan(anchorEnergy,rawEnergy*0.35,"\(fps) FPS: anchor should suppress stationary noise")
            XCTAssertLessThan(anchorEnergy,pointEnergy*1.5,"\(fps) FPS: hilt should be as stable as the other points")
        }
    }

    func testMovingAnchorRespondsWithoutAdditionalFrameBufferAndSettles() throws {
        var engine=GripFusionEngine()
        var positions:[Point2]=[]
        for n in 0..<60 {
            let offset=n<30 ? 0:min(0.2,Double(n-29)*0.02)
            XCTAssertTrue(engine.ingest(event(n,fps:30,offset:offset)))
            let time=10+Double(n)/30
            let snapshot=try XCTUnwrap(engine.snapshot(now:time+0.06))
            XCTAssertEqual(snapshot.stateTime,time,accuracy:1e-8)
            if n>=29 { positions.append(try XCTUnwrap(snapshot.grips.first(where:{$0.side == .left})?.position2D)) }
        }
        XCTAssertGreaterThan(positions[1].x-positions[0].x,0.005)
        // During a sustained fast translation, position error stays below one camera interval.
        XCTAssertLessThan(abs(positions[10].x-positions[0].x-0.4),0.04)
        XCTAssertEqual(positions.last!.x-positions[0].x,0.4,accuracy:0.002)
        XCTAssertLessThanOrEqual(positions.map(\.x).max()!,positions[0].x+0.405)
    }

    func testRejectedAnchorDoesNotContaminateStabilizationOrRefreshEvidence() throws {
        var track=PositionTrack();let config=FusionConfiguration()
        func ingest(_ n:Int,_ x:Double) {
            track.ingest([x,0],time:Double(n)/30,sigma:0.015,uncertainty:0,key:"\(n)",semantic:"same-hand",
                metric:false,config:config)
        }
        for n in 0..<30 { ingest(n,0) }
        let lastAccepted=track.lastAccepted
        ingest(30,0.4)
        XCTAssertEqual(track.lastAccepted,lastAccepted)
        XCTAssertEqual(track.raw,[0.4,0])
        XCTAssertEqual(try XCTUnwrap(track.at(1,config:config,metric:false))[0],0,accuracy:0.002)
        for n in 31..<36 { ingest(n,0) }
        XCTAssertEqual(try XCTUnwrap(track.value)[0],0,accuracy:0.002)
        XCTAssertNil(track.at(2,config:config,metric:false))
    }

    func testSingleSurvivingKnuckleCannotPullGripTowardThatFinger() throws {
        for survivor in HandJoint.mcps {
            var engine=GripFusionEngine()
            for n in 0..<30 { XCTAssertTrue(engine.ingest(event(n,fps:30))) }
            let before=try XCTUnwrap(engine.snapshot(now:10+29.0/30+0.06)?.grips.first(where:{$0.side == .left}))
            guard case .visual(var frame,let header)=event(30,fps:30) else { return XCTFail() }
            for i in frame.hands.indices {
                frame.hands[i].joints.removeAll { HandJoint.mcps.contains($0.name) && $0.name != survivor }
            }
            XCTAssertTrue(engine.ingest(.visual(frame,header)))
            let partial=try XCTUnwrap(engine.snapshot(now:11.06)?.grips.first(where:{$0.side == .left}))
            XCTAssertEqual(partial.lastPositionObservationTime,header.effectiveTime)
            XCTAssertLessThan(try XCTUnwrap(partial.position2D).distance(to:try XCTUnwrap(before.position2D)),0.002)
            XCTAssertFalse(partial.hitEligible)
            XCTAssertTrue(engine.ingest(event(31,fps:30)))
            let restored=try XCTUnwrap(engine.snapshot(now:10+31.0/30+0.06)?.grips.first(where:{$0.side == .left}))
            XCTAssertLessThan(try XCTUnwrap(restored.position2D).distance(to:try XCTUnwrap(before.position2D)),0.002)
        }
    }

    func testReacquisitionDoesNotBlendWithTheOldHand() throws {
        var track=PositionTrack();let config=FusionConfiguration()
        for n in 0..<60 {
            track.ingest([n<30 ? 0:0.7,0],time:Double(n)/30,sigma:0.015,uncertainty:0,
                key:"\(n)",semantic:n<30 ? "left/old":"left/new",metric:false,config:config)
        }
        XCTAssertEqual(try XCTUnwrap(track.value)[0],0.7,accuracy:1e-9)
        XCTAssertEqual(try XCTUnwrap(track.at(2,config:config,metric:false))[0],0.7,accuracy:1e-9)
    }

    func testPartialPalmReferenceFollowsHandTranslationRotationAndScale() throws {
        let size=ImageSize(width:640,height:640),profile=GripProfile(side:.left)
        let original=ObservationFixtures.hand(side:.left,centre:.init(x:0.3,y:0.5))
        let full=GripPoseEstimator.estimate(original,size:size,profile:profile,depth:false)
        let reference=try XCTUnwrap(full.palmReference),anchor=try XCTUnwrap(full.position2D)
        func transform(_ p:Point2)->Point2 {
            .init(x:(p.x*cos(0.4)-p.y*sin(0.4))*1.25+0.1,y:(p.x*sin(0.4)+p.y*cos(0.4))*1.25-0.2)
        }
        for survivor in HandJoint.mcps {
            var hand=original
            hand.joints.removeAll { $0.name != .wrist && $0.name != survivor }
            for j in hand.joints.indices {
                hand.joints[j].point=CameraBasis.image(transform(CameraBasis.plane(hand.joints[j].point!,size:size)),size:size)
            }
            let partial=GripPoseEstimator.estimate(hand,size:size,profile:profile,depth:false,palmReference:reference)
            XCTAssertLessThan(try XCTUnwrap(partial.position2D).distance(to:transform(anchor)),1e-9)
            XCTAssertTrue(partial.usesPalmReference)
            XCTAssertTrue(partial.weakPlanarObservation)
            XCTAssertNil(partial.direction2D)
        }
    }
}
