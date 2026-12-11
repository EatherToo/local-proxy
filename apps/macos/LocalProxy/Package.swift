// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LocalProxy",
    platforms: [
        .macOS(.v12),
    ],
    products: [
        .library(name: "LocalProxyKit", targets: ["LocalProxyKit"]),
        .executable(name: "LocalProxy", targets: ["LocalProxyApp"]),
        .executable(name: "EditorSmoke", targets: ["EditorSmoke"]),
    ],
    targets: [
        .target(
            name: "LocalProxyKit",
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
            name: "LocalProxyApp",
            dependencies: ["LocalProxyKit"],
            path: "AppMain"
        ),
        .executableTarget(
            name: "EditorSmoke",
            dependencies: ["LocalProxyKit"],
            path: "EditorSmoke"
        ),
        .testTarget(
            name: "LocalProxyKitTests",
            dependencies: ["LocalProxyKit"],
            path: "Tests"
        ),
    ]
)
