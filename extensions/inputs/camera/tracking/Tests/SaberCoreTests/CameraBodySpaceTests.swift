import XCTest
@testable import HeadTrackingCore
import SaberCore
@testable import CameraTracking

private func faceFrame(_ n: Int, height: Double = 0.12, width: Double = 0.1,
                       x: Double = 0.45, session: UUID, track: UUID,
                       state: HeadTrackingState = .tracking) -> HeadTrackingFrame {
    let time = 10 + Double(n) / 60
    let detection = HeadFaceDetection(boundingBox: .init(x:x,y:0.6-height/2,width:width,height:height),confidence:0.9)
    return .init(metadata:.init(sessionID:session,sequence:UInt64(n),capturePTSSeconds:time,
        receivedUptimeSeconds:time,imageSize:.init(width:480,height:640)),state:state,
        selected:state == .tracking ? .init(trackID:track,detection:detection) : nil,
        candidates:state == .tracking ? [detection] : [],lastTrackID:track,finishedUptimeSeconds:time+0.01,diagnostic:nil)
}

final class FaceScaleTrackerTests: XCTestCase {
    private let session = UUID(), track = UUID()
    private func face(_ n: Int, _ height: Double = 0.12) -> HeadTrackingFrame {
        faceFrame(n,height:height,session:session,track:track)
    }
    func testUsesFaceHeightAndDoesNotReactToChangingFaceWidth() throws {
        var tracker = FaceScaleTracker()
        tracker.update(face(0))
        for n in 1...60 {
            tracker.update(faceFrame(n,width:n%2 == 0 ? 0.06 : 0.12,session:session,track:track))
            XCTAssertEqual(try XCTUnwrap(tracker.sample).height,0.12,accuracy:1e-9)
        }
    }
    func testSizeChangesAreSmoothedWithoutCandidateConfirmation() throws {
        var tracker = FaceScaleTracker(); tracker.update(face(0))
        for n in 1...3 {
            tracker.update(face(n,0.24))
            XCTAssertEqual(tracker.sample?.time,10+Double(n)/60)
            XCTAssertGreaterThan(try XCTUnwrap(tracker.sample).height,0.12)
            XCTAssertLessThan(try XCTUnwrap(tracker.sample).height,0.13)
        }
        tracker.update(face(4))
        XCTAssertEqual(tracker.sample?.time,10+4.0/60)
    }
    func testSustainedDistanceChangeConvergesWithBoundedRelativeSteps() throws {
        var tracker = FaceScaleTracker(); tracker.update(face(0))
        var previous = 0.12
        for n in 1...120 {
            tracker.update(face(n,0.06))
            let next = try XCTUnwrap(tracker.sample).height
            XCTAssertLessThanOrEqual(abs(log(next/previous)),log(2)/60+1e-9)
            XCTAssertLessThanOrEqual(next,previous)
            previous = next
        }
        XCTAssertEqual(previous,0.06,accuracy:0.0013)
    }
    func testSmallSizeNoiseDoesNotMakeTheMappingBreathe() throws {
        var tracker = FaceScaleTracker(); tracker.update(face(0))
        for n in 1...90 { tracker.update(face(n,n%2 == 0 ? 0.121 : 0.119)) }
        XCTAssertEqual(try XCTUnwrap(tracker.sample).height,0.12,accuracy:1e-9)
    }
    func testLostClippedAndTinyFacesCannotRefreshScale() {
        var tracker = FaceScaleTracker(); tracker.update(face(0))
        tracker.update(faceFrame(1,session:session,track:track,state:.temporarilyLost))
        tracker.update(faceFrame(2,x:0,session:session,track:track))
        tracker.update(face(3,0.025))
        XCTAssertEqual(tracker.sample?.time,10)
        tracker.update(face(4,0.24))
        tracker.update(faceFrame(5,session:session,track:track,state:.temporarilyLost))
        tracker.update(face(6,0.24))
        XCTAssertEqual(tracker.sample?.time,10+6.0/60)
    }
    func testNewSessionResetsScaleButNewFaceDoesNotSnapExistingScale() throws {
        var tracker = FaceScaleTracker(); tracker.update(face(0))
        let replacement = UUID()
        for n in 1...5 { tracker.update(faceFrame(n,height:0.24,session:session,track:replacement)) }
        XCTAssertLessThan(try XCTUnwrap(tracker.sample).height,0.14)
        tracker.update(faceFrame(1,height:0.24,session:UUID(),track:UUID()))
        XCTAssertEqual(try XCTUnwrap(tracker.sample).height,0.24,accuracy:1e-9)
    }
}

