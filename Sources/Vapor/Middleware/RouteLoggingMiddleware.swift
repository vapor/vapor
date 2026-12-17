public import Logging

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Emits a log message containing the request method and path to a `Request`'s logger.
/// The log level of the message is configurable.
public final class RouteLoggingMiddleware: Middleware {
    public let logLevel: Logger.Level

    public init(logLevel: Logger.Level = .info) {
        self.logLevel = logLevel
    }

    public func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
        self.log(request)
        return try await next.respond(to: request)
    }

    public func respond(
        to request: Request,
        chainingTo next: any Responder,
        sendResponse: (Response) async throws -> Void
    ) async throws {
        self.log(request)
        try await next.respond(to: request, sendResponse: sendResponse)
    }

    private func log(_ request: Request) {
        Logger.current.log(
            level: self.logLevel,
            "Request",
            metadata: [
                "method": "\(request.method)",
                "path": "\(request.url.path.removingPercentEncoding ?? request.url.path)",
            ])
    }
}
