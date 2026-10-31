import XCTest
@testable import SaberCore

final class IMUAttitudeTests: XCTestCase {
    func testKnownRotationIsIntegratedOncePerSensorSample() throws {
        var estimator = IMUAttitudeEstimator()
        let rate = Vector3(x: 0, y: 0, z: .pi / 2)
        for i in 0...200 { _ = estimator.update(gyro: rate, acceleration: nil, sensorTime: Double(i) / 200) }
        let direction = estimator.attitude.rotate(.init(x: 0, y: 1, z: 0))
        XCTAssertEqual(direction.x, -1, accuracy: 0.00001)
        XCTAssertEqual(direction.y, 0, accuracy: 0.00001)
        let before = estimator.attitude
        XCTAssertNil(estimator.update(gyro: rate, acceleration: nil, sensorTime: 1))
        XCTAssertNil(estimator.update(gyro: rate, acceleration: nil, sensorTime: 0.5))
        XCTAssertEqual(estimator.attitude, before)
    }
    func testTwoIndependentSensorsDoNotShareOrientation() {
        var left = IMUAttitudeEstimator(), right = IMUAttitudeEstimator()
        for i in 0...100 {
            let time = Double(i) / 100
            _ = left.update(gyro: .init(x: .pi / 2, y: 0, z: 0), acceleration: nil, sensorTime: time)
            _ = right.update(gyro: .init(x: 0, y: 0, z: 0), acceleration: .init(x: 0, y: 9.80665, z: 0), sensorTime: time)
        }
        XCTAssertEqual(left.attitude.rotate(.init(x: 0, y: 1, z: 0)).z, 1, accuracy: 0.00001)
        XCTAssertEqual(right.attitude, .identity)
    }
    func testGapAndInvalidSensorDataInvalidateAttitude() {
        var estimator = IMUAttitudeEstimator()
        _ = estimator.update(gyro: .init(x: 0, y: 0, z: 1), acceleration: nil, sensorTime: 1)
        XCTAssertNil(estimator.update(gyro: .init(x: 0, y: 0, z: 1), acceleration: nil, sensorTime: 2))
        XCTAssertEqual(estimator.attitude, .identity)
        XCTAssertNil(estimator.update(gyro: .init(x: .nan, y: 0, z: 0), acceleration: nil, sensorTime: 3))
    }
    func testGravityCorrectionReducesTiltErrorWithoutLearningDynamicAcceleration() {
        var estimator = IMUAttitudeEstimator()
        _ = estimator.update(gyro: .init(x: 0, y: 0, z: 0), acceleration: nil, sensorTime: 0)
        for i in 1...600 {
            _ = estimator.update(gyro: .init(x: 0, y: 0, z: 0), acceleration: .init(x: 9.80665, y: 0, z: 0), sensorTime: Double(i) / 200)
        }
        XCTAssertGreaterThan(estimator.attitude.rotate(.init(x: 1, y: 0, z: 0)).y, 0.99)
        let before = estimator.attitude
        _ = estimator.update(gyro: .init(x: 0, y: 0, z: 0), acceleration: .init(x: 0, y: 30, z: 0), sensorTime: 3.005)
        XCTAssertEqual(estimator.attitude, before)
    }
}
