#if WebSockets
import NIOWebSocket
import RoutingKit
import Testing
import Vapor
import VaporTesting
import WSClient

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
                #expect(error as? WebSocket.Error == .invalidConfiguration("maxInboundBufferSize"))
            }
            #expect(app.routes.all.count == before)
        }
    }

    @Test("Routes can catch WebSocket errors without importing the HTTP server")
    func writeErrors() async throws {
        try await withApp(configReader: testConfigReader) { app in
            try app.webSocket("write", configuration: .init(maxOutboundMessageSize: 2)) { _, input, output in
                do {
                    try await output.send("too long")
                    Issue.record("An oversized message was accepted")
                } catch {
                    #expect(error as? WebSocket.Error == .messageTooBig)
                }
                try await input.run(
                    with: output,
                    receiving: { messages, _ in try await messages.forEachMessage { _ in } },
                    sending: { sender in
                        do {
                            try await sender.send(text: [0xff])
                            Issue.record("Invalid UTF-8 was accepted")
                        } catch {
                            #expect(error as? WebSocket.Error == .invalidPayloadData)
                        }
                        try await sender.send("ok")
                    }
                )
            }
            app.webSocket("close") { _, _, output in
                do {
                    try await output.close(code: 1005)
                    Issue.record("A reserved Close code was accepted")
                } catch {
                    #expect(error as? WebSocket.Error == .invalidControlFrame)
                }
            }
            try await withRunningServer(app) { port in
                let write = try await withWebSocket(port: port, path: "/write") { messages, _ in
                    let message = try await messages.next(isolation: #isolation)
                    #expect(message == .text("ok"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(write?.closeCode == .normalClosure)
                let close = try await withWebSocket(port: port, path: "/close") { messages, _ in
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
            }
        }
    }

    @Test("An application error from a message callback reaches the route unchanged")
    func callbackError() async throws {
        struct Failed: Error {}
        try await withApp(configReader: testConfigReader) { app in
            app.webSocket("callback") { _, input, output in
                do {
                    try await input.forEachMessage { _ in throw Failed() }
                    Issue.record("The callback error was lost")
                } catch is Failed {
                    try await output.send("caught")
                }
            }
            try await withRunningServer(app) { port in
                let close = try await withWebSocket(port: port, path: "/callback") { messages, writer in
                    try await writer.write(.text("trigger"))
                    let reply = try await messages.next(isolation: #isolation)
                    #expect(reply == .text("caught"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
            }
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
                let close = try await withWebSocket(port: port, path: "/bytes") { messages, _ in
                    let message1 = try await messages.next(isolation: #isolation)
                    #expect(message1 == .text("é"))
                    let message2 = try await messages.next(isolation: #isolation)
                    #expect(message2 == .text("hello"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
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
                let close = try await withWebSocket(port: port, path: "/pull") { messages, writer in
                    try await writer.write(.text(""))
                    try await writer.write(.text("second"))
                    let replies = [try await messages.next(isolation: #isolation), try await messages.next(isolation: #isolation)]
                    #expect(replies == [.text(""), .text("second")])
                }
                #expect(close?.closeCode == .normalClosure)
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
                let close = try await withWebSocket(port: port, path: "/echo") { messages, writer in
                    try await writer.write(.text("hello"))
                    let reply = try await messages.next(isolation: #isolation)
                    #expect(reply == .text("hello"))
                    try await writer.write(.text("quit"))
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .normalClosure)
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
                let close = try await withWebSocket(port: port, path: "/chat") { messages, writer in
                    try await writer.write(.text("join"))
                    let ready = try await messages.next(isolation: #isolation)
                    #expect(ready == .text("ready"))
                    try await writer.write(.text("echo"))
                    let echo = try await messages.next(isolation: #isolation)
                    #expect(echo == .text("echo"))
                }
                #expect(close?.closeCode == .normalClosure)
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
                if cleanClose {
                    let close = try await withWebSocket(port: port, path: "/events") { messages, _ in
                        let greetings = [try await messages.next(isolation: #isolation), try await messages.next(isolation: #isolation)]
                        #expect(greetings.contains(.text("left")))
                        #expect(greetings.contains(.text("right")))
                    }
                    #expect(close?.closeCode == .normalClosure)
                } else {
                    // Drop TCP after both producers start, bypassing WSClient's automatic Close.
                    try await RawTestConnection.withConnection(port: port) { connection in
                        try await connection.send(RawTestConnection.handshake(path: "/events"))
                        let head = try await connection.readHead()
                        try #require(head.hasPrefix("HTTP/1.1 101 "))
                        let left: [UInt8] = [0x81, 4] + Array("left".utf8)
                        let right: [UInt8] = [0x81, 5] + Array("right".utf8)
                        let greetings = try await connection.read(count: left.count + right.count)
                        #expect(greetings == left + right || greetings == right + left)
                    }
                }
                var order: [String] = []
                for await event in events { order.append(event) }
                #expect(order.last == "returned")
                #expect(order.dropLast().sorted() == ["left", "right"])
            }
        }
    }

    @Test("A producer sending after the peer closes leaves the route successful")
    func producerAfterPeerClose() async throws {
        try await withApp(configReader: testConfigReader) { app in
            let (hold, release) = AsyncStream<Void>.makeStream()
            let (publish, trigger) = AsyncStream<Void>.makeStream()
            let (finished, finish) = AsyncStream<Void>.makeStream()
            app.webSocket("events") { _, input, output in
                defer { finish.finish() }
                do {
                    try await input.run(
                        with: output,
                        receiving: { messages, _ in
                            try await messages.forEachMessage { _ in
                                for await _ in hold {}
                            }
                        },
                        sending: { sender in
                            for await _ in publish {}
                            try await sender.send("update")
                        }
                    )
                } catch {
                    Issue.record(error)
                }
            }
            try await withRunningServer(app) { port in
                try await RawTestConnection.withConnection(port: port) { connection in
                    defer {
                        trigger.finish()
                        release.finish()
                    }
                    try await connection.send(RawTestConnection.handshake(path: "/events"))
                    let head = try await connection.readHead()
                    try #require(head.hasPrefix("HTTP/1.1 101 "))
                    // Keep the receiver busy, then wake the producer after the server has answered Close.
                    try await connection.send([0x81, 0x81, 0, 0, 0, 0, 65] + RawTestConnection.maskedClose)
                    let reply = try await connection.read(count: 4)
                    try #require(reply == [0x88, 2, 3, 232])
                    trigger.finish()
                    for await _ in finished {}
                }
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
                let close = try await withWebSocket(port: port, path: "/fail") { messages, _ in
                    let end = try await messages.next(isolation: #isolation)
                    #expect(end == nil)
                }
                #expect(close?.closeCode == .unexpectedServerError)
            }
        }
    }
}
#endif
