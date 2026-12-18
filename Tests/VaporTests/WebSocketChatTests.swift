#if WebSockets
import DevelopmentChat
import NIOWebSocket
import Testing
import Vapor
import VaporTesting
import WSClient

@Suite(.timeLimit(.minutes(1)))
struct WebSocketChatTests {
    @Test("The Development room delivers text to two sockets and releases a disconnected subscriber")
    func broadcast() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let room = ChatRoom()
            try registerChat(app, room: room)
            try await withRunningServer(app) { port in
                let aliceClose = try await withWebSocket(port: port, path: "/chat") { alice, aliceWriter in
                    let ready = try await alice.next(isolation: #isolation)
                    #expect(ready == .text("ready"))
                    let bobClose = try await withWebSocket(port: port, path: "/chat") { bob, bobWriter in
                        let joined = try await bob.next(isolation: #isolation)
                        #expect(joined == .text("ready"))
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
        }
    }

    @Test("A stalled subscription cannot block another publisher")
    func overflow() async throws {
        let room = ChatRoom(capacity: 2)
        let (started, joined) = AsyncStream<Void>.makeStream()
        let (held, release) = AsyncStream<Void>.makeStream()
        let (results, sent) = AsyncStream<String>.makeStream()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await room.subscribe(ready: { joined.finish() }) { value in
                    for await _ in held {}
                    sent.yield(value)
                }
                sent.finish()
            }
            for await _ in started {}
            for value in ["first", "second", "overflow"] { await room.publish(value) }
            #expect(await room.count == 0)
            release.finish()
            try await group.waitForAll()
        }
        var values: [String] = []
        for await value in results { values.append(value) }
        #expect(values == ["first", "second"])
    }
}
#endif
