import Foundation

/// Canonical C: right, up, toward viewer. Optical O: right, down, forward.
/// This is a proper rotation; UI reflection never enters this module.
public enum CameraBasis {
    public static let cFromOptical = Quaternion(x: 1, y: 0, z: 0, w: 0)
    public static func canonical(_ p: Vector3) -> Vector3 { .init(x: p.x, y: -p.y, z: -p.z) }
    public static func plane(_ p: Point2, size: ImageSize) -> Point2 {
        .init(x: 2 * size.aspect * (p.x - 0.5), y: 2 * (p.y - 0.5))
    }
    public static func image(_ p: Point2, size: ImageSize) -> Point2 {
        .init(x: p.x / (2 * size.aspect) + 0.5, y: p.y / 2 + 0.5)
    }
}

extension Quaternion {
    /// Unlike the legacy normalized property, invalid observations stay invalid.
    public var sanitized: Quaternion? { isValid ? normalized : nil }
    public var negated: Quaternion { .init(x: -x, y: -y, z: -z, w: -w) }
    public func dot(_ b: Quaternion) -> Double { x*b.x + y*b.y + z*b.z + w*b.w }
    public func sameHemisphere(as reference: Quaternion) -> Quaternion {
        let d = dot(reference)
        if abs(d) < 1e-10 {
            let r = reference.inverse * self
            let first = [r.x, r.y, r.z].first { abs($0) > 1e-10 } ?? 1
            return first < 0 ? negated : self
        }
        return d < 0 ? negated : self
    }
    public static func rotation(_ v: Vector3) -> Quaternion {
        let angle = v.length
        if angle < 1e-8 { return Quaternion(x: v.x/2, y: v.y/2, z: v.z/2, w: 1).normalized }
        let k = sin(angle/2)/angle
        return .init(x: v.x*k, y: v.y*k, z: v.z*k, w: cos(angle/2))
    }
    public var rotationVector: Vector3 {
        let q = sameHemisphere(as: .identity)
        let v = Vector3(x: q.x, y: q.y, z: q.z), n = v.length
        return n < 1e-8 ? v*2 : v*(2*atan2(n, q.w)/n)
    }
    public func angle(to b: Quaternion) -> Double { 2*acos(min(1, max(0, abs(normalized.dot(b.normalized))))) }
    public static func slerp(_ a: Quaternion, _ b: Quaternion, _ t: Double) -> Quaternion {
        let b = b.sameHemisphere(as: a), d = min(1, max(-1, a.dot(b)))
        let angle = acos(d)
        let k0 = angle < 1e-6 ? 1-t : sin((1-t)*angle)/sin(angle)
        let k1 = angle < 1e-6 ? t : sin(t*angle)/sin(angle)
        return Quaternion(x: a.x*k0+b.x*k1, y: a.y*k0+b.y*k1,
                          z: a.z*k0+b.z*k1, w: a.w*k0+b.w*k1).normalized
    }
    /// Columns are local axes in parent coordinates. Reject reflection/degenerate frames.
    public static func basis(x: Vector3, y: Vector3, z: Vector3) -> Quaternion? {
        guard [x,y,z].allSatisfy({ $0.isFinite && abs($0.length-1) < 1e-3 }),
              abs(x.dot(y)) < 1e-3, abs(x.dot(z)) < 1e-3, abs(y.dot(z)) < 1e-3,
              abs(x.dot(y.cross(z))-1) < 1e-3 else { return nil }
        let m00=x.x, m01=y.x, m02=z.x, m10=x.y, m11=y.y, m12=z.y, m20=x.z, m21=y.z, m22=z.z
        let q: Quaternion
        if m00+m11+m22 > 0 {
            let s = sqrt(1+m00+m11+m22)*2
            q = .init(x: (m21-m12)/s, y: (m02-m20)/s, z: (m10-m01)/s, w: s/4)
        } else if m00 > m11 && m00 > m22 {
            let s=sqrt(1+m00-m11-m22)*2
            q = .init(x: s/4, y: (m01+m10)/s, z: (m02+m20)/s, w: (m21-m12)/s)
        } else if m11 > m22 {
            let s=sqrt(1+m11-m00-m22)*2
            q = .init(x: (m01+m10)/s, y: s/4, z: (m12+m21)/s, w: (m02-m20)/s)
        } else {
            let s=sqrt(1+m22-m00-m11)*2
            q = .init(x: (m02+m20)/s, y: (m12+m21)/s, z: s/4, w: (m10-m01)/s)
        }
        return q.sanitized
    }
}
