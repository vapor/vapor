public import HTTPTypes
public import RoutingKit

public struct Route: CustomStringConvertible, Sendable {
    public var method: HTTPRequest.Method
    public var path: [PathComponent]
    public var responder: any Responder
    public var requestType: Any.Type
    /// What the handler returns: `Response` when it builds the response itself, otherwise the
    /// `ResponseEncodable` type it hands back.
    public var responseType: Any.Type
    public var routeDescription: String?
    /// What the routes builders that registered this route recorded about it, see ``RouteInfo``.
    public var info: RouteInfo

    public var description: String {
        let path = path.map { "\($0)" }.joined(separator: "/")
        return "\(method.rawValue) /\(path)"
    }

    public init(
        method: HTTPRequest.Method,
        path: [PathComponent],
        responder: any Responder,
        requestType: Any.Type,
        responseType: Any.Type,
        routeDescription: String? = nil,
        info: RouteInfo = RouteInfo()
    ) {
        self.method = method
        self.path = path
        self.responder = responder
        self.requestType = requestType
        self.responseType = responseType
        self.routeDescription = routeDescription
        self.info = info
    }
}
