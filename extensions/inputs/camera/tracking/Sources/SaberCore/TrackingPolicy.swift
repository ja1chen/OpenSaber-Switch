import Foundation

/// Experimental tuning, serialized into every recording/config hash. Not sensor accuracy claims.
public struct GripGeometryPolicy: Codable, Equatable, Sendable {
    public var minimumConfidence=0.45
    /// Lower release threshold only for an already associated, recently observed hand.
    public var trackingConfidence: Double?
    public var effectiveTrackingConfidence: Double { min(minimumConfidence,trackingConfidence ?? 0.30) }
    public var minimumAxisPixels=8.0
    public var minimumDepth=0.15
    public var maximumDepth=3.0
    public var minimumPalmLength=0.025
    public var maximumPalmLength=0.18
    public var minimumPalmWidth=0.02
    public var maximumPalmWidth=0.16
    public var minimumSinAngle=0.25
    public var depthSigmaFloor=0.003
    public var minimumBaselineSigmaRatio=6.0
    public var maximumPlaneResidual=0.012
    public var maximumDepthMAD=0.035
    public var maximumAngularRate=10*Double.pi
    public var depthPatch=DepthPatchPolicy()
    public init() {}
}
public struct DepthPatchPolicy: Codable, Equatable, Sendable {
    public var minimumFraction=0.75
    public var minimumCoreCount=7
    public var spreadFloor=0.018
    public var spreadDepthRatio=0.025
    public var madFloor=0.006
    public var madDepthRatio=0.01
    public var coreSpreadRatio=0.5
    public init() {}
}
public struct AssociationPolicy: Codable, Equatable, Sendable {
    public var minimumGate=0.06
    public var maximumGate=0.20
    public var bodyWristGate=0.25
    public var ambiguousMargin=0.15
    public var overlapDistance=0.035
    public var trackExpiry=0.5
    public var candidateGap=0.12
    public init() {}
}
