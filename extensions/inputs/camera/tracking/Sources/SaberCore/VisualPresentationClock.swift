import Foundation

/// Absorb capture/processing/network jitter in display time, never in the pose's freshness.
/// Increasing buffering may pause the display clock briefly; it must not play motion backwards.
struct VisualPresentationClock: Sendable {
    private var delay: Double?
    private var previousNow: Double?
    private var previousTime: Double?

    mutating func time(now: Double, observations: [ObservationHeader], configuration: FusionConfiguration) -> Double {
        let minimum=configuration.presentationDelay
        let maximum=max(minimum,configuration.maximumPresentationDelay ?? 0.240)
        let available=observations.filter { $0.hostArrivalTime<=now && now-$0.effectiveTime<=1.2 }
        let ages=available.map { max(0,$0.hostArrivalTime-$0.effectiveTime) }.sorted()
        let times=available.map(\.effectiveTime).sorted()
        let intervals=zip(times,times.dropFirst()).map { $1-$0 }.filter { $0>0 && $0<=0.12 }.sorted()
        let cadence=intervals.isEmpty ? 1.0/60:intervals[intervals.count/2]
        let observed=ages.isEmpty ? minimum:ages[Int(Double(ages.count-1)*0.95)]+cadence+0.010
        let target=min(maximum,max(minimum,observed))
        let dt=max(0,now-(previousNow ?? now))
        // Grow immediately; release at 20 ms/s so the clock cannot lurch forward.
        let next=max(target,(delay ?? target)-0.020*dt)
        let proposed=max(0,now-next)
        let t=previousNow.map { now >= $0 } == true ? max(previousTime ?? proposed,proposed):proposed
        delay=next;previousNow=now;previousTime=t
        return t
    }
}
