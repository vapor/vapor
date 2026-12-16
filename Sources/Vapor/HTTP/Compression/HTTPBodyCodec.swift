#if Compression
import CVaporZlib
import HTTPTypes
import NIOCore
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A task-confined codec. zlib retains the stream's address, so it must have stable storage.
/// Input and output pointers are borrowed only for a synchronous call and cleared before returning.
@safe final class HTTPBodyCodec {
    enum Coding: String, Sendable { case gzip, deflate }
    enum Flush { case none, sync, finish }

    private let stream: UnsafeMutablePointer<z_stream>
    private let compressing: Bool
    private var initialized = false
    private(set) var complete = false
    private(set) var totalInput = 0
    private var buffer: Data
    var capacity: Int { self.buffer.count }

    convenience init(coding: Coding, compressing: Bool, capacity: Int = 16_384) throws {
        try self.init(windowBits: coding == .gzip ? 31 : 15, compressing: compressing, capacity: capacity)
    }

    /// Negative window bits select raw DEFLATE for WebSocket messages, without an HTTP wrapper.
    init(windowBits: Int32, compressing: Bool, capacity: Int = 16_384) throws {
        self.compressing = compressing
        self.buffer = Data(count: max(64, min(capacity, 65_536)))
        unsafe self.stream = .allocate(capacity: 1)
        unsafe self.stream.initialize(to: z_stream())
        let result =
            if compressing {
                unsafe deflateInit2_(
                    self.stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, windowBits, 8,
                    Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            } else {
                unsafe inflateInit2_(self.stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            }
        guard result == Z_OK else {
            throw Abort(.internalServerError, reason: "Could not initialize HTTP body codec (\(result))")
        }
        self.initialized = true
    }

    deinit {
        if self.initialized {
            if self.compressing { _ = unsafe deflateEnd(self.stream) } else { _ = unsafe inflateEnd(self.stream) }
        }
        unsafe self.stream.deinitialize(count: 1)
        unsafe self.stream.deallocate()
    }

    /// At a sync point the inflater is waiting for the four bytes omitted by RFC 7692.
    var atSyncPoint: Bool { unsafe inflateSyncPoint(self.stream) == 1 }

    /// Performs bounded work, producing at most `capacity` bytes. The caller drives backpressure.
    func process(_ input: Span<UInt8>, flush: Flush = .none, allowTrailingBlock: Bool = false) throws -> (consumed: Int, output: Data) {
        guard !self.complete else {
            if !input.isEmpty { throw Abort(.badRequest, reason: "Trailing data in compressed request body") }
            return (0, Data())
        }
        let offered = min(input.count, Int(UInt32.max))
        // A single span can exceed zlib's input counter. Only flush or end on its final slice.
        let mode: Int32 =
            switch offered < input.count ? .none : flush {
            case .none: Z_NO_FLUSH
            case .sync: Z_SYNC_FLUSH
            case .finish: Z_FINISH
            }
        let result = input.withUnsafeBufferPointer { source in
            unsafe self.buffer.withUnsafeMutableBytes { destination in
                unsafe self.stream.pointee.next_in = UnsafeMutablePointer(mutating: source.baseAddress)
                unsafe self.stream.pointee.avail_in = UInt32(offered)
                unsafe self.stream.pointee.next_out = destination.bindMemory(to: UInt8.self).baseAddress
                unsafe self.stream.pointee.avail_out = UInt32(destination.count)
                defer {
                    unsafe self.stream.pointee.next_in = nil
                    unsafe self.stream.pointee.next_out = nil
                }
                return self.compressing
                    ? unsafe deflate(self.stream, mode)
                    : unsafe inflate(self.stream, Z_NO_FLUSH)
            }
        }
        let consumed = unsafe offered - Int(self.stream.pointee.avail_in)
        let produced = unsafe self.capacity - Int(self.stream.pointee.avail_out)
        guard result == Z_OK || result == Z_STREAM_END || result == Z_BUF_ERROR else {
            throw Abort(
                self.compressing ? .internalServerError : .badRequest,
                reason: "Invalid compressed HTTP body (\(result))")
        }
        self.totalInput += consumed
        self.complete = result == Z_STREAM_END
        if !self.compressing && self.complete && consumed < input.count && !allowTrailingBlock {
            throw Abort(.badRequest, reason: "Trailing data in compressed request body")
        }
        // The next call reuses the storage once the caller has handed off this slice.
        return (consumed, self.buffer.prefix(produced))
    }
}

/// Pull-based decoding with bounded output and limited read-ahead for uneven expansion.
/// Owned by a single read at a time through RequestBodyStream's checkout/stow protocol.
final class HTTPBodyDecompressor {
    private let source: any RequestBodyReader
    private let codec: HTTPBodyCodec
    private let limit: ServerConfiguration.RequestDecompressionConfiguration.DecompressionLimit
    private static let maxReadAhead = 64 * 1024
    private(set) var remainingInput = ByteBuffer()
    private var produced = 0
    private var sourceEnded = false
    private var pendingOutput = false

    init(
        source: any RequestBodyReader, coding: HTTPBodyCodec.Coding,
        limit: ServerConfiguration.RequestDecompressionConfiguration.DecompressionLimit
    ) throws {
        self.source = source
        self.codec = try HTTPBodyCodec(coding: coding, compressing: false)
        self.limit = limit
    }

    // A transport chunk may extend past the window. Only credit the next 64 KiB, even
    // when the entire compressed body arrived in a single read.
    private var creditedInput: Int {
        self.codec.totalInput + min(self.remainingInput.readableBytes, Self.maxReadAhead)
    }

    private func enqueue(_ bytes: Span<UInt8>) {
        // Reclaim the consumed prefix when at least half the buffer has been read.
        // This bounds retained storage while amortizing the cost of moving unread bytes.
        if self.remainingInput.readerIndex >= self.remainingInput.readableBytes {
            self.remainingInput.discardReadBytes()
        }
        self.remainingInput.writeBytes(bytes.bytes)
    }

    func read() async throws -> Data? {
        while true {
            let output: Data
            if self.remainingInput.readableBytes > 0 || self.pendingOutput {
                let input = self.remainingInput
                let result = try self.codec.process(input.readableBytesUInt8Span)
                self.remainingInput.moveReaderIndex(forwardBy: result.consumed)
                output = result.output
            } else if self.sourceEnded {
                guard self.codec.complete else {
                    throw Abort(.badRequest, reason: "Truncated compressed request body")
                }
                return nil
            } else {
                // Inflate directly from the borrowed transport buffer. Only the unread suffix
                // needs to outlive the read when the decoded output fills the buffer.
                output = try await self.source.read { bytes, ended in
                    self.sourceEnded = ended
                    let result = try self.codec.process(bytes)
                    if result.consumed < bytes.count {
                        self.enqueue(bytes.extracting(result.consumed...))
                    }
                    return result.output
                }
            }
            self.produced += output.count
            // A socket read can end in the middle of a highly compressible region. Before
            // rejecting it, read just enough real input to cover this output, without inflating
            // further or trusting Content-Length. Never read ahead for an absolute size limit.
            while self.limit.exceeded(compressed: self.creditedInput, decompressed: self.produced) {
                guard case .ratio = self.limit.storage, !self.codec.complete, !self.sourceEnded,
                    self.remainingInput.readableBytes < Self.maxReadAhead
                else {
                    throw Abort(.contentTooLarge, headers: .connectionClose, reason: "Request decompression limit exceeded")
                }
                try await self.source.read { bytes, ended in
                    self.sourceEnded = ended
                    self.enqueue(bytes)
                }
            }
            self.pendingOutput = output.count == self.codec.capacity && !self.codec.complete
            if !output.isEmpty { return output }
        }
    }
}

#endif
