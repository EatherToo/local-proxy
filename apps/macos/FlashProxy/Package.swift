// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FlashProxy",
    platforms: [
        .macOS(.v12),
    ],
    products: [
        .library(name: "FlashProxyKit", targets: ["FlashProxyKit"]),
        .executable(name: "FlashProxy", targets: ["FlashProxyApp"]),
        .executable(name: "EditorSmoke", targets: ["EditorSmoke"]),
    ],
    targets: [
        .target(
            name: "FlashProxyKit",
            path: ".",
            exclude: ["Tests", "AppMain", "EditorSmoke"],
            resources: [
                .process("Resources"),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .executableTarget(
            name: "FlashProxyApp",
            dependencies: ["FlashProxyKit"],
            path: "AppMain"
        ),
        .executableTarget(
            name: "EditorSmoke",
            dependencies: ["FlashProxyKit"],
            path: "EditorSmoke"
        ),
        .testTarget(
            name: "FlashProxyKitTests",
            dependencies: ["FlashProxyKit"],
            path: "Tests"
        ),
    ]
)
