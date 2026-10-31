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
    func testUsableLowerConfidenceAndMissingFramesKeepIndependentAges() {
        var tracking=CameraPositionTracking();warm(&tracking)
        var f=frame(6,x:0.25,confidence:0.31);_=tracking.ingest(f,arrival:f.captureTime+0.05)
        let observed=tracking.packet(now:f.captureTime+0.05,wallTime:1000)!.left!
        XCTAssertGreaterThan(observed.position[0],0.2)
        XCTAssertEqual(observed.age_ms,50,accuracy:1e-6)
        f=frame(7);f.bodies=[];f.quality = .noPerson;_=tracking.ingest(f,arrival:f.captureTime+0.05)
        let held=tracking.packet(now:f.captureTime+0.05,wallTime:1000)!.left!
        XCTAssertEqual(held.position,observed.position)
        XCTAssertGreaterThan(held.age_ms,observed.age_ms)
        XCTAssertNil(tracking.packet(now:f.captureTime+0.4,wallTime:1000)?.left)
    }
    func testFirstUsableWristAndMultiplePeopleNeedNoConfirmation() {
        var tracking=CameraPositionTracking()
        var f=frame(0,confidence:0.31)
        XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime))
        XCTAssertNotNil(tracking.packet(now:f.captureTime,wallTime:0)?.left)
        let before=tracking.packet(now:f.captureTime,wallTime:0)!.left!
        f=frame(1);f.bodies.append(f.bodies[0]);f.quality = .multiplePeople
        XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime))
        let after=tracking.packet(now:f.captureTime,wallTime:0)!.left!
        XCTAssertEqual(after.continuity,before.continuity)
        XCTAssertEqual(after.age_ms,0)
    }
    func testLargeMovementAndCoincidentLabelledWristsContinueImmediately() {
        var tracking=CameraPositionTracking();warm(&tracking)
        let original=tracking.packet(now:10+5.0/30,wallTime:0)!.left!
        for n in 6...9 {
            let f=frame(n,x:0.8);_=tracking.ingest(f,arrival:f.captureTime)
            let point=tracking.packet(now:f.captureTime,wallTime:0)!.left!
            XCTAssertGreaterThan(point.position[0],original.position[0])
            XCTAssertEqual(point.age_ms,0)
            XCTAssertEqual(point.continuity,original.continuity)
        }
    }
    func testNewGeometryImmediatelyUsesNewPointsAndOldFramesCannotRewindThem() {
        var tracking=CameraPositionTracking();warm(&tracking)
        XCTAssertFalse(tracking.ingest(frame(4),arrival:10.2))
        let before=tracking.packet(now:10.17,wallTime:0)!.body_space!.epoch
        var f=frame(6,x:0.6);f.imageSize = .init(width:1280,height:720)
        XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime))
        let p=tracking.packet(now:f.captureTime,wallTime:0)!
        XCTAssertEqual(p.left!.position[0],0.6,accuracy:1e-9)
        XCTAssertGreaterThan(p.body_space!.epoch,before)
        f=frame(7,x:0.4);f.sessionID="replacement"
        XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime))
        XCTAssertEqual(tracking.packet(now:f.captureTime,wallTime:0)!.left!.position[0],0.4,accuracy:1e-9)
    }
}
