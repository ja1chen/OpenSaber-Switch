import XCTest
import SaberCore
import CameraTracking
@testable import HeadTrackingCore

final class CameraPreviewOverlayTests: XCTestCase {
    private func frame(time: Double = 10, session: String = "preview") -> HandObservationFrame {
        var f = HandObservationFrame(sessionID:session, sourceID:"synthetic", sequence:1,
            captureTime:time, callbackTime:time, imageSize:.init(width:480,height:640), quality:.singlePerson, hands:[])
        f.orientationQuarterTurns = 1
        f.bodies = [[.init(name:"leftWrist", point:.init(x:0.2,y:0.4), confidence:0.9)]]
        f.hands = [.init(index:0, chirality:.left, joints:HandJoint.allCases.enumerated().map { i, name in
            .init(name, .init(x:0.2+Double(i)*0.005,y:0.4), name == .indexTip ? 0.2 : 0.9)
        })]
        return f
    }
    func testAllHandInputsAndWeakPointsRemainVisibleBeforeMotionGating() {
        let f = frame(), overlay = CameraPreviewOverlay(body:f, hands:f)
        XCTAssertEqual(overlay.dots.count,22)
        XCTAssertEqual(overlay.dots.filter { $0.confidence < 0.45 }.count,1)
        XCTAssertEqual(overlay.dots.filter(\.anchorInput).count,6) // body wrist + hand wrist/MCPs
        XCTAssertEqual(overlay.aspect,0.75)
        XCTAssertEqual(overlay.orientationQuarterTurns,1)
        XCTAssertEqual(overlay.dots[0].position.x,0.2) // mirroring belongs to the view only
        XCTAssertGreaterThan(overlay.lines.count,0)
    }
    func testEachDetectorRetainsItsOwnCaptureAge() {
        let overlay = CameraPreviewOverlay(body:frame(time:10), hands:frame(time:10.2))
        let aged = overlay.fresh(at:10.4)
        XCTAssertEqual(aged.dots.count,21)
        XCTAssertTrue(aged.dots.allSatisfy { $0.captureTime == 10.2 })
        XCTAssertTrue(overlay.fresh(at:10.56).dots.isEmpty)
        XCTAssertTrue(overlay.fresh(at:10.56).lines.isEmpty)
        XCTAssertTrue(overlay.fresh(at:.nan).dots.isEmpty)
    }
    func testDifferentSessionsOrOrientationsCannotOverlayOldBodyPoints() {
        let body = frame()
        var h = frame(time:10.1, session:"replacement")
        XCTAssertEqual(CameraPreviewOverlay(body:body,hands:h).dots.count,21)
        h.sessionID = body.sessionID; h.orientationQuarterTurns = 2
        XCTAssertEqual(CameraPreviewOverlay(body:body,hands:h).dots.count,21)
    }
    func testZeroConfidenceAndMissingPointsDoNotCreateDotsAtImageOrigin() {
        var f = frame()
        f.hands[0].joints = [.init(.wrist,.init(x:0,y:0),0),.init(.indexMCP,nil,nil)]
        XCTAssertTrue(CameraPreviewOverlay(hands:f).dots.isEmpty)
        XCTAssertTrue(CameraPreviewOverlay(hands:f).lines.isEmpty)
    }
    func testFaceCenterAndHeightInputsShareTheUprightCoordinateSpaceAndExpire() {
        let session = UUID()
        func head(_ orientation: HeadInputOrientation, session: UUID) -> HeadTrackingFrame {
            let detection = HeadFaceDetection(boundingBox:.init(x:0.4,y:0.6,width:0.2,height:0.2), confidence:0.9)
            return .init(metadata:.init(sessionID:session,sequence:1,capturePTSSeconds:10.2,
                receivedUptimeSeconds:10.2,imageSize:.init(width:480,height:640),inputOrientation:orientation),
                state:.tracking,selected:.init(trackID:UUID(),detection:detection),candidates:[detection],
                lastTrackID:nil,finishedUptimeSeconds:10.21,diagnostic:nil)
        }
        let face = head(.right,session:session), body = frame(session:session.uuidString)
        let overlay = CameraPreviewOverlay(body:body,head:face)
        XCTAssertEqual(overlay.dots.count,4) // body wrist, face center and both height endpoints
        XCTAssertEqual(overlay.lines.count,4)
        XCTAssertEqual(overlay.aspect,0.75)
        XCTAssertEqual(overlay.orientationQuarterTurns,1)
        let faceOnly = overlay.fresh(at:10.4)
        XCTAssertEqual(faceOnly.dots.count,3)
        XCTAssertEqual(faceOnly.dots[0].position.x,0.5,accuracy:1e-9)
        XCTAssertEqual(faceOnly.dots[0].position.y,0.7,accuracy:1e-9)
        XCTAssertEqual(faceOnly.dots[1].position.y,0.6,accuracy:1e-9)
        XCTAssertEqual(faceOnly.dots[2].position.y,0.8,accuracy:1e-9)
        XCTAssertTrue(overlay.fresh(at:10.56).dots.isEmpty)
        XCTAssertEqual(CameraPreviewOverlay(body:body,head:head(.left,session:session)).dots.count,1)
        XCTAssertEqual(CameraPreviewOverlay(body:body,head:head(.right,session:UUID())).dots.count,1)
        XCTAssertEqual(CameraPreviewOverlay(head:face).dots.count,3)
    }
}
