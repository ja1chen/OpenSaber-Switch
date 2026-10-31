// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "CameraTracking", platforms: [.macOS(.v13), .iOS(.v17)], products: [
    .library(name: "TrackingStability", targets: ["TrackingStability"]),
    .library(name: "CameraTracking", targets: ["CameraTracking"]),
    .library(name: "SaberCore", targets: ["SaberCore"]),
    .library(name: "HeadTrackingApple", targets: ["HeadTrackingApple"]),
    .library(name: "HeadTrackingCore", targets: ["HeadTrackingCore"])
], targets: [
    .executableTarget(name: "CameraReplay", dependencies: ["CameraTracking", "SaberCore"]),
    .target(name: "TrackingStability"),
    .target(name: "SaberCore", dependencies: ["TrackingStability"]),
    .target(name: "HeadTrackingCore", dependencies: ["TrackingStability"]),
    .target(name: "HeadTrackingApple", dependencies: ["HeadTrackingCore"]),
    .target(name: "CameraTracking", dependencies: ["SaberCore", "HeadTrackingCore", "TrackingStability"]),
    .testTarget(name: "TrackingStabilityTests", dependencies: ["TrackingStability"]),
    .testTarget(name: "SaberCoreTests", dependencies: ["SaberCore", "CameraTracking"]),
    .testTarget(name: "HeadTrackingCoreTests", dependencies: ["HeadTrackingCore"]),
    .testTarget(name: "HeadTrackingAppleTests", dependencies: ["HeadTrackingApple", "HeadTrackingCore"])
])