final class CameraBodySpaceTests: XCTestCase {
    private let session = UUID(), track = UUID()
    private func body(_ n: Int, left: Double = 0.2, right: Double = 0.8) -> HandObservationFrame {
        let time = 10 + Double(n)/60
        var result = HandObservationFrame(sessionID:session.uuidString,sourceID:"synthetic",
            sequence:UInt64(n),captureTime:time,callbackTime:time,imageSize:.init(width:480,height:640),
            quality:.singlePerson,hands:[])
        result.bodies = [[.init(name:"leftWrist",point:.init(x:left,y:0.4),confidence:0.9),
                         .init(name:"rightWrist",point:.init(x:right,y:0.4),confidence:0.9)]]
        return result
    }
    private func feed(_ tracking: inout CameraPositionTracking, _ n: Int, left: Double = 0.2) {
        let frame = body(n,left:left)
        XCTAssertTrue(tracking.ingest(frame,arrival:frame.captureTime+0.01))
        tracking.ingestHead(faceFrame(n,session:session,track:track))
    }
    func testPacketPreservesImagePointsAndScaleIsIndependentOfWristMovement() throws {
        var tracking = CameraPositionTracking()
        for n in 0...6 { feed(&tracking,n) }
        let first = try XCTUnwrap(tracking.packet(now:10.11,wallTime:0))
        XCTAssertEqual(try XCTUnwrap(first.left?.position[0]),0.2,accuracy:1e-9)
        XCTAssertEqual(first.body_space?.aspect,0.75)
        XCTAssertEqual(first.body_space?.head_height,0.12)
        for n in 7...30 { feed(&tracking,n,left:0.4) }
        let moved = try XCTUnwrap(tracking.packet(now:10.51,wallTime:0))
        XCTAssertGreaterThan(try XCTUnwrap(moved.left?.position[0]),0.35)
        XCTAssertEqual(moved.body_space?.head_height,first.body_space?.head_height)
        XCTAssertEqual(moved.body_space?.epoch,first.body_space?.epoch)
        let decoded = try JSONDecoder().decode(CameraPacket.self,from:JSONEncoder().encode(moved))
        XCTAssertEqual(decoded.body_space?.head_height,moved.body_space?.head_height)
        XCTAssertNil(decoded.left?.direction)
    }
    func testMissingFaceExpiresMeasurementWithoutChangingMappingCapability() throws {
        var tracking = CameraPositionTracking(); feed(&tracking,0)
        let fresh = try XCTUnwrap(tracking.packet(now:10.01,wallTime:0))
        XCTAssertEqual(try XCTUnwrap(fresh.body_space?.age_ms),10,accuracy:1e-6)
        XCTAssertNil(fresh.preview(after:0.341)?.body_space?.head_height)
        let later = body(30); XCTAssertTrue(tracking.ingest(later,arrival:10.51))
        let expired = try XCTUnwrap(tracking.packet(now:10.51,wallTime:0))
        XCTAssertNil(expired.body_space?.head_height)
        XCTAssertEqual(expired.body_space?.epoch,fresh.body_space?.epoch)
    }
    func testGeometryChangeInvalidatesOldScaleAndAdvancesEpoch() throws {
        var tracking = CameraPositionTracking(); feed(&tracking,0)
        let before = try XCTUnwrap(tracking.packet(now:10.01,wallTime:0)?.body_space)
        var rotated = body(1); rotated.orientationQuarterTurns = 2
        XCTAssertTrue(tracking.ingest(rotated,arrival:rotated.captureTime+0.01))
        tracking.ingestHead(faceFrame(1,session:session,track:track)) // Old orientation cannot calibrate.
        let after = try XCTUnwrap(tracking.packet(now:rotated.captureTime+0.02,wallTime:0)?.body_space)
        XCTAssertGreaterThan(after.epoch,before.epoch)
        XCTAssertNil(after.head_height)
    }
    func testAdditionalBodyDoesNotClearTheActiveFaceScale() throws {
        var tracking=CameraPositionTracking();feed(&tracking,0)
        let before=try XCTUnwrap(tracking.packet(now:10.01,wallTime:0)?.body_space)
        var multiple=body(1);multiple.quality = .multiplePeople;multiple.bodies.append(multiple.bodies[0])
        XCTAssertTrue(tracking.ingest(multiple,arrival:multiple.captureTime+0.01))
        tracking.ingestHead(faceFrame(1,session:session,track:track))
        let after=try XCTUnwrap(tracking.packet(now:multiple.captureTime+0.02,wallTime:0)?.body_space)
        XCTAssertEqual(after.head_height,before.head_height)
        XCTAssertEqual(after.epoch,before.epoch)
    }
    func testHeadCanStartAndUpdateWithoutAnyBodyInference() throws {
        var tracking=CameraPositionTracking()
        tracking.ingestHead(faceFrame(0,session:session,track:track))
        let first=try XCTUnwrap(tracking.packet(now:10.02,wallTime:0))
        XCTAssertNotNil(first.head)
        XCTAssertEqual(first.body_space?.head_height,0.12)
        tracking.ingestHead(faceFrame(1,x:0.5,session:session,track:track))
        XCTAssertGreaterThan(try XCTUnwrap(tracking.packet(now:10.04,wallTime:0)?.head).position[0],first.head!.position[0])
    }

}
