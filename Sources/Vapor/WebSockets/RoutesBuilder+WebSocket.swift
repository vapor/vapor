#if WebSockets
import HTTPTypes
public import RoutingKit

extension RoutesBuilder {
    /// Adds a route that opens a WebSocket.
    ///
    /// ```swift
    /// app.webSocket("echo") { req, input, output in
    ///     try await input.forEachMessage { message in
    ///         try await output.send(message)
    ///     }
    /// }
    /// ```
    ///
    /// The helper registers GET and CONNECT handlers and returns the GET route. Groups and
    /// middleware see the original HTTP method. For manual acceptance, register each
    /// method you support and call Request.webSocket from the handler.
    ///
    /// For cookie-authenticated routes, set `configuration.allowedOrigins` to the browser
    /// origins you trust. Without an explicit policy any origin can request an upgrade.
    ///
    /// - Parameters:
    ///   - path: Path components separated by commas.
    ///   - subprotocols: The subprotocols this route speaks, in no particular order.
    ///   - configuration: Limits and timings for the WebSocket.
    ///   - onUpgrade: The closure that uses the WebSocket.
    /// - Throws: An invalid configuration is rejected before either route is installed.
    /// - Returns: The route that was added.
    @discardableResult
    public func webSocket(
        _ path: PathComponent...,
        subprotocols: [String] = [],
        configuration: WebSocket.Configuration,
        onUpgrade: @Sendable @escaping (Request, consuming WebSocket.Input, consuming WebSocket.Output) async throws -> Void
    ) throws(WebSocket.Error) -> Route {
        try self.webSocket(path, subprotocols: subprotocols, configuration: configuration, onUpgrade: onUpgrade)
    }

    /// Adds a route that opens a WebSocket.
    ///
    /// - Parameters:
    ///   - path: Array of path components.
    ///   - subprotocols: The subprotocols this route speaks, in no particular order.
    ///   - configuration: Limits and timings for the WebSocket.
    ///   - onUpgrade: The closure that uses the WebSocket.
    /// - Throws: An invalid configuration is rejected before either route is installed.
    /// - Returns: The route that was added.
    @discardableResult
    public func webSocket(
        _ path: [PathComponent],
        subprotocols: [String] = [],
        configuration: WebSocket.Configuration,
        onUpgrade: @Sendable @escaping (Request, consuming WebSocket.Input, consuming WebSocket.Output) async throws -> Void
    ) throws(WebSocket.Error) -> Route {
        try configuration.validate()
        return self.registerWebSocket(path, subprotocols: subprotocols, configuration: configuration, onUpgrade: onUpgrade)
    }

    /// Register both methods with the built-in defaults.
    @discardableResult
    public func webSocket(
        _ path: PathComponent...,
        subprotocols: [String] = [],
        onUpgrade: @Sendable @escaping (Request, consuming WebSocket.Input, consuming WebSocket.Output) async throws -> Void
    ) -> Route {
        self.webSocket(path, subprotocols: subprotocols, onUpgrade: onUpgrade)
    }

    /// Register an array path with the built-in defaults.
    @discardableResult
    public func webSocket(
        _ path: [PathComponent],
        subprotocols: [String] = [],
        onUpgrade: @Sendable @escaping (Request, consuming WebSocket.Input, consuming WebSocket.Output) async throws -> Void
    ) -> Route {
        self.registerWebSocket(path, subprotocols: subprotocols, configuration: .init(), onUpgrade: onUpgrade)
    }

    private func registerWebSocket(
        _ path: [PathComponent],
        subprotocols: [String],
        configuration: WebSocket.Configuration,
        onUpgrade: @Sendable @escaping (Request, consuming WebSocket.Input, consuming WebSocket.Output) async throws -> Void
    ) -> Route {
        // Keep CONNECT visible to middleware and out of ordinary GET routes.
        self.on(.connect, path) { request -> Response in
            try request.webSocket(subprotocols: subprotocols, configuration: configuration, onUpgrade: onUpgrade)
        }
        return self.on(.get, path) { request -> Response in
            try request.webSocket(subprotocols: subprotocols, configuration: configuration, onUpgrade: onUpgrade)
        }
    }
}
#endif
