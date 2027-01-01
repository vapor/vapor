/// Helper for encoding and decoding data from an HTTP request query string.
///
/// See ``Request/query`` for more information.
public protocol URLQueryContainer {
    func decode<D: Decodable>(_ decodable: D.Type, using decoder: any URLQueryDecoder) throws -> D

    mutating func encode(_ encodable: some Encodable, using encoder: any URLQueryEncoder) throws

    var contentConfiguration: ContentConfiguration { get }
}

extension URLQueryContainer {
    // MARK: - Encoding helpers

    /// Serialize a ``Content`` object to the container.
    public mutating func encode(_ content: some Content) throws {
        var content = content
        try self.encode(&content)
    }

    /// Serialize a ``Content`` object to the container without copying it.
    public mutating func encode(_ content: inout some Content) throws {
        try content.beforeEncode()
        try self.encode(content, using: self.configuredEncoder())
    }

    /// Serialize an ``Encodable`` value to the container.
    public mutating func encode(_ encodable: some Encodable) throws {
        try self.encode(encodable, using: self.configuredEncoder())
    }

    // MARK: - Decoding helpers

    /// Parse a ``Content`` object from the container.
    public func decode<C: Content>(_ content: C.Type) throws -> C {
        var content = try self.decode(C.self, using: self.configuredDecoder())
        try content.afterDecode()
        return content
    }

    /// Parse a ``Decodable`` value from the container.
    public func decode<D: Decodable>(_: D.Type) throws -> D {
        try self.decode(D.self, using: self.configuredDecoder())
    }

    /// Parse and optionally validate a ``Decodable`` value from the container.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `D` is decoded.
    ///
    /// - Parameters:
    ///   - decodable: The type to decode.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<D: Decodable & Validatable>(_ decodable: D.Type, validate: Bool) throws -> D {
        if validate {
            return try self.decode(D.self, using: self.configuredDecoder(), validate: true)
        }
        return try self.decode(D.self)
    }

    /// Parse and optionally validate a ``Content`` object from the container.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `C` is decoded and before ``Content/afterDecode()`` is called.
    ///
    /// - Parameters:
    ///   - content: The content type to decode.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<C: Content & Validatable>(_ content: C.Type, validate: Bool) throws -> C {
        if validate {
            return try self.decode(C.self, using: self.configuredDecoder(), validate: true)
        }
        return try self.decode(C.self)
    }

    /// Parse and optionally validate a ``Decodable`` value from the container using the provided
    /// ``URLQueryDecoder``.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `D` is decoded.
    ///
    /// - Parameters:
    ///   - decodable: The type to decode.
    ///   - decoder: The URL query decoder to use.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<D: Decodable & Validatable>(_ decodable: D.Type, using decoder: any URLQueryDecoder, validate: Bool) throws -> D {
        if validate {
            return try self.decode(ValidatingDecodeExecutor<D>.self, using: decoder).result
        }
        return try self.decode(D.self, using: decoder)
    }

    /// Parse and optionally validate a ``Content`` object from the container using the provided
    /// ``URLQueryDecoder``.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `C` is decoded and before ``Content/afterDecode()`` is called.
    ///
    /// - Parameters:
    ///   - content: The content type to decode.
    ///   - decoder: The URL query decoder to use.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<C: Content & Validatable>(_ content: C.Type, using decoder: any URLQueryDecoder, validate: Bool) throws -> C {
        var decoded: C
        if validate {
            decoded = try self.decode(ValidatingDecodeExecutor<C>.self, using: decoder).result
        } else {
            decoded = try self.decode(C.self, using: decoder)
        }
        try decoded.afterDecode()
        return decoded
    }

    // MARK: - Key path helpers

    /// Legacy alias for ``subscript(_:at:)-26w0c``.
    public subscript<D: Decodable>(_ path: any CodingKeyRepresentable...) -> D? {
        self[D.self, at: path]
    }

    /// Fetch a single ``Decodable`` value at the supplied keypath in the container.
    ///
    ///     let name: String? = req.query[at: "user", "name"]
    public subscript<D: Decodable>(_: D.Type = D.self, at path: any CodingKeyRepresentable...) -> D? {
        self[D.self, at: path]
    }

    /// Fetch a single ``Decodable`` value at the supplied keypath in the container.
    ///
    ///     let name: String? = req.query[at: ["user", "name"]]
    public subscript<D: Decodable>(_: D.Type = D.self, at path: [any CodingKeyRepresentable]) -> D? {
        try? self.get(D.self, at: path)
    }

    /// Fetch a single ``Decodable`` value at the supplied keypath in the container.
    ///
    ///     let name: String = try req.query.get(at: "user", "name")
    public func get<D: Decodable>(_: D.Type = D.self, at path: any CodingKeyRepresentable...) throws -> D {
        try self.get(at: path)
    }

    /// Fetch a single ``Decodable`` value at the supplied keypath in this container.
    ///
    ///     let name = try req.query.get(String.self, at: ["user", "name"])
    public func get<D: Decodable>(_: D.Type = D.self, at path: [any CodingKeyRepresentable]) throws -> D {
        try self.get(D.self, path: path.map(\.codingKey))
    }

    // MARK: Private

    /// Execute a "get at coding key path" operation.
    private func get<D: Decodable>(_: D.Type = D.self, path: [any CodingKey]) throws -> D {
        try self.decode(
            ContainerGetPathExecutor<D>.self,
            using: ForwardingURLQueryDecoder(
                base: self.configuredDecoder(),
                info: ContainerGetPathExecutor<D>.userInfo(for: path)
            )
        ).result
    }

    /// Look up a ``URLQueryDecoder``.
    private func configuredDecoder() throws -> any URLQueryDecoder { try self.contentConfiguration.requireURLDecoder() }

    /// Look up a ``URLQueryEncoder``.
    private func configuredEncoder() throws -> any URLQueryEncoder { try self.contentConfiguration.requireURLEncoder() }
}

/// Injects coder userInfo into a ``URLQueryDecoder`` so we don't have to add passthroughs to ``URLQueryContainer``.
private struct ForwardingURLQueryDecoder: URLQueryDecoder {
    let base: any URLQueryDecoder, info: [CodingUserInfoKey: any Sendable]

    func decode<D: Decodable>(_: D.Type, from url: URI) throws -> D { try self.base.decode(D.self, from: url, userInfo: self.info) }
    func decode<D: Decodable>(_: D.Type, from url: URI, userInfo: [CodingUserInfoKey: any Sendable]) throws -> D {
        try self.base.decode(D.self, from: url, userInfo: userInfo.merging(self.info) { $1 })
    }
}
