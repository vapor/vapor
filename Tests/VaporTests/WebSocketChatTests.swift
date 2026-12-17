#if WebSockets
import DevelopmentChat
import Testing
import Vapor
import VaporTesting

@Suite(.timeLimit(.minutes(1)))
struct WebSocketChatTests {
    @Test("The Development room delivers text to two sockets and releases a disconnected subscriber")
    func broadcast() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let room = ChatRoom()
            try registerChat(app, room: room)
            try await withRunningServer(app) { port in
                try await TestWebSocketClient.withWebSocket(port: port, path: "/chat") { alice in
                    let ready = try await alice.next()
                    #expect(ready == .text("ready"))
                    try await TestWebSocketClient.withWebSocket(port: port, path: "/chat") { bob in
                        let joined = try await bob.next()
                        #expect(joined == .text("ready"))
                        try await alice.send(text: "hello")
                        let echo = try await alice.next()
                        let greeting = try await bob.next()
                        #expect(echo == .text("hello"))
                        #expect(greeting == .text("hello"))
                        try await bob.send(text: "hi")
                        let reply = try await alice.next()
                        #expect(reply == .text("hi"))
                        try await bob.close()
                    }
                    try await alice.send(text: "still here")
                    let last = try await alice.next()
                    #expect(last == .text("still here"))
                    try await alice.close()
                }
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
