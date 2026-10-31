import XCTest
import TrackingStability

@MainActor
final class LatestFrameWorkerTests: XCTestCase {
    func testOneFrameIsDeliveredWithoutSubmittingAnyFollowingFrames() {
        let done = DispatchSemaphore(value:0)
        let worker = LatestFrameWorker<Int,Int>(label:"synthetic.single", process:{ $0 }, deliver:{ value in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(value,1)
            done.signal()
        })
        worker.start(); defer { worker.stop() }
        XCTAssertTrue(worker.submit(1))
        XCTAssertEqual(done.wait(timeout:.now()+3),.success)
    }
    func testOnlyLatestPendingFrameSurvivesAndDeliveryDoesNotNeedMain() {
        let entered = DispatchSemaphore(value:0), release = DispatchSemaphore(value:0), done = DispatchSemaphore(value:0)
        let lock = NSLock()
        var results: [Int] = []
        let worker = LatestFrameWorker<Int,Int>(label:"synthetic.body", process: { n in
            XCTAssertFalse(Thread.isMainThread)
            if n == 1 { entered.signal(); release.wait() }
            return n
        }, deliver: { n in
            XCTAssertFalse(Thread.isMainThread)
            lock.lock(); results.append(n); lock.unlock()
            if n == 50 { done.signal() }
        })
        worker.start(); defer { worker.stop(); release.signal() }
        XCTAssertTrue(worker.submit(1))
        XCTAssertEqual(entered.wait(timeout:.now()+3),.success)
        for n in 2...50 { XCTAssertTrue(worker.submit(n)) }
        release.signal()
        // Deliberately do not run the main run loop.
        XCTAssertEqual(done.wait(timeout:.now()+3),.success)
        lock.lock(); let actual = results; lock.unlock()
        XCTAssertEqual(actual,[1,50])
    }
    func testStopDropsInFlightOutputAndRestartAcceptsNewestInput() {
        let entered = DispatchSemaphore(value:0), release = DispatchSemaphore(value:0), done = DispatchSemaphore(value:0)
        let lock = NSLock(); var results: [Int] = []
        let worker = LatestFrameWorker<Int,Int>(label:"synthetic.restart", process: { n in
            if n == 1 { entered.signal(); release.wait() }; return n
        }, deliver: { n in
            lock.lock(); results.append(n); lock.unlock(); done.signal()
        })
        worker.start(); defer { worker.stop(); release.signal() }
        worker.submit(1); XCTAssertEqual(entered.wait(timeout:.now()+3),.success)
        worker.stop(); XCTAssertFalse(worker.submit(2))
        worker.start(); worker.submit(3); release.signal()
        XCTAssertEqual(done.wait(timeout:.now()+3),.success)
        lock.lock(); let actual = results; lock.unlock(); XCTAssertEqual(actual,[3])
    }
}
