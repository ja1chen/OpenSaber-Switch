import Foundation
import ImageIO

/// Vision accepts quarter-turn EXIF orientations. Approximate small mounting
/// tilt without refusing capture; a change of quadrant remains a discontinuity.
public enum CameraOrientation {
    public static func nearestQuarterTurn(degrees: Double) -> CGImagePropertyOrientation? {
        guard degrees.isFinite else { return nil }
        let value = (degrees.truncatingRemainder(dividingBy: 360) + 360)
            .truncatingRemainder(dividingBy: 360)
        let rounded = (Int((value / 90).rounded()) * 90) % 360
        switch rounded {
        case 0: return .up
        case 90: return .right
        case 180: return .down
        case 270: return .left
        default: return nil
        }
    }
}
