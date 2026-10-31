import XCTest
@testable import CameraTracking

final class CameraGameMappingTests: XCTestCase {
    private func packet(_ sequence: UInt64 = 1, height: Double = 0.12, aspect: Double = 0.75,
                        wrist: Double = 1.5) -> CameraPacket {
        var packet = CameraPacket(version: 3, mode: "position", session: "mapping", sequence: sequence,
                                  sent_at: 10, state_time: 10)
        packet.body_space = .init(aspect: aspect, epoch: 1, head_height: height, age_ms: 20, continuity: "face")
        packet.head = .init(position: [0.5+height*0.25/aspect,0.5+height*1.5], age_ms: 20)
        packet.left = .init(position: [0.5+height*(0.25+wrist)/aspect,0.5-height*0.5], direction: nil,
                            age_ms: 20, eligible: true, continuity: "left")
        return packet
    }
    func testDistanceAndAspectCompensationAreCompletedBeforeTransmission() throws {
        for aspect in [9.0/16,0.75,4.0/3,16.0/9] {
            var mapping = CameraGameMapping()
            for (index,height) in [0.12,0.06,0.15].enumerated() {
                let value = mapping.map(packet(UInt64(index+1),height:height,aspect:aspect),now:10+Double(index)/60)
                XCTAssertEqual(value.version,4)
                XCTAssertNil(value.body_space)
                XCTAssertEqual(try XCTUnwrap(value.left?.position[0]),-0.3,accuracy:1e-9)
                XCTAssertEqual(try XCTUnwrap(value.left?.position[1]),0.865,accuracy:1e-9)
                XCTAssertEqual(try XCTUnwrap(value.head?.position[0]),0,accuracy:1e-9)
                XCTAssertEqual(try XCTUnwrap(value.head?.position[1]),0,accuracy:1e-9)
            }
        }
    }
    func testReferenceDoesNotAssumeHandSpacingOrRecenterWhenOnlyHeadMoves() throws {
        var mapping = CameraGameMapping()
        let first = mapping.map(packet(wrist:0.3),now:10)
        XCTAssertEqual(try XCTUnwrap(first.left?.position[0]),-0.06,accuracy:1e-9)
        let crossed = mapping.map(packet(2,wrist:-0.8),now:10.01)
        XCTAssertEqual(try XCTUnwrap(crossed.left?.position[0]),0.16,accuracy:1e-9)
        var moved = packet(3,wrist:-0.8); moved.head?.position[0] -= 0.05
        let value = mapping.map(moved,now:10.02)
        XCTAssertGreaterThan(try XCTUnwrap(value.head?.position[0]),0)
        XCTAssertEqual(value.left?.position,crossed.left?.position)
        XCTAssertEqual(value.game_space?.epoch,first.game_space?.epoch)
    }
    func testMissingFaceKeepsScaleButGeometryAndSessionChangesUseImmediateImageFallback() throws {
        var mapping = CameraGameMapping()
        let first = mapping.map(packet(),now:10)
        var absent = packet(2); absent.head = nil
        absent.body_space?.head_height = nil; absent.body_space?.age_ms = nil; absent.body_space?.continuity = nil
        let held = mapping.map(absent,now:10.02)
        XCTAssertEqual(held.left?.position,first.left?.position)
        XCTAssertNil(held.head)
        absent.body_space?.epoch = 2
        let fallback = mapping.map(absent,now:10.03)
        XCTAssertGreaterThan(try XCTUnwrap(fallback.game_space?.epoch),try XCTUnwrap(first.game_space?.epoch))
        XCTAssertEqual(try XCTUnwrap(fallback.left?.position[0]),(0.5-absent.left!.position[0])*2.2,accuracy:1e-9)
        XCTAssertEqual(try XCTUnwrap(fallback.left?.position[1]),absent.left!.position[1]*2-0.185,accuracy:1e-9)
        var recovered = packet(3); recovered.body_space?.epoch = 2
        let calibrated = mapping.map(recovered,now:10.04)
        XCTAssertEqual(calibrated.left?.position,first.left?.position)
        XCTAssertGreaterThan(try XCTUnwrap(calibrated.game_space?.epoch),try XCTUnwrap(fallback.game_space?.epoch))
        absent.session = "replacement"
        XCTAssertEqual(mapping.map(absent,now:10.05).left?.position,fallback.left?.position)
    }
    func testHeadFollowRunsOnSenderAndDoesNotSmoothHandsOrRefreshAges() throws {
        var mapping = CameraGameMapping()
        _ = mapping.map(packet(),now:10)
        var moved = packet(2,wrist:-1.5)
        moved.head?.position[0] -= 0.3
        var previous = 0.0
        for i in 1...90 {
            let result = mapping.map(moved,now:10+Double(i)/60)
            let x = try XCTUnwrap(result.head?.position[0])
            XCTAssertGreaterThanOrEqual(x,previous)
            XCTAssertLessThanOrEqual(x-previous,2.0/60+1e-9)
            XCTAssertEqual(try XCTUnwrap(result.left?.position[0]),0.3,accuracy:1e-9)
            XCTAssertEqual(result.head?.age_ms,20)
            XCTAssertEqual(result.left?.age_ms,20)
            previous = x
        }
        XCTAssertEqual(previous,0.375,accuracy:1e-7)
    }
    func testStationaryNoiseIsAttenuatedAtDifferentPublishRates() throws {
        for fps in [30.0,60.0,120.0] {
            var mapping = CameraGameMapping()
            _ = mapping.map(packet(),now:10)
            var rawEnergy = 0.0, filteredEnergy = 0.0
            for n in 1...120 {
                var input = packet(UInt64(n+1)); let jitter = n%2 == 0 ? 0.004 : -0.004
                input.head?.position[0] += jitter
                let result = mapping.map(input,now:10+Double(n)/fps)
                if n > 20 {
                    rawEnergy += pow(jitter*0.75/0.12*0.2,2)
                    filteredEnergy += pow(try XCTUnwrap(result.head?.position[0]),2)
                }
            }
            XCTAssertLessThan(filteredEnergy,rawEnergy*0.15)
        }
    }
    func testEncodingAndQueueAgingPreserveProcessedCoordinates() throws {
        var mapping = CameraGameMapping()
        let input = packet()
        let result = mapping.map(input,now:10)
        let decoded = try JSONDecoder().decode(CameraPacket.self,from:JSONEncoder().encode(result))
        XCTAssertEqual(decoded.left?.position,result.left?.position)
        XCTAssertEqual(decoded.game_space?.epoch,result.game_space?.epoch)
        XCTAssertNil(decoded.body_space)
        XCTAssertEqual(decoded.aged(after:0.1)?.left?.position,result.left?.position)
        XCTAssertEqual(decoded.aged(after:0.1)?.head?.age_ms,120)
        XCTAssertNil(decoded.aged(after:0.34)?.head)
        XCTAssertEqual(input.version,3)
        XCTAssertNotEqual(input.left?.position,result.left?.position)
    }

