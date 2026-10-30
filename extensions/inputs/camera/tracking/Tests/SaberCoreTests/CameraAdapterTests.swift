import XCTest
import SaberCore
import CameraTracking

final class CameraAdapterTests: XCTestCase {
    private func frame(_ n: Int, confidence: Double = 0.99) -> HandObservationFrame {
        var f = ObservationFixtures.frame(sequence: UInt64(n), time: 0)
        f.captureTime = 10+Double(n)/30; f.callbackTime = f.captureTime
        f.quality = .singlePerson; f.bodies = [[]]
        for i in f.hands.indices { for j in f.hands[i].joints.indices { f.hands[i].joints[j].confidence = confidence } }
        return f
    }
    func testDelayedThirtyFPSDisplaysContinuouslyAndPermitsRealCuts() {
        var tracking = CameraTracking()
        var next = 0, missing = 0, eligible = 0, samples = 0
        for tick in 0..<240 {
            let now = 10+Double(tick)/60
            while next < 120 && 10+Double(next)/30+0.09 <= now {
                let f = frame(next); XCTAssertTrue(tracking.ingest(f, arrival: f.captureTime+0.09)); next += 1
            }
            if let p = tracking.packet(now: now, wallTime: 1000+now), now > 10.6 {
                samples += 1
                if p.left == nil || p.right == nil { missing += 1 }
                if p.left?.eligible == true && p.right?.eligible == true { eligible += 1 }
            }
        }
        XCTAssertEqual(missing, 0)
        XCTAssertGreaterThan(eligible, samples/2, "stable input must be playable, not merely visible")
        let expired = tracking.packet(now: 15, wallTime: 1015)!
        XCTAssertNil(expired.left); XCTAssertNil(expired.right)
    }
    func testMissingAndWeakHandsDisableHitsWithoutFlashingDisplay() {
        var tracking = CameraTracking()
        for n in 0..<20 { let f = frame(n); _ = tracking.ingest(f, arrival: f.captureTime+0.03); _ = tracking.packet(now: f.captureTime+0.06, wallTime: 1000) }
        let weak = frame(20, confidence: 0.31)
        XCTAssertTrue(tracking.ingest(weak, arrival: weak.captureTime+0.03))
        let p = tracking.packet(now: weak.captureTime+0.06, wallTime: 1000)!
        XCTAssertNotNil(p.left); XCTAssertFalse(p.left?.eligible ?? true)
        var missing = frame(21); missing.hands = []; missing.bodies = []; missing.quality = .noPerson
        XCTAssertTrue(tracking.ingest(missing, arrival: missing.captureTime+0.03))
        let gap = tracking.packet(now: missing.captureTime+0.03, wallTime: 1000)!
        XCTAssertNotNil(gap.left); XCTAssertFalse(gap.left?.eligible ?? true)
        let lost = tracking.packet(now: missing.captureTime+0.4, wallTime: 1000)!
        XCTAssertNil(lost.left)
    }
    func testMultiplePeopleImmediatelyClearBothOutputsAndRequireReacquisition() {
        var tracking = CameraTracking()
        for n in 0..<20 { let f = frame(n); _ = tracking.ingest(f, arrival:f.captureTime+0.03) }
        XCTAssertNotNil(tracking.packet(now:10+19.0/30+0.06,wallTime:1000)?.left)
        var multiple = frame(20); multiple.quality = .multiplePeople; multiple.bodies = [[],[]]
        XCTAssertTrue(tracking.ingest(multiple,arrival:multiple.captureTime+0.03))
        let p = tracking.packet(now:multiple.captureTime+0.03,wallTime:1000)!
        let heldClock = tracking.packet(now:multiple.captureTime+0.3,wallTime:1000)!
        XCTAssertEqual(heldClock.state_time, p.state_time, "empty output must not advance past the buffered display clock")
        XCTAssertNil(p.left); XCTAssertNil(p.right); XCTAssertNil(p.head)
        let f = frame(21); XCTAssertTrue(tracking.ingest(f,arrival:f.captureTime+0.03))
        XCTAssertNil(tracking.packet(now:f.captureTime+0.06,wallTime:1000)?.left)
    }
    func testPacketUsesOwnCaptureAgeAndRejectsOldObservations() {
        var tracking = CameraTracking()
        for n in 0..<20 { let f=frame(n); _=tracking.ingest(f,arrival:f.captureTime+0.03) }
        let now=10+19.0/30+0.10
        let first=tracking.packet(now:now,wallTime:1000)!
        let second=tracking.packet(now:now+0.02,wallTime:1000.02)!
        XCTAssertGreaterThan(second.sequence,first.sequence)
        XCTAssertGreaterThan(second.left!.age_ms,first.left!.age_ms)
        XCTAssertFalse(tracking.ingest(frame(18),arrival:now))
        XCTAssertFalse(tracking.ingest(frame(20),arrival:15))
        var new=frame(21);new.sessionID="new-session"
        XCTAssertTrue(tracking.ingest(new,arrival:new.captureTime+0.03))
        XCTAssertNil(tracking.packet(now:new.captureTime+0.06,wallTime:1000)?.left)
    }
}
