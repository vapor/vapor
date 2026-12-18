#if WebSockets
import AsyncStreaming
import BasicContainers
import DequeModule

extension WebSocket {
    /// A set of live connections that other tasks and routes can send to by ID.
    ///
    /// Create one group per room or application. Use a unique ID per connection to support
    /// multiple devices for the same user. Reusing an ID replaces the previous connection.
    ///
    /// ```swift
    /// let room = WebSocket.Group<UUID>()
    /// app.webSocket("chat") { _, input, output in
    ///     let id = UUID()
    ///     try await room.join(id, input: input, output: output) { message in
    ///         await room.broadcast(message, excluding: id)
    ///     }
    /// }
    /// ```
    ///
    /// The group stores a bounded channel for each connection. Only the route's structured
    /// children read and write the socket. Set a write timeout on the route to bound a
    /// stalled transport write.
    public actor Group<ID: Hashable & Sendable> {
        private typealias Channel = MultiProducerSingleConsumerAsyncChannel<Message, Void, Never>

        private final class Member {
            var source: Channel.Source?
            var pendingMessages = 0
            var pendingBytes = 0

            init(_ source: consuming Channel.Source) {
                self.source = consume source
            }
        }

        private var members: [ID: Member] = [:]
        private let maxPendingMessages: Int
        private let maxPendingBytes: Int

        /// Limit outstanding messages and payload bytes per connection, including the write
        /// in progress. A message larger than the byte budget is rejected outright. If a
        /// backlog would overflow either limit, that connection leaves the group and drains
        /// its accepted messages before closing. The route's own write limits still apply.
        public init(maxPendingMessages: Int = 16, maxPendingBytes: Int = 4 << 20) {
            precondition(maxPendingMessages > 0 && maxPendingMessages < Int.max)
            precondition(maxPendingBytes > 0)
            self.maxPendingMessages = maxPendingMessages
            self.maxPendingBytes = maxPendingBytes
        }

        /// The number of connections currently accepting messages.
        public var count: Int { self.members.count }

        /// Register for the lifetime of the connection. The optional greeting runs after
        /// registration, before queued messages are sent or incoming messages are processed.
        /// Returning, throwing or cancelling the route always removes its registration.
        public nonisolated func join(
            _ id: ID,
            input: consuming Input,
            output: consuming Output,
            onJoin: @escaping @Sendable (borrowing Sender) async throws -> Void = { _ in },
            onMessage: @escaping @Sendable (Message) async throws -> Void
        ) async throws {
            // Either child may start first. Hold the first incoming message until the
            // sender has registered, so even an immediate reply can reach this connection.
            let (joined, ready) = AsyncStream<Void>.makeStream()
            try await input.run(
                with: output,
                receiving: { messages, _ in
                    for await _ in joined {}
                    try Task.checkCancellation()
                    try await messages.forEachMessage(onMessage)
                },
                sending: { sender in
                    try await self.subscribe(
                        id,
                        ready: {
                            try await onJoin(sender)
                            ready.finish()
                        },
                        deliver: { try await sender.send($0) }
                    )
                }
            )
        }

        /// Queue a text message for one connection.
        @discardableResult
        public func send(_ text: String, to id: ID) async -> Bool {
            await self.send(.text(text), to: id)
        }

        /// Queue a message for one connection. Returns false if absent, full or over budget.
        /// Success means the message was accepted, without waiting for the socket write.
        @discardableResult
        public func send(_ message: Message, to id: ID) async -> Bool {
            guard let member = self.members[id], message.payloadSize <= self.maxPendingBytes else { return false }
            return await self.enqueue(message, for: id, member: member)
        }

        /// Queue text for all current members, optionally skipping the sender.
        @discardableResult
        public func broadcast(_ text: String, excluding excluded: ID? = nil) async -> Int {
            await self.broadcast(.text(text), excluding: excluded)
        }

        /// Queue a message for all current members, optionally skipping the sender.
        /// Returns the number of connections that accepted the message.
        @discardableResult
        public func broadcast(_ message: Message, excluding excluded: ID? = nil) async -> Int {
            guard message.payloadSize <= self.maxPendingBytes else { return 0 }
            var accepted = 0
            for (id, member) in self.members where id != excluded {
                if await self.enqueue(message, for: id, member: member) { accepted += 1 }
            }
            return accepted
        }

        private func leave(_ id: ID, member: Member) {
            // An older connection may still be draining when its ID is reused.
            if self.members[id] === member { self.members.removeValue(forKey: id) }
            member.source.take()?.finish()
        }

        private func enqueue(_ message: Message, for id: ID, member: Member) async -> Bool {
            guard member.pendingMessages < self.maxPendingMessages, message.payloadSize <= self.maxPendingBytes - member.pendingBytes else {
                self.leave(id, member: member)
                return false
            }
            guard var source = member.source?.clone() else { return false }
            member.pendingMessages += 1
            member.pendingBytes += message.payloadSize
            var batch = UniqueArray<Message>()
            batch.append(message)
            do {
                try await source.write(buffer: &batch)
                return true
            } catch {
                self.leave(id, member: member)
                return false
            }
        }

        func subscribe(
            _ id: ID,
            ready: @Sendable () async throws -> Void,
            deliver: @Sendable (Message) async throws -> Void
        ) async throws {
            // Reserve space before enqueueing. The channel's watermark is never reached,
            // so a slow socket can't suspend producers sending to the rest of the group.
            try await Channel.withChannel(backpressureStrategy: .watermark(low: 1, high: self.maxPendingMessages + 1)) { channel, source in
                let member = Member(source)
                self.members.updateValue(member, forKey: id)?.source.take()?.finish()
                defer { self.leave(id, member: member) }
                try await ready()
                var channel = channel
                while true {
                    do throws(EitherError<EitherError<Never, CancellationError>, any Swift.Error>) {
                        let finished = try await channel.read { batch, end in
                            while let message = batch.popFirst() {
                                try Task.checkCancellation()
                                try await deliver(message)
                                member.pendingMessages -= 1
                                member.pendingBytes -= message.payloadSize
                            }
                            return end != nil
                        }
                        if finished { return }
                    } catch {
                        switch error {
                        case .first(let failure): try failure.unwrap()
                        case .second(let failure): throw failure
                        }
                    }
                }
            }
        }
    }
}

extension WebSocket.Message {
    fileprivate var payloadSize: Int {
        switch self {
        case .text(let text): text.utf8.count
        case .binary(let bytes): bytes.count
        }
    }
}
#endif
