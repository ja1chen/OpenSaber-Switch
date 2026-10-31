import Foundation
import Network
import XCTest
@testable import CameraTracking

private final class TestClient {
    private let connection: NWConnection
    private let queue = DispatchQueue(label:"sabercam.test.client")
    private let condition = NSCondition()
    private var buffer = Data()
    private var messages: [[String:String]] = []
    private var closed = false
    let ready = DispatchSemaphore(value: 0)
    init(port: UInt16) {
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.ready.signal(); self.receive()
            case .failed, .cancelled: self.condition.lock(); self.closed = true; self.condition.broadcast(); self.condition.unlock()
            default: break
            }
        }
        connection.start(queue: queue)
    }
    func stop() { connection.cancel() }
    func send(_ value: [String:String]) throws {
        var data = try JSONSerialization.data(withJSONObject: value); data.append(10)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }
    private func receive() {
        connection.receive(minimumIncompleteLength:1,maximumLength:4096) { [weak self] data,_,done,error in
            guard let self else { return }
            self.condition.lock()
            if let data { self.buffer.append(data) }
            while let end = self.buffer.firstIndex(of:10) {
                let line = Data(self.buffer.prefix(upTo:end)); self.buffer.removeSubrange(...end)
                if let message = try? JSONSerialization.jsonObject(with:line) as? [String:String] { self.messages.append(message) }
            }
            if done || error != nil { self.closed = true }
            self.condition.broadcast(); let shouldContinue = !self.closed; self.condition.unlock()
            if shouldContinue { self.receive() }
        }
    }
    func next(_ type: String, timeout: TimeInterval = 3) -> [String:String]? {
        condition.lock(); defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let index = messages.firstIndex(where: { $0["type"] == type }) { return messages.remove(at:index) }
            if closed || !condition.wait(until:deadline) { return nil }
        }
    }
    func waitClosed(timeout: TimeInterval = 3) -> Bool {
        condition.lock(); defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while !closed && condition.wait(until:deadline) {}
        return closed
    }
}

