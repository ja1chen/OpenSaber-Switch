import Foundation
import HeadTrackingCore

/// An image scale for arcade mapping, never a depth or body-size measurement.
/// Only face geometry contributes; wrist separation cannot change this scale.
struct FaceScaleTracker {
    struct Sample {
        let height: Double
        let time: Double
        let track: UUID
    }
    private struct Geometry: Equatable {
        let session: UUID
        let size: HeadImageSize
        let orientation: HeadInputOrientation
    }
    private var geometry: Geometry?
    private var previousTime: Double?
    private(set) var sample: Sample?

    mutating func update(_ frame: HeadTrackingFrame) {
        let key = Geometry(session: frame.metadata.sessionID, size: frame.metadata.imageSize,
                           orientation: frame.metadata.inputOrientation)
        if geometry != key { self = .init(); geometry = key }
        guard frame.metadata.isValid, frame.state == .tracking,
              let selected = frame.selected, selected.detection.confidence >= 0.45 else {
            return
        }
        let box = selected.detection.boundingBox, time = frame.metadata.capturePTSSeconds
        guard box.isNormalized, (0.025...0.6).contains(box.height),
              box.height * Double(frame.metadata.imageSize.height) >= 20,
              box.x > 0.005, box.y > 0.005, box.x + box.width < 0.995, box.y + box.height < 0.995,
              previousTime.map({ time > $0 }) ?? true else { return }
        let dt = min(time - (previousTime ?? time), 0.1)
        previousTime = time
        var height = box.height
        if let old = sample {
            // Log space gives approaching and receding the same relative response.
            let error = log(box.height / old.height)
            let step = abs(error) <= log(1.02) ? 0 : error * (1 - exp(-dt / 0.25))
            let maximumStep = log(2) * dt
            height = old.height * exp(min(maximumStep, max(-maximumStep, step)))
        }
        sample = Sample(height: height, time: time, track: selected.trackID)
    }
}
