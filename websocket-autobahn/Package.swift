// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "websocket-autobahn",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "autobahn", targets: ["Autobahn"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", from: "1.0.2"),
    ],
    targets: [
        .executableTarget(
            name: "Autobahn",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "Subprocess", package: "swift-subprocess"),
            ]
        ),
        .testTarget(name: "AutobahnTests", dependencies: ["Autobahn"]),
    ]
)
