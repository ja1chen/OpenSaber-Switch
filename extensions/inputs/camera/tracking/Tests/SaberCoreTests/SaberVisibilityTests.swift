import XCTest
@testable import SaberCore

final class SaberVisibilityTests: XCTestCase {
    private func event(_ n:Int, rate:Double=30, delay:Double=0,
                       edit:(inout HandObservationFrame)->Void = { _ in }) -> FusionInput {
        let t=10+Double(n)/rate
        var f=ObservationFixtures.frame(sequence:UInt64(n),time:0,metric:false)
        f.captureTime=t;f.callbackTime=t
        edit(&f)
        let h=ObservationHeader(sourceID:f.sourceID,sessionID:f.sessionID,sequence:f.sequence,frameEpoch:f.frameEpoch,
            sourceTime:t,hostCaptureTime:t,hostArrivalTime:t+delay,timeUncertainty:0.002,timestampQuality:.synthetic)
        return .visual(f,h)
    }
    private func warm(_ engine:inout GripFusionEngine) {
        for n in 0..<12 { _=engine.ingest(event(n)) }
    }
    func testStableFifteenFPSCanAcquireBothSwords() {
        var engine=GripFusionEngine(),render=GripRendering()
        for n in 0..<30 { _=engine.ingest(event(n,rate:15)) }
        let snapshot=engine.snapshot(now:10+29.0/15+0.06)!
        XCTAssertEqual(render.frame(snapshot,configuration:engine.configuration).sabers.count,2)
    }
    func testNormalInterframePredictionDoesNotPulseOpacity() {
        var engine=GripFusionEngine(),render=GripRendering();warm(&engine)
        let t=10+11.0/30
        let samples=[0.005,0.020,0.035,0.055].map { elapsed in
            render.frame(engine.snapshot(now:t+0.06+elapsed)!,configuration:engine.configuration)
        }
        XCTAssertTrue(samples.allSatisfy { $0.sabers.count == 2 })
        XCTAssertTrue(samples.flatMap(\.sabers).allSatisfy { $0.displayOpacity == 1 })
        XCTAssertTrue(render.frame(engine.snapshot(now:t+0.06+0.081)!,configuration:engine.configuration).sabers.isEmpty)
    }
    func testMissingLittleKnuckleDoesNotRemoveAVisiblePalmAxis() {
        var engine=GripFusionEngine(),render=GripRendering();warm(&engine)
        _=engine.ingest(event(12) { f in
            for i in f.hands.indices {
                for j in f.hands[i].joints.indices where f.hands[i].joints[j].name == .littleMCP { f.hands[i].joints[j].confidence=0.44 }
            }
        })
        XCTAssertEqual(render.frame(engine.snapshot(now:10.4+0.06)!,configuration:engine.configuration).sabers.count,2)
    }
    func testOneFrameWithoutAxisKeepsItsOwnObservationAge() {
        var engine=GripFusionEngine(),render=GripRendering();warm(&engine)
        _=engine.ingest(event(12) { f in
            for i in f.hands.indices {
                for j in f.hands[i].joints.indices where ![HandJoint.wrist,.middleMCP].contains(f.hands[i].joints[j].name) { f.hands[i].joints[j].confidence=0.10 }
            }
        })
        let snap=engine.snapshot(now:10.4+0.06)!
        XCTAssertEqual(render.frame(snap,configuration:engine.configuration).sabers.count,2)
        for grip in snap.grips {
            XCTAssertLessThan(grip.lastOrientationObservationTime!,grip.lastPositionObservationTime!)
            XCTAssertEqual(grip.orientationQuality.evidence,.predicted)
            XCTAssertFalse(grip.hitEligible)
        }
    }
    func testWristOnlyFrameDoesNotResetTheAcceptedGrip() {
        var engine=GripFusionEngine(),render=GripRendering();warm(&engine)
        let initial=engine.snapshot(now:10+11.0/30+0.06)!
        _=engine.ingest(event(12) { f in
            for i in f.hands.indices { f.hands[i].joints.removeAll { $0.name != .wrist } }
        })
        let gap=engine.snapshot(now:10.4+0.06)!
        XCTAssertEqual(render.frame(gap,configuration:engine.configuration).sabers.count,2)
        XCTAssertEqual(gap.grips.map(\.lastPositionObservationTime),initial.grips.map(\.lastPositionObservationTime))
        _=engine.ingest(event(13))
        let recovered=engine.snapshot(now:10+13.0/30+0.06)!
        XCTAssertEqual(render.frame(recovered,configuration:engine.configuration).sabers.count,2)
        XCTAssertEqual(recovered.grips.map(\.continuityID),initial.grips.map(\.continuityID))
    }
    func testPersistentlyMissingAxisExpiresDespiteFreshPosition() {
        var engine=GripFusionEngine(),render=GripRendering();warm(&engine)
        for n in 12..<20 {
            _=engine.ingest(event(n) { f in
                for i in f.hands.indices { f.hands[i].joints.removeAll { ![HandJoint.wrist,.middleMCP].contains($0.name) } }
            })
        }
        let snap=engine.snapshot(now:10+19.0/30+0.06)!
        XCTAssertTrue(snap.grips.allSatisfy { $0.position2D != nil && !$0.hitEligible })
        XCTAssertTrue(render.frame(snap,configuration:engine.configuration).sabers.isEmpty)
    }
    func testShortDirectionHoldCannotCrossIdentityAmbiguity() {
        var engine=GripFusionEngine(),render=GripRendering();warm(&engine)
        _=engine.ingest(event(12) { f in
            f.hands=HandSide.allCases.map { ObservationFixtures.hand(side:$0,centre:.init(x:0.5,y:0.5)) }
        })
        let snap=engine.snapshot(now:10.4+0.06)!
        XCTAssertTrue(render.frame(snap,configuration:engine.configuration).sabers.isEmpty)
        XCTAssertTrue(snap.grips.allSatisfy { !$0.hitEligible })
    }
    func testMetricWristProxyDoesNotHideReliableRGBGrip() {
        var config=FusionConfiguration();config.depthEnabled=true
        var engine=GripFusionEngine(configuration:config),render=GripRendering()
        for n in 0..<20 {
            _=engine.ingest(event(n) { f in
                let metric=ObservationFixtures.frame(sequence:f.sequence,time:0,metric:true)
                f.depthStatus = .paired;f.calibrationID="test";f.depthDelta=0
                for i in f.hands.indices { f.hands[i].surfaces=metric.hands[i].surfaces.filter { $0.name == .wrist } }
            })
        }
        let snap=engine.snapshot(now:10+19.0/30+0.06)!
        XCTAssertTrue(snap.grips.allSatisfy { $0.positionQuality.semantic == .legacyWristSurface && $0.planarPositionSemantic == .projectedGrip })
        XCTAssertEqual(render.frame(snap,configuration:config).sabers.count,2)
        XCTAssertTrue(snap.grips.allSatisfy { !$0.hitEligible })
    }
    func testDirectionCannotLeakAcrossCameraSession() {
        var engine=GripFusionEngine(),render=GripRendering();warm(&engine)
        let old=engine.snapshot(now:10+11.0/30+0.06)!
        XCTAssertEqual(render.frame(old,configuration:engine.configuration).sabers.count,2)
        _=engine.ingest(event(12) { f in
            f.sessionID="new-camera"
            for i in f.hands.indices { f.hands[i].joints.removeAll { ![HandJoint.wrist,.middleMCP].contains($0.name) } }
        })
        let fresh=engine.snapshot(now:10.4+0.06)!
        XCTAssertTrue(render.frame(fresh,configuration:engine.configuration).sabers.isEmpty)
        XCTAssertTrue(fresh.grips.allSatisfy { $0.projectedDirection == nil })
    }

}
