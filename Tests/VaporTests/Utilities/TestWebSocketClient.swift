#if WebSockets
import NIOCore
import NIOHTTP1
import NIOPosix
import NIOSSL
import NIOWebSocket

/// A WebSocket client for tests, built on SwiftNIO's WebSocket implementation.
///
/// It shares no code with the server's WebSocket support, which is the point: the two only get through a test if they
/// agree on the handshake and the framing, so every test here is an interoperability check as well.
///
/// The client does nothing on its own. It does not answer a Ping or a Close, so a test sees exactly what the server
/// sent and decides what goes back.
enum TestWebSocketClient {
    /// The server answered the handshake with something other than `101 Switching Protocols`.
    struct UpgradeRefused: Error {
        var status: HTTPResponseStatus?
    }

    private enum Negotiation: Sendable {
        case upgraded(NIOAsyncChannel<WebSocketFrame, WebSocketFrame>, HTTPResponseHead)
        case refused(NIOAsyncChannel<HTTPClientResponsePart, HTTPClientRequestPart>)
    }

    /// Connects to a server on this machine, performs the opening handshake, and runs `body` with the WebSocket.
    ///
    /// The connection is closed when `body` returns.
    ///
    /// - Throws: ``UpgradeRefused`` if the server did not accept the handshake.
    static func withWebSocket<Result: Sendable>(
        port: Int,
        path: String,
        headers: HTTPHeaders = [:],
        _ body: (inout TestWebSocket) async throws -> Result
    ) async throws -> Result {
        switch try await self.negotiate(port: port, path: path, headers: headers) {
        case .upgraded(let channel, let handshake):
            return try await channel.executeThenClose { inbound, outbound in
                var socket = TestWebSocket(
                    handshake: handshake,
                    frames: inbound.makeAsyncIterator(),
                    outbound: outbound
                )
                return try await body(&socket)
            }

        case .refused(let channel):
            let status = try await channel.executeThenClose { inbound, _ -> HTTPResponseStatus? in
                for try await part in inbound {
                    if case .head(let head) = part {
                        return head.status
                    }
                }
                return nil
            }
            throw UpgradeRefused(status: status)
        }
    }

    private static func negotiate(port: Int, path: String, headers: HTTPHeaders) async throws -> Negotiation {
        let negotiation = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connect(host: "127.0.0.1", port: port) { channel in
                channel.eventLoop.makeCompletedFuture {
                    // Large enough for any frame a test asks the server to echo.
                    let upgrader = NIOTypedWebSocketClientUpgrader<Negotiation>(
                        maxFrameSize: 1 << 24,
                        upgradePipelineHandler: { channel, handshake in
                            channel.eventLoop.makeCompletedFuture {
                                .upgraded(try NIOAsyncChannel(wrappingChannelSynchronously: channel), handshake)
                            }
                        }
                    )

                    var requestHeaders = headers
                    requestHeaders.add(name: "Host", value: "127.0.0.1:\(port)")
                    let configuration = NIOTypedHTTPClientUpgradeConfiguration(
                        upgradeRequestHead: HTTPRequestHead(
                            version: .http1_1,
                            method: .GET,
                            uri: path,
                            headers: requestHeaders
                        ),
                        upgraders: [upgrader],
                        notUpgradingCompletionHandler: { channel in
                            channel.eventLoop.makeCompletedFuture {
                                .refused(try NIOAsyncChannel(wrappingChannelSynchronously: channel))
                            }
                        }
                    )

                    var pipeline = NIOUpgradableHTTPClientPipelineConfiguration(upgradeConfiguration: configuration)
                    // A server may send its first frames in the same segment as the handshake response. The default
                    // drops whatever the HTTP decoder has not parsed when it leaves the pipeline, which loses them.
                    pipeline.leftOverBytesStrategy = .forwardBytes
                    return try channel.pipeline.syncOperations.configureUpgradableHTTPClientPipeline(
                        configuration: pipeline
                    )
                }
            }
        return try await negotiation.get()
    }
}

/// One side of an open WebSocket, as a test drives it.
struct TestWebSocket {
    /// What the server sent.
    enum Event: Equatable, Sendable {
        case text(String)
        case binary([UInt8])
        case ping([UInt8])
        case pong([UInt8])
        case close(code: UInt16?)
    }

    /// The server sent a frame a server never sends, such as a fragment.
    struct UnexpectedFrame: Error {
        var opcode: WebSocketOpcode
    }

    /// The response that accepted the handshake.
    let handshake: HTTPResponseHead

    private var frames: NIOAsyncChannelInboundStream<WebSocketFrame>.AsyncIterator
    private let outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>

    init(
        handshake: HTTPResponseHead,
        frames: NIOAsyncChannelInboundStream<WebSocketFrame>.AsyncIterator,
        outbound: NIOAsyncChannelOutboundWriter<WebSocketFrame>
    ) {
        self.handshake = handshake
        self.frames = frames
        self.outbound = outbound
    }

