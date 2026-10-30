import Foundation

/// Pure geometry, separate from camera/UI/network. All pixel positions use a top-left
/// origin at the outer pixel corner; a sampled pixel's centre is (column + .5, row + .5).
public struct DepthLensCalibration: Codable, Equatable, Sendable {
    public let referenceWidth: Double
    public let referenceHeight: Double
    /// Row-major K at intrinsicMatrixReferenceDimensions (not the depth-map dimensions).
    public let intrinsic: [Double]
    public let distortionCenter: Point2
    /// Apple's forward LUT: distorted sample -> rectified ray. NOT the inverse LUT.
    public let radialRectification: [Double]

    public init(referenceWidth: Double, referenceHeight: Double, intrinsic: [Double], distortionCenter: Point2, radialRectification: [Double]) {
        self.referenceWidth=referenceWidth; self.referenceHeight=referenceHeight; self.intrinsic=intrinsic
        self.distortionCenter=distortionCenter; self.radialRectification=radialRectification
    }
    public var isValid: Bool {
        referenceWidth > 0 && referenceHeight > 0 && referenceWidth.isFinite && referenceHeight.isFinite &&
        intrinsic.count == 9 && intrinsic.allSatisfy(\.isFinite) &&
        intrinsic[0] > 0 && intrinsic[4] > 0 && distortionCenter.isFinite &&
        (0...referenceWidth).contains(distortionCenter.x) && (0...referenceHeight).contains(distortionCenter.y) &&
        radialRectification.count >= 2 && radialRectification.count <= 4096 &&
        radialRectification.allSatisfy { $0.isFinite && abs($0) < 1 }
    }

    public func cameraPoint(pixel: Point2, width: Int, height: Int, depth: Double) -> Vector3? {
        guard isValid, width > 0, height > 0, pixel.isFinite, depth.isFinite, depth > 0,
              abs(Double(width) / Double(height) - referenceWidth / referenceHeight) < 0.015 else { return nil }
        // Lift the actual depth sample centre to K's reference resolution first.
        let distorted = Point2(x: pixel.x * referenceWidth / Double(width),
                               y: pixel.y * referenceHeight / Double(height))
        let d = distorted - distortionCenter
        let maxDX = max(distortionCenter.x, referenceWidth - distortionCenter.x)
        let maxDY = max(distortionCenter.y, referenceHeight - distortionCenter.y)
        let maxRadius = hypot(maxDX, maxDY)
        guard maxRadius > 0 else { return nil }
        let lutIndex = min(Double(radialRectification.count - 1), max(0, d.length / maxRadius * Double(radialRectification.count - 1)))
        let lower = min(radialRectification.count - 2, Int(lutIndex))
        let t = lutIndex - Double(lower)
        let magnification = radialRectification[lower] * (1 - t) + radialRectification[lower + 1] * t
        let rectified = distortionCenter + d * (1 + magnification)
        // Full inverse K, rather than silently assuming zero skew or a particular principal point.
        let a = intrinsic[0], b = intrinsic[1], c = intrinsic[2]
        let d0 = intrinsic[3], e = intrinsic[4], f = intrinsic[5]
        let g = intrinsic[6], h = intrinsic[7], i = intrinsic[8]
        let determinant = a * (e * i - f * h) - b * (d0 * i - f * g) + c * (d0 * h - e * g)
        guard determinant.isFinite, abs(determinant) > 1e-9 else { return nil }
        let x = ((e * i - f * h) * rectified.x + (c * h - b * i) * rectified.y + b * f - c * e) / determinant
        let y = ((f * g - d0 * i) * rectified.x + (a * i - c * g) * rectified.y + c * d0 - a * f) / determinant
        let z = ((d0 * h - e * g) * rectified.x + (b * g - a * h) * rectified.y + a * e - b * d0) / determinant
        guard x.isFinite, y.isFinite, z.isFinite, abs(z) > 1e-9 else { return nil }
        return Vector3(x: x / z * depth, y: y / z * depth, z: depth)
    }
}

