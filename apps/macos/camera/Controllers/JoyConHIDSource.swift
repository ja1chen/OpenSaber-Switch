#if os(macOS)
import Foundation
import OSLog
import CSDL3
import SaberCore

/// SDL's HIDAPI reads each physical Joy-Con and its factory-calibrated IMU independently.
/// SDL initialization stays on main as required by SDL. Device polling, attitude
/// integration and callbacks belong to the worker. Set callbacks before start.
public final class JoyConHIDSource: @unchecked Sendable {
    private static let log = Logger(subsystem: "dev.opensaber.camera", category: "JoyConHID")
    private final class Entry {
        let pad: OpaquePointer
        let id = UUID().uuidString
        let name: String
        let physicalSide: HandSide
        let hand: HandSide?
        var estimator = IMUAttitudeEstimator()
        var acceleration: (Vector3, Double)?
        var attitude: Quaternion?
        var gyro: Vector3?
        var arrival: Double?
        var buttons = Set<String>()
        var lastButton: String?
        var recenter = false
        var trigger = TriggerRecenter(pressThreshold: 0.5)
        var shoulderHeld = false
        var samples = 0
        var lastSensorTime: Double?
        var stale = false
        init(pad: OpaquePointer, side: HandSide) {
            self.pad = pad; physicalSide = side; hand = side
            name = side == .left ? "Joy-Con (L)" : "Joy-Con (R)"
        }
    }
    public var onRawSample: ((ControllerMotionSample) -> Void)?
    public var onSample: ((ControllerMotionSample) -> Void)?
    public var onMotion: ((ControllerMotionSample, Vector3?) -> Void)?
    public var onDevicesChanged: (() -> Void)?
    public var onInvalidated: ((HandSide) -> Void)?
    public var onRecenter: ((HandSide) -> Void)?
    private let snapshotLock = NSLock()
    private var deviceSnapshot: [ControllerDeviceInfo] = []
    private var errorSnapshot: String?
    public var devices: [ControllerDeviceInfo] { snapshotLock.lock(); defer { snapshotLock.unlock() }; return deviceSnapshot }
    public var error: String? { snapshotLock.lock(); defer { snapshotLock.unlock() }; return errorSnapshot }
    @MainActor public private(set) var active = false
    private func setError(_ error: String?) { snapshotLock.lock(); errorSnapshot = error; snapshotLock.unlock() }
    private var entries: [UInt32: Entry] = [:]
    private var timer: DispatchSourceTimer?
    private let worker = DispatchQueue(label: "opensaber.joycon.motion", qos: .userInitiated)
    private var workerRunning = false
    private var lastLog = 0.0
    private let physicalInput: Bool
    public init(physicalInput: Bool = true) { self.physicalInput = physicalInput }

