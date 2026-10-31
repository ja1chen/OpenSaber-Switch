#if canImport(Vision) && canImport(AVFoundation)
import Foundation
import Vision
import CoreVideo
import ImageIO
import SaberCore

/// Reusable on macOS/iOS. Call from one serial inference queue. Never imports SwiftUI/AppKit.
public final class VisionObservation {
    public private(set) var lastObservation: HandObservationFrame?
    private let bodyRequest = VNDetectHumanBodyPoseRequest()
    private let handRequest = VNDetectHumanHandPoseRequest()
    private let handQueue = DispatchQueue(label: "saber.vision.hand", qos: .userInitiated)
    private final class HandPass {
        var error: Error?
        var duration = 0.0
    }
    public var minimumConfidence: Float = 0.35

    private let detectHands: Bool
    private let detectBody: Bool
    public init(detectHands: Bool = false, detectBody: Bool = true) {
        self.detectHands = detectHands; self.detectBody = detectBody
        handRequest.maximumHandCount = 2
    }

    /// A mirrored EXIF orientation would violate the schema; normalize to its rotation component.
    public static func unmirrored(_ orientation: CGImagePropertyOrientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .upMirrored: return .up
        case .downMirrored: return .down
        case .leftMirrored: return .left
        case .rightMirrored: return .right
        default: return orientation
        }
    }
    public static func imageSize(_ pixel: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> ImageSize {
        let rotation = unmirrored(orientation)
        let rotated = rotation == .left || rotation == .right
        let width = CVPixelBufferGetWidth(pixel), height = CVPixelBufferGetHeight(pixel)
        return .init(width: rotated ? height : width, height: rotated ? width : height)
    }

    public func estimate(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation,
                         sessionID: String, sequence: UInt64, captureTimestamp: Double,
                         source: PoseSource) throws -> HandObservationFrame {
        lastObservation = nil
        let started = ProcessInfo.processInfo.systemUptime
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: Self.unmirrored(orientation), options: [:])
        // Only visual-direction mode joins both requests for one image. Position
        // mode uses independent body-only and hand-only latest-frame workers.
        let handPass = HandPass()
        let completed = DispatchGroup()
        if detectHands && detectBody {
        completed.enter()
        handQueue.async { [handRequest] in
            defer { completed.leave() }
            let start = ProcessInfo.processInfo.systemUptime
            do {
                let handHandler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer,
                    orientation: Self.unmirrored(orientation), options: [:])
                try handHandler.perform([handRequest])
            } catch { handPass.error = error }
            handPass.duration = ProcessInfo.processInfo.systemUptime - start
        }
        }
        do {
            if detectBody { try handler.perform([bodyRequest]) }
            else if detectHands { try handler.perform([handRequest]) }
        }
        catch { completed.wait(); throw error }
        completed.wait()
        if let error = handPass.error { throw error }
        let size = Self.imageSize(pixelBuffer, orientation: orientation)
        let bodies = detectBody ? bodyRequest.results ?? [] : []
        // Preserve all reported landmarks before confidence, body/hand association or smoothing.
        var observation = HandObservationFrame(sessionID: sessionID, sourceID: PoseFrame.processSourceID,
            sequence: sequence, captureTime: captureTimestamp, callbackTime: started, imageSize: size,
            quality: bodies.count > 1 ? .multiplePeople : bodies.isEmpty ? .noPerson : .singlePerson,
            hands: (detectHands ? handRequest.results ?? [] : []).prefix(2).enumerated().map { index, hand in
                let names: [(HandJoint, VNHumanHandPoseObservation.JointName)] = [
                    (.wrist,.wrist), (.thumbCMC,.thumbCMC), (.thumbMP,.thumbMP), (.thumbIP,.thumbIP), (.thumbTip,.thumbTip),
                    (.indexMCP,.indexMCP), (.indexPIP,.indexPIP), (.indexDIP,.indexDIP), (.indexTip,.indexTip),
                    (.middleMCP,.middleMCP), (.middlePIP,.middlePIP), (.middleDIP,.middleDIP), (.middleTip,.middleTip),
                    (.ringMCP,.ringMCP), (.ringPIP,.ringPIP), (.ringDIP,.ringDIP), (.ringTip,.ringTip),
                    (.littleMCP,.littleMCP), (.littlePIP,.littlePIP), (.littleDIP,.littleDIP), (.littleTip,.littleTip)]
                return ObservedHand(index: index, chirality: hand.chirality == .left ? .left : hand.chirality == .right ? .right : nil,
                    joints: names.map { name, key in
                        let point = try? hand.recognizedPoint(key)
                        return Landmark2D(name, point.map { Point2(x: $0.location.x, y: $0.location.y) }, point.map { Double($0.confidence) })
                    })
            })
        let bodyNames: [(String, VNHumanBodyPoseObservation.JointName)] = [
            ("nose",.nose), ("neck",.neck), ("root",.root), ("leftShoulder",.leftShoulder), ("rightShoulder",.rightShoulder),
            ("leftElbow",.leftElbow), ("rightElbow",.rightElbow), ("leftWrist",.leftWrist), ("rightWrist",.rightWrist),
            ("leftHip",.leftHip), ("rightHip",.rightHip), ("leftKnee",.leftKnee), ("rightKnee",.rightKnee),
            ("leftAnkle",.leftAnkle), ("rightAnkle",.rightAnkle)]
        observation.bodies = bodies.prefix(8).map { body in bodyNames.map { name, key in
            let point = try? body.recognizedPoint(key)
            return BodyLandmark(name: name, point: point.map { Point2(x:$0.location.x,y:$0.location.y) }, confidence: point.map { Double($0.confidence) })
        } }
        observation.nativeSize = .init(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        switch Self.unmirrored(orientation) {
        case .right: observation.orientationQuarterTurns = 1
        case .down: observation.orientationQuarterTurns = 2
        case .left: observation.orientationQuarterTurns = 3
        default: observation.orientationQuarterTurns = 0
        }
        observation.modelRevision = "Vision body=\(bodyRequest.revision) hand=\(handRequest.revision)"
        observation.inferenceDuration = ProcessInfo.processInfo.systemUptime - started
        lastObservation = observation
        return observation
    }
}
#endif
