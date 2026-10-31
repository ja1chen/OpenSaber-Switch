import Foundation
import TrackingStability

/// Stabilizes associated 2D face points without refreshing timestamps or inventing missing observations.
public struct HeadPointStabilizer: Sendable {
    private struct Identity:Equatable,Sendable {
        var session:UUID,track:UUID
        var imageSize:HeadImageSize
        var orientation:HeadInputOrientation
    }
    private var identity:Identity?
    private static func pointFilter() -> AdaptivePointFilter {
        // A noisy face box must not activate the hands' fast-swing response.
        // Every observation still advances the view; stability takes priority here.
        .init(minimumCutoff: 0.7, motionSensitivity: 2, maximumCutoff: 4,
              derivativeCutoff: 1, resetAfter: 0.6)
    }
    private var center=Self.pointFilter()
    private var nose=Self.pointFilter()
    private var leftEye=Self.pointFilter()
    private var rightEye=Self.pointFilter()
    private var previousInputTime: Double?
    public init() {}
    public mutating func reset() { self = .init() }

    public mutating func process(_ frame:HeadTrackingFrame)->HeadTrackingFrame {
        guard frame.state == .tracking,let selected=frame.selected else {
            return frame
        }
        func withoutPoint()->HeadTrackingFrame {
            .init(metadata:frame.metadata,state:.temporarilyLost,selected:nil,candidates:frame.candidates,
                lastTrackID:frame.lastTrackID,finishedUptimeSeconds:frame.finishedUptimeSeconds,
                diagnostic:frame.diagnostic ?? "Invalid or nonmonotonic head point")
        }
        guard frame.metadata.isValid,selected.detection.boundingBox.isNormalized else { return withoutPoint() }
        let current=Identity(session:frame.metadata.sessionID,track:selected.trackID,
            imageSize:frame.metadata.imageSize,orientation:frame.metadata.inputOrientation)
        if identity != current {
            reset();identity=current
        }
        let time=frame.metadata.capturePTSSeconds
        let aspect=Double(frame.metadata.imageSize.width)/Double(frame.metadata.imageSize.height)
        guard time.isFinite, previousInputTime.map({ time > $0 }) ?? true else { return withoutPoint() }
        previousInputTime = time
        let raw = selected.detection.boundingBox.center
        func smooth(_ point:HeadPoint2D?,using filter:inout AdaptivePointFilter)->HeadPoint2D? {
            guard let point,let value=filter.update(x:point.x*aspect,y:point.y,time:time) else { return nil }
            let result=HeadPoint2D(x:value.x/aspect,y:value.y)
            return result.isNormalized ? result:nil
        }
        guard let point=smooth(raw,using:&center) else { return withoutPoint() }
        let box=selected.detection.boundingBox
        let original=selected.detection.landmarks
        let landmarks=HeadLandmarks2D(noseRegionCenter:smooth(original.noseRegionCenter,using:&nose),
            leftEyeRegionCenter:smooth(original.leftEyeRegionCenter,using:&leftEye),
            rightEyeRegionCenter:smooth(original.rightEyeRegionCenter,using:&rightEye))
        let detection=HeadFaceDetection(boundingBox:box,
                                        confidence:selected.detection.confidence,landmarks:landmarks)
        return HeadTrackingFrame(metadata:frame.metadata,state:frame.state,
            selected:HeadObservation(trackID:selected.trackID,detection:detection,stabilizedFaceCenter:point),candidates:frame.candidates,
            lastTrackID:frame.lastTrackID,finishedUptimeSeconds:frame.finishedUptimeSeconds,diagnostic:frame.diagnostic)
    }
}
