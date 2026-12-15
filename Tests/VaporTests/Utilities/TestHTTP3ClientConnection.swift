#if UnstableHTTP3

import HTTP3
import Logging
import NIOCore
import NIOHTTP3
import NIOHTTPTypes
import NIOPosix
import NIOQUIC
import Testing

/// Connect to an HTTP/3 server,
/// run the provided closure passing to it the connection,
/// and then automatically close the connection.
///
/// - Parameters:
///   - ipAddress: The IP address of the HTTP/3 server.
///   - port: The port of the HTTP/3 server.
///   - trustRootsPEMPath: Information required to verify the server identity.
///   - requireExtendedConnect: Wait for the server to advertise Extended CONNECT before opening a request stream.
///   - body: The closure where HTTP/3 operations using the connection are performed.
///
/// - Returns: The value returned by the `body` closure.
func withTestHTTP3Client<Value>(
    ipAddress: String,
    port: Int,
    trustRootsPEMPath: String,
    requireExtendedConnect: Bool = false,
    body:
        sending (
            NIOAsyncChannelInboundStream<HTTPResponsePart>,
            NIOAsyncChannelOutboundWriter<HTTPRequestPart>
        ) async throws -> Value
) async throws -> Value {
    let (settings, result) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingOldest(1))
    let client = try await DatagramBootstrap(group: .singletonMultiThreadedEventLoopGroup).makeTestHTTP3Client(
        logger: .current,
        trustRootsPath: trustRootsPEMPath,
        quicConfiguration: .forClient(
            verificationConfiguration: .x509Certificates(trustRootsFilePath: trustRootsPEMPath),
            applicationProtocols: ["h3"]
        ),
        http3ConnectionSettings: HTTP3Settings(),
        additionalConnectionChannelInitializer: { channel in
            if requireExtendedConnect {
                try channel.pipeline.syncOperations.addHandler(ExtendedConnectObserver(result: result))
            }
        }
    )

    let (connectionChannel, h3Connection): (any Channel, TestHTTP3ClientConnection)
    do {
        (connectionChannel, h3Connection) = try await client.connect(
            serverName: "127.0.0.1",
            remoteAddress: .init(ipAddress: ipAddress, port: port)
        )
    } catch {
        try? await client.quicChannel.close()
        throw error
    }

    do {
        if requireExtendedConnect {
            let enabled = await settings.first(where: { _ in true })
            try #require(enabled == true, "Server did not advertise HTTP/3 Extended CONNECT")
        }
        let value = try await h3Connection.makeRequestStream().executeThenClose(body)

        do {
            try await client.quicChannel.close()
            try await connectionChannel.close()
        } catch ChannelError.alreadyClosed {}

        return value
    } catch {
        do {
            try await client.quicChannel.close()
            try await connectionChannel.close()
        } catch ChannelError.alreadyClosed {}
        throw error
    }
}

private final class ExtendedConnectObserver: ChannelInboundHandler {
    typealias InboundIn = NIOAny
    let result: AsyncStream<Bool>.Continuation

    init(result: AsyncStream<Bool>.Continuation) {
        self.result = result
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let settings = event as? ReceivedSettings {
            self.result.yield(settings.extendedConnectSupported)
            self.result.finish()
        }
        context.fireUserInboundEventTriggered(event)
    }

    func channelInactive(context: ChannelHandlerContext) {
        self.result.finish()
        context.fireChannelInactive()
    }
}

typealias TestHTTP3ClientConnection = HTTP3ClientConnection<Void, NIOQUIC.QUICStreamCreator>

/// Opens HTTP/3 connections over a QUIC client channel.
struct TestHTTP3Client: Sendable {
    /// The UDP socket channel the QUIC handler is installed on.
    let quicChannel: any Channel
    let quicHandler: NIOLoopBound<QUICHandler<QUICStreamChannels>>
    let logger: Logger
    let settings: HTTP3Settings
    let configuration: HTTP3ClientConfiguration
    let additionalConnectionChannelInitializer: (@Sendable (any Channel) throws -> Void)?

