import Foundation
import Darwin
import SaberCore
import MacJoyCon

/// Independent live IMU transport: never waits for a camera frame or its buffer.
final class JoyConSender: @unchecked Sendable {
    private let source = JoyConHIDSource()
    private let fd = socket(AF_INET, SOCK_DGRAM, 0)
    private let session = UUID().uuidString
    private var sequence: UInt64 = 0
    private var generations: [HandSide: UInt64] = [:]
    private var centers: [HandSide: UInt64] = [:]
    private var latest: [HandSide: (ControllerMotionSample, Vector3?)] = [:]
    @MainActor func start() {
        source.onMotion = { [weak self] sample, acceleration in
            guard let self else { return }
            if self.latest[sample.side]?.0.controllerID != sample.controllerID { self.generations[sample.side,default:0] += 1 }
            self.latest[sample.side] = (sample, acceleration)
            self.send(sample.side)
        }
        source.onInvalidated = { [weak self] side in
            guard let self else { return }
            self.latest[side] = nil; self.generations[side,default:0] += 1; self.send(side)
        }
        source.onRecenter = { [weak self] side in
            guard let self else { return }
            self.centers[side,default:0] += 1; self.send(side)
        }
        source.start()
    }
    @MainActor func stop() { source.stop() }
    private func send(_ side: HandSide) {
        precondition(!Thread.isMainThread)
        sequence += 1
        let now = ProcessInfo.processInfo.systemUptime
        var payload: [String: Any] = ["version":1,"session":session,"sequence":sequence,"side":side.rawValue,
            "sent_at":Date().timeIntervalSince1970,"generation":generations[side,default:0],"recenter":centers[side,default:0],"valid":false]
        if let (sample, acceleration) = latest[side], let q = sample.attitude, q.isValid,
           let acceleration, acceleration.isFinite, now >= sample.captureUptimeSeconds, now-sample.captureUptimeSeconds <= 0.25 {
            payload["valid"] = true
            payload["age_ms"] = (now-sample.captureUptimeSeconds)*1000
            payload["quaternion"] = [q.x,q.y,q.z,q.w]
            payload["acceleration"] = [acceleration.x,acceleration.y,acceleration.z]
        }
        guard let bytes = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(26779).bigEndian; addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        _ = bytes.withUnsafeBytes { data in
            withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd,data.baseAddress,data.count,0,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }
    deinit { close(fd) }
}
