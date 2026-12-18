#if WebSockets
import NIOWebSocket
import RoutingKit
import Testing
import Vapor
import VaporTesting
import WSClient

@Suite(.timeLimit(.minutes(1)))
struct WebSocketMiddlewareScopeTests {
    struct ScopeMiddleware: Middleware {
        @TaskLocal static var inside = false

        func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
            try await Self.$inside.withValue(true) {
                try await next.respond(to: request)
            }
        }
    }

    struct AwaitedScopeMiddleware: Middleware {
        func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
            try await next.respond(to: request)
        }

        func respond(
            to request: Request,
            chainingTo next: any Responder,
            sendResponse: (Response) async throws -> Void
        ) async throws {
            try await ScopeMiddleware.$inside.withValue(true) {
                try await next.respond(to: request) { response in
                    try await sendResponse(response)
                }
            }
        }
    }

    @Test("Awaited middleware is active both in the route and its children")
    func awaitedScope() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.middleware.use(TracingMiddleware())
            app.middleware.use(MetricsMiddleware())
            app.middleware.use(AwaitedScopeMiddleware())
            app.webSocket("awaited") { _, input, output in
                try await output.send(ScopeMiddleware.inside ? "route inside" : "route outside")
                try await input.run(
                    with: output,
                    receiving: { input, _ in
                        _ = try await input.forEachMessage { _ in }
                    },
                    sending: { output in
                        try await output.send(ScopeMiddleware.inside ? "child inside" : "child outside")
                    }
                )
            }
            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/awaited") { messages, _ in
                    let message1 = try await messages.next(isolation: #isolation)
                    #expect(message1 == .text("route inside"))
                    let message2 = try await messages.next(isolation: #isolation)
                    #expect(message2 == .text("child inside"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }

    @Test("Legacy middleware has already exited by the time the route starts")
    func middlewareScope() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.middleware.use(ScopeMiddleware())
            app.webSocket("scope") { _, _, output in
                try await output.send(ScopeMiddleware.inside ? "inside" : "outside")
            }
            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/scope") { messages, _ in
                    let message = try await messages.next(isolation: #isolation)
                    #expect(message == .text("outside"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }

    @Test("A legacy outer middleware ends awaited forwarding to the inner middleware")
    func legacyBoundary() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.middleware.use(ScopeMiddleware())
            app.middleware.use(AwaitedScopeMiddleware())
            app.webSocket("legacy") { _, _, output in
                try await output.send(ScopeMiddleware.inside ? "inside" : "outside")
            }
            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/legacy") { messages, _ in
                    let message = try await messages.next(isolation: #isolation)
                    #expect(message == .text("outside"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }
}
#endif
