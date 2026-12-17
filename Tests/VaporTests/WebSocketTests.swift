#if WebSockets
import Foundation
import HTTPTypes
import Logging
import NIOHTTP1
import NIOWebSocket
import RoutingKit
import ServiceLifecycle
import Testing
import Vapor
import VaporTesting

#if UnstableHTTP3
import NIOCore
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
                    var headers: HTTPHeaders = ["Cookie": "session=valid"]
                    for origin in origins { headers.add(name: "Origin", value: origin) }
                    do {
                        try await TestWebSocketClient.withWebSocket(port: port, path: "/session", headers: headers) { _ in
                            _ = Issue.record("Unexpected upgrade with origins \(origins)")
                        }
                    } catch let refusal as TestWebSocketClient.UpgradeRefused {
                        #expect(refusal.status == .forbidden)
                    }
                }
                try await TestWebSocketClient.withWebSocket(
                    port: port,
                    path: "/session",
                    headers: ["Cookie": "session=valid", "Origin": "https://chat.example.com"]
                ) { socket in
                    let reply = try await socket.next()
                    #expect(reply == .text("accepted"))
                    try await socket.close()
                }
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
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/echo") { socket in
                    try await socket.send(text: "Hello, world!")
                    let echo = try await socket.next()
                    try await socket.close()
                    // The server answers the Close frame, then closes the connection.
                    return [echo, try await socket.next(), try await socket.next()]
                }
                #expect(events == [.text("Hello, world!"), .close(code: 1000), nil])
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
                let refusal = await #expect(throws: TestWebSocketClient.UpgradeRefused.self) {
                    try await TestWebSocketClient.withWebSocket(port: port, path: "/foo") { _ in }
                }
                #expect(refusal?.status == .notFound)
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
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/foo") { socket in
                    let message = try await socket.next()
                    let close = try await socket.next()
                    // Answering the server's Close frame is what lets it close the connection.
                    try await socket.close()
                    return [message, close, try await socket.next()]
                }
                #expect(events == [.text("foo"), .close(code: 1000), nil])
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
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/foo") { socket in
                    let message = try await socket.next()
                    let close = try await socket.next()
                    try await socket.close()
                    return [message, close, try await socket.next()]
                }
                #expect(events == [.text("foo"), .close(code: 1000), nil])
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
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/once") { socket in
                    let message = try await socket.next()
                    let close = try await socket.next()
                    try await socket.close()
                    return [message, close, try await socket.next()]
                }
                #expect(events == [.text("only message"), .close(code: 1000), nil])
            }
        }
    }

    @Test("A completed closing handshake ends the connection while the route is busy", .timeLimit(.minutes(1)))
    func closeWhileRouteIsBusy() async throws {
        // Leave time for both peers to run when the full suite shares the event loops.
        let closeTimeout = Duration.seconds(2)
        let (hold, release) = AsyncStream.makeStream(of: Void.self)
        let (finished, result) = AsyncStream.makeStream(of: Bool.self)
        try await withApp(configReader: testConfigReader) { app in
            try app.webSocket("busy", configuration: .init(closeTimeout: closeTimeout)) { _, input, output in
                defer { result.finish() }
                // Only start the closing deadline once the client has finished upgrading.
                guard try await input.receive() != nil else { return }
                try await output.close()
                for await _ in hold {}
                result.yield(!Task.isCancelled)
            }

            try await withRunningServer(app) { port in
                defer { release.finish() }
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/busy") { socket in
                    try await socket.send(text: "ready")
                    let close = try await socket.next()
                    try await socket.close()
                    return [close, try await socket.next()]
                }
                #expect(events == [.close(code: 1000), nil])
                // Stay busy beyond the handshake deadline. Neither the timer nor local EOF should cancel the route.
                try await Task.sleep(for: closeTimeout + .milliseconds(150))
                release.finish()
                let completed = await finished.first { _ in true }
                #expect(completed == true, "Closing the connection should not cancel a successful route")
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
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/fail") { socket in
                    let close = try await socket.next()
                    try await socket.close(code: 1011)
                    return [close, try await socket.next()]
                }
                #expect(events == [.close(code: 1011), nil])
            }
        }
    }

    @Test("Only the Pong matching the current automatic Ping renews the heartbeat", .timeLimit(.minutes(1)))
    func heartbeat() async throws {
        try await withApp(configReader: testConfigReader) { app in
            var config = WebSocket.Configuration()
            config.pingInterval = .milliseconds(150)
            config.pongTimeout = .seconds(1)
            try app.webSocket("heartbeat", configuration: config) { _, input, _ in
                try await input.forEachMessage { _ in }
            }
            try await withRunningServer(app) { port in
                try await TestWebSocketClient.withWebSocket(port: port, path: "/heartbeat") { peer in
                    guard case .ping(let first) = try await peer.next() else {
                        Issue.record("Expected an automatic Ping")
                        return
                    }
                    try await peer.send(.pong, first)
                    guard case .ping(let second) = try await peer.next() else {
                        Issue.record("The matching Pong should allow another Ping")
                        return
                    }
                    #expect(first != second)
                    try await peer.send(.pong, first)
                    try await peer.send(text: "unrelated traffic")
                    let end = try await peer.next()
                    #expect(end == nil)
                }
            }
        }
    }

    @Test("Inbound WebSocket traffic renews the read deadline while a completed write expires harmlessly", .timeLimit(.minutes(1)))
    func activeDeadlines() async throws {
        try await withApp(configReader: testConfigReader) { app in
            var config = WebSocket.Configuration()
            // Leave headroom for connection setup and scheduling alongside the full TLS suite.
            // Each pause exceeds the write timeout and all six echoes span more than one idle budget.
            config.readIdleTimeout = .seconds(2)
            config.writeTimeout = .milliseconds(300)
            try app.webSocket("idle", configuration: config) { _, input, output in
                try await input.forEachMessage { message in try await output.send(message) }
            }
            try await withRunningServer(app) { port in
                try await TestWebSocketClient.withWebSocket(port: port, path: "/idle") { socket in
                    // The exchange lasts longer than either deadline. Each client message renews the read deadline.
                    for index in 0..<6 {
                        try await socket.send(text: String(index))
                        let echo = try await socket.next()
                        #expect(echo == .text(String(index)))
                        try await Task.sleep(for: .milliseconds(500))
                    }
                    let end = try await socket.next()
                    #expect(end == nil)
                }
            }
        }
    }

    @Test("A client that never answers a Close frame is disconnected", .timeLimit(.minutes(1)))
    func testUnansweredCloseIsTimedOut() async throws {
        try await withApp(configReader: testConfigReader) { app in
            try app.webSocket("once", configuration: .init(closeTimeout: .seconds(1))) { _, input, output in
                guard try await input.receive() != nil else { return }
                try await output.send("only message")
            }

            try await withRunningServer(app) { port in
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/once") { socket in
                    // Start the timeout only once the client is ready to read frames.
                    try await socket.send(text: "start")
                    return [try await socket.next(), try await socket.next(), try await socket.next()]
                }
                #expect(events == [.text("only message"), .close(code: 1000), nil])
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
                let echoed = try await TestWebSocketClient.withWebSocket(port: port, path: "/close") { socket in
                    try await socket.close(code: 4000)
                    return try await socket.next()
                }
                // The server answers with the code it was sent.
                #expect(echoed == .close(code: 4000))
                let reported = await closeCodes.first { _ in true }
                #expect(reported == .some(4000))
            }
        }
    }

    // MARK: Framing

    #if Compression
    private static func compressedHandshake(path: String) -> String {
        Self.rawHandshake(path: path).replacingOccurrences(
            of: "\r\n\r\n", with: "\r\nSec-WebSocket-Extensions: permessage-deflate; server_max_window_bits=9\r\n\r\n")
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
                    let head = String(decoding: try await connection.read(through: [13, 10, 13, 10]), as: UTF8.self).lowercased()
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
                    try await connection.send(Self.maskedClose)
                    let close = try await connection.read(count: 4)
                    #expect(close == [0x88, 2, 3, 232])
                }
                try await RawTestConnection.withConnection(port: port) { connection in
                    try await connection.send(Self.compressedHandshake(path: "/plain"))
                    let head = String(decoding: try await connection.read(through: [13, 10, 13, 10]), as: UTF8.self).lowercased()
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
                        _ = try await connection.read(through: [13, 10, 13, 10])
                        try await connection.send(frame)
                        let close = try await connection.read(count: 4)
                        #expect(close == [0x88, 2, UInt8(code >> 8), UInt8(truncatingIfNeeded: code)])
                    }
                }
            }
        }
    }
    #endif

    @Test("Messages of every length encoding survive a round trip")
    func testEveryLengthEncoding() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("echo") { _, input, output in
                try await input.forEachMessage { message in
                    try await output.send(message)
                }
            }

            try await withRunningServer(app) { port in
                // Either side of each boundary between the 7 bit, 16 bit and 64 bit length encodings.
                let sizes = [0, 1, 125, 126, 65_535, 65_536, 200_000]
                try await TestWebSocketClient.withWebSocket(port: port, path: "/echo") { socket in
                    for size in sizes {
                        let payload = (0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) }
                        try await socket.send(.binary, payload)
                        let echo = try await socket.next()
                        #expect(echo == .binary(payload), "A \(size) byte message came back changed")
                    }
                    try await socket.close()
                }
            }
        }
    }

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
                try await TestWebSocketClient.withWebSocket(port: port, path: "/echo") { socket in
                    let payload = [UInt8](repeating: 42, count: size)
                    try await socket.send(.binary, payload)
                    guard case .binary(let echo) = try await socket.next() else {
                        Issue.record("Expected a binary echo")
                        return
                    }
                    #expect(echo.elementsEqual(payload))
                    try await socket.close()
                }
            }
        }
    }

    @Test("A fragmented message is delivered whole, with control frames answered in between")
    func testFragmentedMessage() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("echo") { _, input, output in
                try await input.forEachMessage { message in
                    try await output.send(message)
                }
            }

            try await withRunningServer(app) { port in
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/echo") { socket in
                    // Split a four-byte scalar across three fragments.
                    try await socket.send(.text, Array("Hello, ".utf8) + [0xf0], isFinal: false)
                    try await socket.send(.continuation, [0x9f, 0x8c], isFinal: false)
                    // A control frame may arrive between the fragments of a message.
                    try await socket.send(.ping, [1, 2, 3])
                    try await socket.send(.continuation, [0x8d, 0x21])
                    let events = [try await socket.next(), try await socket.next()]
                    try await socket.close()
                    return events
                }
                #expect(events == [.pong([1, 2, 3]), .text("Hello, 🌍!")])
            }
        }
    }

    @Test("An invalid UTF-8 prefix closes the connection before the rest of the frame arrives", .timeLimit(.minutes(1)))
    func invalidTextPrefix() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("ws") { _, input, _ in
                try await input.forEachMessage { _ in Issue.record("Invalid text was delivered") }
            }
            try await withRunningServer(app) { port in
                try await RawTestConnection.withConnection(port: port) { connection in
                    try await connection.send(Self.rawHandshake(path: "/ws"))
                    _ = try await connection.read(through: [13, 10, 13, 10])
                    // Declare four bytes but only send the two that rule out any valid scalar.
                    try await connection.send([0x81, 0x84, 0, 0, 0, 0, 0xf4, 0x90])
                    let close = try await connection.read(count: 4)
                    #expect(close == [0x88, 2, 3, 239])  // 1007
                }
            }
        }
    }

    @Test("Default reads preserve replies before a Close or protocol error", .timeLimit(.minutes(1)))
    func orderedEcho() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("echo") { _, input, output in
                try await input.forEachMessage { message in try await output.send(message) }
            }
            try await withRunningServer(app) { port in
                let messages: [UInt8] = [0x81, 0x81, 0, 0, 0, 0, 65, 0x81, 0x81, 0, 0, 0, 0, 66]
                let endings: [([UInt8], UInt16)] = [
                    (Self.maskedClose + [0x89, 0x80, 0, 0, 0, 0], 1000),  // Normal Close followed by Ping.
                    ([0x83, 0x80, 0, 0, 0, 0], 1002),  // Reserved opcode.
                    ([0x88, 0x82, 0, 0, 0, 0, 0x13, 0x88], 1002),  // Close(5000).
                    ([0x88, 0x82, 0, 0, 0, 0, 0xff, 0xff], 1002),  // Close(65535).
                ]
                for (ending, code) in endings {
                    try await RawTestConnection.withConnection(port: port) { connection in
                        try await connection.send(Self.rawHandshake(path: "/echo"))
                        _ = try await connection.read(through: [13, 10, 13, 10])
                        try await connection.send(messages + ending)
                        let frames = try await connection.readToEnd()
                        #expect(frames == [0x81, 1, 65, 0x81, 1, 66, 0x88, 2, UInt8(code >> 8), UInt8(truncatingIfNeeded: code)])
                    }
                }
            }
        }
    }

    @Test("A frame that is not masked closes the WebSocket with a protocol error")
    func testUnmaskedFrameIsRejected() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("echo") { _, input, output in
                try await input.forEachMessage { message in
                    try await output.send(message)
                }
            }

            try await withRunningServer(app) { port in
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/echo") { socket in
                    try await socket.send(.text, Array("not masked".utf8), isMasked: false)
                    return [try await socket.next(), try await socket.next()]
                }
                #expect(events == [.close(code: 1002), nil])
            }
        }
    }

    @Test("Text that is not UTF-8 closes the WebSocket with an invalid payload error")
    func testInvalidUTF8IsRejected() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("echo") { _, input, output in
                try await input.forEachMessage { message in
                    try await output.send(message)
                }
            }

            try await withRunningServer(app) { port in
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/echo") { socket in
                    try await socket.send(.text, [0xC3, 0x28])
                    return [try await socket.next(), try await socket.next()]
                }
                #expect(events == [.close(code: 1007), nil])
            }
        }
    }

    @Test("A message over the size limit closes the WebSocket with a too big error")
    func testOversizedMessageIsRejected() async throws {
        try await withApp(configReader: testConfigReader) { app in
            try app.webSocket("echo", configuration: .init(maxMessageSize: 1024)) { _, input, output in
                try await input.forEachMessage { message in
                    try await output.send(message)
                }
            }

            try await withRunningServer(app) { port in
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/echo") { socket in
                    try await socket.send(.binary, [UInt8](repeating: 0, count: 1025))
                    return [try await socket.next(), try await socket.next()]
                }
                #expect(events == [.close(code: 1009), nil])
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
                let (stamp, message) = try await TestWebSocketClient.withWebSocket(port: port, path: "/stamped") { socket in
                    let message = try await socket.next()
                    try await socket.close()
                    return (socket.handshake.headers["X-Stamped"], message)
                }
                #expect(stamp == ["yes"])
                #expect(message == .text("hello"))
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
                let (agreed, message) = try await TestWebSocketClient.withWebSocket(
                    port: port,
                    path: "/chat",
                    headers: ["Sec-WebSocket-Protocol": "v1, v2, v3"]
                ) { socket in
                    let message = try await socket.next()
                    try await socket.close()
                    return (socket.handshake.headers["Sec-WebSocket-Protocol"], message)
                }
                #expect(agreed == ["v2"])
                #expect(message == .text("v2"))
            }
        }
    }

    @Test("Explicit Close arms its timeout before the route returns", .timeLimit(.minutes(1)))
    func explicitClose() async throws {
        try await withApp(configReader: testConfigReader) { app in
            try app.webSocket("close", configuration: .init(closeTimeout: .seconds(1))) { _, input, output in
                guard let first = try await input.receive() else { return }
                try await output.close()
                // Stay in the route until the peer disconnects or the close deadline fires.
                _ = try await first.remaining().forEachMessage { _ in }
            }
            try await withRunningServer(app) { port in
                try await TestWebSocketClient.withWebSocket(port: port, path: "/close") { socket in
                    let start = ContinuousClock.now
                    try await socket.send(text: "start")
                    let close = try await socket.next()
                    try #require(close == .close(code: 1000))
                    let end = try await socket.next()
                    #expect(end == nil)
                    let elapsed = start.duration(to: .now)
                    #expect(elapsed >= .seconds(1))
                    #expect(elapsed < .seconds(5))
                }
            }
        }
    }

    @Test("The server answers Ping until the peer replies to Close", .timeLimit(.minutes(1)))
    func pingWhileClosing() async throws {
        try await withApp(configReader: testConfigReader) { app in
            try app.webSocket("close", configuration: .init(closeTimeout: .seconds(10))) { _, input, output in
                try await output.close()
                _ = try await input.forEachMessage { _ in }
            }
            try await withRunningServer(app) { port in
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/close") { socket in
                    let close = try await socket.next()
                    try await socket.send(.ping, [42])
                    let pong = try await socket.next()
                    try await socket.close()
                    return [close, pong, try await socket.next()]
                }
                #expect(events == [.close(code: 1000), .pong([42]), nil])
            }
        }
    }

    @Test("A send-only route handles Ping and peer Close by default", .timeLimit(.minutes(1)))
    func idleControlFrame() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let (hold, release) = AsyncStream<Void>.makeStream()
            let config = WebSocket.Configuration(maxMessageSize: 1)
            try app.webSocket("idle", configuration: config) { _, _, _ in
                for await _ in hold {}
            }
            try await withRunningServer(app) { port in
                defer { release.finish() }
                try await TestWebSocketClient.withWebSocket(port: port, path: "/idle") { socket in
                    try await socket.send(.ping, [1, 2])
                    let reply = try await socket.next()
                    #expect(reply == .pong([1, 2]))
                    try await socket.close()
                    let close = try await socket.next()
                    #expect(close == .close(code: 1000))
                }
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
                let offer = Self.rawHandshake(path: "/ws")
                let key = "dGhlIHNhbXBsZSBub25jZQ=="
                for (request, status) in [
                    (Self.rawHandshake(path: "/deny"), "403"),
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
                    try await connection.send(Self.rawHandshake(path: "/ws"))
                    let result = String(decoding: try await connection.read(through: [13, 10, 13, 10]), as: UTF8.self)
                    #expect(result.contains("s3pPLMBiTxaQ9kYGzzhZRbK+xOo="))
                    #expect(result.lowercased().contains("x-stamped: yes"))
                    #expect(!result.contains("unoffered"))
                    #expect(!result.contains("unsupported"))
                    try await connection.send(Self.maskedClose)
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
                    try await outbound.write(.body(ByteBuffer(bytes: Self.maskedClose)))
                    while case .body = try await response.next() {}
                    try await outbound.write(.end(nil))
                }
            }
        }
    }
    #endif

    @Test("A coalesced first frame survives decoder removal once", .timeLimit(.minutes(1)))
    func coalescedBytes() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("ws") { _, input, output in
                try await input.forEachMessage { message in try await output.send(message) }
            }
            try await withRunningServer(app) { port in
                try await RawTestConnection.withConnection(port: port) { connection in
                    // A synthetic transport test. A conforming WebSocket client waits for the 101.
                    let early: [UInt8] = [0x81, 0x81, 0, 0, 0, 0, 0x41]
                    try await connection.send(Array(Self.rawHandshake(path: "/ws").utf8) + early)
                    _ = try await connection.read(through: [13, 10, 13, 10])
                    try await connection.send([0x81, 0x81, 0, 0, 0, 0, 0x42])
                    let bytes = try await connection.read(count: 6)
                    #expect(bytes == [0x81, 1, 0x41, 0x81, 1, 0x42])
                    try await connection.send(Self.maskedClose)
                    let reply = try await connection.readToEnd()
                    #expect(reply == [0x88, 2, 3, 232])
                }
            }
        }
    }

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
                try await TestWebSocketClient.withWebSocket(port: port, path: "/idle") { socket in
                    // Far more than the eight messages a WebSocket reads ahead of its route.
                    for _ in 0..<64 { try await socket.send(text: "A") }
                    release.yield()
                    try await socket.close(code: 1000)
                    let close = try await socket.next()
                    #expect(close == .close(code: 1000))
                }
                let count = await counts.first(where: { _ in true })
                #expect(count == 64)
            }
        }
    }

    @Test("Invalid local Close frames fail before writing", .timeLimit(.minutes(1)))
    func localValidation() async throws {
        try await withApp(configReader: testConfigReader) { app in
            // Each attempt consumes its writer, including attempts rejected by local validation.
            let frames: [(WebSocket.CloseCode, String)] = [
                (1005, ""), (1006, ""), (1010, ""), (1000, String(repeating: "x", count: 124)),
            ]
            for (index, frame) in frames.enumerated() {
                app.webSocket("verify", .constant(String(index))) { _, _, output in
                    do {
                        try await output.close(code: frame.0, reason: frame.1)
                        Issue.record("Accepted an invalid server Close frame")
                    } catch {
                        // The route can still return normally and the server sends Close 1000.
                    }
                }
            }
            try await withRunningServer(app) { port in
                for index in frames.indices {
                    try await TestWebSocketClient.withWebSocket(port: port, path: "/verify/\(index)") { socket in
                        let close = try await socket.next()
                        #expect(close == .close(code: 1000))
                        try await socket.close()
                    }
                }
            }
        }
    }

    /// A handshake written out by hand. The key is the sample from RFC 6455, so the accept key is known.
    private static func rawHandshake(path: String) -> String {
        "GET \(path) HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n"
    }

    /// A Close frame with code 1000, masked with an all-zero key.
    private static let maskedClose: [UInt8] = [0x88, 0x82, 0, 0, 0, 0, 0x03, 0xE8]

    @Test("A connection that has already served a request can still be upgraded", .timeLimit(.minutes(1)))
    func testUpgradeAfterAnEarlierRequestOnTheConnection() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.get("hello") { _ in "world" }
            app.webSocket("once") { _, _, output in
                try await output.send("after")
            }

            try await withRunningServer(app) { port in
                try await RawTestConnection.withConnection(port: port) { connection in
                    try await connection.send("GET /hello HTTP/1.1\r\nHost: localhost\r\n\r\n")
                    let first = String(decoding: try await connection.read(through: Array("world".utf8)), as: UTF8.self)
                    #expect(first.hasPrefix("HTTP/1.1 200 OK"))

                    // Some browsers reuse a connection they have already made requests on.
                    try await connection.send(Self.rawHandshake(path: "/once"))
                    let handshake = String(
                        decoding: try await connection.read(through: [13, 10, 13, 10]), as: UTF8.self)
                    #expect(handshake.hasPrefix("HTTP/1.1 101 Switching Protocols"))
                    #expect(handshake.contains("s3pPLMBiTxaQ9kYGzzhZRbK+xOo="))

                    // A text frame, then the Close frame the server sends when the route returns.
                    let frames = try await connection.read(count: 2 + 5 + 4)
                    #expect(frames == [0x81, 0x05] + Array("after".utf8) + [0x88, 0x02, 0x03, 0xE8])

                    try await connection.send(Self.maskedClose)
                    #expect(try await connection.readToEnd().isEmpty)
                }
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
                try await RawTestConnection.withConnection(port: port, trusting: credentials.nioCertificate) { connection in
                    try await connection.send(Self.rawHandshake(path: "/once"))
                    let handshake = String(
                        decoding: try await connection.read(through: [13, 10, 13, 10]), as: UTF8.self)
                    #expect(handshake.hasPrefix("HTTP/1.1 101 Switching Protocols"))

                    let frames = try await connection.read(count: 2 + 6 + 4)
                    #expect(frames == [0x81, 0x06] + Array("secure".utf8) + [0x88, 0x02, 0x03, 0xE8])

                    try await connection.send(Self.maskedClose)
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
                    try await TestWebSocketClient.withWebSocket(port: port, path: "/idle") { socket in
                        let greeting = try await socket.next()
                        #expect(greeting == .text("ready"))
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

                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/idle") { socket in
                    let greeting = try await socket.next()
                    await serviceGroup.triggerGracefulShutdown()
                    let close = try await socket.next()
                    // Answering is what lets the server finish with the connection, and so finish shutting down.
                    try await socket.close(code: 1001)
                    return [greeting, close, try await socket.next()]
                }
                #expect(events == [.text("ready"), .close(code: 1001), nil])

                try await group.waitForAll()
            }
        }
    }
}
#endif
