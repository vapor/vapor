#if Compression
import RoutingKit
@testable import Vapor
import VaporTesting
import HTTPTypes
import AsyncHTTPClient
import NIOCore
import NIOHTTPCompression
import NIOSSL
import Foundation
import Testing

@Suite("HTTP Compression Tests", .timeLimit(.minutes(1)))
struct HTTPCompressionTests {
    private static let payload = String(repeating: "Hello, compressed world! ", count: 128)
    private static let gzip = Data(
        base64Encoded: "H4sIAAAAAAAC/+3JsREAIAgAsVWwdxD2EDo8PChc3yUsP23UI3LKyn3Ku93kZoUNUYIgCIIgCIIgiL/xAAxnObaADAAA")!
    private static let deflate = Data(base64Encoded: "eJztybERACAIALFVsHcQ9hA6PDwoXN8lLD9t1CNyysp9yrvd5GaFDVGCIAiCIAiCIIi/8QAKUX89")!

    private func withServer(
        http2: Bool = false,
        decompressRequests: Bool = true,
        compressResponses: Bool = true,
        decodeResponses: Bool = true,
        configure: (Application) throws -> Void,
        test: (any TestClient) async throws -> Void
    ) async throws {
        try await withApp { app in
            var clientConfiguration = HTTPClient.Configuration()
            clientConfiguration.decompression = decodeResponses ? .enabled(limit: .none) : .disabled
            var options = LiveClientOptions(configuration: clientConfiguration)
            if http2 {
                let credentials = try TestCredentials.localhost()
                app.serverConfiguration.tlsConfiguration = .pemFile(
                    certificateChainPath: credentials.certificatePath,
                    privateKeyPath: credentials.privateKeyPath)
                app.serverConfiguration.httpVersions = [.http2(config: .defaults)]
                var tls = NIOSSL.TLSConfiguration.makeClientConfiguration()
                tls.trustRoots = .certificates([credentials.nioCertificate])
                options.tls = tls
            }
            try configure(app)
            if compressResponses {
                app.middleware.use(app.makeResponseCompressionMiddleware(), at: .beginning)
            }
            if decompressRequests {
                app.middleware.use(app.makeRequestDecompressionMiddleware())
            }
            try await app.testing(.running, options: .live(clientOptions: options), test)
        }
    }

    // Replaces the HTTP/1 and HTTP/2 request tests, with both supported encodings and policies.
    @Test("Request decompression over HTTP/1 and HTTP/2", arguments: [false, true], [false, true])
    func requestDecompression(http2: Bool, enabled: Bool) async throws {
        try await self.withServer(http2: http2, decompressRequests: enabled) { app in
            app.serverConfiguration.requestDecompression = .init(limit: .size(Self.payload.utf8.count))
            app.post("echo") { request async throws in
                let body = try await request.body.collect()
                var headers = HTTPFields()
                headers[HTTPField.Name("echo-encoding")!] = request.headers[.contentEncoding]
                headers[HTTPField.Name("echo-length")!] = request.headers[.contentLength]
                return Response(headers: headers, body: .init(data: body ?? Data()))
            }
        } test: { client in
            for (encoding, data) in [("gzip", Self.gzip), ("deflate", Self.deflate), ("br", Self.gzip), (nil, Self.gzip)]
                as [(String?, Data)]
            {
                let response = try await client.post("/echo") {
                    $0.headers[.contentEncoding] = encoding
                    $0.body = .init(data: data)
                }
                let decoded = enabled && (encoding == "gzip" || encoding == "deflate")
                #expect(response.status == .ok)
                try #expect(await response.body.data() == (decoded ? Data(Self.payload.utf8) : data))
                #expect(response.headers[HTTPField.Name("echo-encoding")!] == (decoded ? nil : encoding))
                #expect(response.headers[HTTPField.Name("echo-length")!] == (decoded ? nil : String(data.count)))
            }
        }
    }

