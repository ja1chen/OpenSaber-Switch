import Foundation

/// Relative orientation from calibrated angular velocity and gravity. No position integration.
/// The sensor clock controls integration only; host arrival timestamps remain separate.
public struct IMUAttitudeEstimator {
    public private(set) var attitude = Quaternion.identity
    private var lastTime: Double?
    private var bias = Vector3(x: 0, y: 0, z: 0)
    private var previousAcceleration: Vector3?
    private var stillDuration = 0.0
    public init() {}
    public mutating func reset() { self = .init() }

    public mutating func update(gyro: Vector3, acceleration: Vector3?, sensorTime: Double) -> Quaternion? {
        guard gyro.isFinite, gyro.length <= 40, sensorTime.isFinite, sensorTime >= 0 else { reset(); return nil }
        if let lastTime, sensorTime <= lastTime { return nil }
        let dt = lastTime.map { sensorTime - $0 }
        lastTime = sensorTime
        guard let dt else {
            if let a = acceleration, a.isFinite, (8...11).contains(a.length) {
                attitude = Quaternion.from(a, to: .init(x: 0, y: 1, z: 0))
            }
            return attitude
        }
        guard dt <= 0.1 else { reset(); return nil }
        var rate = gyro - bias
        if let a = acceleration, a.isFinite, (8.8...10.8).contains(a.length), let measuredUp = a.normalized() {
            // Learn only a slowly varying resting offset; moving samples never freeze integration.
            let stable = previousAcceleration.map { (a - $0).length < 0.08 } ?? false
            stillDuration = stable && gyro.length < 0.12 ? stillDuration + dt : 0
            if stillDuration > 0.5 {
                let alpha = 1 - exp(-dt / 3)
                bias = bias + (gyro - bias) * alpha
            }
            previousAcceleration = a
            let predictedUp = attitude.inverse.rotate(.init(x: 0, y: 1, z: 0))
            rate = gyro - bias + measuredUp.cross(predictedUp) * 1.5
        } else { stillDuration = 0; previousAcceleration = nil }
        let speed = rate.length
        if speed > 1e-9 {
            let half = speed * dt / 2
            let scale = sin(half) / speed
            let delta = Quaternion(x: rate.x * scale, y: rate.y * scale, z: rate.z * scale, w: cos(half))
            attitude = (attitude * delta).normalized
        }
        return attitude
    }
}