final class PhoneBroadcasterTests: XCTestCase {
    private func start(session: UUID = UUID()) throws -> (PhoneBroadcaster,UInt16) {
        let server = PhoneBroadcaster(session:session,port:0,advertise:false,loopbackOnly:true)
        let ready = DispatchSemaphore(value:0)
        let lock = NSLock(); var listening: UInt16 = 0
        server.onListeningPort = { port in lock.lock(); listening = port; lock.unlock(); ready.signal() }
        server.start()
        guard ready.wait(timeout:.now()+5) == .success else { server.stop(); throw NSError(domain:"SaberCam",code:1) }
        lock.lock(); let port = listening; lock.unlock()
        XCTAssertNotEqual(port,0)
        return (server,port)
    }
    private func sample(session: UUID, sequence: UInt64) -> CameraPacket {
        let now = ProcessInfo.processInfo.systemUptime
        var packet = CameraPacket(version:3,mode:"position",session:session.uuidString,sequence:sequence,sent_at:now,state_time:now)
        packet.left = CameraHand(position:[0.2,0.6],direction:nil,age_ms:20,eligible:true,continuity:"wrist/1")
        return packet
    }
    func testDirectConnectionClockAndPosition() throws {
        let id = UUID(), (server,port) = try start(session:id); defer { server.stop() }
        let peer = TestClient(port:port); defer { peer.stop() }
        XCTAssertEqual(peer.ready.wait(timeout:.now()+3),.success)
        let hello = peer.next("hello")
        XCTAssertEqual(hello?["protocol"],"sabercam/1")
        XCTAssertEqual(hello?["session"],id.uuidString)
        try peer.send(["type":"ping","nonce":"1"])
        let pong = peer.next("pong")
        XCTAssertEqual(pong?["nonce"],"1")
        XCTAssertNotNil(Double(pong?["phone_time"] ?? ""))
        var offered = sample(session:id,sequence:1)
        offered.body_space = .init(aspect:0.75,epoch:1,head_height:0.12,age_ms:20,continuity:"head/1")
        server.offer(offered)
        let message = peer.next("frame")
        let payload = try XCTUnwrap(message?["payload"]).data(using:.utf8)!
        let raw = try XCTUnwrap(Data(base64Encoded:payload))
        let packet = try JSONDecoder().decode(CameraPacket.self,from:raw)
        XCTAssertEqual(packet.left?.position,[0.2,0.6])
        XCTAssertEqual(packet.body_space?.head_height,0.12)
        XCTAssertEqual(packet.body_space?.aspect,0.75)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(packet.body_space?.age_ms),20)
        XCTAssertEqual(Set(message?.keys.map { $0 } ?? []),Set(["type","payload"]))
    }
    func testOnlyOnePeerAndReconnectAfterInvalidControl() throws {
        let (server,port) = try start(); defer { server.stop() }
        let first = TestClient(port:port); defer { first.stop() }
        XCTAssertEqual(first.ready.wait(timeout:.now()+3),.success)
        XCTAssertNotNil(first.next("hello"))
        let second = TestClient(port:port); defer { second.stop() }
        XCTAssertTrue(second.waitClosed())
        try first.send(["type":"unexpected"])
        XCTAssertTrue(first.waitClosed())
        let third = TestClient(port:port); defer { third.stop() }
        XCTAssertEqual(third.ready.wait(timeout:.now()+3),.success)
        XCTAssertNotNil(third.next("hello"))
    }
    func testListenerRecoversFromAnOccupiedPortWithoutAnotherStartRequest() throws {
        let (occupied,port)=try start();defer { occupied.stop() }
        let server=PhoneBroadcaster(session:UUID(),port:port,advertise:false,loopbackOnly:true)
        defer { server.stop() }
        let unavailable=DispatchSemaphore(value:0),ready=DispatchSemaphore(value:0)
        server.onNotice={ if !$0.isEmpty { unavailable.signal() } }
        server.onListeningPort={ _ in ready.signal() }
        server.start()
        XCTAssertEqual(unavailable.wait(timeout:.now()+5),.success)
        occupied.stop()
        XCTAssertEqual(ready.wait(timeout:.now()+5),.success)
        let client=TestClient(port:port);defer { client.stop() }
        XCTAssertNotNil(client.next("hello"))
    }
    func testValidPingBurstDoesNotCloseTheConnection() throws {
        let (server,port)=try start();defer { server.stop() }
        let client=TestClient(port:port);defer { client.stop() }
        XCTAssertNotNil(client.next("hello"))
        for n in 0..<30 { try client.send(["type":"ping","nonce":String(n)]) }
        for n in 0..<30 { XCTAssertEqual(client.next("pong")?["nonce"],String(n)) }
    }
    func testGodotReceiverInteropWhenRequested() throws {
        let env = ProcessInfo.processInfo.environment
        guard let readyPath = env["SABERCAM_TEST_READY_FILE"], let breakPath = env["SABERCAM_TEST_BREAK_FILE"],
              let donePath = env["SABERCAM_TEST_DONE_FILE"] else { throw XCTSkip("interop host is not running") }
        func publish(_ port: UInt16) throws {
            try String(port).write(toFile:readyPath,atomically:true,encoding:.utf8)
        }
        var id = UUID(), (server,port) = try start(session:id)
        defer { server.stop() }
        try publish(port)
        let deadline = Date().addingTimeInterval(35)
        var switched = false, sequence: UInt64 = 0
        var mapping = CameraGameMapping()
        while Date() < deadline && !FileManager.default.fileExists(atPath:donePath) {
            if !switched && FileManager.default.fileExists(atPath:breakPath) {
                server.stop(); id = UUID()
                (server,port) = try start(session:id)
                try publish(port); switched = true; sequence = 0
            }
            sequence += 1
            var packet = sample(session:id,sequence:sequence)
            packet.head = .init(position:[0.5,0.75],age_ms:20)
            packet.body_space = .init(aspect:0.75,epoch:1,head_height:0.1,age_ms:20,continuity:"head/1")
            server.offer(mapping.map(packet,now:ProcessInfo.processInfo.systemUptime))
            Thread.sleep(forTimeInterval:0.03)
        }
        XCTAssertTrue(switched,"first connection requested a restart")
        XCTAssertTrue(FileManager.default.fileExists(atPath:donePath),"Godot automatically reconnected and received a new frame")
    }
}
