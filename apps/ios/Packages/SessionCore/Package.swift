// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SessionCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
    ],
    products: [
        .library(name: "SessionCore", targets: ["SessionCore"]),
    ],
    targets: [
        .target(
            name: "CMoveLookCore",
            path: "Sources/CMoveLookCore",
            publicHeadersPath: "include"
        ),
        .target(
            name: "SessionCore",
            dependencies: ["CMoveLookCore"],
            path: "Sources/SessionCore"
        ),
        .testTarget(
            name: "SessionCoreTests",
            dependencies: ["SessionCore"],
            path: "Tests/SessionCoreTests"
        ),
    ]
)
