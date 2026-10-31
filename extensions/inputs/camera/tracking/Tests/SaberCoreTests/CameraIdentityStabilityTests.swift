import XCTest
import CameraTracking
import SaberCore

final class CameraIdentityStabilityTests: XCTestCase {
    private func hands(_ n: Int, left: Double = 0.22, right: Double = 0.78,
                       reversedLabels: Bool = false, sameLabel: Bool = false,
                       missingWrist: Bool = false) -> HandObservationFrame {
        var l = ObservationFixtures.hand(side:.left,centre:.init(x:left,y:0.5))
        var r = ObservationFixtures.hand(side:.right,centre:.init(x:right,y:0.5))
        // Detection order/index is not a persistent hand identity.
        l.index = n%2; r.index = 1-l.index
        if reversedLabels { l.chirality = .right; r.chirality = .left }
        if sameLabel { r.chirality = .left }
        if missingWrist { l.joints.removeAll { $0.name == .wrist }; r.joints.removeAll { $0.name == .wrist } }
        return .init(sessionID:"identity-stability",sourceID:"synthetic",sequence:UInt64(n),
            captureTime:10+Double(n)/60,callbackTime:10+Double(n)/60,
            imageSize:.init(width:640,height:480),quality:.noPerson,
            hands:n%2 == 0 ? [l,r] : [r,l])
    }
    private func body(_ n: Int, left: Double = 0.22, right: Double = 0.78,
                      reversedLabels: Bool = false) -> HandObservationFrame {
        var frame = hands(n,left:left,right:right)
        frame.hands = []; frame.quality = .singlePerson
        frame.bodies = [[
            .init(name:"leftWrist",point:.init(x:reversedLabels ? right:left,y:0.464),confidence:0.99),
            .init(name:"rightWrist",point:.init(x:reversedLabels ? left:right,y:0.464),confidence:0.99)]]
        return frame
    }
    private func feed(_ tracking: inout CameraPositionTracking, _ frame: HandObservationFrame) throws -> CameraPacket {
        XCTAssertTrue(tracking.ingestHands(frame,arrival:frame.captureTime))
        return try XCTUnwrap(tracking.packet(now:frame.captureTime,wallTime:0))
    }

    func testTransientWrongChiralityCannotExchangeTwoStationaryHands() throws {
        for (duplicateLabel,missingWrist) in [(false,false),(true,false),(false,true),(true,true)] {
            var tracking = CameraPositionTracking()
            let original = try feed(&tracking,hands(0))
            for n in 1...12 {
                let wrong = (6...8).contains(n)
                let packet = try feed(&tracking,hands(n,reversedLabels:wrong && !duplicateLabel,
                    sameLabel:wrong && duplicateLabel,missingWrist:wrong && missingWrist))
                XCTAssertEqual(try XCTUnwrap(packet.left?.position[0]),original.left!.position[0],accuracy:1e-9)
                XCTAssertEqual(try XCTUnwrap(packet.right?.position[0]),original.right!.position[0],accuracy:1e-9)
                XCTAssertEqual(packet.left?.age_ms,0); XCTAssertEqual(packet.right?.age_ms,0)
                XCTAssertEqual(packet.left?.continuity,original.left?.continuity)
                XCTAssertEqual(packet.right?.continuity,original.right?.continuity)
            }
        }
    }

    func testCrossingHandsContinueThroughOverlapAndTemporaryLabelReversal() throws {
        var tracking = CameraPositionTracking()
        let original = try feed(&tracking,hands(0))
        for n in 1...60 {
            let left = 0.22+0.56*Double(n)/60, right = 1-left
            let packet = try feed(&tracking,hands(n,left:left,right:right,reversedLabels:(28...32).contains(n)))
            XCTAssertEqual(try XCTUnwrap(packet.left?.position[0]),left,accuracy:0.025,"left frame \(n)")
            XCTAssertEqual(try XCTUnwrap(packet.right?.position[0]),right,accuracy:0.025,"right frame \(n)")
            XCTAssertEqual(packet.left?.age_ms,0); XCTAssertEqual(packet.right?.age_ms,0)
            XCTAssertEqual(packet.left?.continuity,original.left?.continuity)
            XCTAssertEqual(packet.right?.continuity,original.right?.continuity)
        }
    }

