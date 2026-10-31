import XCTest
@testable import HeadTrackingCore

final class HeadPointStabilizerTests:XCTestCase {
    private let session=UUID(),track=UUID()
    private func frame(_ n:Int,time:Double,box:HeadRect2D,imageSize:HeadImageSize = .init(width:1280,height:720),
                       trackID:UUID?=nil)->HeadTrackingFrame {
        let detection=HeadFaceDetection(boundingBox:box,confidence:0.95,
            landmarks:.init(noseRegionCenter:box.center))
        return .init(metadata:.init(sessionID:session,sequence:UInt64(n),capturePTSSeconds:time,
            receivedUptimeSeconds:100+time,imageSize:imageSize),state:.tracking,
            selected:.init(trackID:trackID ?? track,detection:detection),candidates:[detection],
            lastTrackID:trackID ?? track,finishedUptimeSeconds:100+time+0.01,diagnostic:nil)
    }

    func testFaceBoxResizeAtImageEdgeCannotOverrideTheStablePoint() throws {
        var filter=HeadPointStabilizer()
        let initial=frame(1,time:1,box:.init(x:0,y:0.3,width:0.16,height:0.2))
        _=filter.process(initial)
        let input=frame(2,time:1+1.0/12,box:.init(x:0,y:0.3,width:0.28,height:0.2))
        let output=filter.process(input)
        let selected=try XCTUnwrap(output.selected)
        XCTAssertGreaterThan(selected.faceCenterProxy.x,0.08)
        XCTAssertLessThan(selected.faceCenterProxy.x,0.13)
        // The independent tracking point must not rewrite detector geometry or provenance.
        XCTAssertEqual(selected.detection.boundingBox,input.selected?.detection.boundingBox)
        XCTAssertEqual(output.candidates,input.candidates)
        XCTAssertEqual(output.metadata,input.metadata)
    }

    func testStationaryNoiseIsSuppressedAtHeadAndHandObservationRates() throws {
        for fps in [12.0,15.0,30.0,60.0] {
            var filter=HeadPointStabilizer(),rawEnergy=0.0,stableEnergy=0.0
            for n in 0..<100 {
                let noise=(n%2 == 0 ? 1.0:-1.0)*0.003
                let raw=frame(n,time:1+Double(n)/fps,box:.init(x:0.2+noise,y:0.3-noise,width:0.2,height:0.2))
                let output=filter.process(raw)
                let point=try XCTUnwrap(output.selected?.faceCenterProxy)
                XCTAssertEqual(output.metadata,raw.metadata)
                XCTAssertEqual(output.candidates,raw.candidates)
                if n>15 {
                    rawEnergy += 2*noise*noise
                    stableEnergy += pow(point.x-0.3,2)+pow(point.y-0.4,2)
                }
            }
            XCTAssertLessThan(stableEnergy,rawEnergy*0.15,"\(fps) FPS")
        }
    }

    func testRealMotionRespondsOnTheNextObservationAndLongGapResets() throws {
        var filter=HeadPointStabilizer()
        for n in 0..<20 { _=filter.process(frame(n,time:1+Double(n)/12,box:.init(x:0.2,y:0.3,width:0.2,height:0.2))) }
        let moved=filter.process(frame(20,time:1+20.0/12,box:.init(x:0.21,y:0.3,width:0.2,height:0.2)))
        XCTAssertGreaterThan(try XCTUnwrap(moved.selected?.faceCenterProxy.x),0.30)
        XCTAssertLessThan(try XCTUnwrap(moved.selected?.faceCenterProxy.x),0.31)
        let resumed=filter.process(frame(21,time:4,box:.init(x:0.55,y:0.3,width:0.2,height:0.2)))
        XCTAssertEqual(try XCTUnwrap(resumed.selected?.faceCenterProxy.x),0.65,accuracy:1e-9)
    }

