#if WebSockets
import NIOHTTPServer
import HTTPServerWebSockets

/// The WebSocket handshake a request carries, as the server recognised it.
///
/// Set on the ``Request`` by the server handler, so that ``Request/webSocket(subprotocols:configuration:onUpgrade:)``
/// can build the response that accepts it without knowing which HTTP version the handshake arrived on.
final class WebSocketHandshake: Sendable {
    let request: NIOHTTPServer.WebSocketUpgradeRequest
    let origin: String?

    init(request: NIOHTTPServer.WebSocketUpgradeRequest, origins: [String]) {
        self.request = request
        self.origin = origins.count == 1 ? origins.first : nil
    }
}

/// A WebSocket upgrade riding on a ``Response``.
///
/// The response it rides on is the handshake response itself, so it travels back through the middleware chain like
/// any other response and middleware can still add fields to it. The server handler switches the exchange over to a
/// WebSocket only once the chain has returned, instead of sending a body.
struct WebSocketUpgrade: Sendable {
    let handshake: WebSocketHandshake
    var subprotocol: String?
    var configuration: NIOHTTPServer.WebSocketConfiguration
    var onUpgrade: @Sendable (consuming NIOHTTPServer.WebSocketInbound, consuming NIOHTTPServer.WebSocketOutbound) async throws -> Void
}
#endif
