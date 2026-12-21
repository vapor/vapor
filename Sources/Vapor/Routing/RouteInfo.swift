/// A key for a value in ``Route/info``.
///
/// Declare a key per piece of information, with the type of its value, like a `ServiceContextKey`:
///
/// ```swift
/// enum DeprecatedKey: RouteInfoKey {
///     typealias Value = Bool
/// }
///
/// route.info[DeprecatedKey.self] = true
/// ```
public protocol RouteInfoKey {
    /// The type of the value stored under this key.
    associatedtype Value: Sendable
}

/// What's known about a route besides what's needed to serve it.
///
/// Routes builders record here what they know when a route is registered through them, such as
/// the middleware it was grouped in, for tools that read the registered routes later: a route
/// listing or a documentation generator. Values are looked up by their ``RouteInfoKey`` type.
public struct RouteInfo: Sendable {
    private var values: [ObjectIdentifier: any Sendable] = [:]

    /// Info with nothing in it.
    public init() {}

    /// The value stored under `key`, or `nil` if there isn't one.
    public subscript<Key: RouteInfoKey>(_ key: Key.Type) -> Key.Value? {
        get {
            // Unwrap first: casting a missing entry to an optional `Value` gives `.some(nil)`.
            guard let value = self.values[ObjectIdentifier(key)] else { return nil }
            return value as? Key.Value
        }
        set { self.values[ObjectIdentifier(key)] = newValue }
    }

    /// Whether nothing is stored.
    public var isEmpty: Bool {
        self.values.isEmpty
    }
}
