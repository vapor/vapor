#if Compression
import Algorithms
import HTTPTypes
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

extension Application {
    /// Creates response compression middleware using the current ``serverConfiguration`` settings.
    ///
    /// Configure the settings before creating the middleware, then register it explicitly:
    ///
    ///     app.middleware.use(app.makeResponseCompressionMiddleware(), at: .beginning)
    ///
    /// Placing it before error middleware allows it to compress error responses as well.
    public func makeResponseCompressionMiddleware() -> ResponseCompressionMiddleware {
        ResponseCompressionMiddleware(configuration: self.serverConfiguration.responseCompression)
    }
}

/// Compresses response bodies using gzip or deflate when accepted by the client.
///
/// Register this middleware to enable compression. The default policy compresses known compressible
/// content types. Place it before error middleware to compress error responses.
/// Use ``Application/makeResponseCompressionMiddleware()`` to apply the application's server settings.
/// Response compression is only enabled for routes whose middleware chain contains this middleware.
/// To leave some routes uncompressed, register this middleware on a route group instead of the application.
/// If the client excludes both supported encodings and the uncompressed representation, the
/// middleware returns `406 Not Acceptable` before invoking the handler. Scope the middleware to
/// routes served with these encodings. Known bodies smaller than 256 bytes default to identity
/// when the client accepts it.
public struct ResponseCompressionMiddleware: Middleware {
    private let configuration: ServerConfiguration.ResponseCompressionConfiguration

    /// Creates middleware with a copy of the supplied compression settings.
    /// - Parameter configuration: Response compression settings. Defaults to known compressible types.
    public init(configuration: ServerConfiguration.ResponseCompressionConfiguration = .init()) {
        self.configuration = configuration
    }

    public func respond(to request: Request, chainingTo next: any Responder) async throws -> Response {
        // Negotiate before a handler can make changes the client might retry after a 406.
        let negotiation = Self.negotiate(request.headers[.acceptEncoding])
        guard negotiation != .notAcceptable else {
            return Response(status: .notAcceptable, headers: [.vary: "Accept-Encoding"])
        }

        var response = try await next.respond(to: request)
        let policy = self.configuration
        guard response.status.kind != .informational,
            response.status != .noContent, response.status != .resetContent,
            response.status == .notModified || response.body.count != 0,
            response.headers[.contentEncoding] == nil,
            policy.mediaTypes.contains(response.headers.contentType)
        else { return response }

        // Cache entries for both the encoded and identity variants depend on Accept-Encoding.
        let vary =
            response.headers[.vary]?.split(separator: ",").map {
                $0.trimming(while: { $0 == " " || $0 == "\t" }).lowercased()
            } ?? []
        if !vary.contains("*") && !vary.contains("accept-encoding") {
            response.headers.append(.init(name: .vary, value: "Accept-Encoding"))
        }
        // Range responses share the cache key, but their offsets describe the original bytes.
        guard response.status != .partialContent, response.headers[.contentRange] == nil else { return response }

        guard case .compress(let coding, let allowsIdentity) = negotiation else { return response }
        // For a 304 the length describes the corresponding 200, not its empty body.
        let length = response.status == .notModified ? response.headers[.contentLength].flatMap(Int.init) : response.body.count
        if allowsIdentity, let length, length < policy.minimumBodySize { return response }

        // The encoded bytes have different offsets and cannot share a strong validator.
        response.headers[.acceptRanges] = nil
        if let etag = response.headers[.eTag] {
            let weak = HTTPFields.weakETag(etag)
            response.headers[.eTag] = weak
            // An exact comparison in the handler misses the weak tag issued by this middleware.
            // Only revalidate reads, leaving write preconditions to the handler.
            if response.status == .ok, request.method == .get || request.method == .head,
                request.headers[.ifNoneMatch] == weak
            {
                response.status = .notModified
                response.body = .empty
            }
        }
        // A 304 carries the selected validator and Vary, but has no content to encode.
        if response.status == .notModified {
            response.headers[.contentLength] = nil
            return response
        }
        response.headers[.contentEncoding] = coding.rawValue
        // HEAD describes the encoded GET. Omit its unknown length without running the producer.
        if request.method == .head {
            response.body = .empty
            response.headers[.contentLength] = nil
            return response
        }

        let original = response.body
        if case .stream(let stream) = original.storage, stream.state.collected == nil {
            let capacity = policy.initialByteBufferCapacity
            response.body = .init(stream: { writer in
                let codec = try HTTPBodyCodec(coding: coding, compressing: true, capacity: capacity)
                let compressor = CompressingBodyWriter(codec: codec, downstream: writer, flushOnWrite: policy.flushOnWrite)
                try stream.state.beginConsuming()
                try await stream.callback(compressor)
                if let count = stream.count, count != codec.totalInput {
                    throw ResponseBodyLengthMismatch(declared: count, written: codec.totalInput)
                }
                try await compressor.finish()
            })
        } else {
            let capacity = min(original.count ?? policy.initialByteBufferCapacity, policy.initialByteBufferCapacity)
            let codec = try HTTPBodyCodec(coding: coding, compressing: true, capacity: capacity)
            var compressed = Data()
            try await original.withStreamingBytes { bytes in
                var offset = 0
                repeat {
                    let result = try codec.process(bytes.extracting(offset...), flush: .finish)
                    offset += result.consumed
                    compressed.append(result.output)
                } while !codec.complete
            }
            response.body = .init(data: compressed)
        }
        return response
    }

