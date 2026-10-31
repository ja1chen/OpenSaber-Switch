import Foundation

/// Hardware capability selection, not a claim about achieved inference throughput.
public struct CameraCapturePlan: Equatable, Sendable {
    public struct Format: Sendable {
        public let width: Int, height: Int
        public let frameRateRanges: [ClosedRange<Double>]
        public init(width: Int, height: Int, frameRateRanges: [ClosedRange<Double>]) {
            self.width = width; self.height = height; self.frameRateRanges = frameRateRanges
        }
    }
    public static let framesPerSecond = 60
    public let formatIndex: Int
    public let outputWidth: Int, outputHeight: Int

    /// Reach the output resolution before preferring 4:3 and smaller sensor formats.
    /// Keep the output within 640x480, with the sensor aspect and even YUV dimensions.
    public static func select(from formats: [Format]) -> Self? {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let candidates = formats.enumerated().compactMap { index, format -> (Self, Double, Double, Int)? in
            guard (2...16384).contains(format.width), (2...16384).contains(format.height),
                  format.frameRateRanges.contains(where: {
                      $0.lowerBound.isFinite && $0.upperBound.isFinite &&
                      $0.lowerBound > 0 && $0.contains(Double(framesPerSecond))
                  }) else { return nil }
            let divisor = gcd(format.width, format.height)
            let unitWidth = format.width / divisor, unitHeight = format.height / divisor
            var maximumScale = min(640 / unitWidth, 480 / unitHeight)
            if unitWidth % 2 != 0 || unitHeight % 2 != 0 { maximumScale -= maximumScale % 2 }
            var scale = min(divisor, maximumScale)
            if unitWidth % 2 != 0 || unitHeight % 2 != 0 { scale -= scale % 2 }
            guard scale > 0 else { return nil }
            let plan = Self(formatIndex: index, outputWidth: unitWidth * scale, outputHeight: unitHeight * scale)
            // A tiny 4:3 format must not beat usable VGA/wide tracking input.
            // If all available formats are small, retain the best one instead of failing.
            let shortfall = 1 - Double(scale) / Double(maximumScale)
            return (plan, shortfall, abs(Double(format.width) / Double(format.height) - 4.0 / 3.0), format.width * format.height)
        }
        return candidates.min { ($0.1, $0.2, $0.3, $0.0.formatIndex) < ($1.1, $1.2, $1.3, $1.0.formatIndex) }?.0
    }
}
