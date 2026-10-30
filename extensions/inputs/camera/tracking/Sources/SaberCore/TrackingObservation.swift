import Foundation

public enum HandJoint: String, Codable, CaseIterable, Sendable {
    case wrist, thumbCMC, thumbMP, thumbIP, thumbTip
    case indexMCP, indexPIP, indexDIP, indexTip, middleMCP, middlePIP, middleDIP, middleTip
    case ringMCP, ringPIP, ringDIP, ringTip, littleMCP, littlePIP, littleDIP, littleTip
    public static let mcps: [HandJoint] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
}
public struct Landmark2D: Codable, Equatable, Sendable {
    public var name: HandJoint
    public var point: Point2?
    public var confidence: Double?
    public var invalidReason: String?
    public init(_ name: HandJoint, _ point: Point2?, _ confidence: Double?) {
        self.name=name
        self.point=point.flatMap { $0.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y) ? $0:nil }
        self.confidence=confidence.flatMap { $0.isFinite && (0...1).contains($0) ? $0:nil }
        invalidReason=point != nil && self.point == nil ? "invalidProjection":nil
    }
}
public struct BodyLandmark: Codable, Equatable, Sendable {
    public var name: String
    public var point: Point2?
    public var confidence: Double?
    public init(name: String, point: Point2?, confidence: Double?) { self.name=name; self.point=point; self.confidence=confidence }
    public static let names = ["nose","neck","root","leftShoulder","rightShoulder","leftElbow","rightElbow","leftWrist","rightWrist","leftHip","rightHip","leftKnee","rightKnee","leftAnkle","rightAnkle"]
}
public struct SurfaceLandmark: Codable, Equatable, Sendable {
    public var name: HandJoint
    public var positionC: Vector3
    public var sampledPixel: Point2
    public var validFraction: Double
    public var madMetres: Double
    public init(name: HandJoint, positionC: Vector3, sampledPixel: Point2, validFraction: Double, madMetres: Double) {
        self.name=name; self.positionC=positionC; self.sampledPixel=sampledPixel; self.validFraction=validFraction; self.madMetres=madMetres
    }
}
/// Bounded raw sparse window, before range/MAD rejection. No image or full depth map.
public struct SparseDepthPatch: Codable, Equatable, Sendable {
    public var name: HandJoint
    public var originX: Int; public var originY: Int
    public var width: Int; public var height: Int
    public var values: [Double?]
    public init(name: HandJoint, originX: Int, originY: Int, width: Int, height: Int, values: [Double?]) {
        self.name=name; self.originX=originX; self.originY=originY; self.width=width; self.height=height; self.values=values
    }
}
public enum HandObservationOrigin: String, Codable, Sendable { case visionHand, bodyWristFallback, legacyWrist }
public struct ObservedHand: Codable, Equatable, Sendable {
    /// Per-frame index, never a persistent identity.
    public var index: Int
    public var origin: HandObservationOrigin = .visionHand
    public var chirality: HandSide?
    public var joints: [Landmark2D]
    public var surfaces: [SurfaceLandmark] = []
    public var patches: [SparseDepthPatch] = []
    public init(index: Int, chirality: HandSide?, joints: [Landmark2D]) { self.index=index; self.chirality=chirality; self.joints=joints }
    public func joint(_ name: HandJoint, minimum: Double = 0.45) -> Point2? {
        joints.first { $0.name == name && ($0.confidence ?? -1) >= minimum }?.point
    }
}
public enum DepthObservationStatus: String, Codable, Sendable { case unavailable, paired, dropped, timestampMismatch, badCalibration, noLandmarks }
/// v3 describes observations only. V is upright, unmirrored, bottom-left normalized.
/// Surfaces use canonical C metres, never the legacy optical v2 contract.
public struct HandObservationFrame: Codable, Equatable, Sendable {
    public var schemaVersion = 3
    public var messageType = "handObservationV3"
    public var coordinateSpace = "cameraRightUpTowardViewer"
    public var pointSpace = "imageNormalizedBottomLeftUnmirrored"
    public var processingStage = "rawGeometry"
    public var sessionID: String; public var sourceID: String; public var sequence: UInt64
    public var frameEpoch: UInt64 = 0
    public var calibrationID: String?
    public var captureTime: Double
    public var callbackTime: Double
    public var captureUncertainty: Double?
    public var imageSize: ImageSize
    public var nativeSize: ImageSize
    public var orientationQuarterTurns: Int = 0
    public var modelRevision: String = "unknown"
    public var inferenceDuration: Double = 0
    public var videoPTS: CaptureTimestamp?
    public var configuredCameraFPS: Double?
    public var configuredDepthFPS: Double?
    public var captureDroppedFrames: UInt64?
    public var requestToRawRGB: [Double] = [1,0,0,0,1,0,0,0,1]
    public var visionROI: [Double] = [0,0,1,1]
    public var quality: FrameQuality
    public var bodies: [[BodyLandmark]] = []
    public var hands: [ObservedHand]
    public var depthStatus: DepthObservationStatus = .unavailable
    public var depthDelta: Double?
    public var depthFiltered = false
    public var depthGeometry: SparseDepthGeometry?
    /// Preview only; stripped before recording/estimation. Never interpreted as a measurement.
    public var previewJPEG: Data?
    public init(sessionID: String, sourceID: String, sequence: UInt64, captureTime: Double,
                callbackTime: Double, imageSize: ImageSize, quality: FrameQuality, hands: [ObservedHand]) {
        self.sessionID=sessionID; self.sourceID=sourceID; self.sequence=sequence
        self.captureTime=captureTime; self.callbackTime=callbackTime; self.imageSize=imageSize; self.nativeSize=imageSize
        self.quality=quality; self.hands=hands
    }
    public func validate() throws {
        guard schemaVersion == 3 else { throw PoseError.unsupportedVersion(schemaVersion) }
        guard messageType == "handObservationV3", coordinateSpace == "cameraRightUpTowardViewer",
              pointSpace == "imageNormalizedBottomLeftUnmirrored", processingStage == "rawGeometry",
              [sessionID,sourceID,modelRevision].allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 }),
              calibrationID.map({ !$0.isEmpty && $0.utf8.count <= 128 }) ?? true,
              [captureTime,callbackTime,inferenceDuration].allSatisfy({ $0.isFinite && $0 >= 0 }),
              captureUncertainty.map({ $0.isFinite && (0...1).contains($0) }) ?? true,
              depthDelta.map({ $0.isFinite && (0...2).contains($0) }) ?? true,
              [imageSize,nativeSize].allSatisfy({ (1...16384).contains($0.width) && (1...16384).contains($0.height) }),
              requestToRawRGB == [1,0,0,0,1,0,0,0,1], visionROI == [0,0,1,1],
              configuredCameraFPS.map({ $0.isFinite && (0...240).contains($0) }) ?? true,
              configuredDepthFPS.map({ $0.isFinite && (0...240).contains($0) }) ?? true,
              (0...3).contains(orientationQuarterTurns), hands.count <= 2, bodies.count <= 8,
              Set(hands.map(\.index)).count == hands.count else { throw PoseError.invalidFrame }
        if let jpeg=previewJPEG, jpeg.count > 24_000 { throw PoseError.payloadTooLarge }
        func valid(_ p: Point2?, _ c: Double?) -> Bool {
            (p.map { $0.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y) } ?? true)
            && (c.map { $0.isFinite && (0...1).contains($0) } ?? true)
        }
        for body in bodies {
            guard body.count <= 15, Set(body.map(\.name)).count == body.count,
                  body.allSatisfy({ BodyLandmark.names.contains($0.name) && valid($0.point,$0.confidence) }) else { throw PoseError.invalidFrame }
        }
        for hand in hands {
            guard (0...1).contains(hand.index), hand.joints.count <= 21,
                  Set(hand.joints.map(\.name)).count == hand.joints.count,
                  hand.joints.allSatisfy({ valid($0.point,$0.confidence) }), hand.surfaces.count <= 21, hand.patches.count <= 21,
                  Set(hand.surfaces.map(\.name)).count == hand.surfaces.count,
                  Set(hand.patches.map(\.name)).count == hand.patches.count else { throw PoseError.invalidFrame }
            if !hand.surfaces.isEmpty {
                guard depthStatus == .paired, calibrationID != nil, let delta=depthDelta, delta <= 0.02 else { throw PoseError.invalidFrame }
            }
            for p in hand.surfaces {
                guard p.positionC.isFinite, p.positionC.z < 0, p.positionC.length < 30, p.sampledPixel.isFinite,
                      p.validFraction.isFinite, (0...1).contains(p.validFraction), p.madMetres.isFinite,
                      (0...2).contains(p.madMetres) else { throw PoseError.invalidFrame }
            }
            for p in hand.patches {
                guard (1...7).contains(p.width), (1...7).contains(p.height), p.values.count == p.width*p.height,
                      p.values.allSatisfy({ $0.map { $0.isFinite && $0 > 0 } ?? true }) else { throw PoseError.invalidFrame }
            }
        }
        try depthGeometry?.validate();try videoPTS?.validate()
    }
    public var withoutPreview: Self { var f=self; f.previewJPEG=nil; return f }
}