    func testBodyFallbackCannotUndoHandIdentityWhenWristLabelsReverse() throws {
        var tracking = CameraPositionTracking()
        for n in 0...6 {
            let b = body(n)
            XCTAssertTrue(tracking.ingest(b,arrival:b.captureTime))
            _ = try feed(&tracking,hands(n))
        }
        let original = try XCTUnwrap(tracking.packet(now:10.1,wallTime:0))
        var missing = hands(7); missing.hands = []
        XCTAssertTrue(tracking.ingestHands(missing,arrival:missing.captureTime))
        for n in 7...12 {
            let b = body(n,left:0.22+Double(n-6)*0.01,reversedLabels:true)
            XCTAssertTrue(tracking.ingest(b,arrival:b.captureTime))
            let packet = try XCTUnwrap(tracking.packet(now:b.captureTime,wallTime:0))
            XCTAssertGreaterThan(try XCTUnwrap(packet.left?.position[0]),original.left!.position[0])
            XCTAssertLessThan(try XCTUnwrap(packet.left?.position[0]),0.4)
            XCTAssertEqual(try XCTUnwrap(packet.right?.position[0]),original.right!.position[0],accuracy:1e-9)
            XCTAssertEqual(packet.left?.age_ms,0); XCTAssertEqual(packet.right?.age_ms,0)
            XCTAssertEqual(packet.left?.continuity,original.left?.continuity)
            XCTAssertEqual(packet.right?.continuity,original.right?.continuity)
        }
    }

    func testPersistentCorrectLabelsRecoverAnInitiallyReversedBinding() throws {
        var tracking = CameraPositionTracking()
        _ = try feed(&tracking,hands(0,reversedLabels:true))
        var packet: CameraPacket?
        for n in 1...120 {
            packet = try feed(&tracking,hands(n))
            XCTAssertEqual(packet?.left?.age_ms,0); XCTAssertEqual(packet?.right?.age_ms,0)
        }
        XCTAssertEqual(try XCTUnwrap(packet?.left?.position[0]),0.22,accuracy:0.005)
        XCTAssertEqual(try XCTUnwrap(packet?.right?.position[0]),0.78,accuracy:0.005)
        let mapped = tracking.gamePacket(from:try XCTUnwrap(packet),now:12)
        XCTAssertGreaterThan(try XCTUnwrap(mapped.left?.position[0]),0)
        XCTAssertLessThan(try XCTUnwrap(mapped.right?.position[0]),0)
    }

    func testStableKnucklesKeepBindingWhenOnlyWristsJumpAcrossTheImage() throws {
        var tracking = CameraPositionTracking()
        let original = try feed(&tracking,hands(0))
        for n in 1...30 {
            var frame = hands(n)
            if (6...15).contains(n) {
                for i in frame.hands.indices {
                    let side = frame.hands[i].chirality!
                    let wrist = frame.hands[i].joints.firstIndex { $0.name == .wrist }!
                    frame.hands[i].joints[wrist].point!.x = side == .left ? 0.78 : 0.22
                }
            }
            let packet = try feed(&tracking,frame)
            XCTAssertEqual(try XCTUnwrap(packet.left?.position[0]),original.left!.position[0],accuracy:0.002,"frame \(n)")
            XCTAssertEqual(try XCTUnwrap(packet.right?.position[0]),original.right!.position[0],accuracy:0.002,"frame \(n)")
            XCTAssertEqual(packet.left?.age_ms,0); XCTAssertEqual(packet.right?.age_ms,0)
        }
    }

    func testFreshHandMotionDoesNotWaitForBodyAssistToCatchUp() throws {
        var tracking = CameraPositionTracking(), maximumLag = 0.0
        for n in 0...30 {
            let coarse = body(n)
            _ = tracking.ingest(coarse,arrival:coarse.captureTime)
            let x = 0.22+Double(n)*0.01
            let packet = try feed(&tracking,hands(n,left:x))
            maximumLag = max(maximumLag,abs(try XCTUnwrap(packet.left?.position[0])-x)/0.6)
            XCTAssertEqual(packet.left?.age_ms,0)
        }
        XCTAssertLessThan(maximumLag,0.025)
    }
}
