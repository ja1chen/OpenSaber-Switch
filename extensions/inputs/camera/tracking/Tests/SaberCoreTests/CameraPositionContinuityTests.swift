import XCTest
import SaberCore
import HeadTrackingCore
import CameraTracking

final class CameraPositionContinuityTests: XCTestCase {
    private let session = UUID()
    private func frame(_ n: Int, left: Double = 0.2, right: Double = 0.8) -> HandObservationFrame {
        let time = 10 + Double(n) / 30
        var frame = HandObservationFrame(sessionID: session.uuidString, sourceID: "synthetic",
            sequence: UInt64(n), captureTime: time, callbackTime: time,
            imageSize: .init(width: 480, height: 640), quality: .singlePerson, hands: [])
        frame.bodies = [[.init(name: "leftWrist", point: .init(x: left, y: 0.6), confidence: 0.9),
                         .init(name: "rightWrist", point: .init(x: right, y: 0.6), confidence: 0.9)]]
        return frame
    }
    @discardableResult private func feed(_ tracking: inout CameraPositionTracking, _ frame: HandObservationFrame) -> CameraPacket {
        XCTAssertTrue(tracking.ingest(frame, arrival: frame.captureTime + 0.02))
        return tracking.packet(now: frame.captureTime + 0.02, wallTime: 0)!
    }
    private func warm(_ tracking: inout CameraPositionTracking) -> CameraPacket {
        for n in 0..<5 { feed(&tracking, frame(n)) }
        return feed(&tracking, frame(5))
    }

    func testCoincidentLabelledWristsContinueWithoutLosingContinuity() throws {
        var tracking = CameraPositionTracking()
        let original = warm(&tracking)
        let crossed = feed(&tracking, frame(6,left:0.5,right:0.5))
        XCTAssertGreaterThan(try XCTUnwrap(crossed.left).position[0],original.left!.position[0])
        XCTAssertLessThan(try XCTUnwrap(crossed.right).position[0],original.right!.position[0])
        XCTAssertEqual(crossed.left?.continuity,original.left?.continuity)
        let recovered = feed(&tracking, frame(7,left:0.3,right:0.7))
        XCTAssertEqual(try XCTUnwrap(recovered.left).age_ms,20,accuracy:1e-6)
        XCTAssertEqual(recovered.left?.continuity,original.left?.continuity)
    }

    func testLargeRelocationRespondsWithoutAConfirmationWindow() throws {
        var tracking = CameraPositionTracking()
        let original = warm(&tracking)
        var previous = original.left!.position[0]
        for n in 6...10 {
            let value = try XCTUnwrap(feed(&tracking,frame(n,left:0.7)).left)
            XCTAssertGreaterThan(value.position[0],previous)
            XCTAssertLessThanOrEqual(value.position[0],0.7)
            XCTAssertEqual(value.age_ms,20,accuracy:1e-6)
            previous=value.position[0]
        }
    }

    func testRealSourceLossCannotRefreshHeldPoints() throws {
        var tracking = CameraPositionTracking()
        let original = warm(&tracking)
        for n in 6...14 {
            var f=frame(n);f.bodies=[];f.quality = .noPerson
            let value=try XCTUnwrap(feed(&tracking,f).left)
            XCTAssertEqual(value.position,original.left?.position)
            XCTAssertEqual(value.age_ms,(Double(n-5)/30+0.02)*1000,accuracy:1e-6)
        }
        var f=frame(16);f.bodies=[];f.quality = .noPerson
        XCTAssertNil(feed(&tracking,f).left)
    }

    func testBystandersPreserveExistingPlayerAndNewSessionAutomaticallyStarts() throws {
        var tracking = CameraPositionTracking()
        let original=warm(&tracking)
        var multiple=frame(6);multiple.quality = .multiplePeople
        multiple.bodies.insert(frame(6,left:0.7,right:0.9).bodies[0],at:0)
        let result=feed(&tracking,multiple)
        XCTAssertEqual(result.left?.continuity,original.left?.continuity)
        XCTAssertEqual(try XCTUnwrap(result.left).position[0],0.2,accuracy:1e-9)
        var replacement=frame(7,left:0.4);replacement.sessionID=UUID().uuidString
        let next=try XCTUnwrap(feed(&tracking,replacement).left)
        XCTAssertEqual(next.position[0],0.4,accuracy:1e-9)
        XCTAssertNotEqual(next.continuity,original.left?.continuity)
    }

