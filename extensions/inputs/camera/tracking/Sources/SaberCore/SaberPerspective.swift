import Foundation

extension DepthImageRotation {
    public func rawCameraPoint(oriented p:Vector3) -> Vector3 {
        switch self {
        case .up:return p
        case .right:return .init(x:p.y,y:-p.x,z:p.z)
        case .down:return .init(x:-p.x,y:-p.y,z:p.z)
        case .left:return .init(x:-p.y,y:p.x,z:p.z)
        }
    }
    public func visionNormalized(raw p:Point2) -> Point2 {
        switch self {
        case .up:return .init(x:p.x,y:1-p.y)
        case .right:return .init(x:1-p.y,y:1-p.x)
        case .down:return .init(x:1-p.x,y:p.y)
        case .left:return .init(x:p.y,y:p.x)
        }
    }
}

extension DepthLensCalibration {
    /// Inverts cameraPoint's forward rectification LUT. A rectified pinhole point
    /// cannot be placed directly on the still-distorted preview image.
    public func imagePoint(camera p:Vector3) -> Point2? {
        guard isValid,p.isFinite,p.z>0 else { return nil }
        let x=p.x/p.z,y=p.y/p.z,k=intrinsic
        let w=k[6]*x+k[7]*y+k[8]
        guard abs(w)>1e-9 else { return nil }
        let rectified=Point2(x:(k[0]*x+k[1]*y+k[2])/w,y:(k[3]*x+k[4]*y+k[5])/w)
        guard rectified.isFinite else { return nil }
        let delta=rectified-distortionCenter,radius=delta.length
        let limit=hypot(max(distortionCenter.x,referenceWidth-distortionCenter.x),max(distortionCenter.y,referenceHeight-distortionCenter.y))
        func mapped(_ r:Double) -> Double {
            let index=min(Double(radialRectification.count-1),r/limit*Double(radialRectification.count-1))
            let low=min(radialRectification.count-2,Int(index)),f=index-Double(low)
            return r*(1+radialRectification[low]*(1-f)+radialRectification[low+1]*f)
        }
        var low=0.0,high=max(limit,radius/(1+radialRectification.last!))
        for _ in 0..<36 { let mid=(low+high)/2;if mapped(mid)<radius { low=mid } else { high=mid } }
        let r=(low+high)/2
        guard abs(mapped(r)-radius)<1e-4 else { return nil }
        let distorted=radius>1e-9 ? distortionCenter+delta*(r/radius):distortionCenter
        return .init(x:distorted.x/referenceWidth,y:distorted.y/referenceHeight)
    }
}

/// A calibrated camera when available, otherwise a nominal camera for approximate
/// RGB presentation. The nominal focal length is never exported as a measurement.
public struct SaberPerspectiveCamera: Sendable {
    public var geometry:SparseDepthGeometry?
    public var imageSize:ImageSize
    public var nominalFocal=2.0
    public init(geometry:SparseDepthGeometry?=nil,imageSize:ImageSize) { self.geometry=geometry;self.imageSize=imageSize }
    public func unproject(_ point:Point2,depth:Double) -> Vector3? {
        guard point.isFinite,depth.isFinite,depth>0 else { return nil }
        if let g=geometry {
            let uv=g.rotation.rawNormalized(vision:CameraBasis.image(point,size:imageSize))
            return g.lens.cameraPoint(pixel:.init(x:uv.x*Double(g.size.width),y:uv.y*Double(g.size.height)),width:g.size.width,height:g.size.height,depth:depth).map { CameraBasis.canonical(g.rotation.cameraPoint(raw:$0)) }
        }
        return .init(x:point.x*depth/nominalFocal,y:point.y*depth/nominalFocal,z:-depth)
    }
    public func project(_ p:Vector3) -> Point2? {
        guard p.isFinite,p.z < -1e-5 else { return nil }
        if let g=geometry {
            let raw=g.rotation.rawCameraPoint(oriented:CameraBasis.canonical(p))
            return g.lens.imagePoint(camera:raw).map { CameraBasis.plane(g.rotation.visionNormalized(raw:$0),size:imageSize) }
        }
        return .init(x:nominalFocal*p.x / -p.z,y:nominalFocal*p.y / -p.z)
    }
    public func unitsAtOneMetre(at p:Point2,direction:Point2) -> Double {
        geometry?.planeUnitsPerMetre(at:p,direction:direction,depth:1,imageSize:imageSize) ?? nominalFocal
    }
}

public enum SaberSpatialSource: String,Sendable { case visualEstimate,depthPalm,controllerOrientation,planar }
public struct ProjectedBladeSample: Equatable,Sendable {
    public var centre:Point2
    public var radius:Double
    public var depth:Double
}
public struct ProjectedSaberFace: Equatable,Sendable {
    public var points:[Point2]
    public var shade:Double
    public var depth:Double
}
public struct SaberSpatialProjection: Equatable,Sendable {
    public var blade:[ProjectedBladeSample]
    public var hilt:[ProjectedSaberFace]
    public var originC:Vector3
    public var axisC:Vector3
    public var source:SaberSpatialSource
}

