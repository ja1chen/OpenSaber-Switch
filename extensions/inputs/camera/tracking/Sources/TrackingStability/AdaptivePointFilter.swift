import Foundation

/// Capture-time filter: suppresses stationary noise while responding faster to motion.
/// Coordinates may be scaled before filtering; timestamps must use one monotonic clock.
public struct AdaptivePointFilter: Sendable {
    private var lastTime:Double?
    private var lastRaw:(x:Double,y:Double)?
    private var filtered:(x:Double,y:Double)?
    private var velocity=(x:0.0,y:0.0)
    public init() {}

    public mutating func reset() { self = .init() }

    public mutating func update(x:Double,y:Double,time:Double)->(x:Double,y:Double)? {
        guard x.isFinite,y.isFinite,time.isFinite else { return nil }
        guard let lastTime,let lastRaw,let filtered else {
            self.lastTime=time;self.lastRaw=(x,y);self.filtered=(x,y);return (x,y)
        }
        let dt=time-lastTime
        guard dt>0 else { return nil }
        if dt>0.25 {
            reset();self.lastTime=time;self.lastRaw=(x,y);self.filtered=(x,y);return (x,y)
        }
        func alpha(_ cutoff:Double)->Double { 1/(1+1/(2*Double.pi*cutoff*dt)) }
        let derivativeAlpha=alpha(1.0)
        velocity.x += ((x-lastRaw.x)/dt-velocity.x)*derivativeAlpha
        velocity.y += ((y-lastRaw.y)/dt-velocity.y)*derivativeAlpha
        let cutoff=min(60,1.0+12*hypot(velocity.x,velocity.y))
        let a=alpha(cutoff),result=(x:filtered.x+(x-filtered.x)*a,y:filtered.y+(y-filtered.y)*a)
        self.lastTime=time;self.lastRaw=(x,y);self.filtered=result
        return result
    }
}
