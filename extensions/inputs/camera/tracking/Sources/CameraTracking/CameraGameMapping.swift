import Foundation
import SaberCore

/// Owned by the sender's tracking queue. The game only places the resulting points.
/// Image-space packets remain separate so previews can overlay the camera image.
public struct CameraGameMapping {
    public static let faceHeight = 0.2
    public static let headBaseHeight = 1.45
    // Two face heights below the head maps to y=0.865, near the default
    // Forward/Dynamic grip. Keep this offset independent of IMU angle modes.
    public static let handHeightOffset = -0.185
    private var geometry = ""
    private var height: Double?
    private var origin: Point2?
    private var scaleContinuity: String?
    private var epoch: UInt64 = 0
    private var revision: UInt64 = 0
    private var view = Point2(x: 0, y: 0)
    private var viewTime: Double?

    public init() {}

    public mutating func map(_ image: CameraPacket, now: Double) -> CameraPacket {
        let space = image.body_space
        let identity = "\(image.session)/\(space?.epoch ?? 0)/\(space?.aspect ?? 1)"
        if identity != geometry {
            geometry = identity; height = nil; origin = nil; scaleContinuity = nil
            view = .init(x: 0, y: 0); viewTime = nil
            epoch += 1; revision += 1
        }
        if let space, let next = space.head_height {
            height = next
            if origin == nil, let head = image.head {
                origin = normalized(head.position, aspect: space.aspect, height: next)
                // The image fallback and the calibrated origin are different
                // coordinate spaces; never ease an old-space head through the new one.
                view = .init(x: 0, y: 0); viewTime = nil
                epoch += 1; revision += 1
            }
            if scaleContinuity != space.continuity {
                scaleContinuity = space.continuity; revision += 1
            }
        }
        var result = image
        result.version = 4
        result.body_space = nil
        result.game_space = .init(epoch: epoch, revision: revision)
        func mapped(_ point: [Double], head: Bool) -> Point2 {
            if let height, let origin, let space {
                let q = normalized(point, aspect: space.aspect, height: height) - origin
                return .init(x: q.x * Self.faceHeight,
                             y: q.y * Self.faceHeight + (head ? 0 : Self.headBaseHeight + Self.handHeightOffset))
            }
            return .init(x: (0.5-point[0])*2.2,
                         y: head ? (point[1]-0.55)*1.3 : point[1]*2 + Self.handHeightOffset)
        }
        func hand(_ sample: CameraHand?) -> CameraHand? {
            guard var sample else { return nil }
            let point = mapped(sample.position, head: false)
            sample.position = [point.x, point.y]
            return sample
        }
        result.left = hand(image.left); result.right = hand(image.right)
        if var head = image.head {
            let target = mapped(head.position, head: true)
            // Move the existing 45 ms follow and 2 game-units/s speed limit off
            // the game thread. Repeated publications advance toward the latest
            // target without refreshing its actual observation age.
            let dt = viewTime.map { min(0.05, max(0, now-$0)) } ?? 1.0/60
            let difference = target-view
            let step = difference * (1-exp(-dt/0.045))
            let length = hypot(step.x, step.y)
            view = view + step * (length > 0 ? min(1, 2*dt/length) : 0)
            viewTime = now
            head.position = [view.x, view.y]
            result.head = head
        }
        return result
    }

    private func normalized(_ point: [Double], aspect: Double, height: Double) -> Point2 {
        .init(x: (0.5-point[0])*aspect/height, y: (point[1]-0.5)/height)
    }
}