public enum SaberPerspective {
    public static let nearPlane=0.08
    public static func project(_ grip:GripOutput,centre:Point2,imageSize:ImageSize,geometry:SparseDepthGeometry?,configuration:FusionConfiguration) -> SaberSpatialProjection? {
        var axis:Vector3
        let source:SaberSpatialSource
        if let q=grip.orientationC_G {
            axis=q.rotate(.init(x:0,y:1,z:0))
            source=grip.orientationQuality.semantic == .rgbdPalmFrameEstimate ? .depthPalm:.controllerOrientation
        } else if let estimate=grip.displayAxisEstimateC {
            axis=estimate;source = .visualEstimate
        } else if let d=grip.projectedDirection {
            axis = .init(x:d.x,y:d.y,z:0);source = .planar
        } else { return nil }
        let camera=SaberPerspectiveCamera(geometry:geometry,imageSize:imageSize)
        let projected=Point2(x:axis.x,y:axis.y)
        let focal=camera.unitsAtOneMetre(at:centre,direction:projected.length>1e-6 ? projected:.init(x:1,y:0))
        if source == .visualEstimate,let ray=camera.unproject(centre,depth:1),
           let offset=camera.unproject(centre+projected*0.001,depth:1),
           let local=((offset-ray)*(focal/0.001)-ray*axis.z).normalized() {
            // The monocular fit is image-local. Account for the anchor's camera ray
            // before projection, so off-centre hands keep the observed grip angle.
            axis=local
        }
        let units=grip.visualScale*configuration.bladeLengthPlane/configuration.bladeLengthMetres
        guard units.isFinite,units>0 else { return nil }
        // Preserve the already-smoothed, depth-calibrated display scale across RGB gaps.
        let depth=max(nearPlane+0.001,min(8,focal/units))
        guard let origin=camera.unproject(centre,depth:depth) else { return nil }
        let forward=configuration.handleForwardMetres,backward=0.065
        let gap=min(min(forward,backward)*0.78,max(0.02,(grip.palmWidthPlane ?? units*0.08)/units*0.55))
        var blade:[ProjectedBladeSample]=[],faces:[ProjectedSaberFace]=[]
        var end=forward+configuration.bladeLengthMetres
        if axis.z>1e-8 { end=min(end,(-nearPlane-origin.z)/axis.z) }
        if end>=forward {
            for n in 0...16 {
                let t=forward+(end-forward)*Double(n)/16,p=origin+axis*t
                guard let c=camera.project(p),let x=camera.project(p+Vector3(x:0.006,y:0,z:0)),let y=camera.project(p+Vector3(x:0,y:0.006,z:0)) else { continue }
                blade.append(.init(centre:c,radius:(c.distance(to:x)+c.distance(to:y))/2,depth:-p.z))
            }
        }
        guard let u=(axis.cross(.init(x:0,y:0,z:1)).normalized() ?? axis.cross(.init(x:1,y:0,z:0)).normalized()),let v=axis.cross(u).normalized() else { return nil }
        let light=Vector3(x:-0.3,y:0.5,z:0.8).normalized()!
        func addFace(_ vertices:[Vector3],normal:Vector3) {
            var clipped:[Vector3]=[]
            for i in vertices.indices {
                let a=vertices[i],b=vertices[(i+1)%vertices.count],insideA=a.z <= -nearPlane,insideB=b.z <= -nearPlane
                if insideA { clipped.append(a) }
                if insideA != insideB { clipped.append(a+(b-a)*((-nearPlane-a.z)/(b.z-a.z))) }
            }
            let points=clipped.compactMap { camera.project($0) }
            guard points.count>=3,points.count == clipped.count else { return }
            faces.append(.init(points:points,shade:0.20+0.62*max(0,normal.dot(light)),depth:-clipped.map(\.z).reduce(0,+)/Double(clipped.count)))
        }
        func cylinder(_ lo:Double,_ hi:Double,_ radius:Double) {
            guard hi>lo else { return }
            let normals=(0..<12).map { n in u*cos(Double(n)*Double.pi/6)+v*sin(Double(n)*Double.pi/6) }
            let a=normals.map { origin+axis*lo+$0*radius },b=normals.map { origin+axis*hi+$0*radius }
            for n in 0..<12 { let next=(n+1)%12;addFace([a[n],a[next],b[next],b[n]],normal:(normals[n]+normals[next]).normalized()!) }
            addFace(Array(a.reversed()),normal:axis * -1);addFace(b,normal:axis)
        }
        cylinder(-backward,-gap,0.0135);cylinder(gap,forward,0.0135)
        cylinder(forward-0.004,forward,0.016)
        return .init(blade:blade,hilt:faces.sorted { $0.depth>$1.depth },originC:origin,axisC:axis,source:source)
    }
}
