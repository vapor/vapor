#if WebSockets
import NIOHTTPServer
import HTTPServerWebSockets

/// An open WebSocket.
///
/// A route receives one once the handshake is done. Read what the client sends by iterating ``messages``, and answer
/// with ``send(_:)-(String)``:
///
/// ```swift
/// app.webSocket("echo") { req, ws in
///     for try await message in ws.messages {
///         try await ws.send(message)
///     }
/// }
/// ```
///
/// The WebSocket closes when the route's closure returns, so there is nothing to clean up: leaving the loop is enough.
/// It can be handed to other tasks, and any number of them may send at once.
public struct WebSocket: Sendable {
    let inbound: NIOHTTPServer.WebSocketInbound
    let outbound: NIOHTTPServer.WebSocketOutbound

    /// The subprotocol agreed with the client, or `nil` if none was.
    public let subprotocol: String?

    /// The messages the client sends.
    ///
    /// Iteration ends when the client closes the WebSocket, and throws if it breaks the protocol or disappears
    /// without closing. There is one iterator. By default, each call to `next()` requests one message.
    /// Keep iterating after each reply so the reader can process Ping and Close. Enable
    /// ``Configuration/readAhead`` to process incoming frames while the route is busy.
    public var messages: Messages {
        Messages(inbound: self.inbound)
    }

    /// The code the client closed the WebSocket with, or `nil` if it has not closed it or gave no code.
    public var closeCode: CloseCode? {
        (self.inbound.closeFrame?.code).map { CloseCode(rawValue: $0.rawValue) }
    }

    /// Sends a text message.
    public func send(_ text: String) async throws {
        try await self.outbound.send(text: text)
    }

    /// Sends a binary message.
    public func send(_ bytes: some Collection<UInt8>) async throws {
        try await self.outbound.send(binary: bytes)
    }

    /// Sends a message.
    public func send(_ message: Message) async throws {
        switch message {
        case .text(let text): try await self.outbound.send(text: text)
        case .binary(let bytes): try await self.outbound.send(binary: bytes)
        }
    }

    /// Sends a ping, which the client answers on its own.
    public func ping() async throws {
        try await self.outbound.ping()
    }

    /// Starts closing the WebSocket.
    ///
    /// Once closing starts, further application sends fail. Returning from the route starts a normal Close
    /// if needed. As soon as both Close frames have been exchanged, the server ends the connection or stream
    /// even if the route is still running.
    public func close(code: CloseCode = .normalClosure, reason: String = "") async throws {
        try await self.outbound.close(code: .init(rawValue: code.rawValue), reason: reason)
    }
}

extension WebSocket {
    /// A message sent or received over a WebSocket.
    public enum Message: Sendable, Hashable {
        case text(String)
        case binary([UInt8])
    }

    /// The messages a client sends over a WebSocket.
    public struct Messages: AsyncSequence, Sendable {
        public typealias Element = Message

        let inbound: NIOHTTPServer.WebSocketInbound

        public struct AsyncIterator: AsyncIteratorProtocol {
            var base: NIOHTTPServer.WebSocketInbound.AsyncIterator

            public mutating func next() async throws -> Message? {
                switch try await self.base.next() {
                case .text(let text): .text(text)
                case .binary(let bytes): .binary(bytes)
                case nil: nil
                }
            }
        }

        public func makeAsyncIterator() -> AsyncIterator {
            AsyncIterator(base: self.inbound.makeAsyncIterator())
        }
    }

    /// The status code a WebSocket is closed with.
    public struct CloseCode: RawRepresentable, Sendable, Hashable, ExpressibleByIntegerLiteral {
        public var rawValue: UInt16

        public init(rawValue: UInt16) {
            self.rawValue = rawValue
        }

        public init(integerLiteral value: UInt16) {
            self.rawValue = value
        }

        /// `1000`: the WebSocket did what it was opened for.
        public static let normalClosure: Self = 1000
        /// `1001`: the endpoint is going away, such as a server shutting down.
        public static let goingAway: Self = 1001
        /// `1002`: the other side broke the protocol.
        public static let protocolError: Self = 1002
        /// `1003`: the endpoint was sent a kind of data it cannot accept.
        public static let unsupportedData: Self = 1003
        /// `1008`: a message broke the endpoint's policy.
        public static let policyViolation: Self = 1008
        /// `1009`: a message was too large.
        public static let messageTooBig: Self = 1009
        /// `1011`: the server hit a problem it could not recover from.
        public static let internalError: Self = 1011
    }

    /// Handshake policy, limits and timings for a WebSocket.
    public struct Configuration: Sendable {
        /// Exact browser origins allowed to open this route, including scheme and any non-default port.
        ///
        /// Set this for cookie-authenticated routes, for example
        /// `configuration.allowedOrigins = ["https://chat.example.com"]`. A missing, repeated, null or
        /// unlisted Origin then receives HTTP 403 before the switch. An empty set denies all origins.
        /// The default (`nil`) performs no origin check, which also allows clients that omit Origin.
        /// Non-browser clients can set their own Origin, so authenticate the user separately.
        public var allowedOrigins: Set<String>?

        /// The largest message accepted from the client, in bytes.
        public var maxMessageSize: Int

        /// Maximum decoded payload bytes prefetched with `readAhead`. Defaults to 4 MiB.
        /// The reader reserves room for one maximum-size message before decoding the next one.
        /// With read-ahead enabled this must be at least `maxMessageSize`. At most eight messages
        /// are queued. Transport buffers and messages already delivered to the application are separate.
        public var maxInboundBufferSize = 4 << 20

        /// Abort after this long without a nonempty read or a completed frame write, including while
        /// the application is busy or the inbox is full. Unread network traffic does not reset the timer.
        /// Set a positive duration to enable this deadline. By default it is disabled.
        public var idleTimeout: Duration?

        /// Abort when a single transport write takes longer than this, even if reads are progressing.
        /// This bounds backpressure, not delivery to the peer. Disabled by default. Once a Close is
        /// queued, `closeTimeout` takes over from both active deadlines.
        public var writeTimeout: Duration?

        /// Maximum queued outbound bytes, including frame headers. Defaults to 4 MiB.
        /// Allow at least 127 bytes for a full Pong frame. Close has its own reserved space.
        public var maxOutboundBufferSize: Int

        /// Process incoming frames while the route is busy. Defaults to `false`.
        ///
        /// By default, awaiting each reply in a `for try await` loop preserves request/reply order.
        /// Between reads, Ping and Close wait until the route reads again or starts closing.
        ///
        /// Set `configuration.readAhead = true` for send-only routes or to handle control frames between
        /// reads. The reader can queue up to eight messages before it pauses. A peer Close or protocol
        /// error can then prevent a reply to an earlier message.
        public var readAhead = false

        #if Compression
        /// Negotiate permessage-deflate with independent messages. Off by default.
        /// Avoid compressing secrets together with peer-controlled data.
        public var perMessageDeflate = false
        #endif

        /// Time to complete the WebSocket closing handshake from the first queued Close.
        /// Transport teardown has a separate budget of the same duration, starting when the
        /// local Close has been written and a valid peer Close has arrived, in either order.
        public var closeTimeout: Duration

        public init(
            maxMessageSize: Int = 1 << 20,
            maxOutboundBufferSize: Int = 4 << 20,
            closeTimeout: Duration = .seconds(5)
        ) {
            self.maxMessageSize = maxMessageSize
            self.maxOutboundBufferSize = maxOutboundBufferSize
            self.closeTimeout = closeTimeout
        }
    }
}
#endif
