#if WebSockets
import RoutingKit
import Testing
import Vapor
import VaporTesting

@Suite(.timeLimit(.minutes(1)))
struct WebSocketStreamingTests {
    @Test("Invalid limits throw during registration and install neither GET nor CONNECT")
    func invalidSettings() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let before = app.routes.all.count
            var config = WebSocket.Configuration()
            config.maxInboundBufferSize = config.maxMessageSize - 1
            do {
                try app.webSocket("invalid", configuration: config) { _, _, _ in }
                Issue.record("An invalid route was registered")
            } catch {
                #expect(String(describing: error).contains("maxInboundBufferSize"))
            }
            #expect(app.routes.all.count == before)
        }
    }

    @Test("The output and a sending child can both send UTF-8 text bytes")
    func textBytes() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("bytes") { _, input, output in
                try await output.send(text: [0xC3, 0xA9])
                try await input.run(
                    with: output,
                    receiving: { messages, _ in
                        try await messages.forEachMessage { _ in }
                    },
                    sending: { sender in try await sender.send(text: "hello".utf8) }
                )
            }
            try await withRunningServer(app) { port in
                try await TestWebSocketClient.withWebSocket(port: port, path: "/bytes") { peer in
                    let replies = [try await peer.next(), try await peer.next(), try await peer.next()]
                    #expect(replies == [.text("é"), .text("hello"), .close(code: 1000)])
                    try await peer.close()
                }
            }
        }
    }

    @Test("A pull can hand an empty message's remaining reader to a traversal")
    func pullThenTraverse() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("pull") { _, input, output in
                guard let first = try await input.receive() else {
                    Issue.record("Empty text was mistaken for Close")
                    return
                }
                #expect(first.message == .text(""))
                try await output.send(first.message)
                let close = try await first.remaining().forEachMessage { try await output.send($0) }
                #expect(close.code?.rawValue == 1000)
            }
            try await withRunningServer(app) { port in
                try await TestWebSocketClient.withWebSocket(port: port, path: "/pull") { peer in
                    try await peer.send(text: "")
                    try await peer.send(text: "second")
                    let replies = [try await peer.next(), try await peer.next()]
                    #expect(replies == [.text(""), .text("second")])
                    try await peer.close()
                    let end = try await peer.next()
                    #expect(end == .close(code: 1000))
                }
            }
        }
    }

    @Test("Single reader and explicit local Close")
    func echo() async throws {
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("echo") { _, input, output in
                var input = input
                while let next = try await input.receive() {
                    if case .text("quit") = next.message {
                        try await output.close()
                        return
                    }
                    try await output.send(next.message)
                    input = next.remaining()
                }
            }
            try await withRunningServer(app) { port in
                let events = try await TestWebSocketClient.withWebSocket(port: port, path: "/echo") { peer in
                    try await peer.send(text: "hello")
                    let reply = try await peer.next()
                    try await peer.send(text: "quit")
                    let close = try await peer.next()
                    try await peer.close()
                    return [reply, close, try await peer.next()]
                }
                #expect(events == [.text("hello"), .close(code: 1000), nil])
            }
        }
    }

    @Test("A single cursor hands off to a child and peer Close cancels and joins the other child")
    func siblings() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let (events, signal) = AsyncStream.makeStream(of: String.self)
            app.webSocket("chat") { _, input, output in
                defer {
                    signal.yield("returned")
                    signal.finish()
                }
                guard let first = try await input.receive(), first.message == .text("join") else { return }
                try await first.remaining().run(
                    with: output,
                    receiving: { input, output in
                        try await input.forEachMessage { message in
                            try await output.send(message)
                        }
                    },
                    sending: { output in
                        defer { signal.yield(Task.isCancelled ? "cancelled" : "finished") }
                        try await output.send("ready")
                        try await Task.sleep(for: .seconds(15))
                    }
                )
            }
            try await withRunningServer(app) { port in
                let replies = try await TestWebSocketClient.withWebSocket(port: port, path: "/chat") { peer in
                    try await peer.send(text: "join")
                    let ready = try await peer.next()
                    try await peer.send(text: "echo")
                    let echo = try await peer.next()
                    try await peer.close()
                    return [ready, echo, try await peer.next()]
                }
                #expect(replies == [.text("ready"), .text("echo"), .close(code: 1000)])
                var order: [String] = []
                for await event in events { order.append(event) }
                #expect(order == ["cancelled", "returned"])
            }
        }
    }

    @Test("Two concurrent producers release their senders before the route returns", arguments: [true, false])
    func producers(cleanClose: Bool) async throws {
        try await withApp(configReader: testConfigReader) { app in
            let (events, signal) = AsyncStream.makeStream(of: String.self)
            app.webSocket("events") { _, input, output in
                defer {
                    signal.yield("returned")
                    signal.finish()
                }
                try await input.run(
                    with: output,
                    receiving: { messages, _ in
                        _ = try await messages.forEachMessage { _ in }
                    },
                    sending: { sender in
                        defer { signal.yield(Task.isCancelled ? "left" : "finished early") }
                        try await sender.send("left")
                        try await Task.sleep(for: .seconds(15))
                    },
                    { sender in
                        defer { signal.yield(Task.isCancelled ? "right" : "finished early") }
                        try await sender.send("right")
                        try await Task.sleep(for: .seconds(15))
                    }
                )
            }
            try await withRunningServer(app) { port in
                try await TestWebSocketClient.withWebSocket(port: port, path: "/events") { peer in
                    let greetings = [try await peer.next(), try await peer.next()]
                    #expect(greetings.contains(.text("left")))
                    #expect(greetings.contains(.text("right")))
                    if cleanClose {
                        try await peer.close()
                        let close = try await peer.next()
                        #expect(close == .close(code: 1000))
                    }
                    // Otherwise close the transport without a WebSocket Close.
                }
                var order: [String] = []
                for await event in events { order.append(event) }
                #expect(order.last == "returned")
                #expect(order.dropLast().sorted() == ["left", "right"])
            }
        }
    }

    @Test("A failing producer cancels a waiting reader and the route fails with 1011")
    func producerFailure() async throws {
        struct Failed: Error {}
        try await withApp(configReader: testConfigReader) { app in
            let (started, signal) = AsyncStream.makeStream(of: Bool.self)
            app.webSocket("fail") { _, input, output in
                try await input.run(
                    with: output,
                    receiving: { input, _ in
                        signal.yield(true)
                        _ = try await input.forEachMessage { _ in }
                    },
                    sending: { _ in
                        _ = await started.first { _ in true }
                        throw Failed()
                    }
                )
            }
            try await withRunningServer(app) { port in
                let close = try await TestWebSocketClient.withWebSocket(port: port, path: "/fail") { peer in
                    let close = try await peer.next()
                    try await peer.close()
                    return close
                }
                #expect(close == .close(code: 1011))
            }
        }
    }
}
#endif
