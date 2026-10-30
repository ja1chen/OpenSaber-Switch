// swift-tools-version: 5.9
import PackageDescription
import Foundation
// This project builds SDL locally; discovering a system SDL/pkg-config is unnecessary.
let sdl = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../build/intermediate/current/camera-deps/sdl3").standardizedFileURL.path
let includes: [SwiftSetting] = [.unsafeFlags(["-I", sdl + "/include"])]
let libraries: [LinkerSetting] = [.unsafeFlags(["-L", sdl + "/lib"])]
let package = Package(name: "OpenSaberCamera", platforms: [.macOS(.v13)],
    dependencies: [.package(path: "../../../extensions/inputs/camera/tracking")],
    targets: [
        .systemLibrary(name: "CSDL3", path: "CSDL3"),
        .target(name: "MacJoyCon", dependencies: ["CSDL3", .product(name: "SaberCore", package: "tracking")], path: "Controllers", swiftSettings: includes, linkerSettings: libraries),
        .testTarget(name: "MacJoyConTests", dependencies: ["MacJoyCon", "CSDL3", .product(name: "SaberCore", package: "tracking")], path: "ControllerTests", swiftSettings: includes, linkerSettings: libraries),
        .executableTarget(name: "OpenSaberCamera", dependencies: [
        "MacJoyCon",
        .product(name: "CameraTracking", package: "tracking"),
        .product(name: "TrackingStability", package: "tracking"),
        .product(name: "SaberCore", package: "tracking"),
        .product(name: "HeadTrackingApple", package: "tracking"),
        .product(name: "HeadTrackingCore", package: "tracking")
    ], path: ".", exclude: ["Info.plist", "Controllers", "CSDL3", "ControllerTests"], sources: ["main.swift", "VisionObservation.swift", "JoyConSender.swift"], swiftSettings: includes, linkerSettings: libraries)])
