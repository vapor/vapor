import HTTPTypes

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

public protocol ContentContainer {
    /// The type of data stored in the container.
    ///
    /// This is usually set according to the received data for incoming content.
    /// For outgoing content, the type is typically specified as part of encoding.
    var contentType: HTTPMediaType? { get }

    /// The configuration for encoding and decoding content.
    var contentConfiguration: ContentConfiguration { get }

    /// Use the provided ``ContentDecoder`` to read a value of type `D` from the container.
    func decode<D: Decodable>(_: D.Type, using decoder: any ContentDecoder) async throws -> D

    /// Use the provided ``ContentEncoder`` to write a value of type `E` to the container.
    mutating func encode(_ encodable: some Encodable, using encoder: any ContentEncoder) throws
}

extension ContentContainer {
    // MARK: - Decoding helpers

    /// Use the default decoder for the container's ``contentType`` to read a value of type `D`
    /// from the container.
    public func decode<D: Decodable>(_: D.Type) async throws -> D {
        return try await self.decode(D.self, using: self.configuredDecoder())
    }

    /// Use the default decoder for the container's ``contentType`` to read a value of type `C`
    /// from the container.
    ///
    /// - Note: The ``Content/defaultContentType-9sljl`` of `C` is ignored.
    public func decode<C: Content>(_: C.Type) async throws -> C {
        var content = try await self.decode(C.self, using: self.configuredDecoder())
        try content.afterDecode()
        return content
    }

    /// Use the default configured decoder for the ``contentType`` parameter to read a value
    /// of type `D` from the container.
    public func decode<D: Decodable>(_: D.Type, as contentType: HTTPMediaType) async throws -> D {
        try await self.decode(D.self, using: self.configuredDecoder(for: contentType))
    }

    /// Use the default configured decoder for the ``contentType`` parameter to read a value
    /// of type `C` from the container.
    ///
    /// This overload exists so that passing an explicit content type still runs
    /// ``Content/afterDecode()``. Without it a ``Content`` type binds to the `Decodable` overload
    /// above, which cannot know to call the hook, and the type is silently returned unprocessed.
    ///
    /// - Note: The ``Content/defaultContentType-9sljl`` of `C` is ignored.
    public func decode<C: Content>(_: C.Type, as contentType: HTTPMediaType) async throws -> C {
        var content = try await self.decode(C.self, using: self.configuredDecoder(for: contentType))
        try content.afterDecode()
        return content
    }

