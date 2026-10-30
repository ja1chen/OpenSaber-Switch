import Foundation

/// E * Q * X. A ZL/ZR display recenter never claims measured roll or absolute yaw.
public struct ControllerAlignment: Codable, Equatable, Sendable {
    public var controllerID: String
    public var cameraEpoch: UInt64
    public var id: String
    public var eCameraReference: Quaternion
    public var xDeviceGrip: Quaternion
    public var semantic: MeasurementSemantic
    public func orientation(_ q: Quaternion) -> Quaternion? {
        guard let q=q.sanitized, eCameraReference.isValid, xDeviceGrip.isValid else { return nil }
        return (eCameraReference*q*xDeviceGrip).sanitized
    }
    public static func displayRecenter(sample: ControllerMotionSample, direction: Vector3, epoch: UInt64, id: String) -> Self? {
        guard let q=sample.attitude?.sanitized, let d=direction.normalized() else { return nil }
        return .init(controllerID:sample.controllerID,cameraEpoch:epoch,id:id,
                     eCameraReference:Quaternion.from(.init(x:0,y:1,z:0),to:d)*q.inverse,
                     xDeviceGrip:.identity,semantic:.displayRecentered)
    }
    /// Known mounting X and a full target frame, from a fixture/rigid marker. Not a single axis.
    public static func calibrate(controllerID: String, epoch: UInt64, id: String, mounting: Quaternion,
                                 pairs: [(time: Double, imu: Quaternion, visual: Quaternion, uncertainty: Double)]) -> Self? {
        guard mounting.isValid, pairs.count>=20, let first=pairs.first, let last=pairs.last,
              last.time-first.time>=0.8, pairs.allSatisfy({ $0.imu.isValid && $0.visual.isValid && $0.uncertainty.isFinite && (0...0.01).contains($0.uncertainty) }) else { return nil }
        let values=pairs.map { $0.visual*($0.imu*mounting).inverse }
        let reference=values[0]
        let aligned=values.map { $0.sameHemisphere(as:reference) }
        let sum=aligned.reduce(Quaternion(x:0,y:0,z:0,w:0)) { .init(x:$0.x+$1.x,y:$0.y+$1.y,z:$0.z+$1.z,w:$0.w+$1.w) }
        guard sum.norm>0 else { return nil }
        let mean=sum.normalized
        guard values.allSatisfy({ mean.angle(to:$0)<=8*Double.pi/180 }) else { return nil }
        return .init(controllerID:controllerID,cameraEpoch:epoch,id:id,eCameraReference:mean,xDeviceGrip:mounting,semantic:.fullThreeAxisAligned)
    }
}

public struct AttitudeEstimate: Sendable {
    public var q: Quaternion
    public var lastTime: Double
    public var horizon: Double
    public var evidence: EvidenceKind
    public var uncertainty: Double?
}
public enum AttitudeHistory {
    public static func at(_ t: Double, samples: [ControllerMotionSample], config: FusionConfiguration) -> AttitudeEstimate? {
        let samples=samples.filter { $0.isValid && $0.attitude != nil }.sorted { $0.captureUptimeSeconds < $1.captureUptimeSeconds }
        if let exact=samples.last(where: { abs($0.captureUptimeSeconds-t)<1e-9 }) {
            return .init(q:exact.attitude!.sanitized!,lastTime:exact.captureUptimeSeconds,horizon:0,evidence:.observed,uncertainty:exact.timingUncertaintySeconds)
        }
        guard let previous=samples.last(where: { $0.captureUptimeSeconds<t }) else { return nil }
        if let next=samples.first(where: { $0.captureUptimeSeconds>t }), next.controllerID == previous.controllerID,
           next.captureUptimeSeconds-previous.captureUptimeSeconds<=config.imuInterpolationGap {
            let u: Double? = previous.timingUncertaintySeconds.flatMap { a in next.timingUncertaintySeconds.map { a+$0 } }
            return .init(q:Quaternion.slerp(previous.attitude!.sanitized!,next.attitude!.sanitized!,
                                          (t-previous.captureUptimeSeconds)/(next.captureUptimeSeconds-previous.captureUptimeSeconds)),
                         lastTime:previous.captureUptimeSeconds,horizon:0,evidence:.interpolated,uncertainty:u)
        }
        let dt=t-previous.captureUptimeSeconds
        guard dt<=config.orientationPrediction else { return nil }
        // Derive body angular velocity from validated attitudes; never add raw gyro a second time.
        guard let before=samples.last(where: { $0.captureUptimeSeconds<previous.captureUptimeSeconds }),
              before.controllerID == previous.controllerID,
              previous.captureUptimeSeconds-before.captureUptimeSeconds<=config.imuInterpolationGap else { return nil }
        let omega=(before.attitude!.inverse*previous.attitude!).rotationVector*(1/(previous.captureUptimeSeconds-before.captureUptimeSeconds))
        return .init(q:(previous.attitude!*Quaternion.rotation(omega*dt)).normalized,lastTime:previous.captureUptimeSeconds,
                     horizon:dt,evidence:.predicted,uncertainty:previous.timingUncertaintySeconds)
    }
}
