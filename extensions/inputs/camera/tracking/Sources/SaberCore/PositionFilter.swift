import Foundation

public struct FusionConfiguration: Codable, Equatable, Sendable {
    public var version = "grip-fusion-1"
    public var depthEnabled = false
    public var imuEnabled = true
    public var antiJump = true
    public var identityEnabled = true
    public var presentationDelay = 0.060
    /// Nil uses a 240 ms ceiling. The 60 ms setting remains the minimum for fast sources.
    public var maximumPresentationDelay: Double?
    public var historySeconds = 1.0
    public var eventCapacity = 512 // per source, per side
    public var positionPrediction = 0.080
    public var orientationPrediction = 0.020
    public var imuInterpolationGap = 0.040
    public var positionInterpolationGap = 0.050
    public var acquisitionSpan = 0.080
    public var candidateWindow = 0.120
    public var metricProcessNoise = 25.0
    public var planarProcessNoise = 30.0
    public var metricGate = 16.0
    public var planarGate = 12.0
    /// Local game adapters may select a bounded age budget; default preserves reference behavior.
    public var maximumHitAge = 0.100
    public var metricHitTesting = false
    public var imuHitTesting = false
    public var bladeLengthPlane = 0.65
    public var bladeLengthMetres = 0.60
    public var handleForwardMetres = 0.06
    public var geometry=GripGeometryPolicy()
    public var association=AssociationPolicy()
    public var profiles = HandSide.allCases.map { GripProfile(side:$0) }
    public init() {}
    public func validate() throws {
        guard (0...1).contains(geometry.minimumConfidence),geometry.minimumAxisPixels>0,
              geometry.trackingConfidence.map({ $0.isFinite && $0>=0 && $0<=geometry.minimumConfidence }) ?? true,
              maximumPresentationDelay.map({ $0.isFinite && $0>=presentationDelay && $0<=0.5 }) ?? true,
              geometry.minimumDepth>0,geometry.maximumDepth>geometry.minimumDepth,
              geometry.minimumPalmLength>0,geometry.maximumPalmLength>geometry.minimumPalmLength,
              geometry.minimumPalmWidth>0,geometry.maximumPalmWidth>geometry.minimumPalmWidth,
              (0...1).contains(geometry.minimumSinAngle),geometry.depthSigmaFloor>0,
              geometry.maximumAngularRate>0,geometry.maximumPlaneResidual>0,
              (0...1).contains(geometry.depthPatch.minimumFraction),(1...49).contains(geometry.depthPatch.minimumCoreCount),
              association.minimumGate>0,association.maximumGate>=association.minimumGate,
              bladeLengthPlane.isFinite,bladeLengthPlane>0,bladeLengthMetres.isFinite,bladeLengthMetres>0,
              handleForwardMetres.isFinite,(0.02...0.15).contains(handleForwardMetres) else { throw PoseError.invalidFrame }
        guard [presentationDelay,historySeconds,positionPrediction,orientationPrediction,imuInterpolationGap,
               positionInterpolationGap,acquisitionSpan,candidateWindow,metricProcessNoise,planarProcessNoise,metricGate,planarGate].allSatisfy({ $0.isFinite && $0>=0 }),
              (0...0.5).contains(presentationDelay), (0.01...0.25).contains(maximumHitAge), (0.2...3).contains(historySeconds), (8...4096).contains(eventCapacity),
              positionPrediction<=0.08,orientationPrediction<=0.02,acquisitionSpan>=0.08,candidateWindow>=acquisitionSpan,
              metricProcessNoise>0,planarProcessNoise>0,metricGate>0,planarGate>0,
              profiles.count == 2, Set(profiles.map(\.side)).count == 2,
              profiles.allSatisfy({ $0.rotationH_G.isValid && $0.offsetHMetres.isFinite && $0.inPlaneAngle.isFinite && $0.offsetRadial.isFinite && $0.offsetDistal.isFinite && (0...1).contains($0.anchorFraction) }) else { throw PoseError.invalidFrame }
    }
}
public struct AxisPV: Equatable, Sendable {
    public var position: Double; public var velocity: Double
    public var p00: Double; public var p01: Double; public var p11: Double
    public mutating func predict(dt: Double, q: Double) {
        guard dt>0 else { return }
        position += velocity*dt
        p00 += 2*dt*p01+dt*dt*p11+q*dt*dt*dt/3
        p01 += dt*p11+q*dt*dt/2
        p11 += q*dt
    }
    public mutating func update(_ z: Double, variance r: Double) {
        let s=p00+r, k0=p00/s, k1=p01/s, residual=z-position
        let a=p00, b=p01, c=p11
        position += k0*residual; velocity += k1*residual
        // Joseph form, preserving symmetry without subtracting nearly equal covariances.
        p00=(1-k0)*(1-k0)*a+k0*k0*r
        p01=(1-k0)*(b-k1*a)+k0*k1*r
        p11=c-2*k1*b+k1*k1*a+k1*k1*r
    }
}
struct PositionTrack: Sendable {
    struct Candidate: Sendable { var time: Double; var value: [Double]; var sigma: Double; var key: String }
    var axes: [AxisPV] = []
    var time=0.0
    var lastAccepted: Double?
    var candidates: [Candidate] = []
    var mode: TrackingMode = .uninitialized
    var segment="empty"
    var confirmation=0
    var innovation: Double?
    var errorScale=0.015
    var reason: String?
    var raw: [Double]?
    var semanticKey=""
    private var anchor=GripAnchorStabilizer()
    var value: [Double]? {
        if let point=anchor.point { return [point.x,point.y] }
        return axes.isEmpty ? nil:axes.map(\.position)
    }
    mutating func ingest(_ values: [Double], time t: Double, sigma: Double, uncertainty: Double?, key: String,
                         semantic: String, metric: Bool, config: FusionConfiguration) {
        raw=values; errorScale=sigma
        if semanticKey != semantic {
            self=PositionTrack(); semanticKey=semantic; raw=values; errorScale=sigma
        }
        var predicted=axes
        let dt=max(0,t-time)
        for j in predicted.indices { predicted[j].predict(dt:dt,q:metric ? config.metricProcessNoise:config.planarProcessNoise) }
        let speed=sqrt(predicted.reduce(0) { $0+$1.velocity*$1.velocity })
        let variance=sigma*sigma+pow(speed*(uncertainty ?? 0.03),2)
        let score=predicted.isEmpty ? Double.infinity : values.enumerated().reduce(0.0) {
            $0+pow($1.element-predicted[$1.offset].position,2)/(predicted[$1.offset].p00+variance)
        }
        innovation=score.isFinite ? score:nil
        let recent=lastAccepted.map { t-$0 <= config.positionPrediction+config.positionInterpolationGap } ?? false
        if !predicted.isEmpty && recent && (!config.antiJump || score <= (metric ? config.metricGate:config.planarGate)) {
            axes=predicted
            for j in axes.indices { axes[j].update(values[j],variance:variance) }
            if !metric {
                anchor.ingest(.init(x:values[0],y:values[1]),time:t,noise:sigma,prediction:config.positionPrediction)
            }
            time=t; lastAccepted=t; candidates=[]; reason=nil
            if mode == .reacquiring { confirmation += 1; if confirmation >= 2 { mode = .tracking } }
            else { mode = .tracking }
            return
        }
        reason=axes.isEmpty ? "acquiring":(recent ? "innovationTooLarge":"reacquiring")
        if mode == .tracking { mode = .predicting }
        if axes.isEmpty { mode = .acquiring }
        if let prev=candidates.last {
            let d=t-prev.time
            let distance=sqrt(zip(values,prev.value).reduce(0) { $0+pow($1.0-$1.1,2) })
            if d <= 0 || d>config.association.candidateGap || distance/d > (metric ? 12:10) { candidates=[] }
        }
        candidates.append(.init(time:t,value:values,sigma:sigma,key:key))
        // Three samples span 133 ms at 15 FPS, so a fixed 120 ms window can never
        // acquire. Retain the last three continuous candidates, bounded by two allowed gaps.
        let lastThreeSpan=t-candidates[max(0,candidates.count-3)].time
        let window=max(config.candidateWindow,min(2*config.association.candidateGap,lastThreeSpan))
        candidates.removeAll { t-$0.time > window+1e-9 }
        if candidates.count>64 { candidates=candidates.enumerated().filter { $0.offset%2 == 0 || $0.offset == candidates.count-1 }.map(\.element) }
        guard candidates.count>=3, let first=candidates.first, t-first.time >= config.acquisitionSpan-1e-9 else { return }
        let n=Double(candidates.count), meanT=candidates.reduce(0) { $0+$1.time }/n
        let denom=candidates.reduce(0) { $0+pow($1.time-meanT,2) }
        guard denom>1e-8 else { return }
        var slope=[Double](), mean=[Double]()
        for j in values.indices {
            let m=candidates.reduce(0) { $0+$1.value[j] }/n
            mean.append(m); slope.append(candidates.reduce(0) { $0+($1.time-meanT)*($1.value[j]-m) }/denom)
        }
        let rms=sqrt(candidates.reduce(0) { sum,c in sum+values.indices.reduce(0) { $0+pow(c.value[$1]-mean[$1]-slope[$1]*(c.time-meanT),2) } }/n)
        guard rms<=max(0.04,3*sigma) else { reason="candidateInconsistent"; return }
        let initial=axes.isEmpty
        axes=values.indices.map { AxisPV(position:values[$0],velocity:slope[$0],p00:variance,p01:0,p11:4) }
        anchor = .init()
        if !metric {
            anchor.ingest(.init(x:values[0],y:values[1]),time:t,noise:sigma,prediction:config.positionPrediction)
        }
        time=t; lastAccepted=t; segment=key; confirmation=0
        mode=initial ? .tracking:.reacquiring; reason=initial ? nil:"reacquiring"; candidates=[]
    }
    func at(_ t: Double, config: FusionConfiguration, metric: Bool) -> [Double]? {
        guard let lastAccepted, t>=time-1e-9, t-lastAccepted<=config.positionPrediction+1e-9 else { return nil }
        if !metric,let point=anchor.at(t) { return [point.x,point.y] }
        var p=axes
        for j in p.indices { p[j].predict(dt:max(0,t-time),q:metric ? config.metricProcessNoise:config.planarProcessNoise) }
        return p.map(\.position)
    }
}
