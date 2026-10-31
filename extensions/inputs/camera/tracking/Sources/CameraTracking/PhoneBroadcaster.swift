import Foundation
import Network

/// Advertises one optional local camera source; network work stays off the UI thread.
public final class PhoneBroadcaster: @unchecked Sendable {
    public enum State { case starting, waiting, connected }
    public static let serviceType = "_sabercam._tcp"
    public static let protocolName = "sabercam/1"
    public let session: UUID
    public var onState: ((State) -> Void)?
    public var onNotice: ((String) -> Void)?
    public var onFailure: ((String) -> Void)?
    var onListeningPort: ((UInt16) -> Void)?

    private let port: UInt16
    private let advertise: Bool
    private let loopbackOnly: Bool
    private let queue = DispatchQueue(label: "sabercam.network", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: (CameraPacket, Double)?
    private var flushScheduled = false
    private var listener: NWListener?
    private var peer: NWConnection?
    private var timer: DispatchSourceTimer?
    private var buffer = Data()
    private var stopped = false
    private var sending = false
    private var sendID: UInt64 = 0
    private var lastControl = 0.0
    private var rateStarted = 0.0
    private var rateCount = 0

    public convenience init(session: UUID) {
        self.init(session: session, port: 45810, advertise: true, loopbackOnly: false)
    }
    init(session: UUID, port: UInt16, advertise: Bool, loopbackOnly: Bool) {
        self.session = session; self.port = port; self.advertise = advertise; self.loopbackOnly = loopbackOnly
    }

    public func start() {
        queue.async { [weak self] in self?.startOwned() }
    }
    private func startOwned() {
        guard !stopped, listener == nil else { return }
        onState?(.starting)
        do {
            let parameters = NWParameters.tcp
            parameters.includePeerToPeer = false
            if let tcp = parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options { tcp.noDelay = true }
            let listenPort = port == 0 ? NWEndpoint.Port.any : NWEndpoint.Port(rawValue: port)!
            if loopbackOnly {
                parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: listenPort)
            }
            let listener = try NWListener(using: parameters, on: listenPort)
            if advertise { listener.service = .init(name: "Saber Cam", type: Self.serviceType) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.listener === listener, !self.stopped else { return }
                switch state {
                case .ready:
                    if let port = listener.port { self.onListeningPort?(port.rawValue) }
                    self.onNotice?("")
                    if self.peer == nil { self.onState?(.waiting) }
                case .waiting:
                    self.onNotice?("请允许本地网络访问，确保与 Switch 连接同一 Wi-Fi。")
                case .failed:
                    self.fail("无法开启局域网共享，请检查本地网络权限。")
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] candidate in
                guard let self, !self.stopped else { candidate.cancel(); return }
                self.accept(candidate)
            }
            self.listener = listener
            listener.start(queue: queue)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now()+0.5, repeating: 0.5)
            timer.setEventHandler { [weak self] in
                guard let self, self.peer != nil else { return }
                if ProcessInfo.processInfo.systemUptime-self.lastControl > 15 { self.closePeer() }
            }
            self.timer = timer; timer.resume()
        } catch { fail("无法开启局域网共享，请稍后重试。") }
    }
    public func stop() {
        lock.lock(); pending = nil; lock.unlock()
        queue.async { self.stopOwned() }
    }
    private func stopOwned() {
        guard !stopped else { return }
        stopped = true; timer?.cancel(); timer = nil
        closePeer(notify: false)
        listener?.stateUpdateHandler = nil; listener?.newConnectionHandler = nil
        listener?.cancel(); listener = nil
    }
    private func fail(_ message: String) {
        guard !stopped else { return }
        stopOwned(); onFailure?(message)
    }
    private func accept(_ candidate: NWConnection) {
        guard peer == nil else { candidate.cancel(); return }
        peer = candidate; buffer.removeAll(keepingCapacity: true); sending = false
        lastControl = ProcessInfo.processInfo.systemUptime; rateStarted = lastControl; rateCount = 0
        candidate.stateUpdateHandler = { [weak self, weak candidate] state in
            guard let self, let candidate, self.peer === candidate, !self.stopped else { return }
            switch state {
            case .ready:
                self.sendControl(["type":"hello", "protocol":Self.protocolName, "session":self.session.uuidString], to: candidate)
                self.onState?(.connected); self.receive(candidate); self.scheduleFlush()
            case .failed, .cancelled: self.closePeer()
            default: break
            }
        }
        candidate.start(queue: queue)
    }
    private func closePeer(notify: Bool = true) {
        let old = peer; peer = nil; sending = false; buffer.removeAll(keepingCapacity: true)
        old?.stateUpdateHandler = nil; old?.cancel()
        if notify && !stopped { onState?(.waiting) }
    }
    private func receive(_ candidate: NWConnection) {
        candidate.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self, weak candidate] data, _, complete, error in
            guard let self, let candidate, self.peer === candidate, !self.stopped else { return }
            if let data { self.buffer.append(data) }
            guard self.buffer.count <= 8192 else { self.closePeer(); return }
            while let end = self.buffer.firstIndex(of: 10) {
                let line = Data(self.buffer.prefix(upTo: end)); self.buffer.removeSubrange(...end)
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String:String],
                      object["type"] == "ping", let nonce = object["nonce"],
                      !nonce.isEmpty, nonce.utf8.count <= 20,
                      nonce.utf8.allSatisfy({ (48...57).contains($0) }) else { self.closePeer(); return }
                let now = ProcessInfo.processInfo.systemUptime
                if now-self.rateStarted >= 1 { self.rateStarted = now; self.rateCount = 0 }
                self.rateCount += 1
                guard self.rateCount <= 20 else { self.closePeer(); return }
                self.lastControl = now
                self.sendControl(["type":"pong", "nonce":nonce, "phone_time":String(format:"%.6f",now)], to: candidate)
            }
            if complete || error != nil { self.closePeer(); return }
            self.receive(candidate)
        }
    }
    private func sendControl(_ object: [String:String], to candidate: NWConnection) {
        guard let data = line(object) else { return }
        candidate.send(content: data, completion: .contentProcessed { [weak self, weak candidate] error in
            guard let self, let candidate, self.peer === candidate, error != nil else { return }
            self.closePeer()
        })
    }
    public func offer(_ packet: CameraPacket) {
        guard packet.session == session.uuidString else { return }
        lock.lock(); pending = (packet,ProcessInfo.processInfo.systemUptime)
        let schedule = !flushScheduled; flushScheduled = true; lock.unlock()
        if schedule { queue.async { [weak self] in self?.flush() } }
    }
    private func scheduleFlush() {
        lock.lock(); let schedule = pending != nil && !flushScheduled; if schedule { flushScheduled = true }; lock.unlock()
        if schedule { queue.async { [weak self] in self?.flush() } }
    }
    private func flush() {
        dispatchPrecondition(condition: .onQueue(queue))
        lock.lock(); flushScheduled = false
        guard !stopped, let candidate = peer, candidate.state == .ready, !sending, let item = pending else { lock.unlock(); return }
        pending = nil; lock.unlock()
        let now = ProcessInfo.processInfo.systemUptime
        let waiting = max(0,now-item.1)
        guard waiting <= 0.1 else { scheduleFlush(); return }
        var packet = item.0; packet.sent_at = now
        if packet.left != nil { packet.left!.age_ms += waiting*1000 }
        if packet.right != nil { packet.right!.age_ms += waiting*1000 }
        if packet.head != nil { packet.head!.age_ms += waiting*1000 }
        if (packet.left?.age_ms ?? 0) > 250 { packet.left?.eligible = false }
        if (packet.right?.age_ms ?? 0) > 250 { packet.right?.eligible = false }
        if (packet.left?.age_ms ?? 0) > 350 { packet.left = nil }
        if (packet.right?.age_ms ?? 0) > 350 { packet.right = nil }
        if (packet.head?.age_ms ?? 0) > 350 { packet.head = nil }
        guard let bytes = try? JSONEncoder().encode(packet),
              let data = line(["type":"frame", "payload":bytes.base64EncodedString()]) else { return }
        sending = true; sendID += 1; let token = sendID
        candidate.send(content: data, completion: .contentProcessed { [weak self, weak candidate] error in
            guard let self, let candidate, self.peer === candidate, !self.stopped else { return }
            self.sending = false
            if error != nil { self.closePeer() } else { self.scheduleFlush() }
        })
        queue.asyncAfter(deadline: .now()+0.5) { [weak self, weak candidate] in
            guard let self, let candidate, self.peer === candidate, !self.stopped, self.sending, self.sendID == token else { return }
            self.closePeer()
        }
    }
    private func line(_ object: [String:String]) -> Data? {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
        data.append(10); return data
    }
}