public enum TimestampQuality: String, Codable, Sendable { case captureMapped, callbackApproximate, callbackApproximateMeasured, synthetic }
public struct ObservationHeader: Codable, Equatable, Sendable {
    public var sourceID: String; public var sessionID: String; public var sequence: UInt64
    public var frameEpoch: UInt64
    public var timeEpoch = "initial"
    public var sourceTime: Double; public var hostCaptureTime: Double?
    public var hostArrivalTime: Double; public var timeUncertainty: Double?
    public var timestampQuality: TimestampQuality
    public var clockMapping: ClockAlignment?
    public var effectiveTime: Double { hostCaptureTime ?? hostArrivalTime }
    public var key: String { "\(sourceID)/\(sessionID)/\(sequence)" }
    public init(sourceID: String, sessionID: String, sequence: UInt64, frameEpoch: UInt64 = 0,
                sourceTime: Double, hostCaptureTime: Double?, hostArrivalTime: Double,
                timeUncertainty: Double?, timestampQuality: TimestampQuality) {
        self.sourceID=sourceID; self.sessionID=sessionID; self.sequence=sequence; self.frameEpoch=frameEpoch
        self.sourceTime=sourceTime; self.hostCaptureTime=hostCaptureTime; self.hostArrivalTime=hostArrivalTime
        self.timeUncertainty=timeUncertainty; self.timestampQuality=timestampQuality
    }
    public func validate() throws {
        guard [sourceID,sessionID].allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 }),
              [sourceTime,hostArrivalTime,effectiveTime].allSatisfy({ $0.isFinite && $0 >= 0 }),
              timeUncertainty.map({ $0.isFinite && (0...0.1).contains($0) }) ?? true,
              effectiveTime <= hostArrivalTime + (timeUncertainty ?? 0) + 0.002,
              timestampQuality != .callbackApproximate || (hostCaptureTime == nil && timeUncertainty == nil)
        else { throw PoseError.invalidFrame }
    }
}
public enum PoseCapability: String, Codable, Sendable { case unavailable, projected2D, metricPositionOnly, relativeOrientation3D, metricPositionAndOrientation3D }
public enum TrackingMode: String, Codable, Sendable { case uninitialized, acquiring, tracking, predicting, lost, reacquiring }
public enum MeasurementSemantic: String, Codable, Sendable {
    case unobserved, projectedGrip, wristImageProxy, longitudinalFallback, palmSurfaceProxy, legacyWristSurface
    case rgbdPalmFrameEstimate, displayRecentered, fullThreeAxisAligned, controllerOnlyAligned
}
public enum EvidenceKind: String, Codable, Sendable { case observed, interpolated, predicted, invalid }
public struct ComponentQuality: Codable, Equatable, Sendable {
    public var evidence: EvidenceKind = .invalid
    public var sourceID: String = "none"
    public var semantic: MeasurementSemantic = .unobserved
    public var errorScale: Double?
    public var age: Double?
    public var timeUncertainty: Double?
    public var timeQuality: TimestampQuality = .callbackApproximate
    public var rejectReason: String?
}
public struct GripOutput: Codable, Equatable, Sendable {
    public var handTrackID: UInt64
    public var side: HandSide
    public var capability: PoseCapability = .unavailable
    public var position2D: Point2?
    public var positionC: Vector3?
    public var orientationC_G: Quaternion?
    public var projectedDirection: Point2?
    public var positionQuality = ComponentQuality()
    public var orientationQuality = ComponentQuality()
    public var lastPositionObservationTime: Double?
    public var lastOrientationObservationTime: Double?
    public var stateTime: Double
    public var publishedAtHostTime: Double
    public var positionPredictionHorizon: Double = 0
    public var orientationPredictionHorizon: Double = 0
    public var frameEpoch: UInt64
    public var continuityID: UInt64
    public var trackingMode: TrackingMode = .uninitialized
    public var hitEligible = false
    public var rawPosition2D: Point2?
    public var planarPositionSemantic: MeasurementSemantic?
    public var visualScale = 1.0
    public var scaleSource: GripScaleSource?
    public var displayDepthMetres: Double?
    public var palmWidthPlane: Double?
    public var displayAxisEstimateC:Vector3?
    public var innovationScore: Double?
    public var candidateCount = 0
    public var candidateSpan = 0.0
    public func validate() throws {
        guard stateTime.isFinite, stateTime >= 0, publishedAtHostTime.isFinite,
              visualScale.isFinite,visualScale>0,
              displayDepthMetres.map({ $0.isFinite && $0>0 }) ?? true,palmWidthPlane.map({ $0.isFinite && $0>0 }) ?? true,
              position2D?.isFinite ?? true, rawPosition2D?.isFinite ?? true,
              positionC.map({ $0.isFinite && $0.z < 0 }) ?? true,
              orientationC_G.map({ $0.isValid && abs($0.norm-1) < 1e-6 }) ?? true,
              displayAxisEstimateC.map({ $0.isFinite && abs($0.length-1)<1e-6 }) ?? true,
              projectedDirection.map({ $0.isFinite && abs($0.length-1) < 1e-6 }) ?? true,
              positionPredictionHorizon.isFinite, positionPredictionHorizon >= 0,
              orientationPredictionHorizon.isFinite, orientationPredictionHorizon >= 0 else { throw PoseError.invalidFrame }
        switch capability {
        case .unavailable: guard position2D == nil, positionC == nil, orientationC_G == nil, projectedDirection == nil, !hitEligible else { throw PoseError.invalidFrame }
        case .projected2D: guard position2D != nil, positionC == nil, orientationC_G == nil else { throw PoseError.invalidFrame }
        case .relativeOrientation3D: guard positionC == nil, orientationC_G != nil else { throw PoseError.invalidFrame }
        case .metricPositionOnly: guard positionC != nil, orientationC_G == nil else { throw PoseError.invalidFrame }
        case .metricPositionAndOrientation3D: guard positionC != nil, orientationC_G != nil else { throw PoseError.invalidFrame }
        }
        if hitEligible {
            guard positionPredictionHorizon == 0, orientationPredictionHorizon == 0,
                  trackingMode == .tracking, positionQuality.evidence != .invalid,
                  positionQuality.timeUncertainty != nil, orientationQuality.timeUncertainty != nil else { throw PoseError.invalidFrame }
        }
    }
}
/// Camera-only position provenance, independent of any visual or controller orientation.
public struct CameraGripEvidence:Equatable,Sendable {
    public var side:HandSide
    public var sourceID:String
    public var sessionID:String
    public var frameEpoch:UInt64
    public var clockEpoch:String
    public var continuityID:String
    public var captureTime:Double
    public var uncertainty:Double?
    public var mappingUncertainty:Double?
    public var quality:TimestampQuality
    public init(side:HandSide,sourceID:String,sessionID:String,frameEpoch:UInt64,clockEpoch:String,continuityID:String,
                captureTime:Double,uncertainty:Double?,mappingUncertainty:Double?,quality:TimestampQuality) {
        self.side=side;self.sourceID=sourceID;self.sessionID=sessionID;self.frameEpoch=frameEpoch;self.clockEpoch=clockEpoch
        self.continuityID=continuityID;self.captureTime=captureTime;self.uncertainty=uncertainty
        self.mappingUncertainty=mappingUncertainty;self.quality=quality
    }
}
/// Filtered image-space points for one associated hand, at an observed camera time.
/// These are display/game tracking estimates, not measured 3D joint positions.
public struct TrackedHandLandmarks:Equatable,Sendable {
    public var side:HandSide
    public var trackID:UInt64
    public var sequence:UInt64
    public var captureTime:Double
    public var joints:[Landmark2D]
}
public struct RenderSnapshot: Equatable, Sendable {
    public var sessionID: String
    public var imageSize: ImageSize
    public var stateTime: Double
    public var publishedAt: Double
    public var grips: [GripOutput]
    public var rejectedEvents: Int
    public var lastRejectReason: String?
    public var historyCount: Int
    public var controllers: [ControllerMotionSample] = []
    public var cameraGeometry:SparseDepthGeometry? = nil
    public var cameraGripEvidence:[CameraGripEvidence] = []
    /// Points at the same presentation time as grips, when still fresh.
    public var handLandmarks:[TrackedHandLandmarks] = []
    /// Most recent accepted camera points, for a live preview without extra frame buffering.
    public var latestHandLandmarks:[TrackedHandLandmarks] = []
    public var visualSequence:UInt64? = nil
}

public struct CaptureTimestamp: Codable, Equatable, Sendable {
    public var value: String; public var timescale: Int32; public var epoch: String; public var flags: UInt32
    public init(value:String,timescale:Int32,epoch:String,flags:UInt32) { self.value=value;self.timescale=timescale;self.epoch=epoch;self.flags=flags }
    public func validate() throws { guard Int64(value) != nil,Int64(epoch) != nil,timescale>0 else { throw PoseError.invalidFrame } }
}
