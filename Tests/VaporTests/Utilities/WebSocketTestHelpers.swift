#if WebSockets
import Logging
import NIOCore
import NIOPosix
import NIOSSL
import Testing
import WSClient

/// Use an independent client for route tests. WSClient handles control frames and returns the peer's Close.
func withWebSocket(
    port: Int,
    path: String,
    _ body: @escaping @Sendable (inout WebSocketInboundMessageStream.AsyncIterator, WebSocketOutboundWriter) async throws -> Void
) async throws -> WebSocketCloseFrame? {
    let limit = 4 << 20
    return try await WebSocketClient.connect(
        url: "ws://127.0.0.1:\(port)\(path)",
        configuration: .init(maxFrameSize: limit, validateUTF8: true),
        logger: Logger(label: "VaporTests.WebSocket")
    ) { inbound, outbound, _ in
        var messages = inbound.messages(maxSize: limit).makeAsyncIterator()
        try await body(&messages, outbound)
    }
}

/// WSClient hides the HTTP response and supplies its own Origin. Use TCP only when the exact
/// handshake, compressed payload, or transport shutdown is part of the assertion.
struct RawTestConnection {
    static let maskedClose: [UInt8] = [0x88, 0x82, 0, 0, 0, 0, 3, 232]

    static func handshake(path: String, headers: [String] = []) -> String {
        ([
            "GET \(path) HTTP/1.1", "Host: localhost", "Upgrade: websocket", "Connection: Upgrade",
            "Sec-WebSocket-Version: 13", "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
        ] + headers + ["", ""]).joined(separator: "\r\n")
    }

    /// Inspect the response and check the route's short text reply on the same connection.
    static func checkUpgrade(port: Int, path: String, headers: [String] = [], reply: String) async throws -> String {
        try await withConnection(port: port) { connection in
            try await connection.send(handshake(path: path, headers: headers))
            let head = try await connection.readHead()
            try #require(head.hasPrefix("HTTP/1.1 101 "))
            try #require(reply.utf8.count <= 125)
            let message = try await connection.read(count: 2 + reply.utf8.count)
            #expect(message == [0x81, UInt8(reply.utf8.count)] + Array(reply.utf8))
            try await connection.send(maskedClose)
            let close = try await connection.readToEnd()
            #expect(close == [0x88, 2, 3, 232])
            return head
        }
    }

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

    mutating func readHead() async throws -> String {
        while true {
            if let end = self.buffered.firstRange(of: [13, 10, 13, 10])?.upperBound {
                return String(decoding: try await self.read(count: end), as: UTF8.self)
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
