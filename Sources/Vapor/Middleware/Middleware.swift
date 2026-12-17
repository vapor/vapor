/// `Middleware` is placed between the server and your router. It is capable of
/// mutating both incoming requests and outgoing responses. `Middleware` can choose
/// to pass requests on to the next `Middleware` in a chain, or they can short circuit and
/// return a custom `Response` if desired.
public protocol Middleware: Sendable {
    /// Called with each `Request` that passes through this middleware.
    /// - parameters:
    ///     - request: The incoming `Request`.
    ///     - next: Next `Responder` in the chain, potentially another middleware or the main router.
    /// - returns: An asynchronous `Response`.
    func respond(to request: Request, chainingTo next: any Responder) async throws -> Response

    /// Wrap the entire exchange, including a streaming body or protocol switch. Pass the
    /// callback to the next responder, or await it once with a short-circuit response.
    /// A middleware that returns a Response ends its own resource scope before delivery
    /// and uses the value-returning path for downstream middleware.
    func respond(
        to request: Request,
        chainingTo next: any Responder,
        sendResponse: (Response) async throws -> Void
    ) async throws
}

extension Middleware {
    /// Compatibility only. Legacy middleware returns before a stream or upgrade runs.
    public func respond(
        to request: Request,
        chainingTo next: any Responder,
        sendResponse: (Response) async throws -> Void
    ) async throws {
        try await sendResponse(self.respond(to: request, chainingTo: next))
    }
}

extension Array where Element == any Middleware {
    /// Wraps a `Responder` in an array of `Middleware` creating a new `Responder`.
    /// - note: The array of middleware must be `[Middleware]` not `[M] where M: Middleware`.
    public func makeResponder(chainingTo responder: any Responder) -> any Responder {
        var responder = responder
        for middleware in reversed() {
            responder = middleware.makeResponder(chainingTo: responder)
        }
        return responder
    }
}

extension Middleware {
    /// Wraps a `Responder` in a single `Middleware` creating a new `Responder`.
    public func makeResponder(chainingTo responder: any Responder) -> any Responder {
        return HTTPMiddlewareResponder(middleware: self, responder: responder)
    }
}

private struct HTTPMiddlewareResponder: Responder {
    var middleware: any Middleware
    var responder: any Responder

    /// Chains an incoming request to another `Responder` on the router.
    /// - parameters:
    ///     - request: The incoming `Request`.
    /// - returns: An asynchronous `Response`.
    func respond(to request: Request) async throws -> Response {
        try await self.middleware.respond(to: request, chainingTo: self.responder)
    }

    func respond(to request: Request, sendResponse: (Response) async throws -> Void) async throws {
        try await self.middleware.respond(to: request, chainingTo: self.responder, sendResponse: sendResponse)
    }
}
