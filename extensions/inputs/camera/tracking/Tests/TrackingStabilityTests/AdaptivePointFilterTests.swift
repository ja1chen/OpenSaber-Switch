import XCTest
import TrackingStability

final class AdaptivePointFilterTests:XCTestCase {
    func testStationaryNoiseIsReducedAtTypicalRecognitionRates() {
        for fps in [15.0,30.0] {
            var filter=AdaptivePointFilter(),rawEnergy=0.0,filteredEnergy=0.0
            for n in 0..<180 {
                let noise=(n%2 == 0 ? 1.0:-1.0)*0.003
                let value=filter.update(x:0.5+noise,y:0.4-noise,time:Double(n)/fps)!
                if n>=20 {
                    rawEnergy += noise*noise
                    filteredEnergy += pow(value.x-0.5,2)
                }
            }
            XCTAssertLessThan(filteredEnergy,rawEnergy*0.35)
        }
    }
    func testFastMovementRespondsWithoutWaitingForAnotherFrame() {
        var filter=AdaptivePointFilter()
        for n in 0..<10 { _=filter.update(x:0.2,y:0.3,time:Double(n)/15) }
        let moved=filter.update(x:0.35,y:0.3,time:10.0/15)!
        XCTAssertGreaterThan(moved.x,0.30)
        XCTAssertLessThanOrEqual(moved.x,0.35)
    }
    func testGapReacquiresImmediatelyAndRejectsNonmonotonicTime() {
        var filter=AdaptivePointFilter()
        _=filter.update(x:0.1,y:0.2,time:1)
        XCTAssertNil(filter.update(x:0.9,y:0.9,time:1))
        let resumed=filter.update(x:0.8,y:0.7,time:1.3)!
        XCTAssertEqual(resumed.x,0.8,accuracy:1e-12)
        XCTAssertEqual(resumed.y,0.7,accuracy:1e-12)
    }
}
