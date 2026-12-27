import Algorithms

/// A single path component of a ``Route``. An array of these components describes
/// a route's path, including which parts are constant and which parts are dynamic.
public enum PathComponent: ExpressibleByStringInterpolation, CustomStringConvertible, Sendable, Hashable {
    /// A normal, constant path component.
    case constant(String)

    /// A dynamic parameter component.
    ///
    /// The supplied identifier will be used to fetch the associated
    /// value from ``Parameters``.
    ///
    /// Represented as `:` followed by the identifier.
    case parameter(String)

    /// A partial parameter component.
    ///
    /// The template is the original string representation of the partial parameter.
    /// The components are the constant parts of the partial parameter.
    /// The parameters are the dynamic parts of the partial parameter.
    ///
    /// For example, the path component `:user-{id}-details` would be represented as
    /// `partialParameter(template: "user-{id}-details", components: ["user-", "-details"], parameters: ["id"])`.
    case partialParameter(template: String, components: [Substring], parameters: [Substring])

    /// A dynamic parameter component with discarded value.
    ///
    /// Represented as `*`.
    case anything

    /// A fallback component that will match one *or more* dynamic
    /// parameter components with discarded values.
    ///
    /// Catchalls have the lowest precedence, and will only be matched
    /// if no more specific path components are found.
    ///
    /// The matched subpath will be stored into ``Parameters/getCatchall()``.
    ///
    /// Represented as `**`.
    case catchall

    // See `ExpressibleByStringLiteral.init(stringLiteral:)`.
    public init(stringLiteral value: String) {
        if value.starts(with: ":") && value.firstIndex(of: "{") != nil {
            var components: [Substring] = []
            var parameters: [Substring] = []

            var inBraces = false

            for (index, char) in value.dropFirst().indexed() {
                switch char {
                case "{":
                    inBraces = true
                    parameters.append("")
                    components.append("")
                case "}":
                    inBraces = false
                    if index < value.index(before: value.endIndex) { components.append("") }
                default:
                    if inBraces {
                        if parameters.isEmpty { parameters.append(.init()) }
                        parameters[parameters.index(before: parameters.endIndex)].append(char)
                    } else {
                        if components.isEmpty { components.append(.init()) }
                        components[components.index(before: components.endIndex)].append(char)
                    }
                }
            }
            if inBraces { preconditionFailure("Unclosed '{' in path component literal: \(value)") }
            self = .partialParameter(template: .init(value.dropFirst()), components: components, parameters: parameters)
        } else if value.starts(with: ":") {
            self = .parameter(.init(value.dropFirst()))
        } else if value == "*" {
            self = .anything
        } else if value == "**" {
            self = .catchall
        } else {
            self = .constant(value)
        }
    }

    // See `CustomStringConvertible.description`.
    public var description: String {
        switch self {
        case .anything: "*"
        case .catchall: "**"
        case .parameter(let name): ":" + name
        case .constant(let constant): constant
        case .partialParameter(let template, _, _): template
        }
    }
}

extension String {
    /// Converts a string into an array of ``PathComponent``.
    public var pathComponents: [PathComponent] {
        self.split(separator: "/").map { .init(stringLiteral: .init($0)) }
    }
}

extension Sequence where Element == PathComponent {
    /// Converts an array of ``PathComponent`` into a readable path string.
    ///
    ///     galaxies/:galaxyID/planets
    ///
    public var string: String {
        self.map(\.description).joined(separator: "/")
    }
}
