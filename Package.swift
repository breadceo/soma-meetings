// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SomaMeetings",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SomaMeetings", targets: ["SomaMeetings"])
    ],
    targets: [
        .target(
            name: "SomaMeetingsCore",
            path: "Sources/SomaMeetingsCore"
        ),
        .executableTarget(
            name: "SomaMeetings",
            dependencies: [
                "SomaMeetingsCore"
            ],
            path: "Sources/SomaMeetings"
        ),
        .testTarget(
            name: "SomaMeetingsCoreTests",
            dependencies: ["SomaMeetingsCore"],
            path: "Tests/SomaMeetingsCoreTests"
        )
    ]
)
