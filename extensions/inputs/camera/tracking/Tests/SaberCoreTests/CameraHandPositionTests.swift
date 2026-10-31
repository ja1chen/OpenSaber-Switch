import XCTest
import SaberCore
@testable import CameraTracking

final class CameraHandPositionTests: XCTestCase {
    private func body(_ n: Int, x: Double = 0.2, confidence: Double = 0.9) -> HandObservationFrame {
        let time = 10 + Double(n)/30
        var frame = HandObservationFrame(sessionID: "multi-point", sourceID: "synthetic", sequence: UInt64(n),
            captureTime: time, callbackTime: time, imageSize: .init(width: 640, height: 480), quality: .singlePerson, hands: [])
        frame.bodies = [[.init(name: "leftWrist", point: .init(x: x, y: 0.6), confidence: confidence),
                         .init(name: "rightWrist", point: .init(x: 0.95, y: 0.6), confidence: 0.9)]]
        return frame
    }
    private func hands(_ n: Int, x: Double = 0.2, missing: Set<HandJoint> = []) -> HandObservationFrame {
        var frame = body(n); frame.bodies = []; frame.quality = .noPerson
        var joints = [Landmark2D(.wrist, .init(x: x, y: 0.6), 0.9)]
        joints += HandJoint.mcps.enumerated().map { rank, name in
            Landmark2D(name, .init(x: x-0.02+Double(rank)*0.02, y: 0.68), 0.9)
        }
        frame.hands = [.init(index: 0, chirality: .left, joints: joints.filter { !missing.contains($0.name) })]
        return frame
    }
    private func warm(_ tracker: inout CameraPositionTracking, bodyWrist: Bool = true) -> CameraPacket {
        for n in 0...5 {
            let b = body(n, confidence: bodyWrist ? 0.9 : 0)
            XCTAssertTrue(tracker.ingest(b, arrival: b.captureTime+0.01))
            let h = hands(n)
            XCTAssertTrue(tracker.ingestHands(h, arrival: h.captureTime+0.02))
        }
        return tracker.packet(now: body(5).captureTime+0.02, wallTime: 0)!
    }
    private func warm(_ estimator: inout HandPositionEstimator) {
        for n in 0...5 { _ = estimator.measure(hands(n)) }
    }

    func testDifferentBodyAndHandWristOriginsDoNotMakeAStationaryGripOscillate() throws {
        var tracker = CameraPositionTracking()
        for n in 0...5 {
            let b = body(n,x:0.1), h = hands(n,x:0.2)
            _ = tracker.ingest(b,arrival:b.captureTime)
            _ = tracker.ingestHands(h,arrival:h.captureTime)
        }
        let original = try XCTUnwrap(tracker.packet(now:body(5).captureTime,wallTime:0)?.left)
        for n in 6...20 {
            let b = body(n,x:0.1), h = hands(n,x:0.2)
            _ = tracker.ingest(b,arrival:b.captureTime)
            let bodyPoint = try XCTUnwrap(tracker.packet(now:b.captureTime,wallTime:0)?.left)
            XCTAssertEqual(bodyPoint.position[0],original.position[0],accuracy:0.002,"body frame \(n)")
            XCTAssertEqual(bodyPoint.age_ms,1000/30,accuracy:1e-6)
            _ = tracker.ingestHands(h,arrival:h.captureTime)
            let handPoint = try XCTUnwrap(tracker.packet(now:h.captureTime,wallTime:0)?.left)
            XCTAssertEqual(handPoint.position[0],original.position[0],accuracy:0.002,"hand frame \(n)")
            XCTAssertEqual(handPoint.age_ms,0)
        }
        // Explicit hand loss releases the aligned body origin immediately.
        var missing = hands(21); missing.hands = []
        XCTAssertTrue(tracker.ingestHands(missing,arrival:missing.captureTime))
        let moving = body(21,x:0.13)
        _ = tracker.ingest(moving,arrival:moving.captureTime)
        XCTAssertGreaterThan(try XCTUnwrap(tracker.packet(now:moving.captureTime,wallTime:0)?.left?.position[0]),original.position[0])
    }