    // Replaces the HTTP/1 and HTTP/2 response tests. Automatic client decoding independently
    // validates the bytes produced by Vapor; a second client checks the actual representation.
    @Test("Response compression over HTTP/1 and HTTP/2", arguments: [false, true], [false, true])
    func responseCompression(http2: Bool, enabled: Bool) async throws {
        for decode in [false, true] {
            try await self.withServer(http2: http2, compressResponses: enabled, decodeResponses: decode) { app in
                app.get("body") { _ in Self.payload }
            } test: { client in
                for encoding in ["gzip", "deflate", "identity"] {
                    let response = try await client.get("/body") { $0.headers[.acceptEncoding] = encoding }
                    let encoded = enabled && !decode && encoding != "identity"
                    #expect(response.headers[.contentEncoding] == (encoded ? encoding : nil))
                    if encoded {
                        let bytes = try #require(try await response.body.data())
                        #expect(!bytes.isEmpty && bytes.count < Self.payload.utf8.count)
                    } else {
                        try #expect(await response.body.requireString() == Self.payload)
                    }
                }
            }
        }
    }

    @Test("Large request decompression", .bug("https://github.com/vapor/vapor/issues/2766"))
    func largeRequestDecompression() async throws {
        let data = Data(
            base64Encoded:
                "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"
        )!
        try await self.withServer { app in
            app.serverConfiguration.requestDecompression = .init(limit: .size(200_000))
            app.on(.post, "json", maxBodySize: "200kb") { request async throws in
                struct Nothing: Codable {}
                _ = try await request.content.decode(Nothing.self)
                return HTTPResponse.Status.ok
            }
        } test: { client in
            let response = try await client.post("/json") {
                $0.headers[.contentEncoding] = "gzip"
                $0.headers[.contentType] = "application/json"
                $0.body = .init(data: data)
            }
            #expect(response.status == .ok)
        }
    }

    @Test("Decompression limit includes streamed output", arguments: [false, true])
    func decompressionLimit(streamed: Bool) async throws {
        let small = Data(base64Encoded: "H4sIAAAAAAAAE/NIzcnJ11Eozy/KSVEEAObG5usNAAAA")!
        let big = Data(base64Encoded: "H4sIAAAAAAAAE/NIzcnJ11HILU3OgBBJmenpqUUK5flFOSkKJRmJeQpJqWn5RamKAICcGhUqAAAA")!
        try await self.withServer { app in
            app.serverConfiguration.requestDecompression = .init(limit: .size(13))
            app.post("echo") { request async throws -> String in
                if streamed {
                    var result = Data()
                    try await request.body.forEachChunk { result.append($0.withUnsafeBufferPointer { unsafe Data(buffer: $0) }) }
                    return String(decoding: result, as: UTF8.self)
                }
                return try await request.body.string() ?? ""
            }
        } test: { client in
            let accepted = try await client.post("/echo") {
                $0.headers[.contentEncoding] = "gzip"
                $0.body = .init(data: small)
            }
            try #expect(await accepted.body.requireString() == "Hello, world!")
            let rejected = try await client.post("/echo") {
                $0.headers[.contentEncoding] = "gzip"
                $0.body = .init(data: big)
            }
            // Middleware can now return a useful response instead of closing the connection.
            #expect(rejected.status == .contentTooLarge)
        }
    }