    func testMovementDoesNotChangeIdentityOrSuppressTheFollowingObservation() throws {
        var tracking=CameraPositionTracking();let original=warm(&tracking)
        let moved=try XCTUnwrap(feed(&tracking,frame(6,left:0.7)).left)
        let returned=try XCTUnwrap(feed(&tracking,frame(7,left:0.24)).left)
        XCTAssertGreaterThan(moved.position[0],original.left!.position[0])
        XCTAssertLessThan(returned.position[0],moved.position[0])
        XCTAssertEqual(returned.continuity,original.left?.continuity)
        XCTAssertEqual(returned.age_ms,20,accuracy:1e-6)
    }

    private func head(_ tracker: inout HeadSelectionTracker, _ n: Int, faces: [HeadFaceDetection]) -> HeadTrackingFrame {
        let time = frame(n).captureTime
        return tracker.process(metadata: .init(sessionID: session, sequence: UInt64(n),
            capturePTSSeconds: time, receivedUptimeSeconds: time, imageSize: .init(width: 480, height: 640)),
            detections: faces, finishedUptime: time + 0.01)!
    }
    private var face: HeadFaceDetection {
        .init(boundingBox: .init(x: 0.4, y: 0.7, width: 0.2, height: 0.2), confidence: 0.9)
    }

    func testBriefFaceMissHoldsPointWithoutRefreshingItsCaptureTime() throws {
        var tracking = CameraPositionTracking(), selector = HeadSelectionTracker()
        _ = warm(&tracking)
        tracking.ingestHead(head(&selector, 5, faces: [face]))
        let original = try XCTUnwrap(tracking.packet(now: frame(5).captureTime + 0.02, wallTime: 0)?.head)
        tracking.ingestHead(head(&selector, 8, faces: []))
        let held = try XCTUnwrap(tracking.packet(now: frame(8).captureTime + 0.02, wallTime: 0)?.head)
        XCTAssertEqual(held.position, original.position)
        XCTAssertEqual(held.age_ms, 120, accuracy: 1e-6)
        XCTAssertNil(tracking.packet(now: frame(5).captureTime + 0.36, wallTime: 0)?.head)
    }

    func testAdditionalFaceDoesNotClearTheActiveHead() throws {
        var tracking=CameraPositionTracking(),selector=HeadSelectionTracker()
        _=warm(&tracking)
        tracking.ingestHead(head(&selector,5,faces:[face]))
        tracking.ingestHead(head(&selector,8,faces:[face,face]))
        let value=try XCTUnwrap(tracking.packet(now:frame(8).captureTime+0.02,wallTime:0)?.head)
        XCTAssertEqual(value.age_ms,20,accuracy:1e-6)
    }

    func testHeadMovementPublishesNewCaptureAgeInsteadOfHoldingRejectedPoint() throws {
        var tracking=CameraPositionTracking(),selector=HeadSelectionTracker(),stabilizer=HeadPointStabilizer()
        _=warm(&tracking)
        tracking.ingestHead(stabilizer.process(head(&selector,5,faces:[face])))
        let original=try XCTUnwrap(tracking.packet(now:frame(5).captureTime+0.02,wallTime:0)?.head)
        let moved=HeadFaceDetection(boundingBox:.init(x:0.5,y:0.7,width:0.2,height:0.2),confidence:0.9)
        tracking.ingestHead(stabilizer.process(head(&selector,6,faces:[moved])))
        let result=try XCTUnwrap(tracking.packet(now:frame(6).captureTime+0.02,wallTime:0)?.head)
        XCTAssertGreaterThan(result.position[0],original.position[0])
        XCTAssertLessThan(result.position[0],0.6)
        XCTAssertEqual(result.age_ms,20,accuracy:1e-6)
    }

    func testPreviewAgesEachPointEvenWhenNoNewPacketArrives() throws {
        var tracking = CameraPositionTracking(), selector = HeadSelectionTracker()
        _ = warm(&tracking)
        tracking.ingestHead(head(&selector, 5, faces: [face]))
        // Body is newer than the face; each has its own capture time.
        let packet = feed(&tracking, frame(8))
        let preview = try XCTUnwrap(packet.preview(after: 0.24))
        XCTAssertNil(preview.head)
        let left = try XCTUnwrap(preview.left)
        XCTAssertEqual(left.age_ms, 260, accuracy: 1e-6)
        XCTAssertFalse(left.eligible)
        XCTAssertNotNil(packet.head)
        XCTAssertEqual(packet.left?.age_ms ?? 0, 20, accuracy: 1e-6)
        XCTAssertNil(packet.preview(after: 0.34)?.left)
        XCTAssertNil(packet.preview(after: 0.36))
        XCTAssertNil(packet.preview(after: -.infinity))
        XCTAssertNil(packet.preview(after: -.nan))
    }
}
