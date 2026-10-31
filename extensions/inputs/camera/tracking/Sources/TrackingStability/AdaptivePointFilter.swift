import Foundation

/// Capture-time filter: suppresses stationary noise while responding faster to motion.
/// Coordinates may be scaled before filtering; timestamps must use one monotonic clock.
/// The first sample is returned directly. Later calls update retained state and
/// return immediately; there is no window to fill and no wait for a future frame.
public struct AdaptivePointFilter: Sendable {
    private let minimumCutoff: Double
    private let motionSensitivity: Double
    private let maximumCutoff: Double
    private let derivativeCutoff: Double
    private let resetAfter: Double
    private var lastTime:Double?
    private var lastRaw:(x:Double,y:Double)?
    private var filtered:(x:Double,y:Double)?
    private var velocity=(x:0.0,y:0.0)
    public init(minimumCutoff: Double = 1, motionSensitivity: Double = 12,
                maximumCutoff: Double = 60, derivativeCutoff: Double = 1,
                resetAfter: Double = 0.25) {
        precondition(minimumCutoff.isFinite && minimumCutoff > 0 &&
                     motionSensitivity.isFinite && motionSensitivity >= 0 &&
                     maximumCutoff.isFinite && maximumCutoff >= minimumCutoff &&
                     derivativeCutoff.isFinite && derivativeCutoff > 0 &&
                     resetAfter.isFinite && resetAfter > 0)
        self.minimumCutoff = minimumCutoff; self.motionSensitivity = motionSensitivity
        self.maximumCutoff = maximumCutoff; self.resetAfter = resetAfter
        self.derivativeCutoff = derivativeCutoff
    }

    public mutating func reset() {
        lastTime = nil; lastRaw = nil; filtered = nil; velocity = (0, 0)
    }

    public mutating func update(x:Double,y:Double,time:Double)->(x:Double,y:Double)? {
        guard x.isFinite,y.isFinite,time.isFinite else { return nil }
        guard let lastTime,let lastRaw,let filtered else {
            self.lastTime=time;self.lastRaw=(x,y);self.filtered=(x,y);return (x,y)
        }
        let dt=time-lastTime
        guard dt>0 else { return nil }
        if dt>resetAfter {
            reset();self.lastTime=time;self.lastRaw=(x,y);self.filtered=(x,y);return (x,y)
        }
        func alpha(_ cutoff:Double)->Double { 1/(1+1/(2*Double.pi*cutoff*dt)) }
        let derivativeAlpha=alpha(derivativeCutoff)
        velocity.x += ((x-lastRaw.x)/dt-velocity.x)*derivativeAlpha
        velocity.y += ((y-lastRaw.y)/dt-velocity.y)*derivativeAlpha
        let cutoff=min(maximumCutoff,minimumCutoff+motionSensitivity*hypot(velocity.x,velocity.y))
        let a=alpha(cutoff),result=(x:filtered.x+(x-filtered.x)*a,y:filtered.y+(y-filtered.y)*a)
        self.lastTime=time;self.lastRaw=(x,y);self.filtered=result
        return result
    }
}