    func testNoisyBodyFramesBetweenStableHandResultsCannotPullTheGripAcrossTheImage() throws {
        var tracker = CameraPositionTracking(); let original = warm(&tracker)
        for n in 6...25 {
            let b = body(n,x:n%2 == 0 ? 0.04:0.4), h = hands(n)
            _ = tracker.ingest(b,arrival:b.captureTime)
            let provisional = try XCTUnwrap(tracker.packet(now:b.captureTime,wallTime:0)?.left)
            XCTAssertEqual(provisional.position[0],original.left!.position[0],accuracy:1e-9,"body frame \(n)")
            XCTAssertEqual(provisional.age_ms,1000/30,accuracy:1e-6)
            _ = tracker.ingestHands(h,arrival:h.captureTime)
            let refined = try XCTUnwrap(tracker.packet(now:h.captureTime,wallTime:0)?.left)
            XCTAssertEqual(refined.position[0],original.left!.position[0],accuracy:0.002)
        }
    }

    func testBodyTakesOverOnExplicitHandLossOrExistingSampleExpiry() throws {
        for explicitMiss in [false,true] {
            var tracker = CameraPositionTracking(); let original = warm(&tracker)
            if explicitMiss {
                var h = hands(6); h.hands = []
                _ = tracker.ingestHands(h,arrival:h.captureTime)
            }
            var previous = try XCTUnwrap(original.left?.position[0])
            for n in 6...35 {
                let b = body(n,x:0.26+Double(n-6)*0.01)
                _ = tracker.ingest(b,arrival:b.captureTime)
                let value = try XCTUnwrap(tracker.packet(now:b.captureTime,wallTime:0)?.left)
                let handAge = b.captureTime-body(5).captureTime
                if !explicitMiss && handAge <= 0.35 {
                    XCTAssertEqual(value.position[0],previous,accuracy:1e-9)
                    XCTAssertEqual(value.age_ms,handAge*1000,accuracy:1e-6)
                } else {
                    XCTAssertGreaterThan(value.position[0],previous,"frame \(n), explicit miss: \(explicitMiss)")
                    XCTAssertEqual(value.age_ms,0)
                }
                if explicitMiss && n == 6 { XCTAssertGreaterThan(value.position[0],0.24) }
                previous = value.position[0]
            }
            XCTAssertEqual(previous,0.56,accuracy:0.015)
        }
    }

