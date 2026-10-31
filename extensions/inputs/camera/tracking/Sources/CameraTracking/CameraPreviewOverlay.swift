import Foundation
import SaberCore
import HeadTrackingCore

/// Local display data, deliberately separate from the Codable network packet.
/// Detector inputs remain visible even when identity or motion checks reject them.
public struct CameraPreviewOverlay: Sendable {
    public enum Role: Sendable { case body, leftHand, rightHand, unknownHand, face }
    public struct Dot: Sendable {
        public let position: Point2
        public let role: Role
        public let confidence: Double
        public let anchorInput: Bool
        public let captureTime: Double
    }
    public struct Line: Sendable {
        public enum Style: Sendable { case landmark, knuckleFit, gripAxis }
        public let start: Point2
        public let end: Point2
        public let role: Role
        public let captureTime: Double
        public var style: Style = .landmark
    }
    public private(set) var dots: [Dot] = []
    public private(set) var lines: [Line] = []
    public let aspect: Double
    public let orientationQuarterTurns: Int

    public init(body: HandObservationFrame? = nil, hands: HandObservationFrame? = nil, head: HeadTrackingFrame? = nil,
                grips: [CameraGripGuide] = []) {
        let reference = [body, hands].compactMap { $0 }.max { $0.captureTime < $1.captureTime }
        let rotations: [HeadInputOrientation] = [.up, .right, .down, .left]
        let size = reference?.imageSize ?? head.map { ImageSize(width: $0.metadata.imageSize.width, height: $0.metadata.imageSize.height) }
        let session = reference?.sessionID ?? head?.metadata.sessionID.uuidString
        aspect = size?.aspect ?? 0.75
        orientationQuarterTurns = reference?.orientationQuarterTurns ?? head.flatMap { rotations.firstIndex(of: $0.metadata.inputOrientation) } ?? 0
        func matches(_ frame: HandObservationFrame) -> Bool {
            frame.sessionID == session && frame.imageSize == size && frame.orientationQuarterTurns == orientationQuarterTurns
        }
        func valid(_ point: Point2, _ confidence: Double) -> Bool {
            point.isFinite && (0...1).contains(point.x) && (0...1).contains(point.y) &&
            confidence.isFinite && confidence > 0 && confidence <= 1
        }
        if let body, matches(body) {
            for person in body.bodies {
                for joint in person {
                    guard let point = joint.point, let confidence = joint.confidence, valid(point, confidence) else { continue }
                    dots.append(.init(position: point, role: .body, confidence: confidence,
                                      anchorInput: joint.name.hasSuffix("Wrist"), captureTime: body.captureTime))
                }
                for pair in [("leftShoulder", "leftElbow"), ("leftElbow", "leftWrist"),
                             ("rightShoulder", "rightElbow"), ("rightElbow", "rightWrist")] {
                    guard let a = person.first(where: { $0.name == pair.0 }), let b = person.first(where: { $0.name == pair.1 }),
                          let p = a.point, let q = b.point, valid(p, a.confidence ?? 0), valid(q, b.confidence ?? 0) else { continue }
                    lines.append(.init(start: p, end: q, role: .body, captureTime: body.captureTime))
                }
            }
        }
        if let hands, matches(hands) {
            let fingers: [[HandJoint]] = [
                [.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip],
                [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
                [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip],
                [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
                [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip], HandJoint.mcps]
            for hand in hands.hands {
                let role: Role = hand.chirality == .left ? .leftHand : hand.chirality == .right ? .rightHand : .unknownHand
                for joint in hand.joints {
                    guard let point = joint.point, let confidence = joint.confidence, valid(point, confidence) else { continue }
                    dots.append(.init(position: point, role: role, confidence: confidence,
                                      anchorInput: joint.name == .wrist || HandJoint.mcps.contains(joint.name), captureTime: hands.captureTime))
                }
                for finger in fingers {
                    for (a, b) in zip(finger, finger.dropFirst()) {
                        guard let p = hand.joint(a, minimum: 0.01), let q = hand.joint(b, minimum: 0.01) else { continue }
                        lines.append(.init(start: p, end: q, role: role, captureTime: hands.captureTime))
                    }
                }
            }
        }
        for grip in grips where grip.sessionID == session && grip.imageSize == size &&
            grip.orientationQuarterTurns == orientationQuarterTurns {
            let role: Role = grip.side == .left ? .leftHand : .rightHand
            lines.append(.init(start: grip.rowStart, end: grip.rowEnd, role: role,
                               captureTime: grip.captureTime, style: .knuckleFit))
            lines.append(.init(start: grip.gripStart, end: grip.gripEnd, role: role,
                               captureTime: grip.captureTime, style: .gripAxis))
        }
        if let head, head.metadata.sessionID.uuidString == session,
           head.metadata.imageSize.width == size?.width, head.metadata.imageSize.height == size?.height,
           rotations.indices.contains(orientationQuarterTurns), head.metadata.inputOrientation == rotations[orientationQuarterTurns] {
            for face in head.candidates where face.boundingBox.isNormalized {
                let b = face.boundingBox, time = head.metadata.capturePTSSeconds
                let corners = [Point2(x: b.x, y: b.y), .init(x: b.x+b.width, y: b.y),
                               .init(x: b.x+b.width, y: b.y+b.height), .init(x: b.x, y: b.y+b.height)]
                for i in corners.indices { lines.append(.init(start: corners[i], end: corners[(i+1)%4], role: .face, captureTime: time)) }
                for p in [Point2(x: b.center.x, y: b.center.y), .init(x: b.center.x, y: b.y), .init(x: b.center.x, y: b.y+b.height)] {
                    dots.append(.init(position: p, role: .face, confidence: face.confidence, anchorInput: true, captureTime: time))
                }
            }
        }
    }

    public func fresh(at now: Double) -> Self {
        func fresh(_ time: Double) -> Bool { now.isFinite && time.isFinite && (0...0.35).contains(now-time) }
        var result = self
        result.dots = dots.filter { fresh($0.captureTime) }
        result.lines = lines.filter { fresh($0.captureTime) }
        return result
    }
}
