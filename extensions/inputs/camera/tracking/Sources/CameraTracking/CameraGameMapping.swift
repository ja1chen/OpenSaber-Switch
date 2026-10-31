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

    public init() {}

    public mutating func map(_ image: CameraPacket, now _: Double) -> CameraPacket {
        let space = image.body_space
        let identity = "\(image.session)/\(space?.epoch ?? 0)/\(space?.aspect ?? 1)"
        if identity != geometry {
            geometry = identity; height = nil; origin = nil; scaleContinuity = nil
            epoch += 1; revision += 1
        }
        if let space, let next = space.head_height {
            height = next
            if origin == nil, let head = image.head {
                origin = normalized(head.position, aspect: space.aspect, height: next)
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
            // HeadPointStabilizer already filtered this observation at capture
            // time. Map it immediately, including the first uncalibrated point;
            // unrelated hand publications must not advance another head filter.
            let point = mapped(head.position, head: true)
            head.position = [point.x, point.y]
            result.head = head
        }
        return result
    }

    private func normalized(_ point: [Double], aspect: Double, height: Double) -> Point2 {
        .init(x: (0.5-point[0])*aspect/height, y: (point[1]-0.5)/height)
    }
}
