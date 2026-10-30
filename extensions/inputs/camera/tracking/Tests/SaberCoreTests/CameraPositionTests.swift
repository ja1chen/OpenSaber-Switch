import XCTest
import SaberCore
import CameraTracking

final class CameraPositionTests: XCTestCase {
    private func frame(_ n: Int, x: Double = 0.2, confidence: Double = 0.9) -> HandObservationFrame {
        var f = HandObservationFrame(sessionID:"position-test",sourceID:"synthetic",sequence:UInt64(n),
            captureTime:10+Double(n)/30,callbackTime:10+Double(n)/30,imageSize:.init(width:640,height:480),quality:.singlePerson,hands:[])
        f.bodies = [[.init(name:"leftWrist",point:.init(x:x,y:0.6),confidence:confidence),
                     .init(name:"rightWrist",point:.init(x:0.8,y:0.6),confidence:confidence)]]
        return f
    }
    private func warm(_ tracking: inout CameraPositionTracking) {
        for n in 0..<6 { let f=frame(n); XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime+0.08)) }
    }
    func testLatestPositionHasNoPresentationBufferOrVisualDirection() {
        var tracking=CameraPositionTracking();warm(&tracking)
        let f=frame(6,x:0.25)
        XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime+0.08))
        let p=tracking.packet(now:f.captureTime+0.08,wallTime:1000)!
        XCTAssertEqual(p.version,3);XCTAssertEqual(p.mode,"position")
        XCTAssertEqual(p.state_time,f.captureTime)
        XCTAssertNil(p.left!.direction)
        XCTAssertGreaterThan(p.left!.position[0],0.2)
        XCTAssertEqual(p.left!.age_ms,80,accuracy:0.001)
        XCTAssertTrue(p.left!.eligible)
    }
    func testWeakMissingAndStalePointsNeverBecomeFreshCuts() {
        var tracking=CameraPositionTracking();warm(&tracking)
        var f=frame(6,confidence:0.31);_=tracking.ingest(f,arrival:f.captureTime+0.05)
        let weak=tracking.packet(now:f.captureTime+0.05,wallTime:1000)!
        XCTAssertNotNil(weak.left);XCTAssertFalse(weak.left!.eligible)
        f=frame(7);f.bodies=[];f.quality = .noPerson;_=tracking.ingest(f,arrival:f.captureTime+0.05)
        let gap=tracking.packet(now:f.captureTime+0.05,wallTime:1000)!
        XCTAssertNotNil(gap.left);XCTAssertFalse(gap.left!.eligible)
        XCTAssertGreaterThan(gap.left!.age_ms,weak.left!.age_ms)
        XCTAssertNil(tracking.packet(now:f.captureTime+0.4,wallTime:1000)?.left)
    }
    func testWeakCannotAcquireAndMultiplePeopleClearImmediately() {
        var tracking=CameraPositionTracking()
        for n in 0..<15 { let f=frame(n,confidence:0.31);_=tracking.ingest(f,arrival:f.captureTime) }
        XCTAssertNil(tracking.packet(now:10.5,wallTime:1000)?.left)
        tracking=CameraPositionTracking();warm(&tracking)
        var f=frame(6);f.bodies.append(f.bodies[0]);f.quality = .multiplePeople
        _=tracking.ingest(f,arrival:f.captureTime)
        XCTAssertNil(tracking.packet(now:f.captureTime,wallTime:1000)?.left)
    }
    func testJumpCannotMakeCrossScreenSweepAndCrossedIdentityRequiresReacquisition() {
        var tracking=CameraPositionTracking();warm(&tracking)
        let original=tracking.packet(now:10+5.0/30+0.02,wallTime:1000)!.left!
        let f=frame(6,x:0.65);_=tracking.ingest(f,arrival:f.captureTime)
        let candidate=tracking.packet(now:f.captureTime,wallTime:1000)!.left!
        XCTAssertEqual(candidate.position,original.position);XCTAssertFalse(candidate.eligible)
        let next=frame(7,x:0.65);_=tracking.ingest(next,arrival:next.captureTime)
        XCTAssertNil(tracking.packet(now:next.captureTime,wallTime:1000)?.left)
        let crossed=frame(8,x:0.8);_=tracking.ingest(crossed,arrival:crossed.captureTime)
        let p=tracking.packet(now:crossed.captureTime,wallTime:1000)!
        XCTAssertNil(p.left);XCTAssertNil(p.right)
    }
    func testSessionAndResolutionResetAndOutOfOrderIsRejected() {
        var tracking=CameraPositionTracking();warm(&tracking)
        XCTAssertFalse(tracking.ingest(frame(4),arrival:10.2))
        var f=frame(6);f.imageSize = .init(width:1280,height:720)
        XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime))
        XCTAssertNil(tracking.packet(now:f.captureTime,wallTime:1000)?.left)
        f=frame(7);f.sessionID="replacement"
        XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime))
        XCTAssertNil(tracking.packet(now:f.captureTime,wallTime:1000)?.left)
    }
}
