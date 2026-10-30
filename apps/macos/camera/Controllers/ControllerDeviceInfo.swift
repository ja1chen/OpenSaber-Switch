import SaberCore
public struct ControllerDeviceInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let productCategory: String
    public let motionAvailable: Bool
    public let attitudeAvailable: Bool
    public let rotationRateAvailable: Bool
    public let boundHand: HandSide?
    public let lastButton: String?
    /// A display-only name/category hint. It is NOT a capability or identity test.
    public let isCombinedJoyCon: Bool
    public let motionStatus: String
}