    /// Opens a new connection to `remoteAddress`.
    ///
    /// - Returns: The QUIC connection channel, and the client connection object.
    func connect(
        serverName: String,
        remoteAddress: SocketAddress
    ) async throws -> (connectionChannel: any Channel, connection: TestHTTP3ClientConnection) {
        try await self.quicHandler.eventLoop.flatSubmit {
            let outputPromise = self.quicHandler.eventLoop.makePromise(
                of: (connectionChannel: any Channel, connection: TestHTTP3ClientConnection).self
            )

            let connectionFuture = self.quicHandler.value.createOutboundConnection(
                serverName: serverName,
                remoteAddress: remoteAddress,
                connectionInitializer: { connectionChannel, streamCreator in
                    let output = connectionChannel.eventLoop.makeCompletedFuture {
                        let connection = try connectionChannel.pipeline.syncOperations
                            .configureAsyncHTTP3ClientPipeline(
                                configuration: self.configuration,
                                settings: self.settings,
                                streamCreator: streamCreator,
                                logger: self.logger,
                                inboundPushStreamInitializer: { _ in }
                            )
                        try self.additionalConnectionChannelInitializer?(connectionChannel)
                        return (connectionChannel: connectionChannel, connection: connection)
                    }
                    output.cascade(to: outputPromise)
                    return output.map { _ in }
                },
                inboundStreamInitializer: { streamChannel in
                    do {
                        let http3Handler = try streamChannel.parent!.pipeline.syncOperations.handler(
                            type: HTTP3ConnectionHandler<QUICStreamCreator, HTTP3ClosureInboundStreamInitializer>.self
                        )
                        return http3Handler.inboundStreamReceived(streamChannel)
                    } catch {
                        return streamChannel.eventLoop.makeFailedFuture(error)
                    }
                }
            )
            connectionFuture.cascadeFailure(to: outputPromise)
            return connectionFuture.flatMap { _ in outputPromise.futureResult }
        }.get()
    }
}

extension DatagramBootstrap {
    // TODO: Find a better solution than `@concurrent`
    @concurrent
    func makeTestHTTP3Client(
        logger: Logger,
        trustRootsPath: String,
        quicConfiguration: QUICConfiguration,
        http3ClientConfiguration: HTTP3ClientConfiguration = .defaults,
        http3ConnectionSettings: HTTP3Settings = .init(),
        additionalConnectionChannelInitializer: (@Sendable (any Channel) throws -> Void)? = nil
    ) async throws -> TestHTTP3Client {
        try await self.bind(host: "127.0.0.1", port: 0) { channel in
            channel.eventLoop.makeCompletedFuture {
                let quicHandler = QUICHandler(
                    channel: channel,
                    quicConfiguration: quicConfiguration,
                    asyncVerifier: try! .init(
                        trustRootsPath: trustRootsPath,
                        certificateVerification: .noHostnameVerification,
                        eventLoop: channel.eventLoop
                    ),
                    authenticator: nil,
                    logger: logger,
                    inboundConnectionInitializer: { _, _ in fatalError() },
                    inboundStreamInitializer: { _ in fatalError() },
                    noMoreConnections: {}
                )
                try channel.pipeline.syncOperations.addHandler(quicHandler)

                return TestHTTP3Client(
                    quicChannel: channel,
                    quicHandler: NIOLoopBound(quicHandler, eventLoop: channel.eventLoop),
                    logger: logger,
                    settings: http3ConnectionSettings,
                    configuration: http3ClientConfiguration,
                    additionalConnectionChannelInitializer: additionalConnectionChannelInitializer
                )
            }
        }
    }
}

extension HTTP3ClientConnection {
    /// Opens a single request stream on this connection wrapped in a `NIOAsyncChannel`.
    /// The stream is closed by the caller using `executeThenClose`.
    func makeRequestStream() async throws -> NIOAsyncChannel<HTTPResponsePart, HTTPRequestPart> {
        try await self.createRequestStream {
            let streamChannel = $0.channel
            return streamChannel.eventLoop.makeCompletedFuture {
                try NIOAsyncChannel<HTTPResponsePart, HTTPRequestPart>(
                    wrappingChannelSynchronously: streamChannel,
                    configuration: .init(isOutboundHalfClosureEnabled: true)
                )
            }
        }
    }
}

#endif
