public import HTTPTypes
public import RoutingKit

extension RoutesBuilder {
    @discardableResult
    public func get(
        _ path: PathComponent...,
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.get, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func get(
        _ path: [PathComponent],
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.get, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func post(
        _ path: PathComponent...,
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.post, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func post(
        _ path: [PathComponent],
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.post, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func patch(
        _ path: PathComponent...,
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.patch, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func patch(
        _ path: [PathComponent],
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.patch, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func put(
        _ path: PathComponent...,
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.put, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func put(
        _ path: [PathComponent],
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.put, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func delete(
        _ path: PathComponent...,
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.delete, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func delete(
        _ path: [PathComponent],
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.delete, path, routeDescription: routeDescription, use: closure)
    }

    @discardableResult
    public func query(
        _ path: PathComponent...,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.query, path, use: closure)
    }

    @discardableResult
    public func query(
        _ path: [PathComponent],
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(.query, path, use: closure)
    }

    /// Adds the closure to the given path for all HTTP methods
    /// besides custom ones, so GET, POST, PUT, PATCH, DELETE, QUERY, HEAD, OPTIONS.
    @discardableResult
    public func all(
        _ path: PathComponent...,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> [Route] {
        [HTTPRequest.Method.get, .post, .put, .patch, .delete, .query, .head, .options].map {
            self.on($0, path, use: closure)
        }
    }

    /// Adds the closure to the given path for all HTTP methods
    /// besides custom ones, so GET, POST, PUT, PATCH, DELETE, QUERY, HEAD, OPTIONS.
    @discardableResult
    public func all(
        _ path: [PathComponent],
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> [Route] {
        [HTTPRequest.Method.get, .post, .put, .patch, .delete, .query, .head, .options].map {
            self.on($0, path, use: closure)
        }
    }

    @discardableResult
    public func on(
        _ method: HTTPRequest.Method,
        _ path: PathComponent...,
        maxBodySize: ByteCount? = nil,
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(method, path, maxBodySize: maxBodySize, routeDescription: routeDescription, info: RouteInfo(), use: closure)
    }

    @discardableResult
    public func on(
        _ method: HTTPRequest.Method,
        _ path: [PathComponent],
        maxBodySize: ByteCount? = nil,
        routeDescription: String? = nil,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(method, path, maxBodySize: maxBodySize, routeDescription: routeDescription, info: RouteInfo(), use: closure)
    }

    /// Registers `closure` for `method` at `path`, recording `info` about the route.
    ///
    /// The returned route is the one handed to this builder; the builders it passes through may
    /// add to it, so `Application/routes` holds the route as registered.
    ///
    /// - Parameters:
    ///   - maxBodySize: The largest request body the route accepts, or `nil` for the default.
    ///   - routeDescription: What the route does, shown in the route listing.
    ///   - info: What else is known about the route, see ``RouteInfo``.
    @discardableResult
    public func on(
        _ method: HTTPRequest.Method,
        _ path: PathComponent...,
        maxBodySize: ByteCount? = nil,
        routeDescription: String? = nil,
        info: RouteInfo,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        self.on(method, path, maxBodySize: maxBodySize, routeDescription: routeDescription, info: info, use: closure)
    }

    /// Registers `closure` for `method` at `path`, recording `info` about the route.
    ///
    /// The returned route is the one handed to this builder; the builders it passes through may
    /// add to it, so `Application/routes` holds the route as registered.
    ///
    /// - Parameters:
    ///   - maxBodySize: The largest request body the route accepts, or `nil` for the default.
    ///   - routeDescription: What the route does, shown in the route listing.
    ///   - info: What else is known about the route, see ``RouteInfo``.
    @discardableResult
    public func on(
        _ method: HTTPRequest.Method,
        _ path: [PathComponent],
        maxBodySize: ByteCount? = nil,
        routeDescription: String? = nil,
        info: RouteInfo,
        use closure: @Sendable @escaping (Request) async throws -> some ResponseEncodable
    ) -> Route {
        let responder = BasicResponder { request in
            var request = request
            if let maxBodySize {
                request.maxBodySize = maxBodySize
            }
            return try await closure(request).encodeResponse(for: request)
        }
        let route = Route(
            method: method,
            path: path,
            responder: responder,
            requestType: Request.self,
            responseType: handlerResponseType(of: closure),
            routeDescription: routeDescription,
            info: info
        )
        self.add(route)
        return route
    }

    /// The handler's return type, which `some ResponseEncodable` can't name directly.
    private func handlerResponseType<R: ResponseEncodable>(
        of _: @Sendable (Request) async throws -> R
    ) -> Any.Type {
        R.self
    }
}
