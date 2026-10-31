import XCTest
import SaberCore
@testable import CameraTracking

final class KnuckleGripTests: XCTestCase {
    private func frame(_ n: Int = 0) -> HandObservationFrame {
        .init(sessionID:"grip",sourceID:"synthetic",sequence:UInt64(n),captureTime:10+Double(n)/30,
              callbackTime:10+Double(n)/30,imageSize:.init(width:640,height:480),quality:.noPerson,hands:[])
    }
    private func hand() -> ObservedHand {
        .init(index:0,chirality:.left,joints:[.init(.wrist,.init(x:0.4,y:0.45),0.95)] +
            zip(HandJoint.mcps,[Point2(x:0.37,y:0.56),.init(x:0.388,y:0.564),
                               .init(x:0.412,y:0.561),.init(x:0.434,y:0.558)]).map { .init($0.0,$0.1,0.95) })
    }
    private func measure(_ estimator: inout KnuckleGripEstimator, _ hand: ObservedHand, _ n: Int,
                         identity: UInt64 = 1) -> KnuckleGripEstimator.Measurement? {
        estimator.measure(hand,frame:frame(n),side:.left,identity:identity)
    }
    func testGripLineIsParallelToKnucklesWithSeparateThicknessAndRadiusOffsets() throws {
        let h = hand(), f = frame(), row = try XCTUnwrap(KnuckleLine.fit(h,size:f.imageSize))
        var configuration = KnuckleGripConfiguration()
        configuration.handThicknessRatio = 0.2; configuration.handleRadiusRatio = 0.1
        var estimator = KnuckleGripEstimator(configuration:configuration)
        let grip = try XCTUnwrap(measure(&estimator,h,0))
        let delta = grip.point-row.center
        XCTAssertEqual(delta.length,row.width*0.3,accuracy:1e-9)
        XCTAssertEqual(delta.x*row.axis.x+delta.y*row.axis.y,0,accuracy:1e-9)
        XCTAssertLessThan(grip.point.y,row.center.y)
        let a = grip.guide.rowEnd-grip.guide.rowStart, b = grip.guide.gripEnd-grip.guide.gripStart
        XCTAssertEqual(a.x,b.x,accuracy:1e-9); XCTAssertEqual(a.y,b.y,accuracy:1e-9)
        XCTAssertEqual(grip.guide.observedJointCount,4)
    }
    func testEveryVisiblePairRecoversTheSameNonuniformFourKnuckleShapeAfterRotationAndScale() throws {
        for i in 0..<4 { for j in (i+1)..<4 {
            var estimator = KnuckleGripEstimator()
            let original = try XCTUnwrap(measure(&estimator,hand(),0))
            let angle = 0.4, scale = 1.12, aspect = frame().imageSize.aspect
            func transform(_ p: Point2) -> Point2 {
                let x = p.x-0.4*aspect, y = p.y-0.5
                return .init(x:0.43*aspect+(x*cos(angle)-y*sin(angle))*scale,
                             y:0.52+(x*sin(angle)+y*cos(angle))*scale)
            }
            var partial = hand()
            partial.joints = partial.joints.filter { [HandJoint.mcps[i],HandJoint.mcps[j]].contains($0.name) }.map { joint in
                let p = transform(.init(x:joint.point!.x*aspect,y:joint.point!.y))
                return .init(joint.name,.init(x:p.x/aspect,y:p.y),joint.confidence)
            }
            let value = try XCTUnwrap(measure(&estimator,partial,1),"\(i), \(j)")
            let expected = transform(original.point)
            XCTAssertEqual(value.point.x,expected.x,accuracy:1e-9)
            XCTAssertEqual(value.point.y,expected.y,accuracy:1e-9)
            XCTAssertEqual(value.guide.observedJointCount,2)
        } }
    }
    func testPartialGeometryCanContinueButCannotAcquireANewIdentity() throws {
        var partial = hand(); partial.joints = partial.joints.filter { [.middleMCP,.ringMCP].contains($0.name) }
        var estimator = KnuckleGripEstimator()
        XCTAssertNil(measure(&estimator,partial,0))
        _ = try XCTUnwrap(measure(&estimator,hand(),1))
        for n in 2...35 { XCTAssertNotNil(measure(&estimator,partial,n)) }
        XCTAssertNil(measure(&estimator,partial,36,identity:2))
    }
    func testSingleJointAndExpiredReferenceCannotCreateANewAxis() throws {
        var estimator = KnuckleGripEstimator(); _ = try XCTUnwrap(measure(&estimator,hand(),0))
        var single = hand(); single.joints = single.joints.filter { $0.name == .middleMCP || $0.name == .wrist }
        XCTAssertNil(measure(&estimator,single,1))
        var partial = hand(); partial.joints = partial.joints.filter { [.middleMCP,.ringMCP].contains($0.name) }
        XCTAssertNil(measure(&estimator,partial,20))
    }
    func testReferenceCannotCrossSessionResolutionOrOrientation() throws {
        for change in 0..<3 {
            var estimator = KnuckleGripEstimator(); _ = try XCTUnwrap(measure(&estimator,hand(),0))
            var partial = hand(); partial.joints = partial.joints.filter { [.middleMCP,.ringMCP].contains($0.name) }
            var f = frame(1)
            if change == 0 { f.sessionID = "replacement" }
            if change == 1 { f.imageSize = .init(width:480,height:640) }
            if change == 2 { f.orientationQuarterTurns = 1 }
            XCTAssertNil(estimator.measure(partial,frame:f,side:.left,identity:1))
        }
    }
    func testFingertipsAndMissingEndpointCannotShiftTheFixedReferencePosition() throws {
        var estimator = KnuckleGripEstimator()
        let original = try XCTUnwrap(measure(&estimator,hand(),0))
        var partial = hand()
        partial.joints.removeAll { $0.name == .indexMCP }
        partial.joints += [.init(.indexTip,.init(x:0.9,y:0.9),1),.init(.littleTip,.init(x:0.1,y:0.1),1)]
        let next = try XCTUnwrap(measure(&estimator,partial,1))
        XCTAssertEqual(next.point.x,original.point.x,accuracy:1e-9)
        XCTAssertEqual(next.point.y,original.point.y,accuracy:1e-9)
    }
    func testUnresolvedOrDeformedRowsAreRejectedDespiteAVisibleWrist() {
        for deform in [false,true] {
            var h = hand()
            for i in h.joints.indices where HandJoint.mcps.contains(h.joints[i].name) {
                if !deform { h.joints[i].point = .init(x:0.4+Double(i)*0.001,y:0.56) }
                else if h.joints[i].name == .middleMCP { h.joints[i].point!.y += 0.08 }
            }
            var estimator = KnuckleGripEstimator()
            XCTAssertNil(measure(&estimator,h,0))
        }
    }
    func testObservedWristSideCanChangeWithoutWaitingForConfirmation() throws {
        var estimator = KnuckleGripEstimator()
        let original = try XCTUnwrap(measure(&estimator,hand(),0))
        var flipped = hand(); flipped.joints[0].point!.y = 0.67
        let changed = try XCTUnwrap(measure(&estimator,flipped,1))
        XCTAssertTrue(changed.resetContinuity)
        XCTAssertGreaterThan(changed.point.y,original.point.y)
        XCTAssertNotNil(measure(&estimator,hand(),2))
    }
    func testNoisyWristSideDoesNotFlipTheEntireOffsetWhileKnucklesStayStill() throws {
        var estimator = KnuckleGripEstimator()
        let original = try XCTUnwrap(measure(&estimator,hand(),0))
        let row = try XCTUnwrap(KnuckleLine.fit(hand(),size:frame().imageSize))
        let fullFlip = 2*(original.point-row.center).length
        var previous = original.point
        for n in 1...20 {
            var sample = hand()
            if n%2 == 1 { sample.joints[0].point!.y = 0.67 }
            let value = try XCTUnwrap(measure(&estimator,sample,n))
            XCTAssertLessThan(value.point.distance(to:previous),fullFlip*0.4)
            XCTAssertGreaterThan(value.point.distance(to:previous),0)
            previous = value.point
        }
    }
    func testOffsetStabilizationDoesNotDelayHandTranslation() throws {
        var estimator = KnuckleGripEstimator()
        let original = try XCTUnwrap(measure(&estimator,hand(),0))
        var moved = hand()
        for i in moved.joints.indices { moved.joints[i].point = moved.joints[i].point! + Point2(x:0.07,y:0.02) }
        let value = try XCTUnwrap(measure(&estimator,moved,1))
        XCTAssertEqual(value.point.x,original.point.x+0.07*frame().imageSize.aspect,accuracy:1e-9)
        XCTAssertEqual(value.point.y,original.point.y+0.02,accuracy:1e-9)
    }
    func testLocalPreviewContainsBothAxesAndExpiresThemWithoutAddingNetworkDirection() throws {
        var estimator = KnuckleGripEstimator()
        let value = try XCTUnwrap(measure(&estimator,hand(),0))
        let overlay = CameraPreviewOverlay(hands:frame(),grips:[value.guide])
        XCTAssertEqual(overlay.lines.count,2)
        XCTAssertTrue(overlay.lines.contains { $0.style == .knuckleFit })
        XCTAssertTrue(overlay.lines.contains { $0.style == .gripAxis })
        XCTAssertTrue(overlay.fresh(at:10.36).lines.isEmpty)
        var other = frame(1); other.orientationQuarterTurns = 1
        XCTAssertTrue(CameraPreviewOverlay(hands:other,grips:[value.guide]).lines.isEmpty)
    }
}
