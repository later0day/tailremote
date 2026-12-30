// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DarwinXCTestProbe",
    platforms: [.macOS(.v13)],
    targets: [
        .testTarget(name: "DarwinXCTestProbeTests", linkerSettings: [
            .linkedFramework("AppKit"), .linkedFramework("ScreenCaptureKit"),
            .linkedFramework("VideoToolbox"), .linkedFramework("Security")
        ])
    ]
)
