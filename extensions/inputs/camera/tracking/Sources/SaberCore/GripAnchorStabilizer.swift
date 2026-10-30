import Foundation
import TrackingStability

/// Stabilizes accepted image-plane grip positions, independently of orientation and depth.
/// The raw position filter still owns outlier rejection, acquisition and expiry.
struct GripAnchorStabilizer:Sendable {
    private var filter=AdaptivePointFilter()
    private var time:Double?
    private(set) var point:Point2?
    private var velocity=Point2(x:0,y:0)

    mutating func ingest(_ value:Point2,time:Double,noise:Double,prediction:Double) {
        // CameraBasis.plane spans two image heights. Match the landmark filter's units.
        guard let filtered=filter.update(x:value.x/2,y:value.y/2,time:time) else { return }
        let next=Point2(x:filtered.x*2,y:filtered.y*2)
        velocity = .init(x:0,y:0)
        if let previous=point,let last=self.time,time>last,prediction>0 {
            let measured=(next-previous)*(1/(time-last)),speed=measured.length
            // A velocity whose entire prediction fits inside the observation noise is
            // not evidence of motion. Extrapolating it makes a stationary hilt wander.
            let noiseSpeed=noise*0.5/prediction
            if speed>noiseSpeed {
                velocity=measured*(min(8,speed)/speed)*(1-pow(noiseSpeed/speed,2))
            }
        }
        point=next;self.time=time
    }

    func at(_ time:Double)->Point2? {
        guard let point,let last=self.time else { return nil }
        return point+velocity*max(0,time-last)
    }
}