    @MainActor public func start() {
        guard !active else { return }
        setError(nil)
        SDL_SetHint(SDL_HINT_NO_SIGNAL_HANDLERS, "1")
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI, physicalInput ? "1" : "0")
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_SWITCH, physicalInput ? "1" : "0")
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_JOY_CONS, physicalInput ? "1" : "0")
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_COMBINE_JOY_CONS, "0")
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_VERTICAL_JOY_CONS, "1")
        SDL_SetHint(SDL_HINT_JOYSTICK_MFI, "0")
        SDL_SetHint(SDL_HINT_JOYSTICK_IOKIT, "0")
        SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1")
        guard SDL_InitSubSystem(SDL_INIT_GAMEPAD) else {
            setError("手柄读取失败：" + String(cString: SDL_GetError())); return
        }
        active = true
        worker.async { [self] in
            self.workerRunning = true
            let timer = DispatchSource.makeTimerSource(queue: self.worker)
            timer.schedule(deadline: .now(),repeating: 1.0/120,leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.poll() }
            self.timer = timer; timer.resume()
        }
    }
    @MainActor public func stop() {
        guard active else { return }
        // Teardown waits only at lifecycle exit, never in a frame or input path.
        let stopped = DispatchSemaphore(value: 0)
        worker.async {
            self.workerRunning = false; self.timer?.cancel(); self.timer = nil
            for entry in self.entries.values {
                if let hand = entry.hand { self.onInvalidated?(hand) }
                SDL_CloseGamepad(entry.pad)
            }
            self.entries.removeAll(); self.publish(); stopped.signal()
        }
        stopped.wait()
        SDL_QuitSubSystem(SDL_INIT_GAMEPAD); active = false
    }
    public func owns(_ id: String) -> Bool { devices.contains { $0.id == id } }
    private func attach(_ instance: UInt32) {
        guard entries[instance] == nil,
              SDL_GetGamepadVendorForID(instance) == 0x057e else { return }
        let product = SDL_GetGamepadProductForID(instance)
        guard product == 0x2006 || product == 0x2007 else { return }
        guard let pad = SDL_OpenGamepad(instance) else {
            setError("Joy-Con 打开失败：" + String(cString: SDL_GetError())); return
        }
        guard SDL_SetGamepadSensorEnabled(pad, SDL_SENSOR_GYRO, true),
              SDL_SetGamepadSensorEnabled(pad, SDL_SENSOR_ACCEL, true) else {
            setError("Joy-Con 运动传感器启动失败：" + String(cString: SDL_GetError()))
            SDL_CloseGamepad(pad); return
        }
        let side: HandSide = product == 0x2006 ? .left : .right
        // One physical L and one physical R own the corresponding hands for this session.
        guard !entries.values.contains(where: { $0.physicalSide == side }) else { SDL_CloseGamepad(pad); return }
        entries[instance] = Entry(pad: pad, side: side)
        Self.log.notice("opened physical \(side.rawValue, privacy: .public); independent gyro and accelerometer enabled")
    }
    private func poll() {
        dispatchPrecondition(condition: .onQueue(worker))
        precondition(!Thread.isMainThread)
        guard workerRunning else { return }
        // These APIs are thread-safe. SDL_PollEvent/PumpEvents require main and
        // must not be used here; only the gamepad subsystem needs updating.
        SDL_UpdateGamepads()
        var event = SDL_Event()
        var updated = Set<UInt32>()
        // Finite work per tick. SDL's queue is drained normally; stale events cannot revive a pose.
        var count = 0
        while count < 4096, SDL_PeepEvents(&event,1,SDL_GETEVENT,SDL_EVENT_FIRST.rawValue,SDL_EVENT_LAST.rawValue) > 0 {
            count += 1
            switch event.type {
            case SDL_EVENT_GAMEPAD_ADDED.rawValue: attach(event.gdevice.which)
            case SDL_EVENT_GAMEPAD_REMOVED.rawValue:
                if let entry = entries.removeValue(forKey: event.gdevice.which) {
                    if let hand = entry.hand { onInvalidated?(hand) }
                    SDL_CloseGamepad(entry.pad)
                }
            case SDL_EVENT_GAMEPAD_SENSOR_UPDATE.rawValue:
                let sensor = event.gsensor
                guard let entry = entries[sensor.which] else { continue }
                let now = ProcessInfo.processInfo.systemUptime
                let ticks = SDL_GetTicksNS()
                let age = ticks >= sensor.timestamp ? Double(ticks - sensor.timestamp) / 1e9 : 0
                guard age < 0.25 else { invalidate(entry); continue }
                let time = Double(sensor.sensor_timestamp) / 1e9
                // SDL vertical gamepad basis -> upright saber grip basis: top edge is +Y.
                let v = Vector3(x: Double(sensor.data.0), y: -Double(sensor.data.2), z: Double(sensor.data.1))
                if sensor.sensor == Int32(SDL_SENSOR_ACCEL.rawValue) {
                    entry.acceleration = (v, time)
                } else if sensor.sensor == Int32(SDL_SENSOR_GYRO.rawValue) {
                    if let previous = entry.lastSensorTime, time <= previous { continue }
                    entry.lastSensorTime = time
                    guard let a = entry.acceleration.flatMap({ abs(time - $0.1) <= 0.03 ? $0.0 : nil }) else { continue }
                    if entry.stale { entry.estimator.reset() }
                    let attitude = entry.estimator.update(gyro: v, acceleration: a, sensorTime: time)
                    if attitude == nil, entry.attitude != nil, let hand = entry.hand { onInvalidated?(hand) }
                    entry.attitude = attitude; entry.gyro = v; entry.arrival = now - age
                    entry.samples += 1; entry.stale = false; updated.insert(sensor.which)
                    if let hand = entry.hand {
                        var sample=ControllerMotionSample(controllerID: entry.id, side: hand, captureUptimeSeconds: now-age,
                            attitude: attitude, rotationRate: v, buttons: entry.buttons.sorted())
                        sample.adapterProfileID="sdl3.4.18-x-negz-y-unverified"
                        sample.attitudeOrigin="gyroGravityRelative";sample.nativeSensorTimeNs=String(sensor.sensor_timestamp)
                        sample.nativeRotationRate = .init(x:Double(sensor.data.0),y:Double(sensor.data.1),z:Double(sensor.data.2))
                        onRawSample?(sample)
                    }
                }
            case SDL_EVENT_GAMEPAD_AXIS_MOTION.rawValue:
                let axis = event.gaxis
                guard let entry = entries[axis.which] else { continue }
                let expected = entry.physicalSide == .left ? SDL_GAMEPAD_AXIS_LEFT_TRIGGER : SDL_GAMEPAD_AXIS_RIGHT_TRIGGER
                guard Int32(axis.axis) == expected.rawValue else { continue }
                let name = entry.physicalSide == .left ? "ZL" : "ZR"
                let value = Double(axis.value) / 32767
                let wasHeld = entry.trigger.pressed || entry.shoulderHeld
                if entry.trigger.update(value) {
                    if !wasHeld { entry.recenter = true }
                    entry.lastButton = name; entry.buttons.insert(name)
                }
                if value <= 0.25 { entry.buttons.remove(name) }
            case SDL_EVENT_GAMEPAD_BUTTON_DOWN.rawValue, SDL_EVENT_GAMEPAD_BUTTON_UP.rawValue:
                let button = event.gbutton
                guard let entry = entries[button.which] else { continue }
                let value = SDL_GamepadButton(rawValue: Int32(button.button))
                let name = SDL_GetGamepadStringForButton(value).map { String(cString: $0) } ?? "button"
                let shoulder = entry.physicalSide == .left ? SDL_GAMEPAD_BUTTON_LEFT_SHOULDER : SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER
                if value == shoulder {
                    let wasHeld = entry.trigger.pressed || entry.shoulderHeld
                    entry.shoulderHeld = button.down
                    if button.down && !wasHeld { entry.recenter = true }
                }
                if button.down { entry.buttons.insert(name); entry.lastButton = name }
                else { entry.buttons.remove(name) }
            default: break
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        for (id, entry) in entries {
            if let arrival = entry.arrival, now - arrival > 0.25 { invalidate(entry) }
            if updated.contains(id), !entry.stale, let hand = entry.hand, let arrival = entry.arrival {
                let sample = ControllerMotionSample(controllerID: entry.id, side: hand, captureUptimeSeconds: arrival,
                    attitude: entry.attitude, rotationRate: entry.gyro, buttons: entry.buttons.sorted())
                onSample?(sample); onMotion?(sample, entry.acceleration?.0)
            }
            if entry.recenter, let hand = entry.hand {
                Self.log.notice("trigger recenter \(hand.rawValue, privacy: .public)")
                onRecenter?(hand)
            }
            entry.recenter = false
        }
        if now - lastLog > 5 {
            lastLog = now
            for entry in entries.values {
                Self.log.notice("\(entry.name, privacy: .public) samples=\(entry.samples) attitude=\(entry.attitude != nil) bound=\(entry.hand?.rawValue ?? "none", privacy: .public)")
            }
        }
        publish()
    }
    private func invalidate(_ entry: Entry) {
        if !entry.stale, let hand = entry.hand { onInvalidated?(hand) }
        entry.stale = true; entry.attitude = nil; entry.gyro = nil; entry.acceleration = nil
        entry.estimator.reset(); entry.lastSensorTime = nil
    }
    private func publish() {
        let next = entries.values.map { entry in
            ControllerDeviceInfo(id: entry.id, name: entry.name, productCategory: "Joy-Con HID",
                motionAvailable: true, attitudeAvailable: entry.attitude != nil, rotationRateAvailable: entry.gyro != nil,
                boundHand: entry.hand, lastButton: entry.lastButton, isCombinedJoyCon: false,
                motionStatus: entry.stale ? "运动数据中断" : entry.attitude != nil ? "运动已连接" : "等待运动数据")
        }.sorted { $0.name < $1.name }
        snapshotLock.lock(); let changed = next != deviceSnapshot; deviceSnapshot = next; snapshotLock.unlock()
        if changed { onDevicesChanged?() }
    }
}
#endif
