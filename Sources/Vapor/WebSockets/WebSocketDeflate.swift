#if WebSockets && Compression
import HTTPServerWebSockets
import NIOHTTPServer

extension NIOHTTPServer.WebSocketPerMessageDeflate {
    static let vapor = Self(
        compress: { input, window in
            let codec = try HTTPBodyCodec(windowBits: -Int32(window), compressing: true)
            var result = [UInt8]()
            repeat {
                let step = try codec.process(input.span.extracting(codec.totalInput...), flush: .sync)
                result.append(contentsOf: step.output)
                if codec.totalInput == input.count && step.output.count < codec.capacity { break }
            } while true
            guard result.suffix(4).elementsEqual([0, 0, 255, 255]) else { throw NIOHTTPServer.WebSocketError.protocolViolation }
            result.removeLast(4)
            return result
        },
        decompress: { input, limit in
            var codec = try HTTPBodyCodec(windowBits: -15, compressing: false)
            var result = [UInt8]()
            var offset = 0
            while true {
                let step = try codec.process(input.span.extracting(offset...), allowTrailingBlock: true)
                guard step.output.count <= limit - result.count else { throw NIOHTTPServer.WebSocketError.messageTooBig }
                result.append(contentsOf: step.output)
                offset += step.consumed
                if codec.complete {
                    // A BFINAL block may be followed by more blocks (RFC 7692 section 7.2.3.4).
                    guard offset < input.count else { throw NIOHTTPServer.WebSocketError.protocolViolation }
                    codec = try HTTPBodyCodec(windowBits: -15, compressing: false)
                } else if offset == input.count && codec.atSyncPoint {
                    // With no context takeover we can discard the stream here. The omitted
                    // empty stored block would produce no more bytes.
                    return result
                } else if step.consumed == 0 && step.output.isEmpty {
                    throw NIOHTTPServer.WebSocketError.protocolViolation
                }
            }
        }
    )
}
#endif
