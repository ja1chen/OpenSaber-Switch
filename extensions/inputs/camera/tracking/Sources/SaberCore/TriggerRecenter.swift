/// Rising-edge trigger with hysteresis: one recenter per press, never every held sample.
public struct TriggerRecenter {
    public private(set) var pressed = false
    private let pressThreshold: Double
    public init(pressThreshold: Double = 0.6) {
        precondition(pressThreshold > 0.25 && pressThreshold <= 1)
        self.pressThreshold = pressThreshold
    }
    public mutating func update(_ value: Double) -> Bool {
        guard value.isFinite else { return false }
        if pressed {
            if value <= 0.25 { pressed = false }
            return false
        }
        guard value >= pressThreshold else { return false }
        pressed = true
        return true
    }
}