    func testFirstFaceScaleDoesNotBlendTheOldImageReferenceIntoTheNewOrigin() throws {
        var mapping = CameraGameMapping()
        var unscaled = packet()
        unscaled.body_space?.head_height = nil
        var before = mapping.map(unscaled,now:10)
        for i in 1...30 { before = mapping.map(unscaled,now:10+Double(i)/60) }
        XCTAssertGreaterThan(abs(try XCTUnwrap(before.head?.position[1])),0.1)
        let calibrated = mapping.map(packet(32),now:10.6)
        XCTAssertGreaterThan(try XCTUnwrap(calibrated.game_space?.epoch),try XCTUnwrap(before.game_space?.epoch))
        XCTAssertEqual(calibrated.head?.position,[0,0])
        XCTAssertEqual(try XCTUnwrap(calibrated.left?.position[1]),0.865,accuracy:1e-9)
    }

    // These synthetic image observations also feed the actual Godot collision
    // regression. No camera images or device observations are saved.
    func testReachCoordinatesForBothHandsAtNearAndFarDistances() throws {
        struct Fixture: Encodable {
            let side: String
            let row: Int
            let column: Int
            let aspect: Double
            let faceHeight: Double
            let packets: [CameraPacket]
        }
        var fixtures: [Fixture] = []
        for (aspect, heights) in [(0.75,[0.035,0.07]),(4.0/3,[0.06,0.12])] {
            for height in heights {
                for side in ["left","right"] {
                    for row in 0...2 {
                        for column in 0...3 {
                            var mapping = CameraGameMapping()
                            var frames: [CameraPacket] = []
                            for step in 0...16 {
                                let noteX = -0.9 + Double(column)*0.6
                                let direction = column == 3 ? -1.0 : 1.0
                                let x = noteX + direction*(0.45-Double(step)*0.0375)
                                var raw = packet(UInt64(step+1),height:height,aspect:aspect)
                                raw.session = "reach-\(fixtures.count)"
                                raw.head?.position = [0.5,0.5+1.5*height]
                                let grip = CameraHand(position:[0.5-x/0.2*height/aspect,0.5+height*(-0.5+Double(row))],
                                                      direction:nil,age_ms:0,eligible:true,continuity:side)
                                raw.left = side == "left" ? grip : nil
                                raw.right = side == "right" ? grip : nil
                                XCTAssertTrue(grip.position.allSatisfy { (0...1).contains($0) })
                                let value = mapping.map(raw,now:10+Double(step)/60)
                                let hand = side == "left" ? value.left : value.right
                                XCTAssertEqual(try XCTUnwrap(hand?.position[0]),x,accuracy:1e-9)
                                XCTAssertEqual(try XCTUnwrap(hand?.position[1]),0.865+Double(row)*0.2,accuracy:1e-9)
                                XCTAssertEqual(value.head?.position,[0,0])
                                XCTAssertNil(value.body_space)
                                frames.append(value)
                            }
                            fixtures.append(.init(side:side,row:row,column:column,aspect:aspect,faceHeight:height,packets:frames))
                        }
                    }
                }
            }
        }
        if let path = ProcessInfo.processInfo.environment["SABERCAM_GAME_FIXTURES"] {
            try JSONEncoder().encode(fixtures).write(to:URL(fileURLWithPath:path),options:.atomic)
        }
    }
}
