// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HideMe",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "HideMe", targets: ["HideMe"])
    ],
    targets: [
        .executableTarget(
            name: "HideMe",
            path: "Sources/HideMe",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Speech"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("FoundationModels"),
                .linkedFramework("Security")
            ]
        ),
        .testTarget(
            name: "HideMeTests",
            dependencies: ["HideMe"],
            path: "Tests/HideMeTests"
        )
    ]
)
