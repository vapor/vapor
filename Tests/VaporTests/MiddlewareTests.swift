import XCTVapor
import XCTest
import Vapor
import NIOCore
import Tracing

final class MiddlewareTests: XCTestCase {
    var app: Application!
    
    override func setUp() async throws {
        app = try await Application.make(.testing)
    }
    
    override func tearDown() async throws {
        try await app.asyncShutdown()
    }
    
    actor OrderStore {
        var order: [String] = []
        
        func addOrder(_ orderValue: String) {
            self.order.append(orderValue)
        }
        
        func getOrder() -> [String] {
            self.order
        }
    }
    
    final class OrderMiddleware: Middleware {
        let pos: String
        let store: OrderStore
        init(_ pos: String, store: OrderStore) {
            self.pos = pos
            self.store = store
        }
        func respond(to req: Request, chainingTo next: Responder) -> EventLoopFuture<Response> {
            req.eventLoop.makeFutureWithTask {
                await self.store.addOrder(self.pos)
            }.flatMap {
                next.respond(to: req)
            }
        }
    }

    func testMiddlewareOrder() async throws {
        let store = OrderStore()
        app.grouped(
            OrderMiddleware("a", store: store), OrderMiddleware("b", store: store), OrderMiddleware("c", store: store)
        ).get("order") { req -> String in
            return "done"
        }

        try await app.testable().test(.GET, "/order") { res in
            let order = await store.getOrder()
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(order, ["a", "b", "c"])
            XCTAssertEqual(res.body.string, "done")
        }
    }

    func testPrependingMiddleware() async throws {
        let store = OrderStore()
        app.middleware.use(OrderMiddleware("b", store: store))
        app.middleware.use(OrderMiddleware("c", store: store))
        app.middleware.use(OrderMiddleware("a", store: store), at: .beginning)
        app.middleware.use(OrderMiddleware("d", store: store), at: .end)

        app.get("order") { req -> String in
            return "done"
        }

        try await app.testable().test(.GET, "/order") { res in
            let order = await store.getOrder()
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(order, ["a", "b", "c", "d"])
            XCTAssertEqual(res.body.string, "done")
        }
    }

