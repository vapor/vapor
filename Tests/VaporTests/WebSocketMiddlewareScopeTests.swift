#if WebSockets
import RoutingKit
import Testing
import Vapor
import VaporTesting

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
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/awaited") { peer in
                    let route = try await peer.next()
                    let child = try await peer.next()
                    let close = try await peer.next()
                    try await peer.close()
                    return [route, child, close]
                }
                #expect(events == [.text("route inside"), .text("child inside"), .close(code: 1000)])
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
                let reply = try await TestWebSocketClient.withWebSocket(port: port, path: "/scope") { peer in
                    let reply = try await peer.next()
                    try await peer.close()
                    return reply
                }
                #expect(reply == .text("outside"))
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
                let reply = try await TestWebSocketClient.withWebSocket(port: port, path: "/legacy") { peer in
                    let reply = try await peer.next()
                    try await peer.close()
                    return reply
                }
                #expect(reply == .text("outside"))
            }
        }
    }
}
#endif
