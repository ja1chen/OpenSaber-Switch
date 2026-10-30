import Foundation

/// One active input and one replaceable pending input. Processing and delivery
/// run on a private serial queue; submit never waits for the processor.
public final class LatestFrameWorker<Input, Output>: @unchecked Sendable {
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let process: (Input) -> Output
    private let deliver: (Output) -> Void
    private var pending: Input?
    private var scheduled = false
    private var active = false
    private var generation: UInt64 = 0
    public init(label: String, process: @escaping (Input) -> Output, deliver: @escaping (Output) -> Void) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
        self.process = process; self.deliver = deliver
    }
    public func start() {
        lock.lock(); generation += 1; active = true; pending = nil; lock.unlock()
    }
    public func stop() {
        lock.lock(); generation += 1; active = false; pending = nil; lock.unlock()
    }
    @discardableResult public func submit(_ input: Input) -> Bool {
        lock.lock()
        guard active else { lock.unlock(); return false }
        pending = input
        let launch = !scheduled; scheduled = true
        lock.unlock()
        if launch { queue.async { [weak self] in self?.drain() } }
        return true
    }
    private func drain() {
        dispatchPrecondition(condition: .notOnQueue(.main))
        while true {
            lock.lock()
            guard active, let input = pending else { scheduled = false; lock.unlock(); return }
            pending = nil; let token = generation
            lock.unlock()
            let output = autoreleasepool { process(input) }
            lock.lock(); let current = active && token == generation; lock.unlock()
            // A callback already executing may finish during stop. Consumers own
            // their lifecycle gate; work still in flight at stop is discarded.
            if current { deliver(output) }
        }
    }
}