    func testCORSMiddlewareVariedByRequestOrigin() throws {
        app.grouped(
            CORSMiddleware(configuration: .init(allowedOrigin: .originBased, allowedMethods: [.GET], allowedHeaders: [.origin]))
        ).get("order") { req -> String in
            return "done"
        }

        try app.testable().test(.GET, "/order", headers: ["Origin": "foo"]) { res in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.body.string, "done")
            XCTAssertEqual(res.headers[.vary], ["origin"])
            XCTAssertEqual(res.headers[.accessControlAllowOrigin], ["foo"])
            XCTAssertEqual(res.headers[.accessControlAllowHeaders], ["origin"])
        }
    }

    func testCORSMiddlewareNoVariationByRequestOriginAllowed() throws {
        app.grouped(
            CORSMiddleware(configuration: .init(allowedOrigin: .none, allowedMethods: [.GET], allowedHeaders: []))
        ).get("order") { req -> String in
            return "done"
        }

        try app.testable().test(.GET, "/order", headers: ["Origin": "foo"]) { res in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.body.string, "done")
            XCTAssertEqual(res.headers[.vary], [])
            XCTAssertEqual(res.headers[.accessControlAllowOrigin], [])
            XCTAssertEqual(res.headers[.accessControlAllowHeaders], [""])
        }
    }
    
    func testFileMiddlewareFromBundle() async throws {
        var fileMiddleware: FileMiddleware!
        
        XCTAssertNoThrow(fileMiddleware = try FileMiddleware(bundle: .module, publicDirectory: "/"), "FileMiddleware instantiation from Bundle should not fail")
        
        app.middleware.use(fileMiddleware)
        
        try await app.testable().test(.GET, "/foo.txt") { result async in
            XCTAssertEqual(result.status, .ok)
            XCTAssertEqual(result.body.string, "bar\n")
            XCTAssertNil(result.headers[.cacheControl].first)
            XCTAssertNil(result.headers[.age].first)
        }
    }
    
    func testFileMiddlewareWithBrowserDefaultCachePolicy() async throws {
        var fileMiddleware: FileMiddleware!
        
        XCTAssertNoThrow(fileMiddleware = try FileMiddleware(bundle: .module, publicDirectory: "/", cachePolicy: .browserDefault), "FileMiddleware instantiation from Bundle should not fail")
        
        app.middleware.use(fileMiddleware)
        
        try await app.testable().test(.GET, "/foo.txt") { result async in
            XCTAssertEqual(result.status, .ok)
            XCTAssertEqual(result.body.string, "bar\n")
            XCTAssertNil(result.headers[.cacheControl].first)
            XCTAssertNil(result.headers[.age].first)
        }
    }
    
    func testFileMiddlewareWithNoCachePolicy() async throws {
        var fileMiddleware: FileMiddleware!
        
        XCTAssertNoThrow(fileMiddleware = try FileMiddleware(bundle: .module, publicDirectory: "/", cachePolicy: .noCache), "FileMiddleware instantiation from Bundle should not fail")
        
        app.middleware.use(fileMiddleware)
        
        try await app.testable().test(.GET, "/foo.txt") { result async in
            XCTAssertEqual(result.status, .ok)
            XCTAssertEqual(result.body.string, "bar\n")
            XCTAssertEqual(result.headers[.cacheControl].first, "no-cache")
            XCTAssertNil(result.headers[.age].first)
        }
    }
    
    func testFileMiddlewareWithMaxAgeCachePolicy() async throws {
        var fileMiddleware: FileMiddleware!
        
        XCTAssertNoThrow(fileMiddleware = try FileMiddleware(bundle: .module, publicDirectory: "/", cachePolicy: .cacheUpToDuration(.minutes(5))), "FileMiddleware instantiation from Bundle should not fail")
        
        app.middleware.use(fileMiddleware)
        
        try await app.testable().test(.GET, "/foo.txt") { result async in
            XCTAssertEqual(result.status, .ok)
            XCTAssertEqual(result.body.string, "bar\n")
            XCTAssertEqual(result.headers[.cacheControl].first, "max-age=300")
            XCTAssertEqual(result.headers[.age].first, "0")
        }
    }
    
    func testFileMiddlewareWithCustomCachePolicy() async throws {
        var fileMiddleware: FileMiddleware!
        
        XCTAssertNoThrow(fileMiddleware = try FileMiddleware(bundle: .module, publicDirectory: "/", cachePolicy: .custom(cacheControlHeader: .init(isPublic: true), ageHeader: 10)), "FileMiddleware instantiation from Bundle should not fail")
        
        app.middleware.use(fileMiddleware)
        
        try await app.testable().test(.GET, "/foo.txt") { result async in
            XCTAssertEqual(result.status, .ok)
            XCTAssertEqual(result.body.string, "bar\n")
            XCTAssertEqual(result.headers[.cacheControl].first, "public")
            XCTAssertEqual(result.headers[.age].first, "10")
        }
    }
    
    func testFileMiddlewareFromBundleSubfolder() async throws {
        var fileMiddleware: FileMiddleware!
        
        XCTAssertNoThrow(fileMiddleware = try FileMiddleware(bundle: .module, publicDirectory: "SubUtilities"), "FileMiddleware instantiation from Bundle should not fail")
        
        app.middleware.use(fileMiddleware)
        
        try await app.testable().test(.GET, "/index.html") { result async in
            XCTAssertEqual(result.status, .ok)
            XCTAssertEqual(result.body.string, "<h1>Subdirectory Default</h1>\n")
        }
    }
    
    func testFileMiddlewareFromBundleInvalidPublicDirectory() {
        XCTAssertThrowsError(try FileMiddleware(bundle: .module, publicDirectory: "/totally-real/folder")) { error in
            guard let error = error as? FileMiddleware.BundleSetupError else {
                return XCTFail("Error should be of type FileMiddleware.SetupError")
            }
            XCTAssertEqual(error, .publicDirectoryIsNotAFolder)
        }
    }
    
    func testTracingMiddleware() async throws {
        app.traceAutoPropagation = true
        let tracer = TestTracer()
        InstrumentationSystem.bootstrap(tracer)
        
        struct TestServiceContextMiddleware: Middleware {
            func respond(to request: Request, chainingTo next: any Responder) -> EventLoopFuture<Response> {
                XCTAssertNotNil(ServiceContext.current)
                return next.respond(to: request)
            }
        }
        
        app.grouped(
            TracingMiddleware() { attributes, _ in
                attributes["custom"] = "custom"
            }
        ).grouped(
            TestServiceContextMiddleware()
        ).get("testTracing") { req -> String in
            // Validates that TracingMiddleware sets the serviceContext
            XCTAssertNotNil(req.serviceContext)
            // Validates that TracingMiddleware exposes header extraction to backend
            XCTAssertEqual(req.serviceContext.extracted, "extracted")
            // Validates that the span's service context is propagated into the
            // Task.local storage of the responder closure, thereby ensuring that
            // spans created in the closure are nested under the request span.
            // Requires Application.traceAutoPropagation to be enabled
            XCTAssertNotNil(ServiceContext.current)
            return "done"
        }

        try await app.server.start(address: .hostname("127.0.0.1", port: 0))

        let port = try XCTUnwrap(app.http.server.shared.localAddress?.port, "Failed to get port")
        let response = try await app.client.get("http://localhost:\(port)/testTracing?foo=bar") { req in
            req.headers.add(name: HTTPHeaders.Name.userAgent.description, value: "test")
            req.headers.add(name: TestTracer.extractKey, value: "extracted")
        }

        XCTAssertEqual(response.status, .ok)
        XCTAssertEqual(response.body?.string, "done")

        let span = try XCTUnwrap(tracer.spans.first(where: { $0.operationName == "GET /testTracing" }))
        
        XCTAssertEqual(span.attributes["http.request.method"]?.toSpanAttribute(), "GET")
        XCTAssertEqual(span.attributes["url.path"]?.toSpanAttribute(), "/testTracing")
        XCTAssertEqual(span.attributes["url.scheme"]?.toSpanAttribute(), nil)
        
        XCTAssertEqual(span.attributes["http.route"]?.toSpanAttribute(), "/testTracing")
        XCTAssertEqual(span.attributes["network.protocol.name"]?.toSpanAttribute(), "http")
        XCTAssertEqual(span.attributes["server.address"]?.toSpanAttribute(), "127.0.0.1")
        XCTAssertEqual(span.attributes["server.port"]?.toSpanAttribute(), port.toSpanAttribute())
        XCTAssertEqual(span.attributes["url.query"]?.toSpanAttribute(), "foo=bar")
        
        XCTAssertEqual(span.attributes["client.address"]?.toSpanAttribute(), "127.0.0.1")
        XCTAssertEqual(span.attributes["network.peer.address"]?.toSpanAttribute(), "127.0.0.1")
        XCTAssertNotNil(span.attributes["network.peer.port"]?.toSpanAttribute())
        XCTAssertEqual(span.attributes["network.protocol.version"]?.toSpanAttribute(), "1.1")
        XCTAssertEqual(span.attributes["user_agent.original"]?.toSpanAttribute(), "test")
        
        XCTAssertEqual(span.attributes["custom"]?.toSpanAttribute(), "custom")
        
        XCTAssertEqual(span.attributes["http.response.status_code"]?.toSpanAttribute(), 200)

        await app.server.shutdown()
    }

    func testTracingMiddlewareUsesTaskLocalTracer() async throws {
        let tracer = TestTracer()
        // Create the application inside the scope. Send the request outside the scope.
        // Vapor creates requests on a NIO event loop, where no task-local value exists.
        let scopedApp = try await withTracer(tracer) {
            try await Application.make(.testing)
        }
        scopedApp.traceAutoPropagation = true

        scopedApp.grouped(TracingMiddleware()).get("testTaskLocalTracer") { req async throws -> String in
            // The task-local tracer is the application's tracer, not the bootstrapped one.
            XCTAssertTrue((InstrumentationSystem.tracer as AnyObject) === tracer)
            XCTAssertTrue((req.tracer as AnyObject) === tracer)
            // A span created inside the handler goes to the same tracer.
            try await withSpan("child") { _ in }
            return "done"
        }

        try await scopedApp.testable().test(.GET, "testTaskLocalTracer") { res async in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.body.string, "done")
        }

        XCTAssertNotNil(tracer.spans.first(where: { $0.operationName == "GET /testTaskLocalTracer" }))
        XCTAssertNotNil(tracer.spans.first(where: { $0.operationName == "child" }))

        try await scopedApp.asyncShutdown()
    }

    func testAsyncMiddlewareWithSpanUsesApplicationTracer() async throws {
        let appTracer = TestTracer()
        // No tracer is bound where the request is sent. The spans reach `appTracer` only if Vapor binds the
        // application's tracer around the middleware and the handler.
        let scopedApp = try await withTracer(appTracer) {
            try await Application.make(.testing)
        }
        scopedApp.traceAutoPropagation = true

        struct SpanMiddleware: AsyncMiddleware {
            let appTracer: TestTracer

            func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
                // The active tracer is the application's tracer.
                XCTAssertTrue((InstrumentationSystem.tracer as AnyObject) === appTracer)
                return try await withSpan("async-middleware") { _ in
                    try await next.respond(to: request)
                }
            }
        }

        scopedApp.grouped(TracingMiddleware()).grouped(SpanMiddleware(appTracer: appTracer))
            .get("asyncSpan") { req async throws -> String in
                withSpan("handler") { _ in "done" }
            }

        try await scopedApp.testable().test(.GET, "asyncSpan") { res async in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(res.body.string, "done")
        }

        XCTAssertEqual(
            appTracer.spans.map(\.operationName).sorted(),
            ["GET /asyncSpan", "async-middleware", "handler"]
        )

        try await scopedApp.asyncShutdown()
    }

    func testApplicationTracerSetterIsUsedByNewRequests() async throws {
        let app = try await Application.make(.testing)
        let tracer = TestTracer()
        // Set the tracer after creation. No `withTracer` scope is active.
        app.tracer = tracer

        app.grouped(TracingMiddleware()).get("appTracer") { _ async throws -> String in "done" }

        try await app.testable().test(.GET, "appTracer") { res async in
            XCTAssertEqual(res.status, .ok)
        }

        XCTAssertEqual(tracer.spans.map(\.operationName), ["GET /appTracer"])

        try await app.asyncShutdown()
    }

    func testRequestTracerSetterOverridesApplicationTracer() async throws {
        struct SetTracerMiddleware: AsyncMiddleware {
            let tracer: TestTracer

            func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
                request.tracer = self.tracer
                return try await next.respond(to: request)
            }
        }

        let app = try await Application.make(.testing)
        let appTracer = TestTracer()
        let requestTracer = TestTracer()
        app.tracer = appTracer
        app.traceAutoPropagation = true

        // `SetTracerMiddleware` runs first. `TracingMiddleware` and the handler then use the request's tracer.
        app.grouped(SetTracerMiddleware(tracer: requestTracer)).grouped(TracingMiddleware())
            .get("requestTracer") { _ async throws -> String in
                try await withSpan("handler") { _ in "done" }
            }

        try await app.testable().test(.GET, "requestTracer") { res async in
            XCTAssertEqual(res.status, .ok)
        }

        XCTAssertTrue(appTracer.spans.isEmpty)
        XCTAssertEqual(requestTracer.spans.map(\.operationName).sorted(), ["GET /requestTracer", "handler"])

        try await app.asyncShutdown()
    }
}
