/// The routes registered on an ``Application``, along with the settings the router is built from.
package struct RouteStorage: Sendable {
    package var all: [Route] = []

    /// The starting value for every request's ``Request/maxBodySize``, unless a route or a
    /// middleware changes it.
    package var defaultMaxBodySize: ByteCount = "16kb"

    /// Routing is case-sensitive by default; set to `true` to match constant path components
    /// without regard to case.
    package var caseInsensitive: Bool = false

    /// A request whose path is routed only for other methods gets `404 Not Found` by default; set to
    /// `true` to answer it with `405 Method Not Allowed` instead.
    package var methodNotAllowed: Bool = false

    package init() {}

    package mutating func add(_ route: Route) {
        self.all.append(route)
    }
}

/// The routes registered on an ``Application``.
///
/// A view onto the application's route storage rather than a container of its own, so that building
/// routes through it — `app.routes.grouped(...)`, `app.routes.get(...)` — registers them on the
/// application itself. Every change goes through the application's freeze, so routes and routing
/// settings can only be configured before it starts.
public struct Routes: RoutesBuilder, CustomStringConvertible, Sendable {
    let application: Application

    public var all: [Route] {
        get { self.application._routes.value.all }
        nonmutating set { self.application._routes.withValue { $0.all = newValue } }
    }

    /// The starting value for every request's ``Request/maxBodySize``, unless a route or a
    /// middleware changes it.
    ///
    /// Applies to every route registered with the default `.collect` strategy. A route can override
    /// it per route with `on(..., maxBodySize:)`, or per request from a middleware.
    public var defaultMaxBodySize: ByteCount {
        get { self.application._routes.value.defaultMaxBodySize }
        nonmutating set { self.application._routes.withValue { $0.defaultMaxBodySize = newValue } }
    }

    /// Default routing behavior of `DefaultResponder` is case-sensitive; configure to `true` prior to
    /// Application start handle `Constant` `PathComponents` in a case-insensitive manner.
    public var caseInsensitive: Bool {
        get { self.application._routes.value.caseInsensitive }
        nonmutating set { self.application._routes.withValue { $0.caseInsensitive = newValue } }
    }

    /// Whether a request whose path is routed, but not for its method, gets `405 Method Not Allowed`
    /// instead of `404 Not Found`.
    ///
    /// When `true`, such a request throws ``MethodNotAllowed``, and the response's `Allow` header lists
    /// the methods the path is routed for. Off by default, so responses don't reveal which paths exist.
    /// Configure it before the application starts.
    ///
    /// - Important: Only registered routes count. Anything middleware answers itself, such as files served
    ///   by ``FileMiddleware``, is not considered: with `DELETE /foo.txt` routed and `foo.txt` served by
    ///   ``FileMiddleware``, `PUT /foo.txt` gets `Allow: DELETE`, without `GET` or `HEAD`. A path only
    ///   middleware answers still gets `404 Not Found` for other methods.
    ///
    /// - Note: The other methods are looked up for the request's URL after global middleware has run, while
    ///   routing used the URL as received. If a global middleware changes ``Request/url``, `Allow` can list
    ///   methods for the changed path rather than the requested one.
    public var methodNotAllowed: Bool {
        get { self.application._routes.value.methodNotAllowed }
        nonmutating set { self.application._routes.withValue { $0.methodNotAllowed = newValue } }
    }

    public var description: String {
        self.all.description
    }

    public func add(_ route: Route) {
        self.application._routes.withValue { $0.add(route) }
    }
}

extension Application: RoutesBuilder {
    public func add(_ route: Route) {
        self._routes.withValue { $0.add(route) }
    }
}
