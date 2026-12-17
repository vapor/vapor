#if WebSockets
import AsyncStreaming
import BasicContainers
import DequeModule
import RoutingKit
package import Vapor

/// Each connection owns its channel reader and socket. The room only retains the channel sources.
package actor ChatRoom {
    private typealias Channel = MultiProducerSingleConsumerAsyncChannel<String, Void, Never>

    private final class Member {
        var source: Channel.Source?
        var pending = 0

        init(_ source: consuming Channel.Source) {
            self.source = consume source
        }
    }

    private var members: [Int: Member] = [:]
    private var nextID = 0
    private let capacity: Int

    package init(capacity: Int = 16) {
        self.capacity = capacity
    }

    package var count: Int { self.members.count }

    private func join(_ source: consuming Channel.Source) -> Int {
        let id = self.nextID
        self.nextID += 1
        self.members[id] = Member(source)
        return id
    }

    private func leave(_ id: Int) {
        self.members.removeValue(forKey: id)?.source.take()?.finish()
    }

    private func delivered(_ id: Int) {
        self.members[id]?.pending -= 1
    }

    /// Count a message until its socket write completes, even after the channel has handed
    /// a batch to the consumer. A full subscriber leaves without holding up the room.
    package func publish(_ text: String) async {
        for (id, member) in self.members {
            guard member.pending < self.capacity else {
                self.leave(id)
                continue
            }
            guard var source = member.source?.clone() else { continue }
            member.pending += 1
            var batch = UniqueArray<String>()
            batch.append(text)
            do {
                try await source.write(buffer: &batch)
            } catch {
                self.leave(id)
            }
        }
    }

    package nonisolated func subscribe(
        ready: () async throws -> Void,
        deliver: (String) async throws -> Void
    ) async throws {
        // Reserve capacity in the actor before writing. The channel never suspends a publisher
        // on a slow subscriber, even when several publishers enter the actor concurrently.
        try await Channel.withChannel(backpressureStrategy: .watermark(low: 1, high: self.capacity + 1)) { channel, source in
            let id = await self.join(source)
            do {
                try await ready()
                var channel = channel
                while true {
                    let finished = try await channel.read { batch, end in
                        while let text = batch.popFirst() {
                            try Task.checkCancellation()
                            try await deliver(text)
                            await self.delivered(id)
                        }
                        return end != nil
                    }
                    if finished { break }
                }
            } catch {
                await self.leave(id)
                throw error
            }
            await self.leave(id)
        }
    }
}

package func registerChat(_ app: Application, room: ChatRoom = ChatRoom()) throws {
    var settings = WebSocket.Configuration(maxMessageSize: 4096)
    settings.writeTimeout = .seconds(5)
    try app.webSocket("chat", configuration: settings) { _, input, output in
        try await input.run(
            with: output,
            receiving: { messages, _ in
                try await messages.forEachMessage { message in
                    if case .text(let text) = message { await room.publish(text) }
                }
            },
            sending: { sender in
                try await room.subscribe(
                    ready: { try await sender.send("ready") },
                    deliver: { try await sender.send($0) }
                )
            }
        )
    }
}
#endif
