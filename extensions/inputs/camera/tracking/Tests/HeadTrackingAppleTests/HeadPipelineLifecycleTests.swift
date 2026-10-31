#if os(macOS)
import XCTest
import CoreMedia
import CoreVideo
@testable import HeadTrackingApple
import HeadTrackingCore

private final class BlockingDetector:@unchecked Sendable {
    let started:XCTestExpectation
    let release=DispatchSemaphore(value:0)
    private let lock=NSLock()
    private var calls=0
    init(started:XCTestExpectation) { self.started=started }
    func detect() -> [HeadFaceDetection] {
        lock.lock();calls += 1;let number=calls;lock.unlock()
        if number == 1 { started.fulfill();release.wait() }
        return [.init(boundingBox:.init(x:0.3,y:0.3,width:0.3,height:0.3),confidence:1)]
    }
    var count:Int { lock.lock();defer { lock.unlock() };return calls }
}
private final class MovingDetector:@unchecked Sendable {
    private var count=0
    func detect()->[HeadFaceDetection] {
        count += 1
        return [.init(boundingBox:.init(x:0,y:0.3,width:count == 1 ? 0.16:0.20,height:0.3),confidence:1)]
    }
}

private final class HeadResults: @unchecked Sendable {
    private let lock=NSLock()
    private var frames:[HeadTrackingFrame]=[]
    var snapshot:[HeadTrackingFrame] { lock.lock();defer { lock.unlock() };return frames }
    @discardableResult func append(_ frame:HeadTrackingFrame)->Int {
        lock.lock();defer { lock.unlock() };frames.append(frame);return frames.count
    }
}
@MainActor
final class HeadPipelineLifecycleTests:XCTestCase {
    func testSixtyFPSRequestIsNotSilentlyClampedToThirty() {
        let pipeline = VisionHeadPipeline(maximumFPS:60) { _ in }
        XCTAssertEqual(pipeline.maximumFPS,60)
    }
    private func frame(_ n:Int,width:Int=32,height:Int=32) throws -> CMSampleBuffer {
        var pixel:CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault,width,height,kCVPixelFormatType_32BGRA,nil,&pixel),kCVReturnSuccess)
        CVPixelBufferLockBaseAddress(pixel!,[])
        if let base=CVPixelBufferGetBaseAddress(pixel!) {
            memset(base,0,CVPixelBufferGetBytesPerRow(pixel!)*CVPixelBufferGetHeight(pixel!))
        }
        CVPixelBufferUnlockBaseAddress(pixel!,[])
        var format:CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator:kCFAllocatorDefault,imageBuffer:pixel!,formatDescriptionOut:&format),noErr)
        var time=CMSampleTimingInfo(duration:.invalid,presentationTimeStamp:CMTime(value:Int64(n),timescale:60),decodeTimeStamp:.invalid)
        var buffer:CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator:kCFAllocatorDefault,imageBuffer:pixel!,formatDescription:format!,sampleTiming:&time,sampleBufferOut:&buffer),noErr)
        return try XCTUnwrap(buffer)
    }
    func testLatestOnlyAndRestartDiscardLateOldResults() async throws {
        let started=expectation(description:"first inference is in flight")
        let delivered=expectation(description:"new epoch arrives")
        let detector=BlockingDetector(started:started)
        let results=HeadResults()
        let pipeline=VisionHeadPipeline(maximumFPS:30,includeLandmarks:false,detectorOverride:{ _,_ in detector.detect() }) { frame in
            results.append(frame);delivered.fulfill()
        }
        defer { detector.release.signal();pipeline.stop() }
        let old=UUID(),fresh=UUID()
        pipeline.start(sessionID:old)
        XCTAssertTrue(pipeline.submit(sampleBuffer:try frame(1),sessionID:old,sequence:1,orientation:.up))
        await fulfillment(of:[started],timeout:3)
        for n in 2...50 { XCTAssertTrue(pipeline.submit(sampleBuffer:try frame(n),sessionID:old,sequence:UInt64(n),orientation:.up)) }
        pipeline.stop();pipeline.start(sessionID:fresh)
        for n in 1...100 { XCTAssertTrue(pipeline.submit(sampleBuffer:try frame(n),sessionID:fresh,sequence:UInt64(n),orientation:.up)) }
        detector.release.signal()
        await fulfillment(of:[delivered],timeout:3)
        try await Task.sleep(nanoseconds:80_000_000)
        XCTAssertEqual(results.snapshot.count,1)
        XCTAssertEqual(results.snapshot[0].metadata.sessionID,fresh)
        XCTAssertEqual(results.snapshot[0].metadata.sequence,100)
        XCTAssertEqual(results.snapshot[0].state,.tracking)
        XCTAssertEqual(detector.count,2)
    }
    func testRealVisionRequestAcceptsSyntheticBlankFrame() async throws {
        // Sandboxed build hosts can prohibit the IOSurface allocation Vision needs.
        // Skip only that host capability failure; inference errors remain failures.
        var probe:CVPixelBuffer?
        let attributes:[CFString:Any] = [kCVPixelBufferIOSurfacePropertiesKey:[:],kCVPixelBufferMetalCompatibilityKey:true]
        let status=CVPixelBufferCreate(kCFAllocatorDefault,32,32,kCVPixelFormatType_32BGRA,attributes as CFDictionary,&probe)
        guard status == kCVReturnSuccess else { throw XCTSkip("Vision image surfaces unavailable (\(status))") }
        let delivered=expectation(description:"Vision returns an empty face result")
        let results=HeadResults()
        let pipeline=VisionHeadPipeline(maximumFPS:12,includeLandmarks:true) { frame in
            results.append(frame);delivered.fulfill()
        }
        defer { pipeline.stop() }
        let session=UUID();pipeline.start(sessionID:session)
        XCTAssertTrue(pipeline.submit(sampleBuffer:try frame(1,width:640,height:480),sessionID:session,sequence:1,orientation:.up))
        await fulfillment(of:[delivered],timeout:10)
        let result=results.snapshot.first
        XCTAssertEqual(result?.state,.noFace,result?.diagnostic ?? "")
        XCTAssertNil(result?.selected)
    }
    func testPublishedHeadCenterIsStableWhileCandidatesRemainRaw() async throws {
        let first=expectation(description:"first detection"),second=expectation(description:"next detection")
        let detector=MovingDetector(),session=UUID()
        let frames=HeadResults()
        let pipeline=VisionHeadPipeline(maximumFPS:30,includeLandmarks:false,detectorOverride:{ _,_ in detector.detect() }) { frame in
            let count=frames.append(frame)
            if count == 1 { first.fulfill() } else if count == 2 { second.fulfill() }
        }
        defer { pipeline.stop() }
        pipeline.start(sessionID:session)
        XCTAssertTrue(pipeline.submit(sampleBuffer:try frame(1),sessionID:session,sequence:1,orientation:.up))
        await fulfillment(of:[first],timeout:3)
        XCTAssertTrue(pipeline.submit(sampleBuffer:try frame(2),sessionID:session,sequence:2,orientation:.up))
        await fulfillment(of:[second],timeout:3)
        let previous=try XCTUnwrap(frames.snapshot[0].selected?.faceCenterProxy.x)
        let selected=try XCTUnwrap(frames.snapshot[1].selected?.faceCenterProxy.x)
        let raw=try XCTUnwrap(frames.snapshot[1].candidates.first?.boundingBox.center.x)
        XCTAssertGreaterThan(selected,previous);XCTAssertLessThan(selected,raw)
        XCTAssertEqual(frames.snapshot[0].selected?.trackID,frames.snapshot[1].selected?.trackID)
    }
    func testHeadDeliveryDoesNotWaitForMainRunLoop() throws {
        let delivered=DispatchSemaphore(value:0)
        let pipeline=VisionHeadPipeline(maximumFPS:30,includeLandmarks:false,detectorOverride:{ _,_ in [] }) { _ in
            XCTAssertFalse(Thread.isMainThread);delivered.signal()
        }
        let session=UUID();pipeline.start(sessionID:session);defer { pipeline.stop() }
        XCTAssertTrue(pipeline.submit(sampleBuffer:try frame(1),sessionID:session,sequence:1,orientation:.up))
        XCTAssertEqual(delivered.wait(timeout:.now()+3),.success)
    }

    func testGameplayPolicyRecoversWithoutMainThreadSelection() async throws {
        let times = [1.0, 1.09, 1.18, 2.0, 2.09, 2.18]
        let delivered = times.map { _ in expectation(description: "background face result") }
        let results = HeadResults()
        let pipeline = VisionHeadPipeline(maximumFPS: 30, includeLandmarks: false,
            selectionPolicy: .automaticTarget, detectorOverride: { _, _ in
                [.init(boundingBox: .init(x: 0.3, y: 0.3, width: 0.3, height: 0.3), confidence: 1)]
            }) { result in
                XCTAssertFalse(Thread.isMainThread)
                let count = results.append(result)
                if count <= delivered.count { delivered[count - 1].fulfill() }
            }
        let session = UUID()
        pipeline.start(sessionID: session)
        defer { pipeline.stop() }
        for (index, time) in times.enumerated() {
            XCTAssertTrue(pipeline.submit(sampleBuffer: try frame(index + 1), sessionID: session,
                sequence: UInt64(index + 1), orientation: .right, mappedCaptureTime: time))
            await fulfillment(of: [delivered[index]], timeout: 3)
        }
        let frames = results.snapshot
        XCTAssertEqual(frames.count, 6)
        XCTAssertEqual(frames.map(\.state), Array(repeating: .tracking, count: 6))
        let first = try XCTUnwrap(frames[2].selected), recovered = try XCTUnwrap(frames[5].selected)
        XCTAssertNotEqual(first.trackID, recovered.trackID)
    }

}
#endif
