import Foundation
import TrackingStability

/// Filters only currently observed points; missing or low-confidence points are never invented.
struct HandLandmarkStabilizer: Sendable {
    private var filters:[HandJoint:AdaptivePointFilter]=[:]

    mutating func update(_ hand:ObservedHand,time:Double,imageSize:ImageSize,minimumConfidence:Double)->ObservedHand {
        var result=hand
        let aspect=imageSize.aspect
        for i in result.joints.indices {
            let joint=result.joints[i]
            guard let point=joint.point,(joint.confidence ?? 0)>=minimumConfidence else {
                result.joints[i].point=nil
                continue
            }
            var filter=filters[joint.name] ?? .init()
            if let filtered=filter.update(x:point.x*aspect,y:point.y,time:time) {
                result.joints[i].point = .init(x:filtered.x/aspect,y:filtered.y)
                filters[joint.name]=filter
            } else { result.joints[i].point=nil }
        }
        return result
    }
}