    func testLargeObservationIsSmoothedWithoutSuppressingTheNextUpdate() throws {
        for fps in [30.0, 60.0] {
            var filter = HeadPointStabilizer()
            _ = filter.process(frame(0,time:1,box:.init(x:0.2,y:0.3,width:0.2,height:0.2)))
            let moved = filter.process(frame(1,time:1+1/fps,box:.init(x:0.3,y:0.3,width:0.2,height:0.2)))
            XCTAssertEqual(moved.state, .tracking)
            let point = try XCTUnwrap(moved.selected?.faceCenterProxy)
            XCTAssertGreaterThan(point.x,0.3); XCTAssertLessThan(point.x,0.4)
            let returned = filter.process(frame(2,time:1+2/fps,box:.init(x:0.2,y:0.3,width:0.2,height:0.2)))
            XCTAssertLessThan(try XCTUnwrap(returned.selected?.faceCenterProxy.x),point.x)
        }
    }

    func testContinuousHeadMovementAlwaysPublishesFreshSmoothedPoints() throws {
        var filter = HeadPointStabilizer()
        for n in 0..<90 {
            let input = frame(n,time:1+Double(n)/60,
                box:.init(x:0.4+0.3*sin(Double(n)*0.3),y:0.3,width:0.2,height:0.2))
            let output = filter.process(input)
            XCTAssertEqual(output.state,.tracking)
            XCTAssertNotNil(output.selected)
            XCTAssertEqual(output.metadata.capturePTSSeconds,input.metadata.capturePTSSeconds)
        }
    }

    func testShortGapPreservesHeadFilterWhileHandFilterResetThresholdIsUnchanged() throws {
        var filter = HeadPointStabilizer()
        _ = filter.process(frame(1,time:1,box:.init(x:0.2,y:0.3,width:0.2,height:0.2)))
        let next = filter.process(frame(2,time:1.3,box:.init(x:0.22,y:0.3,width:0.2,height:0.2)))
        let point = try XCTUnwrap(next.selected?.faceCenterProxy.x)
        XCTAssertGreaterThan(point,0.3); XCTAssertLessThan(point,0.32)
    }

    func testAFrameAfterAMissDoesNotRestartMovementConfirmation() throws {
        var filter = HeadPointStabilizer()
        _ = filter.process(frame(1,time:1,box:.init(x:0.2,y:0.3,width:0.2,height:0.2)))
        let lost = frame(2,time:1.03,box:.init(x:0.3,y:0.3,width:0.2,height:0.2))
        _ = filter.process(.init(metadata:lost.metadata,state:.inferenceFailed,selected:nil,
            candidates:[],lastTrackID:track,finishedUptimeSeconds:lost.finishedUptimeSeconds,diagnostic:nil))
        let recovered = filter.process(frame(3,time:1.06,box:.init(x:0.4,y:0.3,width:0.2,height:0.2)))
        XCTAssertEqual(recovered.state,.tracking)
        XCTAssertGreaterThan(try XCTUnwrap(recovered.selected?.faceCenterProxy.x),0.3)
    }

    func testOutOfOrderPointCannotBypassSmoothingAsARawObservation() throws {
        var filter=HeadPointStabilizer()
        _=filter.process(frame(1,time:1,box:.init(x:0.2,y:0.3,width:0.2,height:0.2)))
        let duplicate=filter.process(frame(2,time:1,box:.init(x:0.6,y:0.3,width:0.2,height:0.2)))
        XCTAssertNil(duplicate.selected)
        let reversed=filter.process(frame(3,time:0.9,box:.init(x:0.6,y:0.3,width:0.2,height:0.2)))
        XCTAssertNil(reversed.selected)
        let next=filter.process(frame(4,time:1.1,box:.init(x:0.2,y:0.3,width:0.2,height:0.2)))
        XCTAssertEqual(try XCTUnwrap(next.selected?.faceCenterProxy.x),0.3,accuracy:1e-9)
    }

    func testImageGeometryOrIdentityChangeDoesNotBlendPreviousCoordinates() throws {
        for newIdentity in [false,true] {
            var filter=HeadPointStabilizer()
            _=filter.process(frame(1,time:1,box:.init(x:0.2,y:0.3,width:0.2,height:0.2)))
            let input=frame(2,time:1.08,box:.init(x:0.6,y:0.3,width:0.2,height:0.2),
                imageSize:newIdentity ? .init(width:1280,height:720):.init(width:720,height:1280),
                trackID:newIdentity ? UUID():nil)
            let output=filter.process(input)
            XCTAssertEqual(try XCTUnwrap(output.selected?.faceCenterProxy.x),0.7,accuracy:1e-9)
            XCTAssertEqual(output.selected?.trackID,input.selected?.trackID)
        }
    }
}