    func testThreeKnucklesRecoverTheSameGripWhenWristAndOneMCPDisappear() throws {
        for missingMCP in HandJoint.mcps {
            var estimator = HandPositionEstimator(); warm(&estimator)
            let value = try XCTUnwrap(estimator.measure(hands(6, x: 0.24, missing: [.wrist, missingMCP]))[.left])
            XCTAssertEqual(value.point.x/(4.0/3), 0.25, accuracy: 1e-6)
            XCTAssertEqual(value.point.y, 0.6521, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(value.confidence, 0.45)
        }
    }

    func testRotatedAndScaledKnucklesTransportTheGripWithoutCentroidShift() throws {
        var estimator = HandPositionEstimator(); warm(&estimator)
        var f = hands(6, missing: [.wrist, .indexMCP])
        let angle = 0.3, scale = 1.1, aspect = f.imageSize.aspect
        f.hands[0].joints = f.hands[0].joints.map { joint in
            let point = joint.point!, x = (point.x-0.2)*aspect, y = point.y-0.6
            return .init(joint.name, .init(x: 0.23+(x*cos(angle)-y*sin(angle))*scale/aspect,
                                         y: 0.6+(x*sin(angle)+y*cos(angle))*scale), joint.confidence)
        }
        let value = try XCTUnwrap(estimator.measure(f)[.left])
        let x = 0.01*aspect, y = 0.0521
        XCTAssertEqual(value.point.x/aspect, 0.23+(x*cos(angle)-y*sin(angle))*scale/aspect, accuracy: 1e-6)
        XCTAssertEqual(value.point.y, 0.6+(x*sin(angle)+y*cos(angle))*scale, accuracy: 1e-6)
    }

    func testFingertipMotionDoesNotMoveKnuckleGrip() throws {
        var estimator = HandPositionEstimator(); warm(&estimator)
        var f = hands(6)
        f.hands[0].joints += [.init(.indexTip, .init(x: 0.8, y: 0.1), 0.99),
                              .init(.littleTip, .init(x: 0.1, y: 0.9), 0.99)]
        let value = try XCTUnwrap(estimator.measure(f)[.left])
        XCTAssertEqual(value.point.x/f.imageSize.aspect, 0.21, accuracy: 1e-6)
        XCTAssertEqual(value.point.y, 0.6521, accuracy: 1e-6)
    }

    func testOneKnuckleOrUncalibratedGeometryCannotFabricateAGrip() {
        var estimator = HandPositionEstimator()
        for n in 0...6 { XCTAssertNil(estimator.measure(hands(n, missing: [.wrist]))[.left]) }
        warm(&estimator)
        XCTAssertNil(estimator.measure(hands(6, missing: [.wrist, .indexMCP, .middleMCP, .littleMCP]))[.left])
        XCTAssertNil(estimator.measure(hands(25, missing: [.wrist]))[.left])
    }

    func testHandInferenceUpdatesWithoutNewBodyFramesAndNeverAddsDirection() throws {
        var tracker = CameraPositionTracking()
        let original = warm(&tracker, bodyWrist: false)
        let h = hands(6, x: 0.24, missing: [.wrist, .indexMCP])
        XCTAssertTrue(tracker.ingestHands(h, arrival: h.captureTime+0.02))
        let packet = try XCTUnwrap(tracker.packet(now: h.captureTime+0.02, wallTime: 0))
        let left = try XCTUnwrap(packet.left)
        XCTAssertTrue(left.eligible); XCTAssertNil(left.direction)
        XCTAssertGreaterThan(left.position[0], original.left!.position[0])
        XCTAssertEqual(left.age_ms, 20, accuracy: 1e-6)
        XCTAssertEqual(packet.state_time, h.captureTime)
        XCTAssertEqual(left.continuity, original.left?.continuity)
    }

    func testBodyDropoutDoesNotRevokeIndependentlyObservedHand() throws {
        var tracker = CameraPositionTracking(); _ = warm(&tracker)
        var b = body(6); b.bodies = []; b.quality = .noPerson
        XCTAssertTrue(tracker.ingest(b, arrival: b.captureTime+0.02))
        let held = try XCTUnwrap(tracker.packet(now: b.captureTime+0.02, wallTime: 0)?.left)
        XCTAssertTrue(held.eligible)
        let h = hands(6, x: 0.23)
        XCTAssertTrue(tracker.ingestHands(h, arrival: h.captureTime+0.02))
        XCTAssertTrue(tracker.packet(now: h.captureTime+0.02, wallTime: 0)!.left!.eligible)
    }

    func testTwoKnucklesWithoutWristContinueThroughAssociationAndPublishNoBladeAngle() throws {
        var tracker = CameraPositionTracking(); let original = warm(&tracker, bodyWrist:false)
        let h = hands(6,x:0.24,missing:[.wrist,.indexMCP,.littleMCP])
        XCTAssertTrue(tracker.ingestHands(h,arrival:h.captureTime+0.02))
        let packet = try XCTUnwrap(tracker.packet(now:h.captureTime+0.02,wallTime:0))
        XCTAssertTrue(try XCTUnwrap(packet.left).eligible)
        XCTAssertNil(packet.left?.direction)
        XCTAssertEqual(packet.left?.continuity,original.left?.continuity)
        XCTAssertEqual(tracker.gripGuides.first?.observedJointCount,2)
        XCTAssertGreaterThan(packet.left!.position[0],original.left!.position[0])
    }

    func testBodyFallbackKeepsUpdatingWithTheLearnedOffsetAfterHalfASecond() throws {
        var tracker = CameraPositionTracking(); let original = warm(&tracker)
        var missing = hands(6); missing.hands = []
        _ = tracker.ingestHands(missing,arrival:missing.captureTime)
        for n in 6...19 {
            let b = body(n); _ = tracker.ingest(b,arrival:b.captureTime)
            let value = try XCTUnwrap(tracker.packet(now:b.captureTime,wallTime:0)?.left)
            XCTAssertTrue(value.eligible)
            XCTAssertEqual(value.position[0],original.left!.position[0],accuracy:1e-8)
            XCTAssertEqual(value.position[1],original.left!.position[1],accuracy:1e-8)
        }
        let expired = body(22); _ = tracker.ingest(expired,arrival:expired.captureTime)
        let held = try XCTUnwrap(tracker.packet(now:expired.captureTime,wallTime:0)?.left)
        XCTAssertTrue(held.eligible)
        XCTAssertEqual(held.position[1],original.left!.position[1],accuracy:1e-8)
        XCTAssertNotEqual(held.position[1],0.6) // no silent switch to the wrist
    }

    func testSameFrameHandResultCorrectsTheOlderBodyGripOffsetWithoutWaitingForAnotherFrame() throws {
        var tracker = CameraPositionTracking(); let original = warm(&tracker)
        for n in 6...10 {
            let b = body(n); _ = tracker.ingest(b,arrival:b.captureTime)
        }
        for n in 11...14 {
            let b = body(n); _ = tracker.ingest(b,arrival:b.captureTime)
            var h = hands(n)
            let aspect = h.imageSize.aspect, angle = 0.5
            h.hands[0].joints = h.hands[0].joints.map { joint in
                let x = (joint.point!.x-0.2)*aspect, y = joint.point!.y-0.6
                return .init(joint.name,.init(x:0.2+(x*cos(angle)-y*sin(angle))/aspect,
                                             y:0.6+x*sin(angle)+y*cos(angle)),joint.confidence)
            }
            _ = tracker.ingestHands(h,arrival:h.captureTime)
        }
        let guide = try XCTUnwrap(tracker.gripGuides.first)
        let expected = (guide.gripStart+guide.gripEnd)*0.5
        let value = try XCTUnwrap(tracker.packet(now:body(14).captureTime,wallTime:0)?.left)
        XCTAssertTrue(value.eligible)
        XCTAssertLessThan(abs(value.position[0]-expected.x),abs(original.left!.position[0]-expected.x))
        XCTAssertLessThan(abs(value.position[1]-expected.y),abs(original.left!.position[1]-expected.y))
        XCTAssertEqual(value.continuity,original.left?.continuity)
        XCTAssertNil(value.direction)
    }

    func testHandDropoutOrStalledInferenceDoesNotBlockBodyFallback() throws {
        var tracker = CameraPositionTracking(); _ = warm(&tracker)
        var h = hands(6); h.hands = []
        XCTAssertTrue(tracker.ingestHands(h, arrival: h.captureTime+0.01))
        let b = body(6, x: 0.23)
        XCTAssertTrue(tracker.ingest(b, arrival: b.captureTime+0.02))
        let value = try XCTUnwrap(tracker.packet(now: b.captureTime+0.02, wallTime: 0)?.left)
        XCTAssertTrue(value.eligible); XCTAssertGreaterThan(value.position[0], 0.2)
        // No further hand callbacks: body positions still advance.
        for n in 7...15 {
            let b = body(n, x: 0.23+Double(n-6)*0.01)
            XCTAssertTrue(tracker.ingest(b, arrival: b.captureTime+0.02))
            XCTAssertTrue(tracker.packet(now: b.captureTime+0.02, wallTime: 0)!.left!.eligible)
        }
    }

    func testDelayedResultsCannotRewindPositionOrRefreshObservationAge() throws {
        var tracker = CameraPositionTracking(); _ = warm(&tracker)
        let h = hands(8, x: 0.24)
        XCTAssertTrue(tracker.ingestHands(h, arrival: h.captureTime+0.02))
        let original = try XCTUnwrap(tracker.packet(now: h.captureTime+0.02, wallTime: 0)?.left)
        let b = body(7, x: 0.1)
        XCTAssertTrue(tracker.ingest(b, arrival: h.captureTime+0.03))
        XCTAssertFalse(tracker.ingestHands(hands(7), arrival: h.captureTime+0.03))
        let value = try XCTUnwrap(tracker.packet(now: h.captureTime+0.04, wallTime: 0)?.left)
        XCTAssertEqual(value.position, original.position)
        XCTAssertEqual(value.age_ms, 40, accuracy: 1e-6)
    }

    func testForeignSessionIsRejectedButBystandersDoNotDiscardHandCalibration() throws {
        var tracker=CameraPositionTracking();let original=warm(&tracker)
        var h=hands(6);h.sessionID="other"
        XCTAssertFalse(tracker.ingestHands(h,arrival:h.captureTime))
        var b=body(6);b.quality = .multiplePeople;b.bodies.append(b.bodies[0])
        XCTAssertTrue(tracker.ingest(b,arrival:b.captureTime))
        h=hands(6,missing:[.wrist])
        XCTAssertTrue(tracker.ingestHands(h,arrival:h.captureTime))
        let point=try XCTUnwrap(tracker.packet(now:h.captureTime,wallTime:0)?.left)
        XCTAssertEqual(point.continuity,original.left?.continuity)
        XCTAssertEqual(point.position[1],original.left!.position[1],accuracy:1e-8)
    }

    func testMissingBothSourcesDoesNotRefreshOrInventMeasurements() throws {
        var tracker = CameraPositionTracking(); let original = warm(&tracker)
        for n in 6...15 {
            var h = hands(n); h.hands = []
            var b = body(n); b.bodies = []; b.quality = .noPerson
            XCTAssertTrue(tracker.ingest(b, arrival: b.captureTime+0.01))
            XCTAssertTrue(tracker.ingestHands(h, arrival: h.captureTime+0.02))
            let value = tracker.packet(now: h.captureTime+0.02, wallTime: 0)?.left
            if let value {
                XCTAssertEqual(value.position, original.left?.position)
                XCTAssertEqual(value.eligible,value.age_ms <= 250)
                XCTAssertEqual(value.age_ms, (Double(n-5)/30+0.02)*1000, accuracy: 1e-6)
            }
        }
        XCTAssertNil(tracker.packet(now: body(16).captureTime+0.02, wallTime: 0)?.left)
    }

    func testContinuousFastSwingUpdatesEveryFrameWithoutSpeedOrDirectionGates() throws {
        var tracker=CameraPositionTracking()
        for n in 0...5 { let b=body(n,x:0.1);_=tracker.ingest(b,arrival:b.captureTime) }
        let original=try XCTUnwrap(tracker.packet(now:body(5).captureTime,wallTime:0)?.left)
        var previous=original.position[0]
        for (n,x) in [(6,0.28),(7,0.46),(8,0.64)] {
            let b=body(n,x:x);_=tracker.ingest(b,arrival:b.captureTime)
            let point=try XCTUnwrap(tracker.packet(now:b.captureTime,wallTime:0)?.left)
            XCTAssertGreaterThan(point.position[0],previous)
            XCTAssertLessThanOrEqual(point.position[0],x)
            XCTAssertEqual(point.age_ms,0)
            XCTAssertEqual(point.continuity,original.continuity)
            previous=point.position[0]
        }
    }

    func testSameImageHandRefinementIsNotRejectedByPositionDisagreement() throws {
        var tracker=CameraPositionTracking();let original=warm(&tracker)
        let b=body(7,x:0.38);_=tracker.ingest(b,arrival:b.captureTime)
        let before=try XCTUnwrap(tracker.packet(now:b.captureTime,wallTime:0)?.left)
        let h=hands(7,x:0.6);_=tracker.ingestHands(h,arrival:h.captureTime)
        let after=try XCTUnwrap(tracker.packet(now:h.captureTime,wallTime:0)?.left)
        XCTAssertGreaterThan(after.position[0],before.position[0])
        XCTAssertGreaterThan(after.position[0],original.left!.position[0])
        XCTAssertEqual(after.age_ms,0)
    }

    func testReacquiredHandIdentityClearsSweepEvenWithSameFrameBodyCorroboration() throws {
        var tracker = CameraPositionTracking(); let original = warm(&tracker)
        for n in 6...23 {
            var h = hands(n); h.hands = []
            _ = tracker.ingestHands(h, arrival: h.captureTime)
            let b = body(n); _ = tracker.ingest(b, arrival: b.captureTime)
        }
        for n in 24...28 {
            let b = body(n); _ = tracker.ingest(b, arrival: b.captureTime)
            let h = hands(n); _ = tracker.ingestHands(h, arrival: h.captureTime)
        }
        let value = try XCTUnwrap(tracker.packet(now: body(28).captureTime, wallTime: 0)?.left)
        XCTAssertTrue(value.eligible)
        XCTAssertNotEqual(value.continuity, original.left?.continuity)
    }

    private func pair(_ n: Int, left: Double, right: Double, missing: Set<HandJoint> = []) -> HandObservationFrame {
        var f = hands(n, x: left, missing: missing)
        var r = hands(n, x: right, missing: missing).hands[0]
        r.index = 1; r.chirality = .right; f.hands.append(r)
        return f
    }
    private func feedPair(_ tracker: inout CameraPositionTracking, _ n: Int, left: Double, right: Double,
                          coincidentBody: Bool = false, missing: Set<HandJoint> = []) -> CameraPacket {
        var b = body(n, x: coincidentBody ? 0.5 : left)
        b.bodies[0][1].point = .init(x: coincidentBody ? 0.5 : right, y: 0.6)
        _ = tracker.ingest(b, arrival: b.captureTime+0.01)
        let h = pair(n, left: left, right: right, missing: missing)
        _ = tracker.ingestHands(h, arrival: h.captureTime+0.02)
        return tracker.packet(now: h.captureTime+0.02, wallTime: 0)!
    }

    func testIdentifiedHandsCanApproachAndRemainCloseWithoutReacquisition() throws {
        var tracker = CameraPositionTracking()
        for n in 0...5 { _ = feedPair(&tracker, n, left: 0.4, right: 0.6) }
        let initial = try XCTUnwrap(tracker.packet(now: body(5).captureTime+0.02, wallTime: 0))
        for n in 6...15 {
            let offset = min(0.09, Double(n-5)*0.015)
            let p = feedPair(&tracker, n, left: 0.4+offset, right: 0.6-offset)
            XCTAssertTrue(p.left?.eligible ?? false); XCTAssertTrue(p.right?.eligible ?? false)
            XCTAssertEqual(p.left?.continuity, initial.left?.continuity)
            XCTAssertEqual(p.right?.continuity, initial.right?.continuity)
            XCTAssertEqual(try XCTUnwrap(p.left?.age_ms),20,accuracy:1e-6)
            XCTAssertEqual(try XCTUnwrap(p.right?.age_ms),20,accuracy:1e-6)
            XCTAssertLessThan(try XCTUnwrap(p.left?.position[0]),try XCTUnwrap(p.right?.position[0]))
        }
        // Close assignment scores are diagnostic; established hands still get
        // a fresh position immediately, including when they stop near each other.
        XCTAssertEqual(tracker.bodyCoincidentFrames, 0)
    }

    func testCoincidentBodyEstimateCannotEraseTwoDistinctHands() throws {
        var tracker = CameraPositionTracking()
        for n in 0...5 { _ = feedPair(&tracker, n, left: 0.49, right: 0.51) }
        let original = tracker.packet(now: body(5).captureTime+0.02, wallTime: 0)!
        for n in 6...10 {
            let p = feedPair(&tracker, n, left: 0.49, right: 0.51, coincidentBody: true)
            XCTAssertTrue(p.left?.eligible ?? false); XCTAssertTrue(p.right?.eligible ?? false)
            XCTAssertEqual(p.left?.continuity, original.left?.continuity)
            XCTAssertEqual(p.right?.continuity, original.right?.continuity)
        }
        XCTAssertEqual(tracker.bodyCoincidentFrames, 5)
    }

    func testLabelledHandsMayTouchAndSeparateWithoutAConfirmationPause() throws {
        var tracker=CameraPositionTracking()
        for n in 0...5 { _=feedPair(&tracker,n,left:0.49,right:0.51) }
        let original=tracker.packet(now:body(5).captureTime+0.02,wallTime:0)!
        let overlap=feedPair(&tracker,6,left:0.5,right:0.5,coincidentBody:true)
        XCTAssertEqual(try XCTUnwrap(overlap.left).age_ms,20,accuracy:1e-6)
        XCTAssertEqual(try XCTUnwrap(overlap.right).age_ms,20,accuracy:1e-6)
        let recovered=feedPair(&tracker,7,left:0.49,right:0.51,coincidentBody:true,missing:[.wrist])
        XCTAssertEqual(recovered.left?.continuity,original.left?.continuity)
        XCTAssertEqual(recovered.right?.continuity,original.right?.continuity)
        XCTAssertEqual(try XCTUnwrap(recovered.left).age_ms,20,accuracy:1e-6)
    }

    func testCloseHandsWithUnknownIdentityCannotAcquireByArrayOrder() {
        var estimator = HandPositionEstimator()
        for n in 0...10 {
            var h = pair(n, left: 0.49, right: 0.51)
            h.hands[0].chirality = nil; h.hands[1].chirality = nil
            XCTAssertTrue(estimator.measure(h).isEmpty)
        }
    }

    func testVisualModeAssociationRetainsItsConservativeOverlapPolicy() {
        var association = HandAssociation()
        let h = pair(0, left: 0.49, right: 0.51)
        XCTAssertTrue(association.associate(h, time:h.captureTime).isEmpty)
        XCTAssertTrue(association.ambiguous)
    }

    func testDistinctBodyWristsInsideOldProximityThresholdStillUpdate() {
        var tracker = CameraPositionTracking()
        for n in 0...8 {
            var b = body(n, x: 0.49); b.bodies[0][1].point = .init(x: 0.51, y: 0.6)
            _ = tracker.ingest(b, arrival:b.captureTime)
        }
        let p = tracker.packet(now:body(8).captureTime, wallTime:0)!
        XCTAssertTrue(p.left?.eligible ?? false); XCTAssertTrue(p.right?.eligible ?? false)
    }
    func testHandCanStartAndContinueWhenBodyInferenceNeverReturns() throws {
        var tracker=CameraPositionTracking()
        for n in 0...45 {
            let h=hands(n,x:0.3+0.1*sin(Double(n)/5))
            XCTAssertTrue(tracker.ingestHands(h,arrival:h.captureTime+0.02))
            let point=try XCTUnwrap(tracker.packet(now:h.captureTime+0.02,wallTime:0)?.left)
            XCTAssertEqual(point.age_ms,20,accuracy:1e-6)
            XCTAssertNil(point.direction)
        }
    }

    func testVisibleWristContinuesWhenTheKnuckleFitIsUnavailable() throws {
        var tracker=CameraPositionTracking();let original=warm(&tracker)
        for n in 6...50 {
            let h=hands(n,x:0.3,missing:Set(HandJoint.mcps))
            XCTAssertTrue(tracker.ingestHands(h,arrival:h.captureTime+0.02))
            let point=try XCTUnwrap(tracker.packet(now:h.captureTime+0.02,wallTime:0)?.left)
            XCTAssertGreaterThan(point.position[0],original.left!.position[0])
            XCTAssertEqual(point.position[1],original.left!.position[1],accuracy:1e-8)
            XCTAssertEqual(point.age_ms,20,accuracy:1e-6)
            XCTAssertTrue(tracker.gripGuides.isEmpty)
        }
    }

    func testFirstClassifiedHandIsNotBlockedByADistantBodyEstimate() throws {
        var tracker=CameraPositionTracking()
        let b=body(0,x:0.85);_=tracker.ingest(b,arrival:b.captureTime)
        let h=hands(0,x:0.15);XCTAssertTrue(tracker.ingestHands(h,arrival:h.captureTime))
        let point=try XCTUnwrap(tracker.packet(now:h.captureTime,wallTime:0)?.left)
        XCTAssertEqual(point.position[0],0.16,accuracy:1e-6)
        XCTAssertEqual(point.age_ms,0)
        XCTAssertFalse(tracker.gripGuides.isEmpty)
    }

    func testSlowerHandGeometryCalibratesNewBodyPositionsWithoutRewindingTime() throws {
        var tracker=CameraPositionTracking()
        let newerBody=body(4)
        XCTAssertTrue(tracker.ingest(newerBody,arrival:newerBody.captureTime+0.01))
        let previous=try XCTUnwrap(tracker.packet(now:newerBody.captureTime+0.01,wallTime:0)?.left)
        let olderHand=hands(0)
        XCTAssertTrue(tracker.ingestHands(olderHand,arrival:newerBody.captureTime+0.02))
        let held=try XCTUnwrap(tracker.packet(now:newerBody.captureTime+0.02,wallTime:0)?.left)
        XCTAssertEqual(held.position,previous.position)
        XCTAssertEqual(held.age_ms,20,accuracy:1e-6)
        let next=body(5,x:0.3)
        XCTAssertTrue(tracker.ingest(next,arrival:next.captureTime+0.01))
        let updated=try XCTUnwrap(tracker.packet(now:next.captureTime+0.01,wallTime:0)?.left)
        XCTAssertEqual(updated.position[0],0.31,accuracy:1e-6)
        XCTAssertEqual(updated.position[1],0.6521,accuracy:1e-6)
        XCTAssertEqual(updated.age_ms,10,accuracy:1e-6)
    }

}
