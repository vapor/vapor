#if WebSockets
import NIOCore
import NIOWebSocket
import RoutingKit
import Testing
@testable import Vapor
import VaporTesting
import WSClient

@Suite(.timeLimit(.minutes(1)))
struct WebSocketGroupTests {
    @Test("Other tasks can address a connection and broadcast to the whole room or just its peers")
    func broadcast() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let room = WebSocket.Group<String>()
            app.webSocket("chat", ":name") { request, input, output in
                let name = try request.parameters.require("name")
                try await room.join(name, input: input, output: output, onJoin: { try await $0.send("ready") }) { message in
                    await room.broadcast(message)
                }
            }
            try await withRunningServer(app) { port in
                let aliceClose = try await withWebSocket(port: port, path: "/chat/alice") { alice, aliceWriter in
                    try await aliceWriter.write(.text("immediate"))
                    let ready = try await alice.next(isolation: #isolation)
                    #expect(ready == .text("ready"))
                    let immediate = try await alice.next(isolation: #isolation)
                    #expect(immediate == .text("immediate"))
                    let bobClose = try await withWebSocket(port: port, path: "/chat/bob") { bob, bobWriter in
                        let joined = try await bob.next(isolation: #isolation)
                        #expect(joined == .text("ready"))
                        #expect(await room.count == 2)
                        #expect(await room.send(.binary([1, 2, 3]), to: "bob"))
                        #expect(await room.broadcast("welcome", excluding: "alice") == 1)
                        let direct = try await bob.next(isolation: #isolation)
                        let welcome = try await bob.next(isolation: #isolation)
                        #expect(direct == .binary(ByteBuffer(bytes: [1, 2, 3])))
                        #expect(welcome == .text("welcome"))
                        try await aliceWriter.write(.text("hello"))
                        let greeting = try await bob.next(isolation: #isolation)
                        #expect(greeting == .text("hello"))
                        try await bobWriter.write(.text("hi"))
                        let echo = try await bob.next(isolation: #isolation)
                        #expect(echo == .text("hi"))
                    }
                    #expect(bobClose?.closeCode == .normalClosure)
                    let echo = try await alice.next(isolation: #isolation)
                    let reply = try await alice.next(isolation: #isolation)
                    #expect(echo == .text("hello"))
                    #expect(reply == .text("hi"))
                    try await aliceWriter.write(.text("still here"))
                    let last = try await alice.next(isolation: #isolation)
                    #expect(last == .text("still here"))
                }
                #expect(aliceClose?.closeCode == .normalClosure)
            }
            #expect(await room.count == 0)
            #expect(await room.send("offline", to: "alice") == false)
        }
    }

    @Test("Concurrent publishers share one socket writer without losing or duplicating messages")
    func concurrentPublishers() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let room = WebSocket.Group<Int>()
            app.webSocket("events") { _, input, output in
                try await room.join(1, input: input, output: output, onJoin: { try await $0.send("ready") }, onMessage: { _ in })
            }
            try await withRunningServer(app) { port in
                _ = try await withWebSocket(port: port, path: "/events") { messages, _ in
                    let ready = try await messages.next(isolation: #isolation)
                    try #require(ready == .text("ready"))
                    let events = (0..<16).map(String.init)
                    try await withThrowingTaskGroup(of: Void.self) { publishers in
                        for event in events {
                            publishers.addTask { try #require(await room.send(event, to: 1)) }
                        }
                        try await publishers.waitForAll()
                    }
                    var received = Set<String>()
                    for _ in events {
                        guard case .text(let text) = try await messages.next(isolation: #isolation) else {
                            Issue.record("Expected a text event")
                            return
                        }
                        received.insert(text)
                    }
                    #expect(received == Set(events))
                }
            }
        }
    }

    @Test("An old connection finishing cannot unregister a replacement with the same ID")
    func reconnect() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let room = WebSocket.Group<Int>()
            let (left, removed) = AsyncStream<Void>.makeStream()
            app.webSocket("original") { _, input, output in
                defer { removed.finish() }
                try await room.join(1, input: input, output: output, onJoin: { try await $0.send("ready") }, onMessage: { _ in })
            }
            app.webSocket("replacement") { _, input, output in
                try await room.join(1, input: input, output: output) { message in
                    await room.send(message, to: 1)
                }
            }
            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/original") { original, _ in
                    let ready = try await original.next(isolation: #isolation)
                    #expect(ready == .text("ready"))
                    _ = try await withWebSocket(port: port, path: "/replacement") { replacement, writer in
                        for await _ in left {}
                        #expect(await room.count == 1)
                        try await writer.write(.text("new"))
                        let reply = try await replacement.next(isolation: #isolation)
                        #expect(reply == .text("new"))
                    }
                }
                #expect(close?.closeCode == .normalClosure)
            }
            #expect(await room.count == 0)
        }
    }

    @Test("Count and byte budgets include an in-flight write", arguments: [true, false])
    func overflow(limitBytes: Bool) async throws {
        let room = WebSocket.Group<Int>(maxPendingMessages: limitBytes ? 16 : 2, maxPendingBytes: limitBytes ? 5 : 16)
        let (started, joined) = AsyncStream<Void>.makeStream()
        let (writing, inFlight) = AsyncStream<Void>.makeStream()
        let (held, release) = AsyncStream<Void>.makeStream()
        let (results, sent) = AsyncStream<WebSocket.Message>.makeStream()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await room.subscribe(1, ready: { joined.finish() }) { value in
                    inFlight.finish()
                    for await _ in held {}
                    sent.yield(value)
                }
                sent.finish()
            }
            for await _ in started {}
            #expect(await room.broadcast(String(repeating: "a", count: 17)) == 0)
            #expect(await room.send("👋", to: 1))
            for await _ in writing {}
            #expect(await room.broadcast(.binary([7])) == 1)
            #expect(await room.send("x", to: 1) == false)
            #expect(await room.count == 0)
            release.finish()
            try await group.waitForAll()
        }
        var values: [WebSocket.Message] = []
        for await value in results { values.append(value) }
        #expect(values == [.text("👋"), .binary([7])])
    }

    @Test("Failed writes and cancelled subscriptions unregister and preserve the underlying error")
    func cleanup() async throws {
        struct WriteFailure: Error {}
        let room = WebSocket.Group<Int>()
        await #expect(throws: WriteFailure.self) {
            try await room.subscribe(1, ready: { await room.send("hello", to: 1) }, deliver: { _ in throw WriteFailure() })
        }
        #expect(await room.count == 0)
        let (started, joined) = AsyncStream<Void>.makeStream()
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await #expect(throws: CancellationError.self) {
                    try await room.subscribe(1, ready: { joined.finish() }) { _ in }
                }
            }
            for await _ in started {}
            group.cancelAll()
        }
        #expect(await room.count == 0)
    }
}
#endif
