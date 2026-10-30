import Foundation

public struct Vector3: Codable, Equatable, Sendable {
    public var x: Double; public var y: Double; public var z: Double
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public var length: Double { (x * x + y * y + z * z).squareRoot() }
    public func normalized() -> Vector3? { guard isFinite, length.isFinite, length > 1e-9 else { return nil }; return self * (1 / length) }
    public static func + (a: Self, b: Self) -> Self { .init(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    public static func - (a: Self, b: Self) -> Self { .init(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    public static func * (a: Self, b: Double) -> Self { .init(x: a.x * b, y: a.y * b, z: a.z * b) }
    public func dot(_ b: Self) -> Double { x * b.x + y * b.y + z * b.z }
    public func cross(_ b: Self) -> Self { .init(x: y * b.z - z * b.y, y: z * b.x - x * b.z, z: x * b.y - y * b.x) }
}

public struct Quaternion: Codable, Equatable, Sendable {
    public var x: Double; public var y: Double; public var z: Double; public var w: Double
    public init(x: Double, y: Double, z: Double, w: Double) { self.x = x; self.y = y; self.z = z; self.w = w }
    public static let identity = Quaternion(x: 0, y: 0, z: 0, w: 1)
    public var norm: Double { (x * x + y * y + z * z + w * w).squareRoot() }
    public var isValid: Bool { x.isFinite && y.isFinite && z.isFinite && w.isFinite && (0.9...1.1).contains(norm) }
    public var normalized: Self { let n = norm; return n > 1e-9 && n.isFinite ? .init(x: x/n, y: y/n, z: z/n, w: w/n) : .identity }
    public var inverse: Self { let q = normalized; return .init(x: -q.x, y: -q.y, z: -q.z, w: q.w) }
    public static func * (a: Self, b: Self) -> Self {
        .init(x: a.w*b.x + a.x*b.w + a.y*b.z - a.z*b.y,
              y: a.w*b.y - a.x*b.z + a.y*b.w + a.z*b.x,
              z: a.w*b.z + a.x*b.y - a.y*b.x + a.z*b.w,
              w: a.w*b.w - a.x*b.x - a.y*b.y - a.z*b.z)
    }
    public func rotate(_ p: Vector3) -> Vector3 {
        let q = normalized; let v = Vector3(x: q.x, y: q.y, z: q.z)
        let t = v.cross(p) * 2
        return p + t * q.w + v.cross(t)
    }
    public static func from(_ a: Vector3, to b: Vector3) -> Self {
        guard let a = a.normalized(), let b = b.normalized() else { return .identity }
        let d = a.dot(b)
        if d < -0.9999 {
            let axis = a.cross(abs(a.x) < 0.9 ? .init(x: 1, y: 0, z: 0) : .init(x: 0, y: 1, z: 0)).normalized()!
            return .init(x: axis.x, y: axis.y, z: axis.z, w: 0)
        }
        let c = a.cross(b)
        return Quaternion(x: c.x, y: c.y, z: c.z, w: 1+d).normalized
    }
}

/// Metric, unmirrored optical frame: +x right, +y down, +z forward. Not a joint centre.
public struct DepthHandObservation: Codable, Equatable, Sendable {
    public var side: HandSide
    public var position: Vector3
    public var confidence: Double
    public var validDepthFraction: Double
    public var depthMADMetres: Double
    /// Optional wrist-minus-elbow optical vector; heuristic, not controller attitude.
    public var direction: Vector3?
    public init(side: HandSide, position: Vector3, confidence: Double, validDepthFraction: Double,
                depthMADMetres: Double, direction: Vector3? = nil) {
        self.side = side; self.position = position; self.confidence = confidence
        self.validDepthFraction = validDepthFraction; self.depthMADMetres = depthMADMetres; self.direction = direction
    }
}

/// Separate v2 observation; never decode this as the legacy fixed-plane processed pose.
public struct DepthPoseFrame: Codable, Equatable, Sendable {
    public var schemaVersion = 2
    public var messageType = "depthObservation"
    public var coordinateSpace = "cameraOpticalRightDownForward"
    public var positionUnits = "metres"
    public var anchorMeaning = "wristSurfaceProxy"
    public var captureClock = "senderHostMonotonicSeconds"
    public var sessionID: String
    public var sourceID: String
    public var sequence: UInt64
    public var captureUptimeSeconds: Double
    public var clockMappingUncertaintySeconds: Double
    public var calibrationID: String
    public var imageSize: ImageSize
    public var quality: FrameQuality
    public var hands: [DepthHandObservation]
    /// Upright unmirrored preview and matching 2D observation from the same capture.
    public var previewJPEG: Data?
    public var imagePose: PoseFrame?
    public init(sessionID: String, sourceID: String, sequence: UInt64, captureUptimeSeconds: Double,
                calibrationID: String, imageSize: ImageSize, quality: FrameQuality,
                hands: [DepthHandObservation], clockMappingUncertaintySeconds: Double = 0) {
        self.sessionID = sessionID; self.sourceID = sourceID; self.sequence = sequence
        self.captureUptimeSeconds = captureUptimeSeconds; self.calibrationID = calibrationID
        self.imageSize = imageSize; self.quality = quality; self.hands = hands
        self.clockMappingUncertaintySeconds = clockMappingUncertaintySeconds
    }
    public func validate() throws {
        guard schemaVersion == 2 else { throw PoseError.unsupportedVersion(schemaVersion) }
        guard messageType == "depthObservation", coordinateSpace == "cameraOpticalRightDownForward",
              positionUnits == "metres", anchorMeaning == "wristSurfaceProxy", captureClock == "senderHostMonotonicSeconds",
              [sessionID, sourceID, calibrationID].allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 }),
              captureUptimeSeconds.isFinite, captureUptimeSeconds >= 0,
              clockMappingUncertaintySeconds.isFinite, (0...1).contains(clockMappingUncertaintySeconds),
              imageSize.width > 0, imageSize.width <= 16384, imageSize.height > 0, imageSize.height <= 16384,
              hands.count <= 2, Set(hands.map(\.side)).count == hands.count else { throw PoseError.invalidFrame }
        if let previewJPEG, previewJPEG.isEmpty || previewJPEG.count > 24_000 { throw PoseError.payloadTooLarge }
        if let imagePose {
            try imagePose.validate()
            guard imagePose.source == .iPhoneCamera, imagePose.sessionID == sessionID,
                  imagePose.sequence == sequence, imagePose.imageSize == imageSize,
                  imagePose.timestampSeconds == captureUptimeSeconds else { throw PoseError.invalidFrame }
        }
        if quality != .singlePerson && quality != .synthetic && !hands.isEmpty { throw PoseError.invalidFrame }
        for h in hands {
            guard h.position.isFinite, abs(h.position.x) <= 20, abs(h.position.y) <= 20,
                  (0.05...20).contains(h.position.z), h.confidence.isFinite, (0...1).contains(h.confidence),
                  h.validDepthFraction.isFinite, (0...1).contains(h.validDepthFraction),
                  h.depthMADMetres.isFinite, (0...2).contains(h.depthMADMetres) else { throw PoseError.invalidFrame }
            if let d = h.direction { guard d.isFinite, (0.9...1.1).contains(d.length) else { throw PoseError.invalidFrame } }
        }
    }
}

/// Local Mac samples only. Callback timestamps must not be advertised as hardware sample times.
public struct ControllerMotionSample: Codable, Equatable, Sendable {
    public var controllerID: String; public var side: HandSide; public var captureUptimeSeconds: Double
    public var attitude: Quaternion?; public var rotationRate: Vector3?; public var buttons: [String]
    public var timingUncertaintySeconds: Double?
    public var timestampQuality: String
    public var adapterProfileID = "gamecontroller-axes-unverified"
    public var attitudeOrigin = "systemRelative"
    public var nativeSensorTimeNs: String?
    public var nativeRotationRate: Vector3?
    public init(controllerID: String, side: HandSide, captureUptimeSeconds: Double, attitude: Quaternion?,
                rotationRate: Vector3?, buttons: [String], timingUncertaintySeconds: Double? = nil,
                timestampQuality: String = "callbackArrival") {
        self.controllerID = controllerID; self.side = side; self.captureUptimeSeconds = captureUptimeSeconds
        self.attitude = attitude; self.rotationRate = rotationRate; self.buttons = buttons
        self.timingUncertaintySeconds = timingUncertaintySeconds; self.timestampQuality = timestampQuality
    }
    public var isValid: Bool {
        !controllerID.isEmpty && controllerID.utf8.count <= 128 && captureUptimeSeconds.isFinite && captureUptimeSeconds >= 0
        && (timingUncertaintySeconds.map { $0.isFinite && (0...0.1).contains($0) } ?? true)
        && ["callbackArrival", "hardwareMapped"].contains(timestampQuality)
        && (attitude?.isValid ?? true) && (rotationRate?.isFinite ?? true)
        && adapterProfileID.utf8.count <= 128 && ["systemRelative","gyroGravityRelative"].contains(attitudeOrigin)
        && (nativeSensorTimeNs.map { UInt64($0) != nil } ?? true) && (nativeRotationRate?.isFinite ?? true)
        && buttons.count <= 32 && buttons.allSatisfy { $0.utf8.count <= 64 }
    }
}
