import Foundation

/// Weak-perspective fit of an approximate rigid palm. RGB alone leaves two depth-sign
/// solutions and does not measure roll or distance. This model is exclusively for display.
struct PalmDisplayEstimate {
    var axis:Vector3
    var unitsPerMetre:Double
    static func fit(radial:Point2,distal:Point2,localAxis:Vector3) -> Self? {
        let a=radial*(1/0.08),b=distal*(1/0.09)
        let aa=a.x*a.x+a.y*a.y,bb=b.x*b.x+b.y*b.y,ab=a.x*b.x+a.y*b.y
        let eigen=(aa+bb+sqrt((aa-bb)*(aa-bb)+4*ab*ab))/2
        guard eigen.isFinite,eigen>1e-6,abs(a.x*b.y-a.y*b.x)>eigen*0.08 else { return nil }
        let scale=sqrt(eigen),x=a*(1/scale),y=b*(1/scale)
        var xz=sqrt(max(0,1-x.length*x.length)),yz=0.0
        if xz>1e-5 { yz = -(x.x*y.x+x.y*y.y)/xz }
        else { xz=0;yz=sqrt(max(0,1-y.length*y.length)) }
        func axis(_ sign:Double) -> Vector3? {
            guard let rx=Vector3(x:x.x,y:x.y,z:xz*sign).normalized(),
                  let ry=Vector3(x:y.x,y:y.y,z:yz*sign).normalized(),let rz=rx.cross(ry).normalized() else { return nil }
            return (rx*localAxis.x+ry*localAxis.y+rz*localAxis.z).normalized()
        }
        guard let front=axis(1),let back=axis(-1) else { return nil }
        // Choose the toward-camera solution as a display convention, not observed depth.
        return .init(axis:front.z>=back.z ? front:back,unitsPerMetre:scale)
    }
}
