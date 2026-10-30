import XCTest
@testable import SaberCore

final class LiveTrackingStabilityTests: XCTestCase {
    private func visual(_ n: Int, delay: Double = 0, confidence: Double = 0.95) -> FusionInput {
        let t=10+Double(n)/30
        var frame=ObservationFixtures.frame(sequence:UInt64(n),time:0)
        frame.captureTime=t;frame.callbackTime=t
        for i in frame.hands.indices {
            for j in frame.hands[i].joints.indices { frame.hands[i].joints[j].confidence=confidence }
        }
        return .visual(frame,.init(sourceID:frame.sourceID,sessionID:frame.sessionID,sequence:frame.sequence,
            sourceTime:t,hostCaptureTime:t,hostArrivalTime:t+delay,timeUncertainty:0.005,timestampQuality:.captureMapped))
    }
    func testContinuousDelayedInputDoesNotBlinkOrExceedPredictionBudget() {
        var engine=GripFusionEngine(),renderer=GripRendering()
        var events:[FusionInput]=[],arrival=10.0
        for n in 0..<120 {
            let delay=[0.085,0.10,0.15,0.18,0.09,0.12][n%6]
            arrival=max(arrival+0.001,10+Double(n)/30+delay)
            events.append(visual(n,delay:arrival-(10+Double(n)/30)))
        }
        var index=0,missing=0,lastTime=0.0
        for tick in 0..<250 {
            let now=10+Double(tick)/60
            while index<events.count,events[index].header.hostArrivalTime<=now {
                _=engine.ingest(events[index]);index += 1
            }
            guard let snapshot=engine.snapshot(now:now) else { continue }
            XCTAssertGreaterThanOrEqual(snapshot.stateTime,lastTime);lastTime=snapshot.stateTime
            if now>10.6 && now<13.9,renderer.frame(snapshot,configuration:engine.configuration).sabers.count != 2 { missing += 1 }
            for grip in snapshot.grips where grip.position2D != nil {
                XCTAssertLessThanOrEqual(grip.positionPredictionHorizon,0.080000001)
            }
        }
        XCTAssertEqual(missing,0)
        XCTAssertTrue(renderer.frame(engine.snapshot(now:15)!,configuration:engine.configuration).sabers.isEmpty)
    }
    func testEstablishedHandSurvivesConfidenceOscillationButWeakInputCannotAcquire() {
        var engine=GripFusionEngine(),renderer=GripRendering()
        for n in 0..<15 { _=engine.ingest(visual(n)) }
        for n in 15..<60 {
            _=engine.ingest(visual(n,confidence:n%4 == 0 ? 0.95:0.31))
            let frame=renderer.frame(engine.snapshot(now:10+Double(n)/30+0.06)!,configuration:engine.configuration)
            XCTAssertEqual(frame.sabers.count,2)
        }
        var fresh=GripFusionEngine()
        for n in 0..<30 { _=fresh.ingest(visual(n,confidence:0.31)) }
        XCTAssertTrue(renderer.frame(fresh.snapshot(now:11.06)!,configuration:fresh.configuration).sabers.isEmpty)
    }
    func testKnuckleMembershipDoesNotMoveGripCentre() {
        let original=ObservationFixtures.hand(side:.left,centre:.init(x:0.5,y:0.5))
        func grip(_ hand: ObservedHand) -> RawGripObservation {
            GripPoseEstimator.estimate(hand,size:.init(width:640,height:640),profile:.init(side:.left),depth:false)
        }
        let reference=grip(original).position2D!
        for missing in [HandJoint.indexMCP,.littleMCP] {
            var hand=original;hand.joints.removeAll { $0.name == missing }
            // The fixture has slightly uneven knuckle spacing: require sub-pixel stability.
            XCTAssertLessThan(grip(hand).position2D!.distance(to:reference)*320,0.5)
        }
    }
    func testIsolatedDirectionFlipCannotRefreshOrientation() {
        var engine=GripFusionEngine()
        for n in 0..<15 { _=engine.ingest(visual(n)) }
        let before=engine.snapshot(now:10+14.0/30+0.06)!.grips[0]
        guard case .visual(var frame,let header)=visual(15) else { return XCTFail() }
        for i in frame.hands.indices {
            let centre=frame.hands[i].joint(.wrist)!.x
            for j in frame.hands[i].joints.indices where HandJoint.mcps.contains(frame.hands[i].joints[j].name) {
                frame.hands[i].joints[j].point!.x=2*centre-frame.hands[i].joints[j].point!.x
            }
        }
        _=engine.ingest(.visual(frame,header))
        let after=engine.snapshot(now:10.56)!.grips[0]
        XCTAssertEqual(after.lastOrientationObservationTime,before.lastOrientationObservationTime)
        XCTAssertEqual(after.projectedDirection,before.projectedDirection)
        XCTAssertEqual(after.orientationQuality.rejectReason,"angularOutlier")
        XCTAssertFalse(after.hitEligible)
    }
    func testFastInputKeepsMinimumDelayAndSessionSwitchClearsBuffering() {
        var engine=GripFusionEngine()
        for n in 0..<15 { _=engine.ingest(visual(n,delay:0.18)) }
        XCTAssertGreaterThan(10.7-engine.snapshot(now:10.7)!.stateTime,0.18)
        guard case .visual(var frame,var header)=visual(30) else { return XCTFail() }
        frame.sessionID="replacement";header.sessionID=frame.sessionID
        _=engine.ingest(.visual(frame,header))
        let new=engine.snapshot(now:11.06)!
        XCTAssertEqual(new.stateTime,11,accuracy:1e-9)
        XCTAssertTrue(new.grips.allSatisfy { $0.projectedDirection == nil })
    }
    func testPresentationCeilingAndWeakConfidenceSettingsAreValidated() {
        var config=FusionConfiguration();config.maximumPresentationDelay=0.04
        XCTAssertThrowsError(try config.validate())
        config.maximumPresentationDelay=0.24;config.geometry.trackingConfidence=0.8
        XCTAssertThrowsError(try config.validate())
        config.geometry.trackingConfidence=0.3;config.geometry.minimumConfidence = .nan
        XCTAssertThrowsError(try config.validate())
    }
    func testLateCorrectionIsSmoothedOnlyForDisplayAndCannotKeepLostSwordVisible() {
        var engine=GripFusionEngine(),renderer=GripRendering()
        for n in 0..<15 { _=engine.ingest(visual(n)) }
        var snapshot=engine.snapshot(now:10+14.0/30+0.06)!
        let first=renderer.frame(snapshot,configuration:engine.configuration).sabers[0].grip!
        snapshot.grips[0].position2D!.x += 0.08
        let corrected=snapshot.grips[0].position2D!
        snapshot.publishedAt += 1.0/60
        let displayed=renderer.frame(snapshot,configuration:engine.configuration).sabers[0].grip!
        XCTAssertLessThan(displayed.distance(to:first),0.01)
        XCTAssertEqual(snapshot.grips[0].position2D,corrected)
        for _ in 0..<12 { snapshot.publishedAt += 1.0/60;_ = renderer.frame(snapshot,configuration:engine.configuration) }
        XCTAssertLessThan(renderer.frame(snapshot,configuration:engine.configuration).sabers[0].grip!.distance(to:corrected),0.002)
        snapshot.grips[0].position2D=nil
        XCTAssertFalse(renderer.frame(snapshot,configuration:engine.configuration).sabers.contains { $0.side == .left })
    }
    func testDisplayCorrectionDoesNotBlendAcrossContinuityBoundary() {
        var engine=GripFusionEngine(),renderer=GripRendering()
        for n in 0..<15 { _=engine.ingest(visual(n)) }
        var snapshot=engine.snapshot(now:10+14.0/30+0.06)!
        _=renderer.frame(snapshot,configuration:engine.configuration)
        snapshot.grips[0].position2D!.x += 0.08;snapshot.grips[0].continuityID += 1
        snapshot.publishedAt += 1.0/60
        XCTAssertEqual(renderer.frame(snapshot,configuration:engine.configuration).sabers[0].grip,snapshot.grips[0].position2D)
    }
}
