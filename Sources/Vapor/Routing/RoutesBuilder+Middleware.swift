extension RoutesBuilder {
    // MARK: Middleware

    /// Creates a new `Router` wrapped in the supplied variadic `Middleware`.
    ///
    ///     let group = router.grouped(FooMiddleware(), BarMiddleware())
    ///     // all routes added will be wrapped by Foo & Bar middleware
    ///     group.get(...) { ... }
    ///
    /// - parameters:
    ///     - middleware: Variadic `Middleware` to wrap `Router` in.
    /// - returns: New `Router` wrapped in `Middleware`.
    public func grouped(_ middleware: any Middleware...) -> any RoutesBuilder {
        self.grouped(middleware)
    }

    /// Creates a new `Router` wrapped in the supplied variadic `Middleware`.
    ///
    ///     router.group(FooMiddleware(), BarMiddleware()) { group in
    ///         // all routes added will be wrapped by Foo & Bar middleware
    ///         group.get(...) { ... }
    ///     }
    ///
    /// - parameters:
    ///     - middleware: Variadic `Middleware` to wrap `Router` in.
    ///     - configure: Closure to configure the newly created `Router`.
    public func group(_ middleware: any Middleware..., configure: (any RoutesBuilder) throws -> Void) rethrows {
        try self.group(middleware, configure: configure)
    }

    /// Creates a new `Router` wrapped in the supplied array of `Middleware`.
    ///
    ///     let group = router.grouped([FooMiddleware(), BarMiddleware()])
    ///     // all routes added will be wrapped by Foo & Bar middleware
    ///     group.get(...) { ... }
    ///
    /// - parameters:
    ///     - middleware: Array of `[Middleware]` to wrap `Router` in.
    /// - returns: New `Router` wrapped in `Middleware`.
    public func grouped(_ middleware: [any Middleware]) -> any RoutesBuilder {
        guard middleware.count > 0 else {
            return self
        }
        return MiddlewareGroup(root: self, middleware: middleware)
    }

    /// Creates a new `Router` wrapped in the supplied array of `Middleware`.
    ///
    ///     router.group([FooMiddleware(), BarMiddleware()]) { group in
    ///         // all routes added will be wrapped by Foo & Bar middleware
    ///         group.get(...) { ... }
    ///     }
    ///
    /// - parameters:
    ///     - middleware: Array of `[Middleware]` to wrap `Router` in.
    ///     - configure: Closure to configure the newly created `Router`.
    public func group(_ middleware: [any Middleware], configure: (any RoutesBuilder) throws -> Void) rethrows {
        try configure(MiddlewareGroup(root: self, middleware: middleware))
    }
}

/// The middleware a route was grouped in, in the order a request passes through them: the
/// outermost group's first, see ``Route/info``.
///
/// Only middleware the route was registered through, with `grouped(_:)` or `group(_:configure:)`,
/// is recorded; the application's global middleware isn't.
public enum RouteMiddlewareKey: RouteInfoKey {
    public typealias Value = [any Middleware]
}

// MARK: Private

/// Middleware grouping route.
private final class MiddlewareGroup: RoutesBuilder {
    /// Router to cascade to.
    let root: any RoutesBuilder

    /// Additional middleware.
    let middleware: [any Middleware]

    /// Creates a new ``MiddlewareGroup``.
    init(root: any RoutesBuilder, middleware: [any Middleware]) {
        self.root = root
        self.middleware = middleware
    }

    // See `RoutesBuilder.add(_:)`.
    func add(_ route: Route) {
        var route = route
        route.responder = self.middleware.makeResponder(chainingTo: route.responder)
        // Inner groups add their routes first, so this group's middleware goes in front.
        if !self.middleware.isEmpty {
            route.info[RouteMiddlewareKey.self] = self.middleware + (route.info[RouteMiddlewareKey.self] ?? [])
        }
        self.root.add(route)
    }
}
