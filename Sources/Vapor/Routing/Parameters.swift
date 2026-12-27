public import Logging

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// Holds dynamic path components that were discovered while routing.
///
/// After this struct has been filled with parameter values, you can fetch
/// them out by name using ``get(_:)`` or ``get(_:as:)``.
public struct Parameters: Sendable {
    private var values: [String: String]
    private var catchall: [String]

    public let logger: Logger

    /// Return a list of all parameter names which were captured. Does not include values listed in the catchall.
    public var allNames: Set<String> { .init(self.values.keys) }

    public init() {
        self.init(nil)
    }

    public init(_ logger: Logger?) {
        self.values = [:]
        self.catchall = []
        self.logger = logger ?? .init(label: "codes.vapor.routing")
    }

    internal init(values: [String: String], catchall: [String], logger: Logger) {
        self.values = values
        self.catchall = catchall
        self.logger = logger
    }

    /// Grabs the named parameter from the parameter bag.
    ///
    /// - Parameter name: The name of the parameter to retrieve.
    /// - Returns: The value of the parameter, if it exists.
    public func get(_ name: String) -> String? {
        self.values[name]
    }

    /// Grabs the named parameter from the parameter bag, casting it to
    /// a `LosslessStringConvertible` type.
    ///
    /// - Parameters:
    ///   - name: The name of the parameter to retrieve.
    ///   - type: The type to cast the parameter value to.
    /// - Returns: The value of the parameter, if it exists.
    public func get<T: LosslessStringConvertible>(_ name: String, as type: T.Type = T.self) -> T? {
        self.get(name).flatMap(T.init)
    }

    /// Adds a new parameter value to the bag.
    ///
    /// - Parameters:
    ///   - name: Unique parameter name.
    ///   - value: Value (percent-encoded if necessary).
    public mutating func set(_ name: String, to value: String?) {
        self.values[name] = value.map { $0.removingPercentEncoding ?? $0 }
    }

    /// Fetches the components matched by `catchall` (`**`).
    ///
    /// - Returns: The path components matched.
    public func getCatchall() -> [String] {
        self.catchall
    }

    /// Stores the components matched by `catchall` (`**`).
    ///
    /// - Parameter matched: The subpaths matched (percent-encoded if necessary).
    public mutating func setCatchall(matched: [String]) {
        self.catchall = matched.map { $0.removingPercentEncoding ?? $0 }
    }
}