    /// Use the default decoder for the container's ``contentType`` to read and optionally validate
    /// a value of type `D` from the container.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `D` is decoded.
    ///
    /// - Parameters:
    ///   - decodable: The type to decode.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<D: Decodable & Validatable>(_ decodable: D.Type, validate: Bool) async throws -> D {
        if validate {
            return try await self.decode(D.self, using: self.configuredDecoder(), validate: true)
        }
        return try await self.decode(D.self)
    }

    /// Use the default decoder for the container's ``contentType`` to read and optionally validate
    /// a value of type `C` from the container.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `C` is decoded and before ``Content/afterDecode()`` is called.
    ///
    /// - Note: The ``Content/defaultContentType-9sljl`` of `C` is ignored.
    /// - Parameters:
    ///   - content: The content type to decode.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<C: Content & Validatable>(_ content: C.Type, validate: Bool) async throws -> C {
        if validate {
            return try await self.decode(C.self, using: self.configuredDecoder(), validate: true)
        }
        return try await self.decode(C.self)
    }

    /// Use the default configured decoder for the ``contentType`` parameter to read and optionally
    /// validate a value of type `D` from the container.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `D` is decoded.
    ///
    /// - Parameters:
    ///   - decodable: The type to decode.
    ///   - contentType: The media type whose configured decoder should be used.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<D: Decodable & Validatable>(_ decodable: D.Type, as contentType: HTTPMediaType, validate: Bool) async throws -> D {
        if validate {
            return try await self.decode(D.self, using: self.configuredDecoder(for: contentType), validate: true)
        }
        return try await self.decode(D.self, as: contentType)
    }

    /// Use the default configured decoder for the ``contentType`` parameter to read and optionally
    /// validate a value of type `C` from the container.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `C` is decoded and before ``Content/afterDecode()`` is called.
    ///
    /// - Note: The ``Content/defaultContentType-9sljl`` of `C` is ignored.
    /// - Parameters:
    ///   - content: The content type to decode.
    ///   - contentType: The media type whose configured decoder should be used.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<C: Content & Validatable>(_ content: C.Type, as contentType: HTTPMediaType, validate: Bool) async throws -> C {
        if validate {
            return try await self.decode(C.self, using: self.configuredDecoder(for: contentType), validate: true)
        }
        return try await self.decode(C.self, as: contentType)
    }

    /// Use the provided ``ContentDecoder`` to read and optionally validate a value of type `D` from
    /// the container.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `D` is decoded.
    ///
    /// - Parameters:
    ///   - decodable: The type to decode.
    ///   - decoder: The content decoder to use.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<D: Decodable & Validatable>(_ decodable: D.Type, using decoder: any ContentDecoder, validate: Bool) async throws -> D
    {
        if validate {
            return try await self.decode(ValidatingDecodeExecutor<D>.self, using: decoder).result
        }
        return try await self.decode(D.self, using: decoder)
    }

    /// Use the provided ``ContentDecoder`` to read and optionally validate a value of type `C` from
    /// the container.
    ///
    /// When `validate` is `true`, ``Validatable`` validations run in the same decoder pass before
    /// `C` is decoded and before ``Content/afterDecode()`` is called.
    ///
    /// - Parameters:
    ///   - content: The content type to decode.
    ///   - decoder: The content decoder to use.
    ///   - validate: Whether to run ``Validatable/validations(_:)`` before decoding.
    public func decode<C: Content & Validatable>(_ content: C.Type, using decoder: any ContentDecoder, validate: Bool) async throws -> C {
        var decoded: C
        if validate {
            decoded = try await self.decode(ValidatingDecodeExecutor<C>.self, using: decoder).result
        } else {
            decoded = try await self.decode(C.self, using: decoder)
        }
        try decoded.afterDecode()
        return decoded
    }

    // MARK: - Encoding helpers

    /// Serialize a ``Content`` object to the container as its default content type.
    public mutating func encode<C: Content>(_ content: C) throws {
        try self.encode(content, as: C.defaultContentType)
    }

    /// Serialize a ``Content`` object to the container as its default content type without copying it.
    public mutating func encode<C: Content>(_ content: inout C) throws {
        try self.encode(&content, as: C.defaultContentType)
    }

    /// Serialize a ``Content`` object to the container, specifying an explicit content type.
    public mutating func encode(_ content: some Content, as contentType: HTTPMediaType) throws {
        var content = content
        try self.encode(&content, as: contentType)
    }

    /// Serialize a ``Content`` object to the container without copying it, specifying an
    /// explicit content type.
    public mutating func encode(_ content: inout some Content, as contentType: HTTPMediaType) throws {
        try content.beforeEncode()
        try self.encode(content, using: self.configuredEncoder(for: contentType))
    }

    /// Serialize an ``Encodable`` value to the container as the given ``HTTPMediaType``.
    public mutating func encode(_ encodable: some Encodable, as contentType: HTTPMediaType) throws {
        try self.encode(encodable, using: self.configuredEncoder(for: contentType))
    }

    // MARK: - Key path helpers

    /// Fetch a single ``Decodable`` value at the supplied keypath in the container.
    ///
    ///     let name: String? = req.content[at: "user", "name"]
    public subscript<D: Decodable>(_: D.Type = D.self, at path: any CodingKeyRepresentable...) -> D? {
        get async {
            await self[D.self, at: path]
        }
    }

    /// Fetch a single ``Decodable`` value at the supplied keypath in the container.
    ///
    ///     let name: String? = req.content[at: ["user", "name"]]
    public subscript<D: Decodable>(_: D.Type = D.self, at path: [any CodingKeyRepresentable]) -> D? {
        get async {
            try? await self.get(D.self, at: path)
        }
    }

    /// Fetch a single ``Decodable`` value at the supplied keypath in the container.
    ///
    ///     let name: String = try req.content.get(at: "user", "name")
    public func get<D: Decodable>(_: D.Type = D.self, at path: any CodingKeyRepresentable...) async throws -> D {
        try await self.get(at: path)
    }

    /// Fetch a single ``Decodable`` value at the supplied keypath in this container.
    ///
    ///     let name = try req.content.get(String.self, at: ["user", "name"])
    public func get<D: Decodable>(_: D.Type = D.self, at path: [any CodingKeyRepresentable]) async throws -> D {
        try await self.get(D.self, path: path.map(\.codingKey))
    }

    // MARK: - Private

    /// Execute a "get at coding key path" operation.
    private func get<D: Decodable>(_: D.Type = D.self, path: [any CodingKey]) async throws -> D {
        try await self.decode(
            ContainerGetPathExecutor<D>.self,
            using: ForwardingContentDecoder(
                base: self.configuredDecoder(),
                info: ContainerGetPathExecutor<D>.userInfo(for: path)
            )
        ).result
    }

    /// Look up a ``ContentEncoder`` for the supplied ``HTTPMediaType``.
    private func configuredEncoder(for mediaType: HTTPMediaType) throws -> any ContentEncoder {
        try self.contentConfiguration.requireEncoder(for: mediaType)
    }

    /// Look up a ``ContentDecoder`` for the container's ``contentType``.
    private func configuredDecoder(for mediaType: HTTPMediaType? = nil) throws -> any ContentDecoder {
        guard let contentType = mediaType ?? self.contentType else {
            throw Abort(.unsupportedMediaType, reason: "Can't decode data without a content type")
        }
        return try self.contentConfiguration.requireDecoder(for: contentType)
    }
}

/// Injects coder userInfo into a ``ContentDecoder`` so we don't have to add passthroughs to ``ContentContainer``.
private struct ForwardingContentDecoder: ContentDecoder {
    let base: any ContentDecoder, info: [CodingUserInfoKey: any Sendable]

    func decode<D>(_ decodable: D.Type, from body: Data, headers: HTTPFields, userInfo: [CodingUserInfoKey: any Sendable]) throws -> D
    where D: Decodable {
        try self.base.decode(D.self, from: body, headers: headers, userInfo: userInfo.merging(self.info) { $1 })
    }
}
