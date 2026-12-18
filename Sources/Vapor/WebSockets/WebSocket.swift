#if WebSockets
import NIOHTTPServer
import HTTPServerWebSockets

/// A route owns a single incoming message stream and the right to close its output.
/// Returning closes the socket normally. A thrown route error starts Close 1011.
///
/// ```swift
/// app.webSocket("echo") { _, input, output in
///     try await input.forEachMessage { message in
///         try await output.send(message)
///     }
/// }
/// ```
public enum WebSocket {
    /// A single application message. Fragmentation is handled by the server.
    public enum Message: Sendable, Hashable {
        case text(String)
        case binary([UInt8])

        fileprivate init(_ message: NIOHTTPServer.WebSocketMessage) {
            switch message {
            case .text(let string): self = .text(string)
            case .binary(let bytes): self = .binary(bytes)
            }
        }

        fileprivate var serverMessage: NIOHTTPServer.WebSocketMessage {
            switch self {
            case .text(let string): .text(string)
            case .binary(let bytes): .binary(bytes)
            }
        }
    }

    public struct CloseFrame: Sendable, Hashable {
        public let code: CloseCode?
        public let reason: String
    }

    /// A structured child may send messages and pings, but cannot initiate Close.
    public struct Sender: Sendable, ~Copyable, ~Escapable {
        private let sender: NIOHTTPServer.WebSocketSender

        @_lifetime(copy sender)
        fileprivate init(_ sender: consuming NIOHTTPServer.WebSocketSender) {
            self.sender = sender
        }

        public borrowing func send(_ message: Message) async throws {
            try await Error.translating { try await self.sender.send(message.serverMessage) }
        }
        public borrowing func send(_ text: String) async throws {
            try await Error.translating { try await self.sender.send(text) }
        }
        /// Send UTF-8 bytes as text. Invalid input throws before writing any frame.
        public borrowing func send(text bytes: some Collection<UInt8>) async throws {
            try await Error.translating { try await self.sender.send(text: bytes) }
        }
        public borrowing func send(_ bytes: some Collection<UInt8>) async throws {
            try await Error.translating { try await self.sender.send(bytes) }
        }
        public borrowing func ping() async throws {
            try await Error.translating { try await self.sender.ping() }
        }
    }

    /// The single owner of the outgoing stream. Closing consumes it even when validation fails.
    public struct Output: Sendable, ~Copyable, ~Escapable {
        // Swift 6.4 needs mutable storage to move this noncopyable field out of its owner.
        fileprivate var outbound: NIOHTTPServer.WebSocketOutbound

        @_lifetime(copy outbound)
        init(_ outbound: consuming NIOHTTPServer.WebSocketOutbound) {
            self.outbound = outbound
        }

        public var subprotocol: String? { self.outbound.subprotocol }

        public borrowing func send(_ message: Message) async throws {
            try await Error.translating { try await self.outbound.send(message.serverMessage) }
        }
        public borrowing func send(_ text: String) async throws {
            try await Error.translating { try await self.outbound.send(text) }
        }
        /// Send UTF-8 bytes as text. Invalid input throws before writing any frame.
        public borrowing func send(text bytes: some Collection<UInt8>) async throws {
            try await Error.translating { try await self.outbound.send(text: bytes) }
        }
        public borrowing func send(_ bytes: some Collection<UInt8>) async throws {
            try await Error.translating { try await self.outbound.send(bytes) }
        }
        public borrowing func ping() async throws {
            try await Error.translating { try await self.outbound.ping() }
        }

        public consuming func close(code: CloseCode = .normalClosure, reason: String = "") async throws {
            do {
                let outbound = consume self.outbound
                try await outbound.close(code: .init(rawValue: code.rawValue), reason: reason)
            } catch {
                throw Error.translate(error)
            }
        }
    }

    /// Scoped to the upgrade handler. Consume it once, either directly or in a receive child.
    public struct Input: Sendable, ~Copyable, ~Escapable {
        private let inbound: NIOHTTPServer.WebSocketInbound

        @_lifetime(copy inbound)
        init(_ inbound: consuming NIOHTTPServer.WebSocketInbound) {
            self.inbound = inbound
        }