    @Test("One compressed chunk expands across three full output buffers")
    func multipleOutputBuffers() async throws {
        // A single gzip member containing 16 KiB each of a, b and c.
        let gzip = Data(
            base64Encoded:
                "H4sIAAAAAAAA/+3BMQEAAAwCoKxu/TsYwwdIAAAAAAAAAAAAAAAAAAAAgLUDAAAAAAAAAAAAAAAAAAAA5h4AAAAAAAAAAAAAAAAAAACYK6UZ5bAAwAAA")!
        let expected = Data(["a", "b", "c"].map { String(repeating: $0, count: 16_384) }.joined().utf8)
        let stream = try RequestBodyStream(decompressing: .init(collected: gzip), coding: .gzip, limit: .size(expected.count))
        try #expect(await stream.collect(max: expected.count) == expected)

        let limited = try RequestBodyStream(decompressing: .init(collected: gzip), coding: .gzip, limit: .size(expected.count - 1))
        await #expect {
            try await limited.collect(max: expected.count)
        } throws: { error in
            (error as? Abort)?.status == .contentTooLarge
        }
        #expect(limited.bytesConsumed == 2 * 16_384)
    }

    @Test("Chunked compressed input and streamed compressed output", arguments: [false, true])
    func streaming(http2: Bool) async throws {
        try await self.withServer(http2: http2) { app in
            app.serverConfiguration.requestDecompression = .init(limit: .size(Self.payload.utf8.count))
            app.serverConfiguration.responseCompression = .init(mediaTypes: .excluding(.incompressible))
            app.post("echo") { request async throws in
                // Finish the upload before returning the response head: the live test client's
                // request producer is scoped to receiving that head, rather than the response body.
                var chunks: [Data] = []
                try await request.body.forEachChunk { bytes in
                    chunks.append(bytes.withUnsafeBufferPointer { unsafe Data(buffer: $0) })
                }
                let decodedChunks = chunks
                return Response(
                    body: .init(stream: { writer in
                        for chunk in decodedChunks { try await writer.write(chunk.span) }
                    }))
            }
        } test: { client in
            for encoding in ["gzip", "deflate"] {
                let response = try await client.post("/echo") {
                    $0.headers[.contentEncoding] = "gzip"
                    $0.headers[.acceptEncoding] = encoding
                    $0.body = .init(stream: { writer in
                        for byte in Self.gzip { try await writer.write([byte]) }
                    })
                }
                #expect(response.status == .ok)
                try #expect(await response.body.requireString() == Self.payload)
            }
        }
    }

    @Test("Buffering streamed writes compresses small chunks together", arguments: ["gzip", "deflate"])
    func bufferedWrites(encoding: String) async throws {
        try await self.withServer(compressResponses: false) { app in
            for flush in [true, false] {
                let middleware = ResponseCompressionMiddleware(
                    configuration: .init(initialByteBufferCapacity: 64, flushOnWrite: flush))
                app.grouped(middleware).get(flush ? "flushed" : "buffered") { _ in
                    Response(
                        headers: [.contentType: "text/plain"],
                        body: try .init(
                            stream: { writer in
                                for _ in 0..<128 {
                                    try await writer.write("Hello, compressed world! ")
                                }
                            }, count: Self.payload.utf8.count))
                }
            }
        } test: { client in
            let response = try await client.get("/buffered") { $0.headers[.acceptEncoding] = encoding }
            try #expect(await response.body.requireString() == Self.payload)

            var raw = HTTPClient.Configuration()
            raw.decompression = .disabled
            try await client.withOptions(.init(configuration: raw)) { client in
                let flushed = try await client.get("/flushed") { $0.headers[.acceptEncoding] = encoding }
                let buffered = try await client.get("/buffered") { $0.headers[.acceptEncoding] = encoding }
                #expect(flushed.headers[.contentEncoding] == encoding)
                #expect(buffered.headers[.contentEncoding] == encoding)
                let flushedSize = try #require(try await flushed.body.data()).count
                let bufferedSize = try #require(try await buffered.body.data()).count
                #expect(bufferedSize < flushedSize)
            }
        }
    }

    enum BodyLimitCase: CaseIterable {
        case declaredLength
        case collectedBytes
        case decompressionRatio
    }

    @Test("Body limit errors reach the client over HTTP/1 and HTTP/2", arguments: [false, true], BodyLimitCase.allCases)
    func bodyLimitResponses(http2: Bool, limit: BodyLimitCase) async throws {
        try await self.withServer(http2: http2) { app in
            // A compressed request loses its declared length on decoding. Isolate the collection
            // and expansion checks so one cannot accidentally satisfy the other's assertion.
            if limit == .collectedBytes {
                app.serverConfiguration.requestDecompression = .init(limit: .none)
            }
            app.on(.post, "limit", maxBodySize: limit == .decompressionRatio ? "8kb" : "1kb") { request async throws in
                _ = try await request.body.collect()
                return HTTPResponse.Status.ok
            }
        } test: { client in
            let response = try await client.post("/limit") {
                if limit == .declaredLength {
                    $0.body = .init(data: Data(repeating: 1, count: 2048))
                } else {
                    $0.headers[.contentEncoding] = "gzip"
                    $0.body = .init(data: Self.gzip)
                }
            }
            #expect(response.status == .contentTooLarge)
            #expect(response.headers[.connection] == (http2 ? nil : "close"))
            _ = try await response.body.data()
        }
    }

    // Control read boundaries without relying on how the socket splits or coalesces writes.
    private final class ChunkedInput: RequestBodyReader {
        let data: Data
        let chunkSize: Int
        var offset = 0

        init(_ data: Data, chunkSize: Int) {
            self.data = data
            self.chunkSize = chunkSize
        }

        func read<R>(_ body: (Span<UInt8>, Bool) async throws -> R) async throws -> R {
            let start = self.offset
            self.offset = min(start + self.chunkSize, self.data.count)
            return try await body(self.data.span.extracting(start..<self.offset), start == self.data.count)
        }
    }

    // Alternate runs of zeros and deterministic pseudo-random bytes.
    private static func mixedPayload(zeros: Int, random: Int, repetitions: Int = 1) throws -> (payload: Data, compressed: Data) {
        var payload = Data()
        var seed: UInt32 = 42
        for _ in 0..<repetitions {
            payload.append(Data(count: zeros))
            for _ in 0..<random {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                payload.append(UInt8(truncatingIfNeeded: seed >> 24))
            }
        }
        let codec = try HTTPBodyCodec(coding: .gzip, compressing: true)
        var data = Data()
        while !codec.complete {
            let step = try codec.process(payload.span.extracting(codec.totalInput...), flush: .finish)
            data.append(step.output)
        }
        return (payload, data)
    }

    @Test("The 64 KiB ratio window applies regardless of transport chunk size")
    func readAheadCutoff() async throws {
        let (_, compressed) = try Self.mixedPayload(zeros: 2 * 1024 * 1024, random: 2 * 1024 * 1024)
        for chunkSize in [2048, 64 * 1024, 96 * 1024, compressed.count] {
            let decoder = try HTTPBodyDecompressor(
                source: ChunkedInput(compressed, chunkSize: chunkSize), coding: .gzip, limit: .ratio(25))
            await #expect {
                while try await decoder.read() != nil {}
            } throws: { error in
                (error as? Abort)?.status == .contentTooLarge
            }
        }
    }

    @Test("Read-ahead storage reuses the space occupied by consumed input")
    func readAheadStorage() async throws {
        // Just over 25:1, so the decoder needs more input on successive reads until EOF.
        let (payload, compressed) = try Self.mixedPayload(zeros: 16_384, random: 560, repetitions: 640)
        try #require(payload.count > compressed.count * 25)
        let input = ChunkedInput(compressed, chunkSize: 2048)
        let decoder = try HTTPBodyDecompressor(source: input, coding: .gzip, limit: .ratio(25))
        var peakCapacity = 0
        await #expect {
            while try await decoder.read() != nil {
                peakCapacity = max(peakCapacity, decoder.remainingInput.capacity)
            }
        } throws: { error in
            (error as? Abort)?.status == .contentTooLarge
        }
        #expect(input.offset == compressed.count)
        // Allow for compaction at half full, an extra transport read and power-of-two allocation.
        #expect(peakCapacity <= 256 * 1024)
    }

    @Test("A highly compressible prefix can be followed by incompressible bytes", arguments: [false, true])
    func mixedRatio(streamed: Bool) async throws {
        let (payload, compressed) = try Self.mixedPayload(zeros: 256 * 1024, random: 256 * 1024)
        #expect(compressed.count > payload.count / 3)
        try await self.withServer { app in
            app.on(.post, "mixed", maxBodySize: "1mb") { request async throws in
                let body = try await request.body.collect()
                return Response(body: .init(data: body ?? Data()))
            }
        } test: { client in
            let response = try await client.post("/mixed") {
                $0.headers[.contentEncoding] = "gzip"
                $0.headers[.acceptEncoding] = "identity"
                if streamed {
                    $0.body = .init(stream: { writer in
                        for start in stride(from: 0, to: compressed.count, by: 2048) {
                            try await writer.write(compressed.span.extracting(start..<min(start + 2048, compressed.count)))
                        }
                    })
                } else {
                    $0.body = .init(data: compressed)
                }
            }
            try #require(response.status == .ok)
            try #expect(await response.body.data() == payload)
        }
    }

    @Test("Decompression ratio policy", arguments: [1, 100])
    func ratioLimit(ratio: Int) async throws {
        try await self.withServer { app in
            app.serverConfiguration.requestDecompression = .init(limit: .ratio(ratio))
            app.post("body") { request async throws in try await request.body.string() ?? "" }
        } test: { client in
            let response = try await client.post("/body") {
                $0.headers[.contentEncoding] = "gzip"
                $0.body = .init(data: Self.gzip)
            }
            #expect(response.status == (ratio == 1 ? .contentTooLarge : .ok))
        }
    }

    @Test("HEAD describes the negotiated GET without running the body", arguments: [false, true])
    func headMetadata(http2: Bool) async throws {
        try await self.withServer(http2: http2, decodeResponses: false) { app in
            app.get("stream") { request in
                Response(
                    headers: [.contentType: "text/plain", .eTag: "\"original\""],
                    body: try .init(
                        stream: { writer in
                            #expect(request.method == .get)
                            try await writer.write(Self.payload)
                        }, count: Self.payload.utf8.count))
            }
        } test: { client in
            for encoding in ["gzip", "deflate", "identity"] {
                let headers: HTTPFields = [.acceptEncoding: encoding]
                let get = try await client.send(.init(method: .get, url: "/stream", headers: headers))
                _ = try await get.body.data()
                let head = try await client.send(.init(method: .head, url: "/stream", headers: headers))
                #expect(head.status == .ok)
                #expect(head.headers[.contentEncoding] == get.headers[.contentEncoding])
                #expect(head.headers[.eTag] == get.headers[.eTag])
                #expect(head.headers[.vary] == get.headers[.vary])
                #expect(head.headers[.contentLength] == get.headers[.contentLength])
                try #expect(await head.body.data()?.isEmpty != false)
            }
        }
    }

    @Test("Compressed files revalidate with the ETag sent to the client", arguments: [false, true])
    func revalidateFile(advanced: Bool) async throws {
        try await self.withServer(decodeResponses: false) { app in
            app.serverConfiguration.responseCompression.minimumBodySize = 0
            let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Utilities")
            app.middleware.use(app.makeFileMiddleware(publicDirectory: directory.path, advancedETagComparison: advanced))
        } test: { client in
            for encoding in ["gzip", "identity"] {
                let first = try await client.get("/foo.txt", headers: [.acceptEncoding: encoding])
                #expect(first.status == .ok)
                #expect(first.headers[.contentEncoding] == (encoding == "gzip" ? "gzip" : nil))
                #expect(first.headers[.acceptRanges] == (encoding == "gzip" ? nil : "bytes"))
                let tag = try #require(first.headers[.eTag])
                if encoding == "gzip" {
                    #expect(tag.hasPrefix("W/\"") && tag.hasSuffix("\""))
                }
                _ = try await first.body.data()
                let cached = try await client.get("/foo.txt", headers: [.acceptEncoding: encoding, .ifNoneMatch: tag])
                #expect(cached.status == .notModified)
                #expect(cached.headers[.eTag] == tag)
                #expect(cached.headers[.vary] == "Accept-Encoding")
                if let length = cached.headers[.contentLength] {
                    #expect(length == first.headers[.contentLength])
                }
                try #expect(await cached.body.data()?.isEmpty != false)
            }
        }
    }

    @Test("Reject unacceptable encodings before a POST handler can run")
    func rejectBeforeHandler() async throws {
        let request = Request(method: .post, headers: [.acceptEncoding: "br, identity;q=0"])
        let response = try await ResponseCompressionMiddleware().respond(
            to: request,
            chainingTo: BasicResponder { _ in
                Issue.record("The rejected request reached the handler")
                return Response(status: .created)
            })
        #expect(response.status == .notAcceptable)
        #expect(response.headers[.vary] == "Accept-Encoding")
    }

    @Test("Small responses prefer identity only when it is acceptable")
    func minimumSize() async throws {
        let middleware = ResponseCompressionMiddleware()
        for (size, encoding, expected) in [
            (2, "gzip", nil), (255, "gzip", nil), (256, "gzip", "gzip"),
            (2, "gzip, identity;q=0", "gzip"), (2, "deflate, *;q=0", "deflate"),
        ] as [(Int, String, String?)] {
            let response = try await middleware.respond(
                to: Request(headers: [.acceptEncoding: encoding]),
                chainingTo: BasicResponder { _ in
                    let json = "{}" + String(repeating: " ", count: size - 2)
                    return Response(headers: [.contentType: "application/json"], body: .init(string: json))
                })
            #expect(response.headers[.contentEncoding] == expected)
            #expect(response.headers[.vary] == "Accept-Encoding")
            if expected == nil { #expect(response.body.count == size) }
        }
    }

    @Test("A weak validator from compression revalidates a handler's strong tag only on reads")
    func revalidateStrongTag() async throws {
        let middleware = ResponseCompressionMiddleware()
        let handler = BasicResponder { request in
            let tag = "\"original\""
            let headers: HTTPFields = [.eTag: tag, .contentType: "text/plain"]
            if request.headers[.ifNoneMatch] == tag {
                return Response(status: .notModified, headers: headers)
            }
            return Response(headers: headers, body: .init(string: Self.payload))
        }
        let first = try await middleware.respond(to: Request(headers: [.acceptEncoding: "gzip"]), chainingTo: handler)
        let weak = try #require(first.headers[.eTag])
        #expect(weak == "W/\"original\"")
        for method in [HTTPRequest.Method.get, .head, .post] {
            let request = Request(method: method, headers: [.acceptEncoding: "gzip", .ifNoneMatch: weak])
            let response = try await middleware.respond(to: request, chainingTo: handler)
            #expect(response.status == (method == .post ? .ok : .notModified))
            #expect(response.headers[.eTag] == weak)
            if method != .post {
                #expect(response.headers[.contentLength] == nil)
                #expect(response.body.count == 0)
            }
        }
    }

    @Test("Response metadata and bodies excluded from compression")
    func responseMetadata() async throws {
        try await self.withServer { app in
            app.serverConfiguration.responseCompression = .init(mediaTypes: .excluding(.incompressible))
            app.serverConfiguration.responseCompression.minimumBodySize = 0
            app.get("metadata") { _ in
                Response(headers: [.vary: "Origin", .eTag: "\"identity\""], body: .init(string: Self.payload))
            }
            app.get("encoded") { _ in
                Response(headers: [.contentEncoding: "gzip"], body: .init(data: Self.gzip))
            }
            app.get("range") { _ in
                Response(status: .partialContent, headers: [.contentRange: "bytes 0-4/10"], body: "hello")
            }
            app.get("empty") { _ in Response() }
            app.get("head") { _ in
                Response(body: .init(stream: { _ in Issue.record("HEAD must not invoke the body") }))
            }
            app.get("error") { _ -> Response in throw Abort(.badRequest, reason: "Example error") }
        } test: { client in
            var raw = HTTPClient.Configuration()
            raw.decompression = .disabled
            try await client.withOptions(.init(configuration: raw)) { client in
                let response = try await client.get("/metadata") { $0.headers[.acceptEncoding] = "gzip" }
                #expect(response.headers[.contentEncoding] == "gzip")
                #expect(response.headers[.eTag] == "W/\"identity\"")
                #expect(response.headers[.vary] == "Origin, Accept-Encoding")
                let identity = try await client.get("/metadata") { $0.headers[.acceptEncoding] = "identity" }
                #expect(identity.headers[.vary] == "Origin, Accept-Encoding")
                #expect(identity.headers[.eTag] == "\"identity\"")
                let encoded = try await client.get("/encoded") { $0.headers[.acceptEncoding] = "gzip" }
                try #expect(await encoded.body.data() == Self.gzip)
                for path in ["/range", "/empty"] {
                    let response = try await client.get(URI(string: path)) { $0.headers[.acceptEncoding] = "gzip" }
                    #expect(response.headers[.contentEncoding] == nil)
                }
                let head = try await client.send(.init(method: .head, url: "/head", headers: [.acceptEncoding: "gzip"]))
                #expect(head.status == .ok)
                let error = try await client.get("/error") { $0.headers[.acceptEncoding] = "gzip" }
                #expect(error.status == .badRequest)
                #expect(error.headers[.contentEncoding] == "gzip")
            }
        }
    }

    @Test("Compressed stream preserves producer failures and length checks", arguments: [false, true])
    func failedResponseStream(wrongLength: Bool) async throws {
        try await self.withServer { app in
            app.serverConfiguration.responseCompression = .init(mediaTypes: .excluding(.incompressible))
            app.get("stream") { _ in
                Response(
                    body: try .init(
                        stream: { writer in
                            try await writer.write("partial")
                            if !wrongLength { throw Abort(.internalServerError) }
                        }, count: wrongLength ? 1024 : nil))
            }
        } test: { client in
            await #expect(throws: (any Error).self) {
                let response = try await client.get("/stream") { $0.headers[.acceptEncoding] = "gzip" }
                _ = try await response.body.data()
            }
        }
    }

    @Test("Invalid compressed bodies return bad request")
    func invalidRequestBodies() async throws {
        try await self.withServer { app in
            app.serverConfiguration.requestDecompression = .init(limit: .none)
            app.post("body") { request async throws in try await request.body.string() ?? "" }
        } test: { client in
            for data in [Data(Self.gzip.dropLast()), Self.gzip + Data([0]), Data("invalid".utf8)] {
                let response = try await client.post("/body") {
                    $0.headers[.contentEncoding] = "gzip"
                    $0.body = .init(data: data)
                }
                #expect(response.status == .badRequest)
            }
        }
    }

    @Test("Encoding negotiation over HTTP/1 and HTTP/2", arguments: [false, true])
    func negotiation(http2: Bool) async throws {
        try await self.withServer(http2: http2, decodeResponses: false) { app in
            app.get("negotiate") { _ in
                Response(headers: [.contentType: "text/plain", .eTag: "\"original\"", .vary: "Origin"], body: .init(string: Self.payload))
            }
        } test: { client in
            let cases: [([String], String?, HTTPResponse.Status)] = [
                ([], nil, .ok), ([""], nil, .ok), (["gzip"], "gzip", .ok),
                (["deflate;q=0.8, gzip;q=0.5"], "deflate", .ok),
                (["gzip;q=0.2", "deflate;q=0.8"], "deflate", .ok),
                (["gzip;q=0", "gzip;q=1"], nil, .ok),
                (["gzip;q=1", "gzip;q=0"], nil, .ok),
                (["gzip;q=1e0"], nil, .ok), (["gzip;"], nil, .ok),
                (["gzip;q=0", "*;q=1"], "deflate", .ok),
                (["gzip;q=0.5, identity;q=1"], nil, .ok),
                (["identity;q=0, gzip"], "gzip", .ok),
                (["*;q=0"], nil, .notAcceptable),
                (["br, identity;q=0"], nil, .notAcceptable),
                (["gzip;q=0", "deflate;q=0", "identity;q=0"], nil, .notAcceptable),
            ]
            for (values, encoding, status) in cases {
                let response = try await client.get("/negotiate") { request in
                    request.headers[values: .acceptEncoding] = values
                }
                #expect(response.status == status)
                #expect(response.headers[.contentEncoding] == encoding)
                #expect(response.headers[.vary] == (status == .notAcceptable ? "Accept-Encoding" : "Origin, Accept-Encoding"))
                let body = try await response.body.data()
                if status == .notAcceptable {
                    #expect(body?.isEmpty != false)
                    #expect(response.headers[.eTag] == nil)
                } else if encoding == nil {
                    #expect(body == Data(Self.payload.utf8))
                } else {
                    #expect(body?.isEmpty == false)
                    #expect(response.headers[.eTag] == "W/\"original\"")
                }
            }
        }
    }
}

#endif
