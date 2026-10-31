import Foundation
import XCTest
@testable import HeadTrackingCore

final class HeadTrackingCoreTests: XCTestCase {
    private let session = UUID()
    private func metadata(_ sequence: UInt64, _ pts: Double, sessionID: UUID? = nil) -> HeadFrameMetadata {
        .init(sessionID: sessionID ?? session, sequence: sequence, capturePTSSeconds: pts,
              receivedUptimeSeconds: 100 + pts, imageSize: .init(width: 1280, height: 720))
    }
    private func face(_ x: Double = 0.2, _ y: Double = 0.3, width: Double = 0.2,
                      confidence: Double = 0.9) -> HeadFaceDetection {
        .init(boundingBox: .init(x: x, y: y, width: width, height: 0.2), confidence: confidence)
    }
    private func feed(_ tracker: inout HeadSelectionTracker, _ seq: UInt64, _ time: Double,
                      _ faces: [HeadFaceDetection], select: HeadPoint2D? = nil) -> HeadTrackingFrame? {
        tracker.process(metadata: metadata(seq, time), detections: faces,
                        finishedUptime: 100 + time + 0.01, selectionPoint: select)
    }

    func testSingleFaceCreatesProxy() throws {
        var tracker = HeadSelectionTracker()
        let frame = try XCTUnwrap(feed(&tracker, 1, 1, [face()]))
        XCTAssertEqual(frame.state, .tracking)
        let point = try XCTUnwrap(frame.selected?.faceCenterProxy)
        XCTAssertEqual(point.x, 0.3, accuracy: 1e-10)
        XCTAssertEqual(point.y, 0.4, accuracy: 1e-10)
        XCTAssertEqual(frame.metadata.coordinateSpace, "upright-unmirrored-normalized-bottom-left")
    }
    func testInitiallyMultipleFacesAcquireCentralTargetWithoutUserInput() throws {
        var tracker = HeadSelectionTracker()
        let frame = try XCTUnwrap(feed(&tracker, 1, 1, [face(0.05), face(0.4)]))
        XCTAssertEqual(frame.state, .tracking)
        XCTAssertEqual(frame.selected?.detection.boundingBox.x, 0.4)
    }
    func testManualSelectChoosesContainingBox() throws {
        var tracker = HeadSelectionTracker()
        let frame = try XCTUnwrap(feed(&tracker, 1, 1, [face(), face(0.65)],
                                       select: .init(x: 0.75, y: 0.4)))
        XCTAssertEqual(frame.selected?.detection.boundingBox.x, 0.65)
    }
    func testLargerBystanderDoesNotStealSelection() throws {
        var tracker = HeadSelectionTracker()
        let first = try XCTUnwrap(feed(&tracker, 1, 1, [face()]))
        let next = try XCTUnwrap(feed(&tracker, 2, 1.1, [face(0.6, width: 0.35), face(0.21)]))
        XCTAssertEqual(next.selected?.trackID, first.selected?.trackID)
        XCTAssertEqual(next.selected?.detection.boundingBox.x, 0.21)
    }
    func testShortLossHidesPointThenReacquiresSameID() throws {
        var tracker = HeadSelectionTracker()
        let first = try XCTUnwrap(feed(&tracker, 1, 1, [face()]))
        let lost = try XCTUnwrap(feed(&tracker, 2, 1.1, []))
        XCTAssertNil(lost.selected)
        XCTAssertEqual(lost.state, .temporarilyLost)
        XCTAssertEqual(lost.lastTrackID, first.selected?.trackID)
        let recovered = try XCTUnwrap(feed(&tracker, 3, 1.3, [face(0.22)]))
        XCTAssertEqual(recovered.selected?.trackID, first.selected?.trackID)
    }
    func testLongLossAutomaticallyRecoversOnTheFirstAvailableFace() throws {
        var tracker = HeadSelectionTracker()
        let first = try XCTUnwrap(feed(&tracker, 1, 1, [face()]))
        let recovered = try XCTUnwrap(feed(&tracker, 2, 2, [face(0.21)]))
        XCTAssertEqual(recovered.state, .tracking)
        XCTAssertNotNil(recovered.selected)
        XCTAssertNotEqual(recovered.selected?.trackID, first.selected?.trackID)
    }
    private func automaticTracker() -> HeadSelectionTracker {
        var configuration = HeadSelectionTracker.Configuration()
        configuration.selectionPolicy = .automaticTarget
        return HeadSelectionTracker(configuration: configuration)
    }
    func testAutomaticTargetRecoversAfterLongLossWithoutSelectionUI() throws {
        var tracker = automaticTracker()
        let original = try XCTUnwrap(feed(&tracker, 1, 1, [face()])?.selected)
        XCTAssertNil(feed(&tracker, 2, 2, [])?.selected)
        let recovered = try XCTUnwrap(feed(&tracker, 3, 2.1, [face()])?.selected)
        XCTAssertNotEqual(original.trackID, recovered.trackID)
    }
    func testAutomaticSingleFaceRetainsIdentityThroughBriefOcclusion() throws {
        var tracker = automaticTracker()
        _ = feed(&tracker, 1, 1, [face()])
        _ = feed(&tracker, 2, 1.09, [face()])
        let original = try XCTUnwrap(feed(&tracker, 3, 1.18, [face()])?.selected)
        XCTAssertEqual(feed(&tracker, 4, 1.27, [])?.state, .temporarilyLost)
        let recovered = try XCTUnwrap(feed(&tracker, 5, 1.36, [face(0.21)])?.selected)
        XCTAssertEqual(original.trackID, recovered.trackID)
    }
    func testBystandersAndIntermittentMissesDoNotResetTheActiveTarget() throws {
        var tracker = automaticTracker()
        let original = try XCTUnwrap(feed(&tracker, 1, 1, [face()])?.selected)
        for n in 2...20 {
            let frame = try XCTUnwrap(feed(&tracker, UInt64(n), 1+Double(n)/60,
                n%2 == 0 ? [face(0.7), face(0.21)] : [face(0.21)]))
            XCTAssertEqual(frame.state, .tracking)
            XCTAssertEqual(frame.selected?.trackID, original.trackID)
            XCTAssertEqual(frame.selected?.detection.boundingBox.x, 0.21)
        }
    }
    func testLargeContinuousMovementNeverRequiresStationaryConfirmation() throws {
        var tracker = automaticTracker()
        for n in 0..<60 {
            let x = 0.4 + 0.3*sin(Double(n)*0.4)
            let result = try XCTUnwrap(feed(&tracker, UInt64(n), 1+Double(n)/60, [face(x)]))
            XCTAssertEqual(result.state, .tracking)
            XCTAssertEqual(result.selected?.detection.boundingBox.x, x)
        }
    }
    func testCloseFacesAreRankedWithoutClearingTheActiveTarget() throws {
        var tracker = HeadSelectionTracker()
        let first = try XCTUnwrap(feed(&tracker, 1, 1, [face()]))
        let frame = try XCTUnwrap(feed(&tracker, 2, 1.1, [face(0.19), face(0.21)]))
        XCTAssertEqual(frame.state, .tracking)
        XCTAssertEqual(frame.selected?.trackID, first.selected?.trackID)
    }
    func testOutOfOrderAndDuplicateFramesAreRejected() {
        var tracker = HeadSelectionTracker()
        _ = feed(&tracker, 10, 5, [face()])
        XCTAssertNil(feed(&tracker, 9, 5.1, [face()]))
        XCTAssertNil(feed(&tracker, 11, 5, [face()]))
        XCTAssertNil(feed(&tracker, 10, 5.2, [face()]))
        XCTAssertNotNil(feed(&tracker, 11, 5.3, [face()]))
    }
    func testNewSessionResetsLocalIdentityAndTimestampOrigin() throws {
        var tracker = HeadSelectionTracker()
        let first = try XCTUnwrap(feed(&tracker, 1, 5, [face()]))
        let next = try XCTUnwrap(tracker.process(metadata: metadata(1, 0, sessionID: UUID()),
                                               detections: [face()], finishedUptime: 100.01))
        XCTAssertNotEqual(next.selected?.trackID, first.selected?.trackID)
        XCTAssertEqual(next.state, .tracking)
    }
    func testInferenceFailureIsNotNoFaceOrStalePoint() throws {
        var tracker = HeadSelectionTracker()
        _ = feed(&tracker, 1, 1, [face()])
        let failed = try XCTUnwrap(tracker.process(metadata: metadata(2, 1.1), detections: [],
            finishedUptime: 101.2, inferenceError: "Vision failure"))
        XCTAssertEqual(failed.state, .inferenceFailed)
        XCTAssertNil(failed.selected)
        XCTAssertEqual(failed.diagnostic, "Vision failure")
    }
    func testInvalidDetectionAndLowConfidenceAreFiltered() throws {
        var tracker = HeadSelectionTracker()
        let frame = try XCTUnwrap(feed(&tracker, 1, 1, [face(-0.1), face(confidence: 0.2), face(.nan)]))
        XCTAssertEqual(frame.state, .noFace)
        XCTAssertTrue(frame.candidates.isEmpty)
    }
    func testFreshnessUsesReceiptUptimeNotPTSOrCompletion() throws {
        var tracker = HeadSelectionTracker()
        let frame = try XCTUnwrap(tracker.process(metadata: metadata(1, 0), detections: [face()],
                                               finishedUptime: 100.8))
        XCTAssertTrue(frame.isFresh(nowUptime: 100.2))
        XCTAssertFalse(frame.isFresh(nowUptime: 100.8))
        XCTAssertFalse(frame.isFresh(nowUptime: 99.9))
    }
    func testFitHasLetterboxAndFlipsY() throws {
        let projector = HeadPreviewProjector(image: .init(width: 1280, height: 720),
            viewWidth: 1000, viewHeight: 1000, gravity: .aspectFit, mirrored: false)
        let topLeft = try XCTUnwrap(projector.project(.init(x: 0, y: 1)))
        XCTAssertEqual(topLeft.x, 0, accuracy: 1e-9)
        XCTAssertEqual(topLeft.y, 218.75, accuracy: 1e-9)
        XCTAssertNil(projector.unproject(.init(x: 500, y: 10)))
    }
    func testFillCropsHorizontallyInsteadOfStretching() throws {
        let projector = HeadPreviewProjector(image: .init(width: 1280, height: 720),
            viewWidth: 1000, viewHeight: 1000, gravity: .aspectFill, mirrored: false)
        let topLeft = try XCTUnwrap(projector.project(.init(x: 0, y: 1)))
        XCTAssertEqual(topLeft.x, -388.8888888889, accuracy: 1e-8)
        XCTAssertEqual(topLeft.y, 0, accuracy: 1e-8)
        let center = try XCTUnwrap(projector.project(.init(x: 0.5, y: 0.5)))
        XCTAssertEqual(center.x, 500, accuracy: 1e-9)
        XCTAssertEqual(center.y, 500, accuracy: 1e-9)
    }
    func testMirrorOnlyAffectsPresentationAndRoundTrips() throws {
        let source = HeadPoint2D(x: 0.2, y: 0.7)
        for gravity in [HeadPreviewGravity.aspectFit, .aspectFill] {
            for mirrored in [false, true] {
                let projector = HeadPreviewProjector(image: .init(width: 1280, height: 720),
                    viewWidth: 900, viewHeight: 600, gravity: gravity, mirrored: mirrored)
                let view = try XCTUnwrap(projector.project(source))
                let recovered = try XCTUnwrap(projector.unproject(view))
                XCTAssertEqual(recovered.x, source.x, accuracy: 1e-9)
                XCTAssertEqual(recovered.y, source.y, accuracy: 1e-9)
            }
        }
    }
    func testInvalidViewportNeverProducesNaN() {
        let projector = HeadPreviewProjector(image: .init(width: 0, height: 720),
            viewWidth: 1000, viewHeight: 1000, gravity: .aspectFill, mirrored: true)
        XCTAssertNil(projector.project(.init(x: 0.5, y: 0.5)))
    }
    func testSelectedHeadPointsStabilizeWithoutChangingTrackingStateOrRawCandidates() throws {
        var tracker=HeadSelectionTracker(),stabilizer=HeadPointStabilizer()
        var rawEnergy=0.0,filteredEnergy=0.0
        for n in 0..<80 {
            let noise=(n%2 == 0 ? 1.0:-1.0)*0.003
            let landmarks=HeadLandmarks2D(noseRegionCenter:.init(x:0.3+noise,y:0.4),
                leftEyeRegionCenter:.init(x:0.27+noise,y:0.44),rightEyeRegionCenter:.init(x:0.33+noise,y:0.44))
            let detection=HeadFaceDetection(boundingBox:.init(x:0.2+noise,y:0.3,width:0.2,height:0.2),confidence:0.9,landmarks:landmarks)
            let raw=try XCTUnwrap(feed(&tracker,UInt64(n+1),Double(n)/12+1,[detection]))
            let stable=stabilizer.process(raw)
            XCTAssertEqual(stable.metadata,raw.metadata);XCTAssertEqual(stable.candidates,raw.candidates)
            XCTAssertEqual(stable.selected?.trackID,raw.selected?.trackID)
            if n>=10 {
                rawEnergy += noise*noise
                filteredEnergy += pow(try XCTUnwrap(stable.selected?.faceCenterProxy.x)-0.3,2)
            }
        }
        XCTAssertLessThan(filteredEnergy,rawEnergy*0.4)
        let lost=try XCTUnwrap(feed(&tracker,81,8,[]))
        XCTAssertNil(stabilizer.process(lost).selected)
        let selected=try XCTUnwrap(feed(&tracker,82,8.1,[face(0.6)],select:.init(x:0.7,y:0.4)))
        XCTAssertEqual(try XCTUnwrap(stabilizer.process(selected).selected?.faceCenterProxy.x),0.7,accuracy:1e-9)
    }
}
