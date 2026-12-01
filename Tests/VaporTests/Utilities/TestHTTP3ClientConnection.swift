#if UnstableHTTP3

import HTTP3
import Logging
import NIOCore
import NIOHTTP3
import NIOHTTPTypes
import NIOPosix
import NIOQUIC

func withTestHTTP3ClientConnection<Value>(
    ipAddress: String,
    port: Int,
    verificationConfiguration: VerificationConfiguration,
    logger: Logger,
    eventLoopGroup: any EventLoopGroup,
    body:
        sending (
            NIOAsyncChannelInboundStream<HTTPResponsePart>,
            NIOAsyncChannelOutboundWriter<HTTPRequestPart>
        ) async throws -> Value
) async throws -> Value {
    let remoteAddress = try SocketAddress(ipAddress: ipAddress, port: port)
    let (quicChannel, quicHandler) = try await DatagramBootstrap(group: eventLoopGroup)
        .bind(host: "127.0.0.1", port: 0) { channel in
            channel.eventLoop.makeCompletedFuture {
                let (handler, _) = try QUICHandler.makeHandlerAndConnectionMultiplexer(
                    channel: channel,
                    quicConfiguration: QUICConfiguration.forClient(
                        verificationConfiguration: verificationConfiguration,
                        applicationProtocols: ["h3"]
                    ),
                    logger: logger,
                    inboundStreamChannelInitializer: { channel -> EventLoopFuture<Never> in
                        channel.eventLoop.makeFailedFuture(ChannelError.operationUnsupported)
                    }
                )
                try channel.pipeline.syncOperations.addHandler(handler)
                return (channel, NIOLoopBound(handler, eventLoop: channel.eventLoop))
            }
        }

    do {
        let connection = try await quicChannel.eventLoop.flatSubmit {
            // The QUIC initializer returns Void. Pass the HTTP/3 connection back through a separate promise.
            let connectionPromise = quicChannel.eventLoop.makePromise(of: HTTP3ClientConnection<Void, NIOQUIC.QUICStreamCreator>.self)
            let quicConnection = quicHandler.value.createOutboundConnection(
                serverName: ipAddress,
                remoteAddress: remoteAddress,
                connectionInitializer: { channel, streamCreator in
                    let http3Connection = channel.eventLoop.makeCompletedFuture {
                        try channel.pipeline.syncOperations.configureAsyncHTTP3ClientPipeline(
                            settings: HTTP3Settings(h3Datagram: true),
                            streamCreator: streamCreator,
                            logger: logger,
                            inboundPushStreamInitializer: { _ in }
                        )
                    }
                    http3Connection.cascade(to: connectionPromise)
                    return http3Connection.map { _ in }
                },
                inboundStreamInitializer: { channel in
                    guard let connectionChannel = channel.parent else {
                        return channel.eventLoop.makeFailedFuture(ChannelError.operationUnsupported)
                    }
                    do {
                        let handler = try connectionChannel.pipeline.syncOperations.handler(
                            type: HTTP3ConnectionHandler<NIOQUIC.QUICStreamCreator, HTTP3ClosureInboundStreamInitializer>.self
                        )
                        return handler.inboundStreamReceived(channel)
                    } catch {
                        return channel.eventLoop.makeFailedFuture(error)
                    }
                }
            )
            quicConnection.cascadeFailure(to: connectionPromise)
            return quicConnection.flatMap { _ in connectionPromise.futureResult }
        }.get()

        let stream = try await connection.createRequestStream { parameters in
            let channel = parameters.channel
            return channel.eventLoop.makeCompletedFuture {
                try NIOAsyncChannel<HTTPResponsePart, HTTPRequestPart>(
                    wrappingChannelSynchronously: channel,
                    configuration: .init(isOutboundHalfClosureEnabled: true)
                )
            }
        }
        let value = try await stream.executeThenClose(body)
        // Closing the UDP channel also closes its QUIC connections.
        do {
            try await quicChannel.close()
        } catch ChannelError.alreadyClosed {}
        return value
    } catch {
        try? await quicChannel.close()
        throw error
    }
}

#endif