/// Native sensor -> oriented Vision/image basis. Preview mirroring NEVER reaches this math.
/// Angles match AVCaptureDevice.RotationCoordinator's clockwise capture angles; outputs
/// themselves are explicitly unrotated, and K always remains in native sensor coordinates.
public enum DepthImageRotation: Int, Codable, Sendable {
    case up = 0, right = 90, down = 180, left = 270
    public func rawNormalized(vision: Point2) -> Point2 {
        switch self {
        case .up: return .init(x: vision.x, y: 1 - vision.y)
        case .right: return .init(x: 1 - vision.y, y: 1 - vision.x)
        case .down: return .init(x: 1 - vision.x, y: vision.y)
        case .left: return .init(x: vision.y, y: vision.x)
        }
    }
    public func cameraPoint(raw: Vector3) -> Vector3 {
        switch self {
        case .up: return raw
        case .right: return .init(x: -raw.y, y: raw.x, z: raw.z)
        case .down: return .init(x: -raw.x, y: -raw.y, z: raw.z)
        case .left: return .init(x: raw.y, y: -raw.x, z: raw.z)
        }
    }
}

public struct DepthPatch: Equatable, Sendable {
    public let rawPixel: Point2
    public let depth: Double
    public let validFraction: Double
    public let mad: Double
}

public enum DepthPatchSampler {
    /// Conservative single-surface ROI, deliberately rejecting mixed foreground/background.
    /// No nearest-depth selection, hole filling, previous-frame depth, or synthetic z.
    public static func sample(center: Point2, radius: Int, width: Int, height: Int,
                       range: ClosedRange<Double>, policy: DepthPatchPolicy = .init(), value: (Int, Int) -> Double) -> DepthPatch? {
        guard center.isFinite, (0..<1).contains(center.x), (0..<1).contains(center.y),
              width > 0, height > 0, radius >= 1, radius <= 10 else { return nil }
        let cx = Int(center.x * Double(width)), cy = Int(center.y * Double(height))
        guard cx - radius >= 1, cy - radius >= 1,
              cx + radius < width - 1, cy + radius < height - 1 else { return nil }
        func valid(_ z: Double) -> Bool { z.isFinite && z > 0 && range.contains(z) }
        guard valid(value(cx, cy)) else { return nil } // Do not replace a missing target with background.
        var samples: [Double] = [], core: [Double] = []
        for y in (cy - radius)...(cy + radius) {
            for x in (cx - radius)...(cx + radius) {
                let z = value(x, y)
                if valid(z) {
                    samples.append(z)
                    if abs(x - cx) <= 1 && abs(y - cy) <= 1 { core.append(z) }
                }
            }
        }
        let count = (2 * radius + 1) * (2 * radius + 1)
        let fraction = Double(samples.count) / Double(count)
        guard fraction >= policy.minimumFraction, samples.count >= policy.minimumCoreCount, core.count >= policy.minimumCoreCount else { return nil }
        samples.sort(); core.sort()
        let median = samples[samples.count / 2]
        let centreMedian = core[core.count / 2]
        let spreadLimit = max(policy.spreadFloor, median * policy.spreadDepthRatio)
        let q10 = samples[(samples.count - 1) / 10]
        let q90 = samples[(samples.count - 1) * 9 / 10]
        guard q90 - q10 <= spreadLimit,
              abs(centreMedian - median) <= spreadLimit * policy.coreSpreadRatio,
              abs(value(cx, cy) - median) <= spreadLimit else { return nil }
        let deviations = samples.map { abs($0 - median) }.sorted()
        let mad = deviations[deviations.count / 2]
        guard mad <= max(policy.madFloor, median * policy.madDepthRatio) else { return nil }
        return DepthPatch(rawPixel: Point2(x: Double(cx) + 0.5, y: Double(cy) + 0.5),
                          depth: median, validFraction: fraction, mad: mad)
    }
}
