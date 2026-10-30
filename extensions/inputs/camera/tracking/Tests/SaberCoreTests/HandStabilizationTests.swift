import XCTest
@testable import SaberCore

final class HandStabilizationTests:XCTestCase {
    private func event(_ n:Int,session:String="hands",noise:Double=0,hideWrist:Bool=false,offset:Double=0)->FusionInput {
        let t=10+Double(n)/15
        var f=ObservationFixtures.frame(sequence:UInt64(n),time:0,sessionID:session)
        f.captureTime=t;f.callbackTime=t
        for i in f.hands.indices {
            for j in f.hands[i].joints.indices {
                f.hands[i].joints[j].point!.x += noise+offset
                if hideWrist && f.hands[i].chirality == .left && f.hands[i].joints[j].name == .wrist {
                    f.hands[i].joints[j].confidence=0.05
                }
            }
        }
        for i in f.bodies.indices {
            for j in f.bodies[i].indices { if f.bodies[i][j].point != nil { f.bodies[i][j].point!.x += offset } }
        }
        let h=ObservationHeader(sourceID:f.sourceID,sessionID:f.sessionID,sequence:f.sequence,
            sourceTime:t,hostCaptureTime:t,hostArrivalTime:t,timeUncertainty:0,timestampQuality:.synthetic)
        return .visual(f,h)
    }
    func testStableHandPointsShareSnapshotWithGrip() throws {
        var engine=GripFusionEngine(),rawEnergy=0.0,stableEnergy=0.0,count=0
        for n in 0..<90 {
            let noise=(n%2 == 0 ? 1.0:-1.0)*0.003
            let input=event(n,noise:noise)
            guard case .visual(let frame,_) = input else { return XCTFail("expected visual input") }
            let original=try XCTUnwrap(frame.hands.first(where:{$0.chirality == .left})?.joint(.wrist))
            XCTAssertTrue(engine.ingest(input))
            let snapshot=try XCTUnwrap(engine.snapshot(now:10+Double(n)/15+0.06))
            guard n>=15,let hand=snapshot.handLandmarks.first(where:{$0.side == .left}),
                  let wrist=hand.joints.first(where:{$0.name == .wrist})?.point else { continue }
            XCTAssertEqual(snapshot.handLandmarks.count,2)
            XCTAssertEqual(hand.sequence,snapshot.visualSequence)
            XCTAssertEqual(hand.captureTime,10+Double(hand.sequence)/15,accuracy:1e-9)
            XCTAssertNotNil(snapshot.grips.first(where:{$0.side == .left})?.position2D)
            let baseline=original.x-noise
            rawEnergy += noise*noise;stableEnergy += pow(wrist.x-baseline,2);count += 1
            XCTAssertEqual(frame.hands.first(where:{$0.chirality == .left})?.joint(.wrist),original)
        }
        XCTAssertGreaterThan(count,50);XCTAssertLessThan(stableEnergy,rawEnergy*0.4)
    }
    func testMissingLowConfidencePointIsNotInvented() throws {
        var engine=GripFusionEngine()
        for n in 0..<15 { _=engine.ingest(event(n)) }
        _=engine.ingest(event(15,hideWrist:true))
        let snapshot=try XCTUnwrap(engine.snapshot(now:11.08))
        let hand=try XCTUnwrap(snapshot.handLandmarks.first(where:{$0.side == .left}))
        XCTAssertNil(hand.joints.first(where:{$0.name == .wrist})?.point)
        XCTAssertNotNil(hand.joints.first(where:{$0.name == .middleMCP})?.point)
    }
    func testNewSessionDoesNotBlendThePreviousHands() throws {
        var engine=GripFusionEngine()
        for n in 0..<15 { _=engine.ingest(event(n)) }
        _=engine.snapshot(now:11)
        for n in 15..<20 { _=engine.ingest(event(n,session:"new-hands",offset:0.2)) }
        let snapshot=try XCTUnwrap(engine.snapshot(now:10+19.0/15+0.06))
        let left=try XCTUnwrap(snapshot.handLandmarks.first(where:{$0.side == .left}))
        let wrist=try XCTUnwrap(left.joints.first(where:{$0.name == .wrist})?.point)
        guard case .visual(let frame,_) = event(19,session:"new-hands",offset:0.2) else { return XCTFail("expected visual input") }
        XCTAssertEqual(wrist.x,frame.hands.first(where:{$0.chirality == .left})!.joint(.wrist)!.x,accuracy:1e-9)
        XCTAssertEqual(snapshot.sessionID,"new-hands")
    }
    func testLiveHandPointsKeepLatestCaptureTimeAndDisappearOnLoss() throws {
        var engine=GripFusionEngine()
        for n in 0..<16 { _=engine.ingest(event(n)) }
        let snapshot=try XCTUnwrap(engine.snapshot(now:11.05))
        let displayed=try XCTUnwrap(snapshot.latestHandLandmarks.first(where:{$0.side == .left}))
        let timed=try XCTUnwrap(snapshot.handLandmarks.first(where:{$0.side == .left}))
        XCTAssertEqual(displayed.sequence,15)
        XCTAssertLessThan(timed.sequence,displayed.sequence)
        XCTAssertEqual(displayed.captureTime,11,accuracy:1e-9)
        guard case .visual(var frame,let header)=event(16) else { return XCTFail("expected visual input") }
        frame.hands=[]
        _=engine.ingest(.visual(frame,header))
        let missing=try XCTUnwrap(engine.snapshot(now:10+16.0/15+0.05))
        XCTAssertTrue(missing.latestHandLandmarks.isEmpty)
    }
}