    /// The next frame the server sent, or `nil` once it has closed the connection.
    mutating func next() async throws -> Event? {
        guard let frame = try await self.frames.next(isolation: #isolation) else { return nil }

        var data = frame.unmaskedData
        let bytes = data.readBytes(length: data.readableBytes) ?? []
        switch frame.opcode {
        case .text:
            return .text(String(decoding: bytes, as: UTF8.self))
        case .binary:
            return .binary(bytes)
        case .ping:
            return .ping(bytes)
        case .pong:
            return .pong(bytes)
        case .connectionClose:
            guard bytes.count >= 2 else { return .close(code: nil) }
            return .close(code: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
        default:
            throw UnexpectedFrame(opcode: frame.opcode)
        }
    }

    /// Sends one frame.
    ///
    /// - Parameters:
    ///   - isFinal: `false` for every fragment of a message but the last.
    ///   - isMasked: `false` to break the rule that a client masks what it sends.
    func send(
        _ opcode: WebSocketOpcode,
        _ payload: [UInt8] = [],
        isFinal: Bool = true,
        isMasked: Bool = true
    ) async throws {
        try await self.outbound.write(
            WebSocketFrame(
                fin: isFinal,
                opcode: opcode,
                maskKey: isMasked ? .random() : nil,
                data: ByteBuffer(bytes: payload)
            )
        )
    }

    func send(text: String) async throws {
        try await self.send(.text, Array(text.utf8))
    }

    func close(code: UInt16 = 1000) async throws {
        try await self.send(.connectionClose, [UInt8(code >> 8), UInt8(code & 0xFF)])
    }
}

/// A bare TCP connection, optionally under TLS, for tests that need to say something an HTTP or WebSocket client would
/// not, or to see the server's bytes exactly as it sent them.
struct RawTestConnection {
    /// The connection closed before the bytes a test was waiting for arrived.
    struct ClosedEarly: Error {
        var received: [UInt8]
    }

    private var inbound: NIOAsyncChannelInboundStream<ByteBuffer>.AsyncIterator
    private let outbound: NIOAsyncChannelOutboundWriter<ByteBuffer>
    private var buffered: [UInt8] = []

    /// - Parameter certificate: The certificate to trust for a TLS connection, or `nil` for plain TCP.
    static func withConnection<Result: Sendable>(
        port: Int,
        trusting certificate: NIOSSLCertificate? = nil,
        _ body: (inout RawTestConnection) async throws -> Result
    ) async throws -> Result {
        let channel = try await ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .connect(host: "127.0.0.1", port: port) { channel in
                channel.eventLoop.makeCompletedFuture {
                    if let certificate {
                        var tls = TLSConfiguration.makeClientConfiguration()
                        tls.trustRoots = .certificates([certificate])
                        tls.applicationProtocols = ["http/1.1"]
                        try channel.pipeline.syncOperations.addHandler(
                            NIOSSLClientHandler(context: NIOSSLContext(configuration: tls), serverHostname: "localhost")
                        )
                    }
                    return try NIOAsyncChannel<ByteBuffer, ByteBuffer>(wrappingChannelSynchronously: channel)
                }
            }
        return try await channel.executeThenClose { inbound, outbound in
            var connection = RawTestConnection(inbound: inbound.makeAsyncIterator(), outbound: outbound)
            return try await body(&connection)
        }
    }

    private init(
        inbound: NIOAsyncChannelInboundStream<ByteBuffer>.AsyncIterator,
        outbound: NIOAsyncChannelOutboundWriter<ByteBuffer>
    ) {
        self.inbound = inbound
        self.outbound = outbound
    }

    func send(_ text: String) async throws {
        try await self.outbound.write(ByteBuffer(string: text))
    }

    func send(_ bytes: [UInt8]) async throws {
        try await self.outbound.write(ByteBuffer(bytes: bytes))
    }

    /// Reads until `marker` has arrived, and returns everything up to and including it.
    mutating func read(through marker: [UInt8]) async throws -> [UInt8] {
        while true {
            if let range = self.buffered.firstRange(of: marker) {
                let head = Array(self.buffered[..<range.upperBound])
                self.buffered.removeSubrange(..<range.upperBound)
                return head
            }
            try await self.fill()
        }
    }

    /// Reads exactly `count` bytes.
    mutating func read(count: Int) async throws -> [UInt8] {
        while self.buffered.count < count {
            try await self.fill()
        }
        let head = Array(self.buffered[..<count])
        self.buffered.removeSubrange(..<count)
        return head
    }

    /// Reads until the server closes the connection, and returns whatever it sent first.
    mutating func readToEnd() async throws -> [UInt8] {
        while let buffer = try await self.inbound.next(isolation: #isolation) {
            self.buffered.append(contentsOf: buffer.readableBytesView)
        }
        defer { self.buffered = [] }
        return self.buffered
    }

    private mutating func fill() async throws {
        guard let buffer = try await self.inbound.next(isolation: #isolation) else {
            throw ClosedEarly(received: self.buffered)
        }
        self.buffered.append(contentsOf: buffer.readableBytesView)
    }
}
#endif
