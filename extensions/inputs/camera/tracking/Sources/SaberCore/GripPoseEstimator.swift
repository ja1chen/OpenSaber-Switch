import Foundation

public struct SparseDepthGeometry: Codable, Equatable, Sendable {
    public var lens: DepthLensCalibration
    public var size: ImageSize
    public var rotation: DepthImageRotation
    public init(lens: DepthLensCalibration, size: ImageSize, rotation: DepthImageRotation) { self.lens=lens; self.size=size; self.rotation=rotation }
    public func validate() throws {
        guard lens.isValid, (1...4096).contains(size.width), (1...4096).contains(size.height) else { throw PoseError.invalidFrame }
    }
    public func surface(_ p: SparseDepthPatch, policy: GripGeometryPolicy = .init()) -> SurfaceLandmark? {
        guard (try? validate()) != nil, p.width == p.height, p.width % 2 == 1,
              p.originX >= 0, p.originY >= 0, p.originX+p.width <= size.width, p.originY+p.height <= size.height else { return nil }
        let radius=p.width/2
        let uv=Point2(x: (Double(p.originX+radius)+0.5)/Double(size.width), y: (Double(p.originY+radius)+0.5)/Double(size.height))
        guard let patch=DepthPatchSampler.sample(center: uv, radius: radius, width: size.width, height: size.height,
                                                 range: policy.minimumDepth...policy.maximumDepth, policy: policy.depthPatch, value: { x,y in
            let index=(y-p.originY)*p.width+x-p.originX
            return p.values.indices.contains(index) ? (p.values[index] ?? .nan) : .nan
        }), let optical=lens.cameraPoint(pixel: patch.rawPixel, width: size.width, height: size.height, depth: patch.depth) else { return nil }
        return .init(name: p.name, positionC: CameraBasis.canonical(rotation.cameraPoint(raw: optical)),
                     sampledPixel: patch.rawPixel, validFraction: patch.validFraction, madMetres: patch.mad)
    }
}
public struct GripProfile: Codable, Equatable, Sendable {
    public var id = "forward-grip-v3"
    public var side: HandSide
    public var anchorFraction = 0.82
    public var rotationH_G = Quaternion.rotation(.init(x: 0, y: 0, z: -65 * .pi/180))
    public var offsetHMetres = Vector3(x: 0, y: 0, z: 0)
    public var inPlaneAngle = 0.0
    public var offsetRadial = 0.0
    public var offsetDistal = 0.0
    public var method = "defaultVirtual"
    public init(side: HandSide) { self.side=side }
}
/// A grip offset learned from this hand's visible wrist and palm, in palm-width units.
/// Reused only with a confirmed identity and a newly observed, well-resolved MCP row.
public struct PalmGripReference: Equatable, Sendable {
    public var offset:Point2
    public var distal:Point2 = .init(x:0,y:1)
    /// Grip offset in each wrist-to-MCP vector's scaled local basis, for partial palms.
    public var knuckleAnchors:[HandJoint:Point2] = [:]
}
public struct RawGripObservation: Equatable, Sendable {
    public var position2D: Point2?
    public var direction2D: Point2?
    public var positionC: Vector3?
    public var orientationC_G: Quaternion?
    public var position2DSemantic: MeasurementSemantic = .projectedGrip
    public var positionSemantic: MeasurementSemantic = .projectedGrip
    public var orientationSemantic: MeasurementSemantic = .unobserved
    public var confidence = 0.0
    public var depthFraction = 0.0
    public var depthMAD = 0.0
    public var landmarkSetID = ""
    public var reason: String?
    public var weakPlanarObservation = false
    public var palmReference: PalmGripReference?
    public var usesPalmReference = false
    public var palmWidthPlane: Double?
    public var imageUnitsPerMetre: Double?
    public var displayDepthMetres: Double?
    /// Display-only monocular model. Never used as measured orientation or metric position.
    public var displayAxisEstimateC:Vector3?
}
public enum GripPoseEstimator {
    public static func estimate(_ hand: ObservedHand, size: ImageSize, profile: GripProfile, depth: Bool, policy: GripGeometryPolicy = .init(), minimumPlanarConfidence: Double? = nil, palmReference: PalmGripReference? = nil) -> RawGripObservation {
        var out=RawGripObservation()
        let threshold=minimumPlanarConfidence ?? policy.minimumConfidence
        let points=hand.joints.filter { $0.point != nil && ($0.confidence ?? 0) >= threshold }
        func p(_ n: HandJoint) -> Point2? { hand.joint(n,minimum:threshold).map { CameraBasis.plane($0, size: size) } }
        let knuckles=points.filter { HandJoint.mcps.contains($0.name) }
        let total=knuckles.reduce(0) { $0+($1.confidence ?? 0) }
        if total > 0 {
            var m=knuckles.reduce(Point2(x:0,y:0)) { $0+CameraBasis.plane($1.point!, size:size)*($1.confidence!/total) }
            let meanRank=knuckles.reduce(0.0) { $0+Double(HandJoint.mcps.firstIndex(of:$1.name)!)*($1.confidence!/total) }
            let radial=knuckles.reduce(Point2(x:0,y:0)) { value,joint in
                let rank=Double(HandJoint.mcps.firstIndex(of:joint.name)!)
                return value+(CameraBasis.plane(joint.point!,size:size)-m)*((meanRank-rank)*joint.confidence!)
            }
            let rankVariance=knuckles.reduce(0.0) { $0+pow(Double(HandJoint.mcps.firstIndex(of:$1.name)!)-meanRank,2)*$1.confidence! }
            // Evaluate the same anatomical centre, not the centroid of whichever MCPs survived.
            if rankVariance>1e-9 { m=m+radial*((meanRank-1.5)/rankVariance) }
            let wrist=p(.wrist),longitudinal=wrist.map { m-$0 }
            out.position2D=wrist.map { $0+(m-$0)*profile.anchorFraction }
            if knuckles.count == 1,let wrist,let reference=palmReference?.knuckleAnchors[knuckles[0].name] {
                // Retain the learned grip location when only one MCP survives. The
                // current wrist-to-MCP vector transports that offset with the hand.
                let axis=m-wrist,normal=Point2(x:-axis.y,y:axis.x)
                if axis.length*Double(size.height)/2>=policy.minimumAxisPixels {
                    out.position2D=wrist+axis*reference.x+normal*reference.y
                    out.usesPalmReference=true
                } else { out.position2D=nil }
            }
            out.confidence=min(wrist == nil ? 1:(points.first { $0.name == .wrist }?.confidence ?? 0), total/Double(knuckles.count))
            out.weakPlanarObservation=knuckles.count<2 || out.confidence<policy.minimumConfidence || knuckles.contains { ($0.confidence ?? 0)<policy.minimumConfidence }
            // Any visible MCP pair contributes to the radial axis. A missing little/index
            // knuckle must not erase a well-observed palm; use weighted anatomical order.
            if knuckles.count>=2,radial.length>1e-9 {
                let r=radial.normalized(),normal=Point2(x:-r.y,y:r.x)
                let along=knuckles.map { joint -> Double in
                    let value=CameraBasis.plane(joint.point!,size:size)
                    return value.x*r.x+value.y*r.y
                }
                let span=(along.max()! - along.min()!)
                if span*Double(size.height)/2>=policy.minimumAxisPixels {
                    let width=3*radial.length/rankVariance
                    out.palmWidthPlane=width
                    out.imageUnitsPerMetre=max(width/0.08,(longitudinal?.length ?? 0)/0.09)
                    if out.position2D == nil,knuckles.count>=3,out.confidence>=policy.minimumConfidence,let reference=palmReference {
                        out.position2D=m+(r*reference.offset.x+normal*reference.offset.y)*width
                        out.usesPalmReference=true;out.weakPlanarObservation=true
                    }
                    guard out.position2D != nil else { out.reason="missingWrist";return out }
                    let distal=longitudinal ?? palmReference.map { (r*$0.distal.x+normal*$0.distal.y)*width }
                    let localAxis=profile.rotationH_G.rotate(.init(x:0,y:1,z:0))
                    let estimate=distal.flatMap { PalmDisplayEstimate.fit(radial:r*width,distal:$0,localAxis:localAxis) }
                    var flat=(r*localAxis.x+(distal?.normalized() ?? normal)*localAxis.y).normalized()
                    if let estimate {
                        out.imageUnitsPerMetre=estimate.unitsPerMetre
                        let q=Quaternion.rotation(.init(x:0,y:0,z:profile.inPlaneAngle))
                        out.displayAxisEstimateC=q.rotate(estimate.axis)
                        let axis=Point2(x:estimate.axis.x,y:estimate.axis.y)
                        if axis.length>1e-6 { flat=axis.normalized() }
                    }
                    out.direction2D = .init(x:flat.x*cos(profile.inPlaneAngle)-flat.y*sin(profile.inPlaneAngle),
                                            y:flat.x*sin(profile.inPlaneAngle)+flat.y*cos(profile.inPlaneAngle))
                    if let longitudinal,let wrist {
                        out.position2D = out.position2D! + (r*profile.offsetRadial+longitudinal.normalized()*profile.offsetDistal)*width
                        let delta=out.position2D!-m
                        out.palmReference = .init(offset:.init(x:(delta.x*r.x+delta.y*r.y)/width,y:(delta.x*normal.x+delta.y*normal.y)/width),
                            distal:.init(x:(longitudinal.x*r.x+longitudinal.y*r.y)/width,y:(longitudinal.x*normal.x+longitudinal.y*normal.y)/width))
                        var anchors=palmReference?.knuckleAnchors ?? [:]
                        let gripFromWrist=out.position2D!-wrist
                        for knuckle in knuckles {
                            let axis=CameraBasis.plane(knuckle.point!,size:size)-wrist,normal=Point2(x:-axis.y,y:axis.x)
                            let squared=axis.x*axis.x+axis.y*axis.y
                            if axis.length*Double(size.height)/2>=policy.minimumAxisPixels {
                                anchors[knuckle.name] = .init(x:(gripFromWrist.x*axis.x+gripFromWrist.y*axis.y)/squared,
                                    y:(gripFromWrist.x*normal.x+gripFromWrist.y*normal.y)/squared)
                            }
                        }
                        out.palmReference?.knuckleAnchors=anchors
                    }
                    out.orientationSemantic = .projectedGrip
                } else { out.reason="axisForeshortened" }
            } else { out.reason="missingPalmAxis" }
        } else if let w=p(.wrist) { out.position2DSemantic = .wristImageProxy;out.position2D=w; out.confidence=points.first { $0.name == .wrist }?.confidence ?? 0; out.reason="missingPalm" }
        guard depth else { return out }
        let surfaces=hand.surfaces.filter { $0.validFraction >= policy.depthPatch.minimumFraction && $0.madMetres <= policy.maximumDepthMAD && (-policy.maximumDepth ... -policy.minimumDepth).contains($0.positionC.z) && hand.joint($0.name,minimum:policy.minimumConfidence) != nil }
        let depths=surfaces.filter { $0.name == .wrist || HandJoint.mcps.contains($0.name) }.map { -$0.positionC.z }.sorted()
        if let first=depths.first,let last=depths.last {
            let median=depths[depths.count/2]
            if last-first<=max(0.05,median*0.20) { out.displayDepthMetres=median }
        }
        let byName=Dictionary(uniqueKeysWithValues: surfaces.map { ($0.name,$0) })
        let mcps=surfaces.filter { HandJoint.mcps.contains($0.name) }
        guard let wrist=byName[.wrist] else { return out }
        out.positionC=wrist.positionC; out.positionSemantic = .legacyWristSurface
        out.depthFraction=wrist.validFraction; out.depthMAD=wrist.madMetres
        guard !mcps.isEmpty else { out.reason="missingPalmDepth"; return out }
        let m=mcps.reduce(Vector3(x:0,y:0,z:0)) { $0+$1.positionC }*(1/Double(mcps.count))
        let v=m-wrist.positionC
        guard (policy.minimumPalmLength...policy.maximumPalmLength).contains(v.length) else { out.reason="palmScale"; return out }
        out.positionC=wrist.positionC+v*profile.anchorFraction; out.positionSemantic = .palmSurfaceProxy
        out.landmarkSetID=mcps.map { $0.name.rawValue }.sorted().joined(separator:",")
        out.depthFraction=surfaces.map(\.validFraction).min() ?? 0
        out.depthMAD=surfaces.map(\.madMetres).max() ?? 0
        guard let i=byName[.indexMCP]?.positionC, let l=byName[.littleMCP]?.positionC else { out.reason="missingPalmDepth"; return out }
        let r=i-l, sigma=max(policy.depthSigmaFloor,1.4826*out.depthMAD)
        guard (policy.minimumPalmWidth...policy.maximumPalmWidth).contains(r.length), v.cross(r).length/(v.length*r.length) >= policy.minimumSinAngle,
              let y=v.normalized(), let x=(r-y*r.dot(y)).normalized(), let z=x.cross(y).normalized(),
              min(v.length,r.length,(r-y*r.dot(y)).length)>policy.minimumBaselineSigmaRatio*sigma,
              let normal=(i-wrist.positionC).cross(l-wrist.positionC).normalized(),
              mcps.allSatisfy({ abs(normal.dot($0.positionC-wrist.positionC)) <= policy.maximumPlaneResidual }),
              let palm=Quaternion.basis(x:y.cross(z),y:y,z:z) else { out.reason="degeneratePalm"; return out }
        out.positionC=out.positionC!+palm.rotate(profile.offsetHMetres)
        out.orientationC_G=(palm*profile.rotationH_G).sanitized
        out.orientationSemantic = .rgbdPalmFrameEstimate; out.reason=nil
        return out
    }
}
