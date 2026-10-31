import XCTest
import SaberCore
@testable import CameraTracking

final class CameraHandAuthorityTests: XCTestCase {
    private func frame(_ n: Int) -> HandObservationFrame {
        .init(sessionID:"hand-authority",sourceID:"synthetic",sequence:UInt64(n),
              captureTime:10+Double(n)/60,callbackTime:10+Double(n)/60,
              imageSize:.init(width:640,height:480),quality:.singlePerson,hands:[])
    }
    private func body(_ n: Int, left: Double = 0.22, right: Double = 0.78,
                      hiddenWrist: HandSide? = nil, hiddenArms: Bool = false) -> HandObservationFrame {
        var f = frame(n)
        f.bodies = [HandSide.allCases.flatMap { side -> [BodyLandmark] in
            let x = side == .left ? left:right
            return [.init(name:side.rawValue+"Shoulder",point:.init(x:max(0,min(1,x+(side == .left ? -0.03:0.03))),y:0.82),confidence:hiddenArms ? 0:0.99),
                    .init(name:side.rawValue+"Elbow",point:.init(x:x,y:0.62),confidence:hiddenArms ? 0:0.99),
                    .init(name:side.rawValue+"Wrist",point:side == hiddenWrist ? nil:.init(x:x,y:0.464),confidence:side == hiddenWrist ? 0:0.99)]
        }]
        return f
    }
    private func hands(_ n: Int, left: Double = 0.22, right: Double = 0.78,
                       only: HandSide? = nil, duplicate: HandSide? = nil) -> HandObservationFrame {
        var f = frame(n); f.quality = .noPerson
        f.hands = HandSide.allCases.filter { only == nil || only == $0 }.map { side in
            ObservationFixtures.hand(side:side,centre:.init(x:side == .left ? left:right,y:0.5))
        }
        if let duplicate {
            let visible = f.hands.first { $0.chirality == duplicate }!
            var copy = visible; copy.index = visible.index == 0 ? 1:0
            copy.chirality = duplicate == .left ? .right:.left
            f.hands = n%2 == 0 ? [visible,copy]:[copy,visible]
        }
        return f
    }
    private func packet(_ tracking: inout CameraPositionTracking, _ n: Int) throws -> CameraPacket {
        try XCTUnwrap(tracking.packet(now:frame(n).captureTime,wallTime:0))
    }
    private func warm(_ tracking: inout CameraPositionTracking) throws -> CameraPacket {
        for n in 0...5 {
            XCTAssertTrue(tracking.ingest(body(n),arrival:frame(n).captureTime))
            XCTAssertTrue(tracking.ingestHands(hands(n),arrival:frame(n).captureTime))
        }
        return try packet(&tracking,5)
    }

    func testReliableGripIgnoresOccludedArmJumpsAndRemainsAtBarCentre() throws {
        var tracking = CameraPositionTracking(); let original = try warm(&tracking)
        for n in 6...35 {
            let b = body(n,left:n%2 == 0 ? 0.01:0.95,hiddenArms:true)
            XCTAssertTrue(tracking.ingest(b,arrival:b.captureTime))
            let before = try packet(&tracking,n)
            XCTAssertEqual(before.left?.position,original.left?.position)
            XCTAssertEqual(try XCTUnwrap(before.left?.age_ms),1000/60,accuracy:1e-6)
            XCTAssertTrue(tracking.ingestHands(hands(n),arrival:b.captureTime))
            let after = try packet(&tracking,n)
            let guide = try XCTUnwrap(tracking.gripGuides.first { $0.side == .left })
            let centre = (guide.gripStart+guide.gripEnd)*0.5
            XCTAssertEqual(try XCTUnwrap(after.left?.position[0]),centre.x,accuracy:1e-9)
            XCTAssertEqual(try XCTUnwrap(after.left?.position[1]),centre.y,accuracy:1e-9)
        }
    }

    func testDuplicateVisibleHandLeavesTheOtherBindingOnItsOwnArm() throws {
        for visible in HandSide.allCases {
            var tracking = CameraPositionTracking(); _ = try warm(&tracking)
            for n in 6...15 {
                let b = body(n)
                XCTAssertTrue(tracking.ingest(b,arrival:b.captureTime))
                XCTAssertTrue(tracking.ingestHands(hands(n,duplicate:visible),arrival:b.captureTime))
                let p = try packet(&tracking,n)
                XCTAssertEqual(try XCTUnwrap(p.left?.position[0]),0.22,accuracy:0.002)
                XCTAssertEqual(try XCTUnwrap(p.right?.position[0]),0.78,accuracy:0.002)
                XCTAssertEqual(p.left?.age_ms,0); XCTAssertEqual(p.right?.age_ms,0)
                XCTAssertEqual(tracking.gripGuides.map(\.side),[visible])
            }
        }
    }

    func testBothArmsCanSupportARealProjectedOverlapWithoutDroppingEitherHand() throws {
        var tracking = CameraPositionTracking(); _ = try warm(&tracking)
        for n in 6...15 {
            let b = body(n,left:0.5,right:0.5)
            XCTAssertTrue(tracking.ingest(b,arrival:b.captureTime))
            XCTAssertTrue(tracking.ingestHands(hands(n,left:0.5,right:0.5),arrival:b.captureTime))
            let p = try packet(&tracking,n)
            XCTAssertEqual(p.left?.age_ms,0); XCTAssertEqual(p.right?.age_ms,0)
            XCTAssertEqual(tracking.gripGuides.count,2)
        }
    }

    func testExplicitMissingHandImmediatelyUsesTheAlreadyArrivedBodyResult() throws {
        var tracking = CameraPositionTracking(); let original = try warm(&tracking)
        let b = body(6,left:0.4)
        XCTAssertTrue(tracking.ingest(b,arrival:b.captureTime))
        XCTAssertTrue(tracking.ingestHands(hands(6,only:.right),arrival:b.captureTime))
        let p = try packet(&tracking,6)
        XCTAssertGreaterThan(try XCTUnwrap(p.left?.position[0]),original.left!.position[0])
        XCTAssertEqual(p.left?.age_ms,0)
    }

    func testHiddenHandAndWristFollowTheirOwnLearnedForearm() throws {
        var tracking = CameraPositionTracking(); let original = try warm(&tracking)
        for n in 6...25 {
            let b = body(n,left:0.22+Double(n-5)*0.004,hiddenWrist:.left)
            XCTAssertTrue(tracking.ingest(b,arrival:b.captureTime))
            XCTAssertTrue(tracking.ingestHands(hands(n,duplicate:.right),arrival:b.captureTime))
            let p = try packet(&tracking,n)
            XCTAssertGreaterThan(try XCTUnwrap(p.left?.position[0]),original.left!.position[0])
            XCTAssertLessThan(try XCTUnwrap(p.left?.position[0]),0.4)
            XCTAssertEqual(p.left?.age_ms,0)
            XCTAssertEqual(try XCTUnwrap(p.right?.position[0]),0.78,accuracy:0.002)
        }
    }

    func testUnseenForearmWithoutAnyReferenceIsNotInvented() throws {
        var tracking = CameraPositionTracking()
        let b = body(0,hiddenWrist:.left)
        XCTAssertTrue(tracking.ingest(b,arrival:b.captureTime))
        XCTAssertTrue(tracking.ingestHands(hands(0,only:.right),arrival:b.captureTime))
        let p = try packet(&tracking,0)
        XCTAssertNil(p.left); XCTAssertNotNil(p.right)
    }
}
