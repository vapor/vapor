import CompilerPluginSupport
// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "vapor",
    platforms: [
        .macOS(.v27),
        .iOS(.v27),
        .tvOS(.v27),
        .watchOS(.v27),
    ],
    products: [
        .library(name: "Vapor", targets: ["Vapor"]),
        .library(name: "VaporTesting", targets: ["VaporTesting"]),
        .library(name: "VaporMacros", targets: ["VaporMacros"]),
        .library(name: "VaporOpenAPI", targets: ["VaporOpenAPI"]),
    ],
    traits: [
        .trait(name: "WebSockets"),
        .trait(name: "HTTPClient"),
        .trait(name: "Multipart"),
        .trait(name: "MacroRouting"),
        .trait(name: "UnstableHTTP3"),
        .trait(name: "OpenAPI"),
        .trait(name: "Compression"),
        .default(enabledTraits: [
            "WebSockets",
            "HTTPClient",
            "Multipart",
            "MacroRouting",
            "Compression",
        ]),
    ],
    dependencies: [
        // HTTP client library built on SwiftNIO
        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.24.0"),

        // 💻 APIs for creating interactive CLI tools.
        .package(url: "https://github.com/vapor/console-kit.git", from: "5.0.0-beta"),

        // API package for reading configuration.
        .package(url: "https://github.com/apple/swift-configuration.git", from: "1.0.0", traits: ["CommandLineArguments"]),

        // 🔑 Hashing (SHA2, HMAC), encryption (AES), public-key (RSA), and random data generation.
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.0.0"),

        // 🚍 High-performance trie-node router.
        .package(url: "https://github.com/vapor/routing-kit.git", from: "5.0.0-beta"),

        // Event-driven network application framework for high performance protocol servers & clients, non-blocking.
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.101.3"),

        // Bindings to OpenSSL-compatible libraries for TLS support in SwiftNIO.
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.37.2"),

        // Useful code around SwiftNIO.
        .package(url: "https://github.com/apple/swift-nio-extras.git", from: "1.35.1"),

        // Swift logging API
        .package(url: "https://github.com/apple/swift-log.git", from: "1.14.0"),

        // Swift metrics API
        .package(url: "https://github.com/apple/swift-metrics.git", from: "2.5.0"),

        // Swift tracing API
        .package(url: "https://github.com/apple/swift-distributed-tracing.git", .upToNextMinor(from: "1.5.0")),

        // Swift service context
        .package(url: "https://github.com/apple/swift-service-context.git", from: "1.0.0"),

        // AsyncStreaming channels used by the Development chat example.
        .package(
            url: "https://github.com/apple/swift-async-algorithms.git",
            from: "1.1.7",
            traits: [.trait(name: "UnstableAsyncStreaming", condition: .when(traits: ["WebSockets"]))]
        ),

        // Common algorithms
        .package(url: "https://github.com/apple/swift-algorithms.git", from: "1.0.0"),

        // MultipartKit, Multipart encoding and decoding
        .package(url: "https://github.com/vapor/multipart-kit.git", from: "5.0.0-beta.3"),

        // Low-level atomic operations
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.1.0"),

        // Service Lifecycle Management
        .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", from: "2.6.3"),

        // Swift Types for HTTP Requests
        .package(url: "https://github.com/apple/swift-http-types", from: "1.7.0"),

        // Common data structures
        // Work around the SwiftPM bug until https://github.com/swiftlang/swift-package-manager/pull/10726 is shipped.
        .package(url: "https://github.com/apple/swift-collections", exact: "1.7.6"),

        // X509 certificate types for the Swift ecosystem
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.21.0"),

        // Work with certificate encoding schemes
        .package(url: "https://github.com/apple/swift-asn1.git", from: "1.0.0"),

        // Idiomatic Swift interfaces to system calls and low-level types
        .package(url: "https://github.com/apple/swift-system.git", from: "1.8.0"),

        // Swift syntax parsing and generation
        .package(url: "https://github.com/swiftlang/swift-syntax.git", from: "602.0.0"),

        // The server spike exports HTTPServerWebSockets as a separate product.
        .package(
            url: "https://github.com/swift-server/swift-http-server.git",
            branch: "websocket-spike",
            traits: [.defaults, .trait(name: "HTTP3", condition: .when(traits: ["UnstableHTTP3"]))]
        ),

        // Independent WebSocket client for integration tests
        .package(url: "https://github.com/hummingbird-project/swift-websocket.git", from: "1.6.2"),

        // HTTP/3 and QUIC support for SwiftNIO - used for testing
        .package(url: "https://github.com/apple/swift-nio-http3.git", .upToNextMinor(from: "0.6.0")),
        .package(url: "https://github.com/apple/swift-nio-quic.git", .upToNextMinor(from: "0.8.0")),

        // OpenAPI document types, used by the OpenAPI trait
        .package(url: "https://github.com/mattpolzin/OpenAPIKit", from: "7.0.0", traits: []),
    ],
    targets: [
        // Vapor
        .target(
            name: "Vapor",
            dependencies: [
                .product(name: "AsyncHTTPClient", package: "async-http-client", condition: .when(traits: ["HTTPClient"])),
                .product(name: "ConsoleLogger", package: "console-kit"),
                .product(name: "Configuration", package: "swift-configuration"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "Metrics", package: "swift-metrics"),
                .product(name: "Tracing", package: "swift-distributed-tracing"),
                .product(name: "ServiceContextModule", package: "swift-service-context"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOFoundationEssentialsCompat", package: "swift-nio"),
                .product(name: "NIOCertificateReloading", package: "swift-nio-extras"),
                .target(name: "CVaporZlib", condition: .when(traits: ["Compression"])),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "Algorithms", package: "swift-algorithms"),
                .product(name: "BasicContainers", package: "swift-collections"),
                .product(name: "RoutingKit", package: "routing-kit"),
                .product(name: "MultipartKit", package: "multipart-kit", condition: .when(traits: ["Multipart"])),
                .product(name: "Atomics", package: "swift-atomics"),
                .product(name: "_NIOFileSystem", package: "swift-nio"),
                .product(name: "_NIOFileSystemFoundationCompat", package: "swift-nio"),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "SwiftASN1", package: "swift-asn1"),
                .product(name: "NIOHTTPServer", package: "swift-http-server"),
                .product(name: "HTTPServerWebSockets", package: "swift-http-server", condition: .when(traits: ["WebSockets"])),
                .product(name: "SystemPackage", package: "swift-system"),
            ],
            swiftSettings: swiftSettings
        ),

        .systemLibrary(
            name: "CVaporZlib",
            pkgConfig: "zlib",
            providers: [.apt(["zlib1g-dev"]), .brew(["zlib"])]
        ),

        .macro(
            name: "VaporMacrosPlugin",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
                .product(name: "SwiftSyntaxBuilder", package: "swift-syntax"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "Algorithms", package: "swift-algorithms"),
            ],
            swiftSettings: swiftSettings
        ),

        .target(
            name: "VaporMacros",
            dependencies: [
                .target(name: "VaporMacrosPlugin", condition: .when(traits: ["MacroRouting"])),
                "Vapor",
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            swiftSettings: swiftSettings
        ),

        .target(
            name: "VaporOpenAPI",
            dependencies: [
                .product(name: "OpenAPIKit", package: "OpenAPIKit", condition: .when(traits: ["OpenAPI"]))
            ],
            swiftSettings: swiftSettings
        ),

        // Shared with the integration tests so the example runs against real sockets.
        .target(
            name: "DevelopmentChat",
            dependencies: [
                .target(name: "Vapor", condition: .when(traits: ["WebSockets"])),
                .product(name: "AsyncStreaming", package: "swift-async-algorithms", condition: .when(traits: ["WebSockets"])),
                .product(name: "DequeModule", package: "swift-collections", condition: .when(traits: ["WebSockets"])),
                .product(name: "BasicContainers", package: "swift-collections", condition: .when(traits: ["WebSockets"])),
                .product(name: "RoutingKit", package: "routing-kit", condition: .when(traits: ["WebSockets"])),
            ],
            swiftSettings: swiftSettings
        ),

        // Development
        .executableTarget(
            name: "Development",
            dependencies: [
                .target(name: "DevelopmentChat", condition: .when(traits: ["WebSockets"])),
                .target(name: "Vapor"),
                .product(name: "X509", package: "swift-certificates"),
                "VaporMacros",
                .product(name: "SwiftASN1", package: "swift-asn1"),
            ],
            resources: [.copy("Resources")],
            swiftSettings: swiftSettings
        ),

        // Testing
        .target(
            name: "VaporTesting",
            dependencies: [
                .target(name: "Vapor"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "MetricsTestKit", package: "swift-metrics"),
                .product(name: "InMemoryTracing", package: "swift-distributed-tracing"),
                .product(name: "Instrumentation", package: "swift-distributed-tracing"),
                .product(name: "InMemoryLogging", package: "swift-log"),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "VaporTests",
            dependencies: [
                .target(name: "DevelopmentChat", condition: .when(traits: ["WebSockets"])),
                .product(name: "NIOHTTPCompression", package: "swift-nio-extras", condition: .when(traits: ["Compression"])),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "NIOCertificateReloading", package: "swift-nio-extras"),
                .product(name: "SwiftASN1", package: "swift-asn1"),
                .target(name: "VaporTesting"),
                .target(name: "Vapor"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "MetricsTestKit", package: "swift-metrics"),
                .product(name: "InMemoryTracing", package: "swift-distributed-tracing"),
                .product(name: "HTTP3", package: "swift-nio-http3", condition: .when(traits: ["UnstableHTTP3"])),
                .product(name: "NIOHTTP3", package: "swift-nio-http3", condition: .when(traits: ["UnstableHTTP3"])),
                .product(name: "NIOQUIC", package: "swift-nio-quic", condition: .when(traits: ["UnstableHTTP3"])),
                .product(name: "NIOWebSocket", package: "swift-nio", condition: .when(traits: ["WebSockets"])),
                .product(name: "WSClient", package: "swift-websocket", condition: .when(traits: ["WebSockets"])),
                .product(name: "NIOHTTPTypes", package: "swift-nio-extras"),
            ],
            resources: [
                .copy("Utilities/foo.txt"),
                .copy("Utilities/index.html"),
                .copy("Utilities/SubUtilities/"),
                .copy("Utilities/foo bar.html"),
                .copy("Utilities/my-secret-env-content"),
                .copy("Utilities/expired.crt"),
                .copy("Utilities/expired.key"),
                .copy("Utilities/localhost.crt"),
                .copy("Utilities/localhost.key"),
                .copy("Utilities/long-test-file.txt"),
                .copy("Utilities/http3.crt"),
                .copy("Utilities/http3.key"),
                .copy("Utilities/http3-cacert.pem"),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "VaporMacroTests",
            dependencies: [
                .target(name: "VaporMacrosPlugin", condition: .when(traits: ["MacroRouting"])),
                .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax", condition: .when(traits: ["MacroRouting"])),
                .product(name: "SwiftSyntaxMacroExpansion", package: "swift-syntax", condition: .when(traits: ["MacroRouting"])),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "VaporMacroIntegrationTests",
            dependencies: [
                .target(name: "Vapor"),
                .target(name: "VaporMacros"),
                .target(name: "VaporTesting"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "VaporOpenAPITests",
            dependencies: [
                "VaporOpenAPI",
                .product(name: "OpenAPIKit", package: "OpenAPIKit", condition: .when(traits: ["OpenAPI"])),
            ],
            swiftSettings: swiftSettings
        ),
    ]
)

var swiftSettings: [SwiftSetting] {
    [
        .strictMemorySafety(),
        //    .treatAllWarnings(as: .error),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .enableUpcomingFeature("InferIsolatedConformances"),
        .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
        .enableUpcomingFeature("ImmutableWeakCaptures"),
        .enableExperimentalFeature("SuppressedAssociatedTypesWithDefaults"),
        .enableExperimentalFeature("LifetimeDependence"),
        .enableExperimentalFeature("Lifetimes"),
        .enableUpcomingFeature("LifetimeDependence"),
        .enableUpcomingFeature("ImmutableWeakCaptures"),
    ]
}