    enum NegotiationResult: Equatable, Sendable {
        case compress(HTTPBodyCodec.Coding, allowsIdentity: Bool = true)
        case identity
        case notAcceptable
    }

    /// Explicit exclusions override wildcard preferences; gzip wins equal weights.
    /// Invalid weights reject that coding. Conflicting duplicates use the lowest weight so that
    /// an explicit exclusion cannot be undone by another entry or field line.
    static func negotiate(_ header: String?) -> NegotiationResult {
        guard let header else { return .identity }
        // Only retain the four entries that affect selection, regardless of the number of unknown codings.
        var weights: [String: Int] = [:]
        for item in header.split(separator: ",") {
            let parts = item.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            let name = parts[0].trimming(while: { $0 == " " || $0 == "\t" }).lowercased()
            guard name == "gzip" || name == "deflate" || name == "identity" || name == "*" else { continue }
            let weight: Int
            if parts.count == 1 {
                weight = 1000
            } else {
                let parameter = parts[1].trimming(while: { $0 == " " || $0 == "\t" })
                weight = parameter.prefix(2).lowercased() == "q=" ? Self.qualityValue(parameter.dropFirst(2)) ?? 0 : 0
            }
            weights[name] = min(weights[name] ?? weight, weight)
        }
        let gzip = weights["gzip"] ?? weights["*"] ?? 0
        let deflate = weights["deflate"] ?? weights["*"] ?? 0
        let best = max(gzip, deflate)
        let acceptsIdentity = weights["identity"].map { $0 > 0 } ?? (weights["*"] != 0)
        if best > 0, best >= (weights["identity"] ?? 0) {
            return .compress(gzip >= deflate ? .gzip : .deflate, allowsIdentity: acceptsIdentity)
        }
        return acceptsIdentity ? .identity : .notAcceptable
    }

    /// RFC 9110 section 12.4.2: an ASCII 0 or 1, optionally followed by a decimal point and
    /// at most three digits. Values beginning with 1 may only have zero fractional digits.
    /// Integer thousandths avoid accepting floating-point extensions such as signs or exponents.
    private static func qualityValue(_ value: Substring) -> Int? {
        let bytes = value.utf8
        guard (1...5).contains(bytes.count), let first = bytes.first, first == 48 || first == 49 else { return nil }
        if bytes.count == 1 { return first == 49 ? 1000 : 0 }
        guard bytes.dropFirst().first == 46 else { return nil }
        var quality = first == 49 ? 1000 : 0
        var place = 100
        for digit in bytes.dropFirst(2) {
            guard (48...57).contains(digit), first == 48 || digit == 48 else { return nil }
            quality += Int(digit - 48) * place
            place /= 10
        }
        return quality
    }
}

/// A borrowed writer wrapping the transport writer; never captures it in an escaping closure.
private struct CompressingBodyWriter: HTTPBodyWriter, ~Escapable {
    let codec: HTTPBodyCodec
    let downstream: any HTTPBodyWriter & ~Escapable
    let flush: HTTPBodyCodec.Flush

    @_lifetime(copy downstream)
    init(codec: HTTPBodyCodec, downstream: borrowing any HTTPBodyWriter & ~Escapable, flushOnWrite: Bool) {
        self.codec = codec
        self.downstream = copy downstream
        self.flush = flushOnWrite ? .sync : .none
    }

    func write(_ bytes: Span<UInt8>) async throws {
        guard !bytes.isEmpty else { return }
        var offset = 0
        var full: Bool
        repeat {
            let result = try self.codec.process(bytes.extracting(offset...), flush: self.flush)
            offset += result.consumed
            full = result.output.count == self.codec.capacity
            if !result.output.isEmpty { try await self.downstream.write(result.output.span) }
        } while offset < bytes.count || full
    }

    func finish() async throws {
        while !self.codec.complete {
            let result = try self.codec.process(Span(), flush: .finish)
            if !result.output.isEmpty { try await self.downstream.write(result.output.span) }
        }
    }
}

#endif
