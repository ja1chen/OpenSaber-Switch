import XCTest
import CSDL3
import SaberCore
@testable import MacJoyCon

private final class LockedSamples<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []
    var snapshot: [Value] { lock.lock(); defer { lock.unlock() }; return values }
    func append(_ value: Value) { lock.lock(); values.append(value); lock.unlock() }
    func removeAll() { lock.lock(); values.removeAll(); lock.unlock() }
}

@MainActor
final class JoyConTriggerTests: XCTestCase {
    private func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.04)) }
    private func device(_ product: UInt16) throws -> (UInt32, OpaquePointer) {
        var desc = SDL_VirtualJoystickDesc()
        desc.version = UInt32(MemoryLayout<SDL_VirtualJoystickDesc>.size)
        desc.type = UInt16(SDL_JOYSTICK_TYPE_GAMEPAD.rawValue)
        desc.vendor_id = 0x057e; desc.product_id = product
        desc.naxes = 6; desc.axis_mask = 63; desc.nbuttons = 16; desc.button_mask = 65535
        let sensors = [SDL_VirtualJoystickSensorDesc(type: SDL_SENSOR_GYRO, rate: 200),
                       SDL_VirtualJoystickSensorDesc(type: SDL_SENSOR_ACCEL, rate: 200)]
        desc.nsensors = 2
        desc.SetSensorsEnabled = { _, _ in true }
        let id = sensors.withUnsafeBufferPointer { buffer in
            desc.sensors = buffer.baseAddress
            return "Saber synthetic trigger test".withCString { name in
                desc.name = name
                return SDL_AttachVirtualJoystick(&desc)
            }
        }
        XCTAssertNotEqual(id, 0, String(cString: SDL_GetError()))
        let joystick = try XCTUnwrap(SDL_OpenJoystick(id))
        _ = SDL_SetJoystickVirtualAxis(joystick, 4, -32768)
        _ = SDL_SetJoystickVirtualAxis(joystick, 5, -32768)
        return (id, joystick)
    }
    func testAutomaticPhysicalSidesAndTriggerRecenterOncePerPress() throws {
        let source = JoyConHIDSource(physicalInput: false)
        let requests = LockedSamples<HandSide>()
        source.onRecenter = { requests.append($0) }
        source.start()
        defer { source.stop() }
        let left = try device(0x2006), right = try device(0x2007)
        defer {
            SDL_CloseJoystick(left.1); SDL_CloseJoystick(right.1)
            _ = SDL_DetachVirtualJoystick(left.0); _ = SDL_DetachVirtualJoystick(right.0)
        }
        spin(); spin()
        let l = try XCTUnwrap(source.devices.first { $0.name == "Joy-Con (L)" })
        let r = try XCTUnwrap(source.devices.first { $0.name == "Joy-Con (R)" })
        XCTAssertEqual(l.boundHand, .left); XCTAssertEqual(r.boundHand, .right)
        requests.removeAll()
        _ = SDL_SetJoystickVirtualAxis(left.1, 4, 32767); spin()
        XCTAssertEqual(requests.snapshot, [.left])
        _ = SDL_SetJoystickVirtualAxis(left.1, 4, 32767); spin()
        XCTAssertEqual(requests.snapshot, [.left])
        _ = SDL_SetJoystickVirtualAxis(right.1, 5, 32767); spin()
        XCTAssertEqual(requests.snapshot, [.left, .right])
        _ = SDL_SetJoystickVirtualButton(left.1, Int32(SDL_GAMEPAD_BUTTON_BACK.rawValue), true); spin()
        XCTAssertEqual(requests.snapshot, [.left, .right])
        _ = SDL_SetJoystickVirtualAxis(left.1, 4, -32768); spin()
        _ = SDL_SetJoystickVirtualAxis(left.1, 4, 32767); spin()
        XCTAssertEqual(requests.snapshot, [.left, .right, .left])
        _ = SDL_SetJoystickVirtualButton(left.1,Int32(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER.rawValue),true);spin()
        XCTAssertEqual(requests.snapshot.count,3,"overlapping L/ZL press must not recenter twice")
        _ = SDL_SetJoystickVirtualAxis(left.1,4,-32768);spin()
        _ = SDL_SetJoystickVirtualAxis(left.1,4,1000);spin()
        XCTAssertEqual(requests.snapshot.count,3,"held shoulder keeps the combined press latched")
        _ = SDL_SetJoystickVirtualAxis(left.1,4,-32768);spin()
        _ = SDL_SetJoystickVirtualButton(left.1,Int32(SDL_GAMEPAD_BUTTON_LEFT_SHOULDER.rawValue),false);spin()
        _ = SDL_SetJoystickVirtualAxis(left.1,4,1000);spin()
        XCTAssertEqual(requests.snapshot.count,4,"0.5 trigger threshold rearms after both buttons release")
    }
    func testReconnectionRestoresPhysicalSideWithoutBinding() throws {
        let source = JoyConHIDSource(physicalInput: false)
        source.start()
        defer { source.stop() }
        let first = try device(0x2007)
        spin(); spin()
        let old = try XCTUnwrap(source.devices.first)
        XCTAssertEqual(old.boundHand, .right)
        SDL_CloseJoystick(first.1); _ = SDL_DetachVirtualJoystick(first.0)
        spin()
        XCTAssertTrue(source.devices.isEmpty)
        let second = try device(0x2007)
        defer { SDL_CloseJoystick(second.1); _ = SDL_DetachVirtualJoystick(second.0) }
        spin(); spin()
        let new = try XCTUnwrap(source.devices.first)
        XCTAssertEqual(new.boundHand, .right)
        XCTAssertNotEqual(new.id, old.id)
    }

    func testSensorBasisLatestSamplesAndDuplicateTimestamps() throws {
        let source = JoyConHIDSource(physicalInput: false)
        let samples = LockedSamples<ControllerMotionSample>()
        let accelerations = LockedSamples<Vector3>()
        let delivered = DispatchSemaphore(value:0)
        source.onMotion = { sample, acceleration in
            XCTAssertFalse(Thread.isMainThread)
            samples.append(sample); if let acceleration { accelerations.append(acceleration) }
            delivered.signal()
        }
        source.start(); defer { source.stop() }
        let left = try device(0x2006)
        defer { SDL_CloseJoystick(left.1); _ = SDL_DetachVirtualJoystick(left.0) }
        spin(); spin()
        func send(_ time: UInt64) {
            let a: [Float] = [0,0,-9.81], g: [Float] = [1,0,0]
            XCTAssertTrue(a.withUnsafeBufferPointer { SDL_SendJoystickVirtualSensorData(left.1,SDL_SENSOR_ACCEL,time,$0.baseAddress,3) })
            XCTAssertTrue(g.withUnsafeBufferPointer { SDL_SendJoystickVirtualSensorData(left.1,SDL_SENSOR_GYRO,time,$0.baseAddress,3) })
            spin()
        }
        send(1_000_000_000); send(1_005_000_000)
        let sample = try XCTUnwrap(samples.snapshot.last)
        XCTAssertEqual(sample.side,.left); XCTAssertNotNil(sample.attitude)
        XCTAssertEqual(sample.rotationRate?.x,1); XCTAssertEqual(accelerations.snapshot.last!.y,9.81,accuracy:0.001)
        let count = samples.snapshot.count
        send(1_005_000_000)
        XCTAssertEqual(samples.snapshot.count,count,"duplicate IMU timestamp must not invalidate or reintegrate")
        while delivered.wait(timeout:.now()) == .success {}
        let values: [Float] = [1,0,0]
        XCTAssertTrue(values.withUnsafeBufferPointer { SDL_SendJoystickVirtualSensorData(left.1,SDL_SENSOR_GYRO,1_010_000_000,$0.baseAddress,3) })
        XCTAssertEqual(delivered.wait(timeout:.now()+2),.success,"motion must progress while the main run loop is blocked")
    }

}
