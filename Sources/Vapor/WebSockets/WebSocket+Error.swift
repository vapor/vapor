#if WebSockets
import HTTPServerWebSockets
import NIOHTTPServer

extension WebSocket {
    /// Errors raised by WebSocket configuration and I/O. Cancellation, transport errors
    /// and errors thrown by application code retain their original types.
    @nonexhaustive
    public enum Error: Swift.Error, Hashable, CustomStringConvertible {
        /// The named configuration property has an invalid value.
        case invalidConfiguration(String)
        /// The server could not switch the HTTP exchange to a WebSocket.
        case upgradeFailed
        /// The socket has started closing and can no longer accept messages.
        case closed
        /// The connection ended without a completed closing handshake.
        case abnormalClosure
        /// The outbound queue has no room for this message.
        case bufferFull
        /// A control frame has an invalid code, reason or payload.
        case invalidControlFrame
        /// The peer violated the WebSocket protocol.
        case protocolViolation
        /// A payload is invalid for its message type, such as text with invalid UTF-8.
        case invalidPayloadData
        /// The message exceeds the configured inbound or outbound size limit.
        case messageTooBig
        /// A WebSocket failure without a more specific classification.
        case other(String)

        public var description: String {
            switch self {
            case .invalidConfiguration(let property): "Invalid WebSocket configuration for \(property)"
            case .upgradeFailed: "The HTTP exchange could not switch to a WebSocket"
            case .closed: "The WebSocket is closed"
            case .abnormalClosure: "The WebSocket closing handshake did not complete"
            case .bufferFull: "The WebSocket outbound buffer is full"
            case .invalidControlFrame: "Invalid WebSocket control frame"
            case .protocolViolation: "The peer violated the WebSocket protocol"
            case .invalidPayloadData: "Invalid WebSocket message payload"
            case .messageTooBig: "The WebSocket message exceeds the configured limit"
            case .other(let description): description
            }
        }

        static func translate(_ error: any Swift.Error) -> any Swift.Error {
            switch error {
            case let setting as NIOHTTPServer.WebSocketConfiguration.InvalidSetting:
                return Self.invalidConfiguration(setting.rawValue)
            case is ProtocolSwitchError:
                return Self.upgradeFailed
            case let failure as NIOHTTPServer.WebSocketError:
                switch failure {
                case .closed: return Self.closed
                case .abnormalClosure: return Self.abnormalClosure
                case .bufferFull: return Self.bufferFull
                case .invalidControlFrame: return Self.invalidControlFrame
                case .protocolViolation: return Self.protocolViolation
                case .invalidPayloadData: return Self.invalidPayloadData
                case .messageTooBig: return Self.messageTooBig
                default: return Self.other(failure.description)
                }
            default:
                return error
            }
        }

        static func translating(_ operation: () async throws -> Void) async throws {
            do {
                try await operation()
            } catch {
                throw Self.translate(error)
            }
        }
    }
}
#endif
