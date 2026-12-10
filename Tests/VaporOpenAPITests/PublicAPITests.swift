#if OpenAPI
import Testing
import VaporOpenAPI

// No `@testable` here: this file only sees the public API, so it fails to compile if anything a
// user needs is accidentally internal.

@Suite("Public API")
struct PublicAPITests {
    @Test("Schemas can be built and refined outside the module")
    func schemas() {
        _ = OpenAPISchema.object([
            "id": .string(format: .uuid),
            "phone": .string(format: .other("phone")).optional(),
            "count": .integer(format: .int64),
            "ratio": .number(format: .double).optional(),
            "active": .boolean,
            "tags": .array(of: .string()),
            "scores": .dictionary(of: .integer(format: .other("uint8"))),
            "role": .enumeration(["admin", "user"]).description("The user's role"),
        ])
    }

    @Test("Types outside the module can describe their own schema, or take the enum default")
    func schemaProviders() {
        #expect(PublicRole.openAPISchema == .enumeration(["admin", "user"]))
        #expect(PublicMoney.openAPISchema == .string(format: .other("money")))
        #expect(PublicSession.openAPISchema == .object(["token": .string()]))
    }
}

private enum PublicRole: String, CaseIterable, OpenAPISchemaProvider {
    case admin
    case user
}

private struct PublicMoney: OpenAPISchemaProvider {
    static var openAPISchema: OpenAPISchema { .string(format: .other("money")) }
}

/// Not `Sendable`: describing a type only needs its static schema.
private final class PublicSession: OpenAPISchemaProvider {
    var token = ""
    static var openAPISchema: OpenAPISchema { .object(["token": .string()]) }
}
#endif
