import SaberCore

/// Image-plane arm geometry. Inference never becomes a raw wrist observation.
struct CameraArmBasis {
    let elbow: Point2
    let axis: Point2
    let confidence: Double
    private var normal: Point2 { .init(x:-axis.y,y:axis.x) }

    static func joint(_ name: String, body: [BodyLandmark], aspect: Double) -> (Point2,Double)? {
        guard let joint = body.first(where: { $0.name == name }),
              let p = joint.point, let confidence = joint.confidence, confidence >= 0.45 else { return nil }
        return (.init(x:p.x*aspect,y:p.y),confidence)
    }
    init?(side: HandSide, body: [BodyLandmark], aspect: Double) {
        guard let shoulder = Self.joint(side.rawValue+"Shoulder",body:body,aspect:aspect),
              let elbow = Self.joint(side.rawValue+"Elbow",body:body,aspect:aspect) else { return nil }
        let upper = elbow.0-shoulder.0
        guard upper.length > 1e-6 else { return nil }
        self.elbow = elbow.0; axis = upper*(1/upper.length)
        confidence = min(shoulder.1,elbow.1)
    }
    func local(_ point: Point2) -> Point2 {
        let delta = point-elbow
        return .init(x:delta.x*axis.x+delta.y*axis.y,y:delta.x*normal.x+delta.y*normal.y)
    }
    func image(_ point: Point2) -> Point2 { elbow+axis*point.x+normal*point.y }
}

/// Retains the last observed elbow-to-grip length and angle relative to the upper
/// arm. Hidden elbow flexion and depth cannot be recovered from this 2D estimate.
struct CameraArmFallback {
    private struct Reference { let localGrip: Point2; let confidence: Double; let isGrip: Bool }
    private var references: [HandSide:Reference] = [:]

    mutating func learn(side: HandSide, point: Point2, confidence: Double, isGrip: Bool,
                        body: [BodyLandmark], aspect: Double) {
        guard confidence >= 0.45, let basis = CameraArmBasis(side:side,body:body,aspect:aspect) else { return }
        references[side] = .init(localGrip:basis.local(point),confidence:min(confidence,basis.confidence),isGrip:isGrip)
    }
    func estimate(side: HandSide, body: [BodyLandmark], aspect: Double) -> (Point2,Double,Bool)? {
        guard let reference = references[side],
              let basis = CameraArmBasis(side:side,body:body,aspect:aspect) else { return nil }
        return (basis.image(reference.localGrip),min(reference.confidence,basis.confidence),reference.isGrip)
    }
}