        /// Process messages in order. The reader answers Ping between callbacks while the
        /// inbox has space. On a terminal frame it allows up to 250 ms (capped by closeTimeout)
        /// for replies to earlier messages. Returns the peer's Close frame after the last message.
        @discardableResult
        public consuming func forEachMessage(
            _ body: (Message) async throws -> Void
        ) async throws -> CloseFrame {
            do {
                let close = try await self.inbound.forEachMessage { try await body(Message($0)) }
                return CloseFrame(code: close.code.map { .init(rawValue: $0.rawValue) }, reason: close.reason)
            } catch {
                throw Error.translate(error)
            }
        }

        /// A message and the only handle that can continue reading this socket.
        public struct Received: ~Copyable, ~Escapable {
            public let message: Message
            private var input: Input

            /// Move the reader out of this result. Save the message first if you still need it.
            @_lifetime(copy self)
            public consuming func remaining() -> Input { self.input }

            @_lifetime(copy remaining)
            fileprivate init(message: Message, remaining: consuming Input) {
                self.message = message
                self.input = remaining
            }
        }

        /// Read one message. At end of stream there is no reader to reuse.
        @_lifetime(copy self)
        public consuming func receive() async throws -> Received? {
            do {
                guard let received = try await self.inbound.receive() else { return nil }
                let message = Message(received.message)
                return Received(message: message, remaining: Input(received.remaining()))
            } catch {
                throw Error.translate(error)
            }
        }

        /// Run one receiving child alongside independent senders. The first child to finish
        /// ends the socket, cancels its siblings and waits for them. Producers must cooperate
        /// with cancellation. Each send awaits its own write and respects the socket's limits.
        /// A producer encountering `WebSocket.Error.closed` after the peer closes finishes normally.
        public consuming func run(
            with output: consuming Output,
            receiving: @escaping @Sendable (consuming Input, consuming Sender) async throws -> Void,
            sending: (@Sendable (consuming Sender) async throws -> Void)...
        ) async throws {
            do {
                try await self.inbound.run(
                    with: consume output.outbound,
                    receiving: { input, sender in
                        try await receiving(Input(input), Sender(sender))
                    },
                    sending: sending.map { producer in
                        { sender in
                            do {
                                try await producer(Sender(sender))
                            } catch WebSocket.Error.closed {
                                // Only the server knows whether a valid peer Close preceded this send.
                                throw NIOHTTPServer.WebSocketError.closed
                            }
                        }
                    }
                )
            } catch {
                throw Error.translate(error)
            }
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

        /// Maximum queued payload bytes. Defaults to the larger of 4 MiB and one maximum message.
        /// The reader reserves room for one maximum-size message before decoding the next one.
        /// This must be at least `maxMessageSize`. At most eight messages
        /// are queued. Transport buffers and messages already delivered to the application are separate.
        public var maxInboundBufferSize: Int

        /// Maximum gap between nonempty reads. Outbound traffic never resets this clock.
        /// Disabled by default. A full inbox can prevent reads and trigger this deadline.
        public var readIdleTimeout: Duration?

        /// Send an automatic Ping at this interval, with at most one outstanding. Disabled by default.
        public var pingInterval: Duration?

        /// Maximum time from starting an automatic Ping until its matching Pong is decoded.
        /// Only used with pingInterval. A congested transport or a full inbox can expire this timer.
        public var pongTimeout: Duration = .seconds(10)

        /// Abort when a single transport write takes longer than this, even if reads are progressing.
        /// This bounds backpressure, not delivery to the peer. Disabled by default. Once a Close is
        /// queued, `closeTimeout` takes over from active deadlines.
        public var writeTimeout: Duration?

        /// Maximum payload bytes for one uncompressed message. Defaults to 4 MiB.
        /// An idle writer can send a message larger than the pending queue.
        public var maxOutboundMessageSize: Int

        /// Maximum pending encoded bytes behind the active frame, including headers. Defaults to 4 MiB.
        /// Allow at least 127 bytes for a full Pong frame. Close has its own reserved space.
        public var maxOutboundBufferSize: Int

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
            maxOutboundMessageSize: Int = 4 << 20,
            maxOutboundBufferSize: Int = 4 << 20,
            closeTimeout: Duration = .seconds(5)
        ) {
            self.maxMessageSize = maxMessageSize
            self.maxInboundBufferSize = max(4 << 20, maxMessageSize)
            self.maxOutboundMessageSize = maxOutboundMessageSize
            self.maxOutboundBufferSize = maxOutboundBufferSize
            self.closeTimeout = closeTimeout
        }
    }
}
#endif
