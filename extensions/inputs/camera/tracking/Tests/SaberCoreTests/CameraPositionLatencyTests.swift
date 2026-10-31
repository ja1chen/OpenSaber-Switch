import XCTest
import CameraTracking
@testable import HeadTrackingCore
import SaberCore

/// Synthetic capture-to-coordinate response, excluding camera, Vision and transport time.
final class CameraPositionLatencyTests: XCTestCase {
    private let session = UUID(), identity = UUID()
    private func head(_ n: Int, fps: Double, x: Double, y: Double = 0.65) -> HeadTrackingFrame {
        let time = 10 + Double(n)/fps
        let face = HeadFaceDetection(boundingBox: .init(x:x-0.045,y:y-0.06,width:0.09,height:0.12),confidence:0.95)
        return .init(metadata:.init(sessionID:session,sequence:UInt64(n),capturePTSSeconds:time,
            receivedUptimeSeconds:time,imageSize:.init(width:480,height:640)),state:.tracking,
            selected:.init(trackID:identity,detection:face),candidates:[face],lastTrackID:identity,
            finishedUptimeSeconds:time,diagnostic:nil)
    }
    private func output(_ tracking: inout CameraPositionTracking, at time: Double) throws -> CameraPacket {
        let preview = try XCTUnwrap(tracking.packet(now:time,wallTime:0))
        return tracking.gamePacket(from:preview,now:time)
    }

    func testHandsRespondToMotionAndReversalWithoutBuildingUpSeveralFramesOfLag() throws {
        for fps in [30.0,60.0,120.0] {
            var tracking = CameraPositionTracking(), maximumLag = 0.0
            let speed = 0.6
            for n in 0...Int(fps*0.4) {
                let t = Double(n)/fps, x = 0.2 + speed*min(t,0.4-t)
                var frame = HandObservationFrame(sessionID:session.uuidString,sourceID:"synthetic",
                    sequence:UInt64(n),captureTime:10+t,callbackTime:10+t,
                    imageSize:.init(width:640,height:480),quality:.singlePerson,hands:[])
                frame.bodies = [[.init(name:"leftWrist",point:.init(x:x,y:0.6),confidence:0.95)]]
                XCTAssertTrue(tracking.ingest(frame,arrival:frame.captureTime))
                let packet = try output(&tracking,at:frame.captureTime)
                let actual = try XCTUnwrap(packet.left?.position[0]), expected = (0.5-x)*2.2
                if n == 0 { XCTAssertEqual(actual,expected,accuracy:1e-12) }
                maximumLag = max(maximumLag,abs(actual-expected)/(speed*2.2))
                XCTAssertEqual(packet.left?.age_ms,0)
            }
            XCTAssertLessThan(maximumLag,0.025,"\(fps) FPS hand response: \(maximumLag*1000) ms")
        }
    }

    func testHeadIsSmoothedOnceAndRespondsToMotionAndReversalOnTheSender() throws {
        for fps in [30.0,60.0,120.0] {
            var tracking = CameraPositionTracking(), filter = HeadPointStabilizer(), maximumLag = 0.0
            let speed = 0.6, gameScale = 0.75/0.12*CameraGameMapping.faceHeight
            for n in 0...Int(fps*0.4) {
                let t = Double(n)/fps, x = 0.5 - speed*min(t,0.4-t)
                let frame = head(n,fps:fps,x:x)
                tracking.ingestHead(filter.process(frame))
                let packet = try output(&tracking,at:frame.metadata.capturePTSSeconds)
                let actual = try XCTUnwrap(packet.head?.position[0]), expected = (0.5-x)*gameScale
                if n == 0 { XCTAssertEqual(actual,0,accuracy:1e-12) }
                maximumLag = max(maximumLag,abs(actual-expected)/(speed*gameScale))
                XCTAssertEqual(packet.head?.age_ms,0)
            }
            // The view deliberately prioritizes stability over the hands' 25 ms
            // response budget, while continuing to follow every observation.
            XCTAssertLessThan(maximumLag,0.12,"\(fps) FPS head response: \(maximumLag*1000) ms")
        }
    }

    func testStationaryHeadNoiseIsStillSuppressedInFinalGameCoordinates() throws {
        for fps in [30.0,60.0,120.0] {
            var tracking = CameraPositionTracking(), filter = HeadPointStabilizer()
            var rawEnergy = 0.0, filteredEnergy = 0.0, random: UInt64 = 17
            func noise() -> Double {
                random = random &* 6364136223846793005 &+ 1
                return (Double(random >> 32)/Double(UInt32.max)*2-1)*0.003
            }
            tracking.ingestHead(filter.process(head(0,fps:fps,x:0.5)))
            _ = try output(&tracking,at:10)
            for n in 1...240 {
                let dx = noise(), dy = noise(), frame = head(n,fps:fps,x:0.5+dx,y:0.65+dy)
                tracking.ingestHead(filter.process(frame))
                let point = try XCTUnwrap(output(&tracking,at:frame.metadata.capturePTSSeconds).head?.position)
                if n > 30 {
                    rawEnergy += pow(dx*0.75/0.12*CameraGameMapping.faceHeight,2)
                               + pow(dy/0.12*CameraGameMapping.faceHeight,2)
                    filteredEnergy += point[0]*point[0]+point[1]*point[1]
                }
            }
            XCTAssertLessThan(filteredEnergy,rawEnergy*0.06,"\(fps) FPS noise energy ratio: \(filteredEnergy/rawEnergy)")
        }
    }

    func testHeadPrioritizesStabilityForASingleFrameDetectionJumpWithoutDroppingIt() throws {
        for fps in [30.0,60.0,120.0] {
            var tracking = CameraPositionTracking(), filter = HeadPointStabilizer()
            tracking.ingestHead(filter.process(head(0,fps:fps,x:0.5)))
            _ = try output(&tracking,at:10)
            let rawStep = 0.04*0.75/0.12*CameraGameMapping.faceHeight
            let frame = head(1,fps:fps,x:0.46)
            tracking.ingestHead(filter.process(frame))
            let value = try output(&tracking,at:frame.metadata.capturePTSSeconds)
            let x = try XCTUnwrap(value.head?.position[0])
            XCTAssertGreaterThan(x,0)
            XCTAssertLessThan(x,rawStep*0.2,"\(fps) FPS: a single noisy frame must not move the full view")
            XCTAssertEqual(value.head?.age_ms,0)
        }
    }
}
