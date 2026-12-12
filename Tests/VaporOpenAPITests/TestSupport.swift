#if OpenAPI
import OpenAPIKit
@testable import VaporOpenAPI

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// The value as compact JSON with sorted keys, so tests can compare it exactly.
func json(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

/// The schema as compact JSON with sorted keys.
func json(_ schema: OpenAPISchema) throws -> String {
    try json(schema.schema)
}

/// A `$ref` to the schema component called `name`.
func ref(_ name: String) -> JSONSchema {
    .reference(.component(named: name))
}
#endif
