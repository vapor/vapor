#if WebSockets
import Foundation
import HTTPTypes
import Logging
import NIOCore
import NIOWebSocket
import RoutingKit
import ServiceLifecycle
import Testing
import Vapor
import VaporTesting
import WSClient

#if UnstableHTTP3
import NIOHTTPTypes
#endif

@Suite("WebSocket Tests")
struct WebSocketTests {
    struct RequireSession: Middleware {
        func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
            guard request.cookies["session"]?.string == "valid" else { throw Abort(.unauthorized) }
            return try await next.respond(to: request)
        }
    }

    @Test("Cookie-authenticated WebSockets check the exact browser origin before switching", .timeLimit(.minutes(1)))
    func allowedOrigins() async throws {
        try await withApp(configReader: testConfigReader) { app in
            var config = WebSocket.Configuration()
            config.allowedOrigins = ["https://chat.example.com"]
            try app.grouped(RequireSession()).webSocket("session", configuration: config) { _, _, output in
                try await output.send("accepted")
            }
            try await withRunningServer(app) { port in
                for origins in [
                    [], ["null"], ["https://other.example.com"], ["http://chat.example.com"],
                    ["https://chat.example.com:8443"], ["https://chat.example.com", "https://chat.example.com"],
                ] {
                    let headers = ["Cookie: session=valid"] + origins.map { "Origin: " + $0 }
                    try await RawTestConnection.withConnection(port: port) { connection in
                        try await connection.send(RawTestConnection.handshake(path: "/session", headers: headers))
                        let head = try await connection.readHead()
                        #expect(head.hasPrefix("HTTP/1.1 403 "))
                    }
                }
                _ = try await RawTestConnection.checkUpgrade(
                    port: port, path: "/session",
                    headers: ["Cookie: session=valid", "Origin: https://chat.example.com"],
                    reply: "accepted"
                )
            }
        }
    }

    // MARK: Ported from Vapor 4

    @Test("Test WebSocket Client")
    func testWebSocketClient() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("echo") { _, input, output in
                try await input.forEachMessage { message in
                    try await output.send(message)
                }
            }

            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/echo") { messages, writer in
                    try await writer.write(.text("Hello, world!"))
                    let echo = try await messages.next(isolation: #isolation)
                    #expect(echo == .text("Hello, world!"))
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }

    @Test("Test WebSocket 404", .bug("https://github.com/vapor/vapor/issues/1997"))
    func testWebSocket404() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("bar") { _, _, output in
                try await output.close()
            }

            try await withRunningServer(app) { port in
                try await RawTestConnection.withConnection(port: port) { connection in
                    try await connection.send(RawTestConnection.handshake(path: "/foo"))
                    let head = try await connection.readHead()
                    #expect(head.hasPrefix("HTTP/1.1 404 "))
                }
            }
        }
    }

    @Test("Test WebSocket Server", .bug("https://github.com/vapor/vapor/issues/2009"))
    func testWebSocketServer() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("foo") { _, _, output in
                try await output.send("foo")
                try await output.close()
            }

            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/foo") { messages, _ in
                    let message = try await messages.next(isolation: #isolation)
                    #expect(message == .text("foo"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }

    @Test("Test Manual Upgrade to WebSocket")
    func testManualUpgradeToWebSocket() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.get("foo") { req in
                try req.webSocket { _, _, output in
                    try await output.send("foo")
                    try await output.close()
                }
            }

            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/foo") { messages, _ in
                    let message = try await messages.next(isolation: #isolation)
                    #expect(message == .text("foo"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }

    // MARK: Closing

    @Test("Returning from the route closes the WebSocket normally", .timeLimit(.minutes(1)))
    func testReturningClosesTheWebSocket() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("once") { _, _, output in
                try await output.send("only message")
            }

            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/once") { messages, _ in
                    let message = try await messages.next(isolation: #isolation)
                    #expect(message == .text("only message"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }

    @Test("A route that throws closes the WebSocket with an internal error")
    func testThrowingRouteClosesWithInternalError() async throws {
        struct Failure: Error {}

        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("fail") { _, _, _ in
                throw Failure()
            }

            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/fail") { messages, _ in
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .unexpectedServerError)
            }
        }
    }

    @Test("The route sees the code the client closed with")
    func testCloseCodeIsReported() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let (closeCodes, continuation) = AsyncStream.makeStream(of: WebSocket.CloseCode?.self)
            app.webSocket("close") { _, input, _ in
                let close = try await input.forEachMessage { _ in }
                continuation.yield(close.code)
            }

            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/close") { messages, writer in
                    try await writer.close(.unknown(4000), reason: nil)
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .unknown(4000))
                let reported = await closeCodes.first { _ in true }
                #expect(reported == .some(4000))
            }
        }
    }

    // MARK: Framing

    #if Compression
    private static func compressedHandshake(path: String) -> String {
        RawTestConnection.handshake(
            path: path, headers: ["Sec-WebSocket-Extensions: permessage-deflate; server_max_window_bits=9"]
        )
    }

    @Test("Deflate is opt-in and spans fragments, leaving Ping and Close uncompressed", .timeLimit(.minutes(1)))
    func compressedEcho() async throws {
        try await withApp(configReader: testConfigReader) { app in
            var config = WebSocket.Configuration()
            config.perMessageDeflate = true
            try app.webSocket("echo", configuration: config) { _, input, output in
                try await input.forEachMessage { message in
                    #expect(message == .text("Hello"))
                    try await output.send(message)
                }
            }
            app.webSocket("plain") { _, input, _ in
                _ = try await input.forEachMessage { _ in }
            }
            try await withRunningServer(app) { port in
                try await RawTestConnection.withConnection(port: port) { connection in
                    try await connection.send(Self.compressedHandshake(path: "/echo"))
                    let head = try await connection.readHead().lowercased()
                    #expect(head.contains("sec-websocket-extensions: permessage-deflate"))
                    #expect(head.contains("server_max_window_bits=9"))
                    // RFC 7692 section 7.2.3.1, with a Ping interleaved and a zero mask.
                    try await connection.send([0x41, 0x83, 0, 0, 0, 0, 0xf2, 0x48, 0xcd])
                    try await connection.send([0x89, 0x81, 0, 0, 0, 0, 42])
                    let pong = try await connection.read(count: 3)
                    #expect(pong == [0x8a, 1, 42])
                    try await connection.send([0x80, 0x84, 0, 0, 0, 0, 0xc9, 0xc9, 7, 0])
                    let echo = try await connection.read(count: 9)
                    #expect(echo == [0xc1, 7, 0xf2, 0x48, 0xcd, 0xc9, 0xc9, 7, 0])
                    // The peer may use a final DEFLATE block or send the next message uncompressed.
                    let messages: [[UInt8]] = [
                        [0xc1, 0x88, 0, 0, 0, 0, 0xf3, 0x48, 0xcd, 0xc9, 0xc9, 7, 0, 0],
                        [0x81, 0x85, 0, 0, 0, 0] + Array("Hello".utf8),
                    ]
                    for message in messages {
                        try await connection.send(message)
                        let reply = try await connection.read(count: 9)
                        #expect(reply == echo)
                    }
                    try await connection.send(RawTestConnection.maskedClose)
                    let close = try await connection.read(count: 4)
                    #expect(close == [0x88, 2, 3, 232])
                }
                try await RawTestConnection.withConnection(port: port) { connection in
                    try await connection.send(Self.compressedHandshake(path: "/plain"))
                    let head = try await connection.readHead().lowercased()
                    #expect(!head.contains("sec-websocket-extensions"))
                    try await connection.send([0xc1, 0x81, 0, 0, 0, 0, 0])
                    let close = try await connection.read(count: 4)
                    #expect(close == [0x88, 2, 3, 234])
                }
            }
        }
    }

    @Test("Deflate enforces the decoded limit and validates frame flags, syntax and UTF-8", .timeLimit(.minutes(1)))
    func compressedInputValidation() async throws {
        try await withApp(configReader: testConfigReader) { app in
            var config = WebSocket.Configuration(maxMessageSize: 64)
            config.perMessageDeflate = true
            try app.webSocket("echo", configuration: config) { _, input, output in
                try await input.forEachMessage { message in try await output.send(message) }
            }
            let cases: [([UInt8], UInt16)] = [
                ([0xc2, 0x86, 0, 0, 0, 0, 0x72, 0x74, 0xa4, 0x3d, 0, 0], 1009),  // 100 x "A"
                ([0xc1, 0x83, 0, 0, 0, 0, 0xfa, 0x0f, 0], 1007),  // 0xff after inflation
                ([0xc1, 0x81, 0, 0, 0, 0, 0xf2], 1002),  // Truncated
                ([0xc2, 0x81, 0, 0, 0, 0, 0xff], 1002),  // Invalid DEFLATE
                ([0xc9, 0x80, 0, 0, 0, 0], 1002),  // Compressed Ping
                ([0x41, 0x80, 0, 0, 0, 0, 0xc0, 0x80, 0, 0, 0, 0], 1002),  // RSV1 on continuation
            ]
            try await withRunningServer(app) { port in
                for (frame, code) in cases {
                    try await RawTestConnection.withConnection(port: port) { connection in
                        try await connection.send(Self.compressedHandshake(path: "/echo"))
                        _ = try await connection.readHead()
                        try await connection.send(frame)
                        let close = try await connection.read(count: 4)
                        #expect(close == [0x88, 2, UInt8(code >> 8), UInt8(truncatingIfNeeded: code)])
                    }
                }
            }
        }
    }
    #endif

    @Test("A 4 MiB message fits an idle output with a 127-byte pending queue", .timeLimit(.minutes(1)))
    func largeMessageEcho() async throws {
        let size = 4 << 20
        try await withApp(configReader: testConfigReader) { app in
            try app.webSocket("echo", configuration: .init(maxMessageSize: size, maxOutboundMessageSize: size, maxOutboundBufferSize: 127))
            { _, input, output in
                try await input.forEachMessage { message in
                    try await output.send(message)
                }
            }

            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/echo") { messages, writer in
                    let payload = ByteBuffer(repeating: 42, count: size)
                    try await writer.write(.binary(payload))
                    let reply = try await messages.next(isolation: #isolation)
                    #expect(reply == .binary(payload))
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }

    @Test("A message over the size limit closes the WebSocket with a too big error")
    func testOversizedMessageIsRejected() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let (errors, result) = AsyncStream<WebSocket.Error>.makeStream()
            try app.webSocket("echo", configuration: .init(maxMessageSize: 1024)) { _, input, _ in
                defer { result.finish() }
                do {
                    _ = try await input.receive()
                } catch let error as WebSocket.Error {
                    result.yield(error)
                }
            }

            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/echo") { messages, writer in
                    try await writer.write(.binary(ByteBuffer(repeating: 0, count: 1025)))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .messageTooLarge)
                let error = await errors.first { _ in true }
                #expect(error == .messageTooBig)
            }
        }
    }

    // MARK: Handshake

    @Test("The handshake response goes back through the route's middleware")
    func testHandshakePassesThroughMiddleware() async throws {
        struct StampingMiddleware: Middleware {
            func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
                var response = try await next.respond(to: request)
                response.headers[.init("X-Stamped")!] = "yes"
                return response
            }
        }

        try await withApp(configReader: testConfigReader) { app in
            app.grouped(StampingMiddleware()).webSocket("stamped") { _, _, output in
                try await output.send("hello")
            }

            try await withRunningServer(app) { port in
                let head = try await RawTestConnection.checkUpgrade(port: port, path: "/stamped", reply: "hello")
                #expect(head.lowercased().contains("\r\nx-stamped: yes\r\n"))
            }
        }
    }

    @Test("The first subprotocol the client offers that the route speaks is agreed")
    func testSubprotocolNegotiation() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("chat", subprotocols: ["v2", "v3"]) { _, _, output in
                try await output.send(output.subprotocol ?? "none")
            }

            try await withRunningServer(app) { port in
                let head = try await RawTestConnection.checkUpgrade(
                    port: port, path: "/chat", headers: ["Sec-WebSocket-Protocol: v1, v2, v3"], reply: "v2"
                )
                #expect(head.lowercased().contains("\r\nsec-websocket-protocol: v2\r\n"))
            }
        }
    }

    @Test("A veto or invalid offer gets an HTTP refusal and EOF", .timeLimit(.minutes(1)))
    func refuseUpgrade() async throws {
        struct Veto: Middleware {
            func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
                var response = try await next.respond(to: request)
                response.status = .forbidden
                return response
            }
        }
        try await withApp(configReader: testConfigReader) { app in
            app.grouped(Veto()).webSocket("deny") { _, _, _ in Issue.record("Veto ignored") }
            app.webSocket("ws") { _, input, _ in Issue.record("Invalid handshake accepted") }
            try await withRunningServer(app) { port in
                let offer = RawTestConnection.handshake(path: "/ws")
                let key = "dGhlIHNhbXBsZSBub25jZQ=="
                for (request, status) in [
                    (RawTestConnection.handshake(path: "/deny"), "403"),
                    (offer.replacingOccurrences(of: "Version: 13", with: "Version: 12"), "426"),
                    (offer.replacingOccurrences(of: key, with: "abc"), "426"),
                    (offer.replacingOccurrences(of: "HTTP/1.1", with: "HTTP/1.0"), "426"),
                    (offer.replacingOccurrences(of: key, with: "\(key)\r\nSec-WebSocket-Key: \(key)"), "426"),
                    (offer.replacingOccurrences(of: key, with: "\(key)\r\nSec-WebSocket-Protocol: a, a"), "426"),
                    (offer.replacingOccurrences(of: key, with: "\(key)\r\nSec-WebSocket-Protocol: bad name"), "426"),
                ] {
                    try await RawTestConnection.withConnection(port: port) { connection in
                        try await connection.send(request)
                        let result = String(decoding: try await connection.readToEnd(), as: UTF8.self).lowercased()
                        #expect(result.hasPrefix("http/1.1 \(status)") || result.hasPrefix("http/1.0 \(status)"))
                        if request.contains("Version: 12") {
                            #expect(result.contains("sec-websocket-version: 13\r\n"))
                        }
                        #expect(result.contains("connection: close"))
                        #expect(!result.contains("sec-websocket-accept:"))
                    }
                }
            }
        }
    }

    @Test("Protocol-owned fields are rebuilt from the validated offer", .timeLimit(.minutes(1)))
    func middlewareFields() async throws {
        struct Rewrite: Middleware {
            func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
                var response = try await next.respond(to: request)
                response.headers[.secWebSocketAccept] = "wrong"
                response.headers[.secWebSocketProtocol] = "unoffered"
                response.headers[.secWebSocketExtensions] = "unsupported"
                response.headers[.init("X-Stamped")!] = "yes"
                return response
            }
        }
        try await withApp(configReader: testConfigReader) { app in
            app.grouped(Rewrite()).webSocket("ws") { _, input, _ in
                _ = try await input.forEachMessage { _ in }
            }
            try await withRunningServer(app) { port in
                try await RawTestConnection.withConnection(port: port) { connection in
                    try await connection.send(RawTestConnection.handshake(path: "/ws"))
                    let result = try await connection.readHead()
                    #expect(result.contains("s3pPLMBiTxaQ9kYGzzhZRbK+xOo="))
                    #expect(result.lowercased().contains("x-stamped: yes"))
                    #expect(!result.contains("unoffered"))
                    #expect(!result.contains("unsupported"))
                    try await connection.send(RawTestConnection.maskedClose)
                    _ = try await connection.readToEnd()
                }
            }
        }
    }

    #if UnstableHTTP3
    @Test("Extended CONNECT filters middleware fields and honours a response body veto", .timeLimit(.minutes(1)), arguments: [true, false])
    func extendedConnectMiddlewareFields(veto: Bool) async throws {
        struct Stamp: Middleware {
            let veto: Bool

            func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
                var response = try await next.respond(to: request)
                if self.veto { response.body = .init(string: "not an upgrade") }
                response.headers[.keepAlive] = "timeout=5"
                response.headers[.init("Proxy-Connection")!] = "keep-alive"
                response.headers[.te] = "trailers"
                response.headers[.init("X-Stamped")!] = "yes"
                return response
            }
        }
        try await withApp(configReader: testConfigReader) { app in
            let credentials = try TestCredentials.http3()
            app.serverConfiguration.tlsConfiguration = .pemFile(
                certificateChainPath: credentials.certificatePath,
                privateKeyPath: credentials.privateKeyPath
            )
            app.serverConfiguration.httpVersions = [.http3]
            app.serverConfiguration.enableWebSocketConnect = true
            app.grouped(Stamp(veto: veto)).webSocket("ws") { _, input, _ in
                if veto { Issue.record("A middleware response body must prevent the switch") }
                _ = try await input.forEachMessage { _ in }
            }
            try await withRunningServer(app) { port in
                let ca = try #require(Bundle.module.url(forResource: "http3-cacert", withExtension: "pem")).path()
                try await withTestHTTP3Client(
                    ipAddress: "127.0.0.1", port: port, trustRootsPEMPath: ca, requireExtendedConnect: true
                ) { inbound, outbound in
                    var request = HTTPTypes.HTTPRequest(method: .connect, scheme: "https", authority: "localhost", path: "/ws")
                    request.extendedConnectProtocol = "websocket"
                    request.headerFields[.secWebSocketVersion] = "13"
                    try await outbound.write(.head(request))
                    var response = inbound.makeAsyncIterator()
                    guard case .head(let head) = try await response.next() else {
                        Issue.record("Missing WebSocket handshake response")
                        return
                    }
                    if veto {
                        #expect(head.status == .notFound)
                        try await outbound.write(.end(nil))
                        return
                    }
                    try #require(head.status == .ok)
                    #expect(head.headerFields[.keepAlive] == nil)
                    #expect(head.headerFields[.init("Proxy-Connection")!] == nil)
                    #expect(head.headerFields[.te] == nil)
                    #expect(head.headerFields[.init("X-Stamped")!] == "yes")
                    try await outbound.write(.body(ByteBuffer(bytes: RawTestConnection.maskedClose)))
                    while case .body = try await response.next() {}
                    try await outbound.write(.end(nil))
                }
            }
        }
    }
    #endif

    @Test("An idle consumer loses nothing the peer sent while it was busy", .timeLimit(.minutes(1)))
    func stalledReader() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let (hold, release) = AsyncStream<Void>.makeStream()
            let (counts, counted) = AsyncStream<Int>.makeStream()
            app.webSocket("idle") { _, input, _ in
                for await _ in hold { break }
                var count = 0
                try await input.forEachMessage { _ in count += 1 }
                counted.yield(count)
            }
            try await withRunningServer(app) { port in
                defer { release.finish() }
                let close = try await withWebSocket(port: port, path: "/idle") { _, writer in
                    // Far more than the eight messages a WebSocket reads ahead of its route.
                    for _ in 0..<64 { try await writer.write(.text("A")) }
                    release.yield()
                }
                #expect(close?.closeCode == .normalClosure)
                let count = await counts.first(where: { _ in true })
                #expect(count == 64)
            }
        }
    }

    @Test("A WebSocket opens, and closes cleanly, over TLS", .timeLimit(.minutes(1)))
    func testWebSocketOverTLS() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let credentials = try TestCredentials.localhost()
            app.serverConfiguration.tlsConfiguration = .inMemory(
                certificateChain: [credentials.certificate],
                privateKey: credentials.privateKey
            )
            app.webSocket("once") { _, _, output in
                try await output.send("secure")
            }

            try await withRunningServer(app) { port in
                // Assert TLS EOF after both Close frames. The message stream ends on the first Close.
                try await RawTestConnection.withConnection(port: port, trusting: credentials.nioCertificate) { connection in
                    try await connection.send(RawTestConnection.handshake(path: "/once"))
                    let head = try await connection.readHead()
                    try #require(head.hasPrefix("HTTP/1.1 101 "))
                    let frames = try await connection.read(count: 2 + 6 + 4)
                    #expect(frames == [0x81, 6] + Array("secure".utf8) + [0x88, 2, 3, 232])
                    try await connection.send(RawTestConnection.maskedClose)
                    #expect(try await connection.readToEnd().isEmpty)
                }
            }
        }
    }

    @Test("A request that is not a handshake is told to upgrade")
    func testPlainRequestIsToldToUpgrade() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("echo") { _, input, output in
                try await input.forEachMessage { message in
                    try await output.send(message)
                }
            }

            try await app.testing(.running) { client in
                let response = try await client.get("echo")
                #expect(response.status == .upgradeRequired)
                #expect(response.headers[.upgrade] == "websocket")
            }
        }
    }

    // MARK: Lifetime

    @Test("An open WebSocket does not stop the server from stopping", .timeLimit(.minutes(1)))
    func testServerStopsWithAnOpenWebSocket() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("idle") { _, input, output in
                try await output.send("ready")
                _ = try await input.forEachMessage { _ in }
            }

            // The client is still connected, and has said nothing, when the server is asked to stop.
            let connected = Checkpoint()
            let stopped = Checkpoint()
            let (ports, portContinuation) = AsyncStream.makeStream(of: Int.self)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try await withRunningServer(app) { port in
                        portContinuation.yield(port)
                        await connected.wait()
                    }
                    stopped.reach()
                }
                group.addTask {
                    guard let port = await ports.first(where: { _ in true }) else { return }
                    try await RawTestConnection.withConnection(port: port) { connection in
                        try await connection.send(RawTestConnection.handshake(path: "/idle"))
                        let head = try await connection.readHead()
                        try #require(head.hasPrefix("HTTP/1.1 101 "))
                        let greeting = try await connection.read(count: 7)
                        #expect(greeting == [0x81, 5] + Array("ready".utf8))
                        connected.reach()
                        // The client holds its end open until the server has stopped without it.
                        await stopped.wait()
                    }
                }
                try await group.waitForAll()
            }
        }
    }

    @Test("A graceful shutdown tells an open WebSocket the server is going away", .timeLimit(.minutes(1)))
    func testGracefulShutdownClosesAnOpenWebSocket() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.serverConfiguration.address = .hostname("127.0.0.1", port: 0)
            app.webSocket("idle") { _, input, output in
                try await output.send("ready")
                _ = try await input.forEachMessage { _ in }
            }

            try await app.boot()
            let serviceGroup = ServiceGroup(
                configuration: .init(
                    services: [.init(service: app.server, successTerminationBehavior: .gracefullyShutdownGroup)],
                    logger: Logger.current))
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await serviceGroup.run() }
                let port = try #require(await app.server.listeningAddress.port)

                let close = try await withWebSocket(port: port, path: "/idle") { messages, _ in
                    let greeting = try await messages.next(isolation: #isolation)
                    #expect(greeting == .text("ready"))
                    await serviceGroup.triggerGracefulShutdown()
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .goingAway)

                try await group.waitForAll()
            }
        }
    }
}
#endif
