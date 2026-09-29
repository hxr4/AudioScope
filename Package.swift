// swift-tools-version:5.10
// Copyright © 2026 Harinarayanan R. All rights reserved.

import PackageDescription

let package = Package(
    name: "AudioScope",
    platforms: [.macOS("14.2")],
    products: [
        .executable(name: "AudioScope", targets: ["AudioScope"])
    ],
    targets: [
        .target(
            name: "ASRing",
            path: "Sources/ASRing"
        ),
        .executableTarget(
            name: "AudioScope",
            dependencies: ["ASRing"],
            path: "Sources/AudioScope",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Accelerate"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "AudioScopeTests",
            dependencies: ["AudioScope"],
            path: "Tests/AudioScopeTests"
        )
    ]
)
