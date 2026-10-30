import Foundation
import SaberCore
import HeadTrackingCore
import TrackingStability

/// Latest body-wrist positions for controller fusion. No gesture, palm axis, depth,
/// prediction, or delayed display clock. The wrist is an explicit hand-position proxy.
public struct CameraPositionTracking {
    private struct Track {
        var filter = AdaptivePointFilter()
        var point: Point2?
        var raw: Point2?
        var time = 0.0
        var first = 0.0
        var count = 0
        var confirmed = false
        var generation: UInt64 = 0
        var sequence: UInt64 = 0
        var strong = false
        var pending: Point2?
    }
    private var tracks: [HandSide: Track] = [:]
    private var latest: HandObservationFrame?
    private var head: HeadTrackingFrame?
    private var sequence: UInt64 = 0
    private var generation: UInt64 = 0
    public init() {}
    @discardableResult public mutating func ingest(_ frame: HandObservationFrame, arrival: Double) -> Bool {
        guard (try? frame.validate()) != nil, arrival.isFinite, arrival >= frame.captureTime,
              arrival-frame.captureTime <= 0.35 else { return false }
        if let old = latest, old.sessionID == frame.sessionID {
            guard frame.sequence > old.sequence, frame.captureTime > old.captureTime else { return false }
        }
        if latest?.sessionID != frame.sessionID || latest?.imageSize != frame.imageSize {
            tracks = [:]; head = nil; generation += 1
        }
        latest = frame
        guard frame.bodies.count <= 1 && frame.quality != .multiplePeople else { tracks = [:]; generation += 1; return true }
        guard let body = frame.bodies.first else { return true }
        let aspect = frame.imageSize.aspect
        var measured: [HandSide: (Point2, Double)] = [:]
        for side in HandSide.allCases {
            if let joint = body.first(where: { $0.name == side.rawValue+"Wrist" }),
               let p = joint.point, let confidence = joint.confidence, confidence >= 0.30 {
                measured[side] = (.init(x: p.x*aspect, y: p.y), confidence)
            }
        }
        if let l = measured[.left]?.0, let r = measured[.right]?.0, l.distance(to: r) < 0.035 {
            // Never transfer ownership while the wrists overlap ambiguously.
            tracks = [:]; generation += 1; return true
        }
        for side in HandSide.allCases {
            guard let (point, confidence) = measured[side] else { continue }
            var track = tracks[side] ?? Track()
            if frame.captureTime-track.time > 0.25 {
                generation += 1; track = Track(); track.generation = generation
            }
            guard confidence >= (track.confirmed ? 0.30 : 0.45) else { continue }
            let dt = frame.captureTime-track.time
            if let previous = track.raw, point.distance(to: previous) > max(0.18, dt*6) {
                if track.pending.map({ point.distance(to: $0) < 0.12 }) != true {
                    track.pending = point; tracks[side] = track; continue
                }
                // A confirmed relocation starts a new segment, never a cross-screen cut.
                generation += 1; track = Track(); track.generation = generation
            }
            track.pending = nil
            if track.count == 0 { track.first = frame.captureTime }
            track.count += 1
            track.confirmed = track.confirmed || (track.count >= 3 && frame.captureTime-track.first >= 0.08-1e-9)
            if let filtered = track.filter.update(x: point.x, y: point.y, time: frame.captureTime) {
                track.point = .init(x: filtered.x/aspect, y: filtered.y)
                track.raw = point; track.time = frame.captureTime; track.sequence = frame.sequence
                track.strong = confidence >= 0.45
                tracks[side] = track
            }
        }
        return true
    }
    public mutating func ingestHead(_ frame: HeadTrackingFrame) {
        if let head, head.metadata.sessionID == frame.metadata.sessionID,
           frame.metadata.sequence <= head.metadata.sequence { return }
        head = frame
    }
    public mutating func packet(now: Double, wallTime: Double) -> CameraPacket? {
        guard let latest, now.isFinite else { return nil }
        sequence += 1
        var output = CameraPacket(version: 3, mode: "position", session: latest.sessionID, sequence: sequence,
                                  sent_at: wallTime, state_time: latest.captureTime)
        guard latest.quality != .multiplePeople, latest.bodies.count <= 1 else { return output }
        for side in HandSide.allCases {
            guard let track = tracks[side], track.confirmed, let point = track.point else { continue }
            let age = now-track.time
            guard age >= 0, age <= 0.35 else { continue }
            let value = CameraHand(position: [point.x, point.y], direction: nil, age_ms: age*1000,
                eligible: track.sequence == latest.sequence && track.strong && age <= 0.25,
                continuity: "position/\(track.generation)")
            if side == .left { output.left = value } else { output.right = value }
        }
        if let head, head.metadata.sessionID.uuidString == latest.sessionID,
           head.state == .tracking, let point = head.selected?.faceCenterProxy {
            let age = now-head.metadata.capturePTSSeconds
            if age >= 0 && age <= 0.35 { output.head = CameraHead(position: [point.x,point.y], age_ms: age*1000) }
        }
        return output
    }
}
