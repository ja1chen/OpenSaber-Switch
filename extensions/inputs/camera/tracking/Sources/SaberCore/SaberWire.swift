import Foundation

public enum SaberMessageType: String, Codable, Sendable { case hello, ping, pong, observation, handObservationV3 }
/// Direct LAN stream. Starting sharing on the phone makes observations available to one client.
public struct SaberWireMessage: Codable, Equatable, Sendable {
    public var protocolVersion = 2
    public var type: SaberMessageType
    public var peerName: String?
    public var sessionID: String?
    public var pingID: String?
    public var clientSend: Double?
    public var remoteReceive: Double?
    public var remoteSend: Double?
    public var observation: DepthPoseFrame?
    public var handObservation: HandObservationFrame?
    public var supportedObservationVersions: [Int]?
    public init(type: SaberMessageType) { self.type = type }
    public func validate() throws {
        guard protocolVersion == 2 else { throw PoseError.unsupportedVersion(protocolVersion) }
        for s in [peerName, sessionID, pingID].compactMap({ $0 }) {
            guard !s.isEmpty, s.utf8.count <= 256 else { throw PoseError.invalidFrame }
        }
        for t in [clientSend, remoteReceive, remoteSend].compactMap({ $0 }) {
            guard t.isFinite, t >= 0 else { throw PoseError.invalidFrame }
        }
        if let versions = supportedObservationVersions {
            guard (type == .hello || type == .ping), versions.count <= 4,
                  !versions.isEmpty, Set(versions).count == versions.count, versions.allSatisfy({ (2...3).contains($0) }) else { throw PoseError.invalidFrame }
        }
        switch type {
        case .hello:
            guard peerName != nil, sessionID != nil else { throw PoseError.invalidFrame }
        case .ping: guard pingID != nil, clientSend != nil else { throw PoseError.invalidFrame }
        case .pong:
            guard pingID != nil, clientSend != nil, let r = remoteReceive, let s = remoteSend,
                  s >= r, s - r < 2 else { throw PoseError.invalidFrame }
        case .handObservationV3: guard let handObservation else { throw PoseError.invalidFrame }; try handObservation.validate()
        case .observation: guard let observation else { throw PoseError.invalidFrame }; try observation.validate()
        }
        // Reject mixed-message payloads rather than treating extra data as trusted context.
        guard (type == .hello) == (peerName != nil),
              (type == .hello) == (sessionID != nil),
              (type == .observation) == (observation != nil),
              (type == .handObservationV3) == (handObservation != nil),
              (type == .ping || type == .pong) == (pingID != nil),
              (type == .ping || type == .pong) == (clientSend != nil),
              (type == .pong) == (remoteReceive != nil),
              (type == .pong) == (remoteSend != nil) else { throw PoseError.invalidFrame }
    }
}

public enum SaberWireCodec {
    public static let serviceType = "_saberpose._tcp"
    public static let maximumPayloadBytes = 65_536
    public static func encode(_ message: SaberWireMessage) throws -> Data {
        try message.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let body = try encoder.encode(message)
        guard body.count <= maximumPayloadBytes else { throw PoseError.payloadTooLarge }
        let n = UInt32(body.count)
        var framed = Data([UInt8((n >> 24) & 255), UInt8((n >> 16) & 255), UInt8((n >> 8) & 255), UInt8(n & 255)])
        framed.append(body); return framed
    }
    public static func decodePayload(_ payload: Data) throws -> SaberWireMessage {
        guard !payload.isEmpty, payload.count <= maximumPayloadBytes else { throw PoseError.payloadTooLarge }
        let value = try JSONDecoder().decode(SaberWireMessage.self, from: payload)
        try value.validate(); return value
    }
}

/// Serial-queue-owned bounded incremental framing. Call receive with maximumLength <= 65536.
public struct SaberFrameDecoder {
    private var bytes = Data()
    public init() {}
    public mutating func reset() { bytes.removeAll(keepingCapacity: false) }
    public mutating func append(_ chunk: Data) throws -> [SaberWireMessage] {
        guard chunk.count <= SaberWireCodec.maximumPayloadBytes,
              bytes.count + chunk.count <= 2 * SaberWireCodec.maximumPayloadBytes + 4 else { throw PoseError.payloadTooLarge }
        bytes.append(chunk)
        var messages: [SaberWireMessage] = []
        while bytes.count >= 4 {
            let prefix = Array(bytes.prefix(4))
            let count = Int(UInt32(prefix[0]) << 24 | UInt32(prefix[1]) << 16 | UInt32(prefix[2]) << 8 | UInt32(prefix[3]))
            guard count > 0, count <= SaberWireCodec.maximumPayloadBytes else { throw PoseError.payloadTooLarge }
            guard bytes.count >= count + 4 else { break }
            let payload = Data(bytes.dropFirst(4).prefix(count))
            bytes.removeFirst(count + 4)
            messages.append(try SaberWireCodec.decodePayload(payload))
            guard messages.count <= 256 else { throw PoseError.payloadTooLarge }
        }
        return messages
    }
}

public struct ClockAlignment: Codable, Equatable, Sendable {
    /// hostTime = senderTime + senderToHostOffsetSeconds
    public var senderToHostOffsetSeconds: Double
    public var uncertaintySeconds: Double
    public var measuredAtHostUptime: Double
    public init(senderToHostOffsetSeconds: Double, uncertaintySeconds: Double, measuredAtHostUptime: Double) {
        self.senderToHostOffsetSeconds = senderToHostOffsetSeconds; self.uncertaintySeconds = uncertaintySeconds
        self.measuredAtHostUptime = measuredAtHostUptime
    }
    public func mapped(_ senderTime: Double) -> Double { senderTime + senderToHostOffsetSeconds }
    public func usable(at now: Double) -> Bool {
        senderToHostOffsetSeconds.isFinite && uncertaintySeconds.isFinite && (0...0.05).contains(uncertaintySeconds)
        && measuredAtHostUptime.isFinite && now >= measuredAtHostUptime && now - measuredAtHostUptime <= 10
    }
    public static func estimate(clientSend t0: Double, remoteReceive t1: Double, remoteSend t2: Double,
                                clientReceive t3: Double) -> ClockAlignment? {
        guard [t0,t1,t2,t3].allSatisfy({ $0.isFinite && $0 >= 0 }), t3 >= t0, t2 >= t1 else { return nil }
        let roundTrip = (t3 - t0) - (t2 - t1)
        guard roundTrip >= 0, roundTrip <= 0.1 else { return nil }
        return .init(senderToHostOffsetSeconds: ((t0-t1)+(t3-t2))/2,
                     uncertaintySeconds: roundTrip/2 + 0.001, measuredAtHostUptime: t3)
    }
}
