// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Slice",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "Slice", targets: ["Slice"]),
        .library(name: "SliceCore", targets: ["SliceCore"])
    ],
    targets: [
        .target(
            name: "SliceCore",
            path: "Sources/SliceCore"
        ),
        .executableTarget(
            name: "Slice",
            dependencies: ["SliceCore"],
            path: "Sources/Slice"
        ),
        .testTarget(
            name: "SliceCoreTests",
            dependencies: ["SliceCore"],
            path: "Tests/SliceCoreTests"
        )
    ]
)
