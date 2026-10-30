import Foundation

public enum GripScaleSource: String, Codable, Sendable { case handSize, depth }

extension SparseDepthGeometry {
    /// Local image-plane magnification of a transverse metre at the measured hand depth.
    /// Uses the existing calibrated ray mapping, including rotation, skew and distortion LUT.
    /// This does not invent a 3D blade orientation from a 2D palm.
    public func planeUnitsPerMetre(at point:Point2,direction:Point2,depth:Double,imageSize:ImageSize) -> Double? {
        guard (try? validate()) != nil,point.isFinite,direction.isFinite,direction.length>1e-9,depth.isFinite,depth>0 else { return nil }
        let delta=direction.normalized()*0.005
        func ray(_ p:Point2) -> Vector3? {
            let uv=rotation.rawNormalized(vision:CameraBasis.image(p,size:imageSize))
            return lens.cameraPoint(pixel:.init(x:uv.x*Double(size.width),y:uv.y*Double(size.height)),width:size.width,height:size.height,depth:1)
        }
        guard let a=ray(point-delta),let b=ray(point+delta),(b-a).length>1e-9 else { return nil }
        return 0.01/((b-a).length*depth)
    }
}

struct GripScaleState: Sendable {
    private var depthSample:(time:Double,value:Double)?
    private var depthCandidate:(time:Double,value:Double)?
    private var depthSemantic:String?
    private var units:Double?
    private var imageCorrection=1.0
    private var lastTime:Double?
    var visualScale=1.0
    var source:GripScaleSource?
    var distance:Double?
    var palmWidth:Double?

    private mutating func acceptedDepth(_ value:Double,time:Double,semantic:String) -> Double? {
        if depthSemantic != semantic { depthSample=nil;depthCandidate=nil;depthSemantic=semantic }
        if let old=depthSample,time-old.time<0.5,
           abs(value-old.value)>max(0.15,old.value*0.30)+0.5*max(0,time-old.time) {
            guard let candidate=depthCandidate,time-candidate.time<0.4,abs(candidate.value-value)<max(0.04,value*0.08) else {
                depthCandidate=(time,value);return nil
            }
        }
        // Depth may arrive sparsely between RGB frames. Retain a gate reference, never
        // publish it as a fresh depth when this frame has no valid depth samples.
        let filtered=depthSample.map { old in old.value+(value-old.value)*(1-exp(-max(0,time-old.time)/0.06)) } ?? value
        depthSample=(time,filtered);depthCandidate=nil
        return filtered
    }

    mutating func ingest(_ raw:RawGripObservation,geometry:SparseDepthGeometry?,imageSize:ImageSize,
                         direction:Point2?,header:ObservationHeader,semantic:String,configuration:FusionConfiguration) {
        let t=header.effectiveTime,dt=max(0,t-(lastTime ?? t)),image=raw.imageUnitsPerMetre
        var target=image.map { $0*imageCorrection }
        source=target == nil ? nil:.handSize;distance=nil
        if configuration.depthEnabled,let measured=raw.displayDepthMetres,let geometry,
           let point=raw.position2D,let direction {
            if let d=acceptedDepth(measured,time:t,semantic:semantic),
               let factor=geometry.planeUnitsPerMetre(at:point,direction:direction,depth:d,imageSize:imageSize) {
                target=factor;source = .depth;distance=d
                if let image,image>0 {
                    // Calibrate the RGB fallback to this accepted depth immediately;
                    // smoothing belongs below so source changes cannot pulse the size.
                    imageCorrection=min(4,max(0.25,factor/image))
                }
            }
        }
        if let target,target.isFinite,target>0 {
            if let old=units,dt<0.25 {
                let change=min(0.4,max(-0.4,log(target/old)))
                units=old*exp(change*(1-exp(-dt/0.06)))
            } else { units=target }
            visualScale=min(12,max(0.15,units!*configuration.bladeLengthMetres/configuration.bladeLengthPlane))
        }
        if let width=raw.palmWidthPlane {
            let alpha=lastTime == nil ? 1:1-exp(-dt/0.06)
            palmWidth=(palmWidth ?? width)+(width-(palmWidth ?? width))*alpha
        }
        lastTime=t
    }
}
