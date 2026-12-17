import HTTPTypes

public protocol Responder: Sendable {
    func respond(to request: Request) async throws -> Response

    /// Forward exactly one response and await its delivery, including any stream or upgrade.
    /// Errors after forwarding has begun must propagate to the server.
    func respond(to request: Request, sendResponse: (Response) async throws -> Void) async throws
}

extension Responder {
    /// Compatibility path for responders that produce a value.
    public func respond(to request: Request, sendResponse: (Response) async throws -> Void) async throws {
        try await sendResponse(self.respond(to: request))
    }

    /// Let tracing and metrics observe the response after its stream or upgrade has finished.
    func forwardResponse(to request: Request, using sendResponse: (Response) async throws -> Void) async throws -> Response {
        var delivered: Response?
        try await self.respond(to: request) { response in
            try await sendResponse(response)
            delivered = response
        }
        guard let delivered else { throw Abort(.internalServerError) }
        return delivered
    }
}

extension Application {
    package func makeResponder() -> any Responder {
        self.serverContext.makeResponder()
    }

    /// Builds the configured responder for benchmarks without exposing it as application API.
    @_spi(Benchmarking)
    public func makeBenchmarkResponder() -> any Responder {
        self.makeResponder()
    }
}
