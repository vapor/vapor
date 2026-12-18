#if WebSockets
import HTTPTypes
import NIOHTTPServer
import HTTPServerWebSockets

extension WebSocket.Configuration {
    /// Check all local limits and deadlines before accepting requests.
    public func validate() throws(WebSocket.Error) {
        _ = try self.validatedSettings()
    }

    fileprivate func validatedSettings() throws(WebSocket.Error) -> NIOHTTPServer.WebSocketConfiguration {
        var settings = NIOHTTPServer.WebSocketConfiguration(
            maxMessageSize: self.maxMessageSize,
            maxOutboundMessageSize: self.maxOutboundMessageSize,
            maxOutboundBufferSize: self.maxOutboundBufferSize,
            closeTimeout: self.closeTimeout
        )
        settings.maxInboundBufferSize = self.maxInboundBufferSize
        settings.readIdleTimeout = self.readIdleTimeout
        settings.pingInterval = self.pingInterval
        settings.pongTimeout = self.pongTimeout
        settings.writeTimeout = self.writeTimeout
        #if Compression
        if self.perMessageDeflate { settings.perMessageDeflate = .vapor }
        #endif
        do {
            try settings.validate()
        } catch {
            throw .invalidConfiguration(error.rawValue)
        }
        return settings
    }
}

extension Request {
    /// Upgrades this request to a WebSocket.
    ///
    /// Return the response from a route, and `onUpgrade` runs with the open WebSocket once the handshake has been
    /// sent:
    ///
    /// ```swift
    /// app.get("chat") { req in
    ///     _ = try req.auth.require(User.self)
    ///     return try req.webSocket { req, input, output in
    ///         try await input.forEachMessage { message in
    ///             try await output.send(message)
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// The response is the handshake itself, so it goes back through the route's middleware like any other response:
    /// anything that has to happen before the upgrade, such as authenticating or setting a cookie, is ordinary route
    /// and middleware code. To refuse the upgrade, throw or return a different response instead of calling this.
    ///
    /// The WebSocket closes when `onUpgrade` returns. If it throws, the client is told the server failed.
    ///
    /// - Parameters:
    ///   - subprotocols: The subprotocols this route speaks. The first one the client offered that is in this list
    ///     is agreed, and reported on the output as `output.subprotocol`.
    ///   - configuration: Set `allowedOrigins` for routes that use cookies for authentication.
    ///   - onUpgrade: The closure that uses the WebSocket.
    /// - Throws: An invalid handshake produces 426 on HTTP/1 or 400 on HTTP/2 and HTTP/3.
    ///   An origin rejected by the route's policy produces 403.
    public func webSocket(
        subprotocols: [String] = [],
        configuration: WebSocket.Configuration = .init(),
        onUpgrade: @Sendable @escaping (Request, consuming WebSocket.Input, consuming WebSocket.Output) async throws -> Void
    ) throws -> Response {
        let settings = try configuration.validatedSettings()
        guard let identity = self.webSocketHandshake else {
            if self.version.major >= 2 {
                if self.method == .connect, let version = self.headers[.secWebSocketVersion], version != "13" {
                    // Extended CONNECT advertises the supported version without HTTP/1 connection headers.
                    throw Abort(.badRequest, headers: [.secWebSocketVersion: "13"], reason: "Unsupported WebSocket version")
                }
                throw Abort(.badRequest, reason: "This endpoint requires a WebSocket Extended CONNECT")
            }
            throw Abort(
                .upgradeRequired,
                headers: [.upgrade: "websocket", .connection: "Upgrade", .secWebSocketVersion: "13"],
                reason: "This endpoint only accepts WebSocket connections"
            )
        }

        if let allowed = configuration.allowedOrigins {
            // Check the original offer, even if middleware has since rewritten the request headers.
            guard let origin = identity.origin, origin != "null", allowed.contains(origin) else {
                throw Abort(.forbidden, reason: "WebSocket origin not allowed")
            }
        }
        let handshake = identity.request
        let subprotocol = handshake.subprotocols.first { subprotocols.contains($0) }
        let head = handshake.response(subprotocol: subprotocol, configuration: settings)

        // Built without touching the content headers: a handshake response has no body to describe.
        var response = Response(status: head.status, headersNoUpdate: head.headerFields, body: .empty)
        let request = self
        response.webSocketUpgrade = WebSocketUpgrade(
            handshake: identity,
            subprotocol: subprotocol,
            configuration: settings,
            onUpgrade: { inbound, outbound in
                try await onUpgrade(request, WebSocket.Input(inbound), WebSocket.Output(outbound))
            }
        )
        return response
    }
}
#endif
