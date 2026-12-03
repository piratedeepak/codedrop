// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CodeDrop",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "codedrop", targets: ["codedrop"]),
        .library(name: "CodeDropCore", targets: ["CodeDropCore"]),
    ],
    targets: [
        .target(
            name: "CodeDropCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "codedrop",
            dependencies: ["CodeDropCore"]
        ),
        .testTarget(
            name: "CodeDropCoreTests",
            dependencies: ["CodeDropCore"]
        ),
    ]
)
