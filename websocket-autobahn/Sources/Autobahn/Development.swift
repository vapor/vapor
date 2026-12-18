import ArgumentParser
import Foundation
import Subprocess

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

extension Runner {
    func build() async throws {
        let build = try await Subprocess.run(
            .name("swift"), arguments: ["build", "--product", "Development"],
            workingDirectory: .init(self.root.path), output: .currentStandardOutput, error: .currentStandardError
        )
        guard build.terminationStatus.isSuccess else {
            throw ValidationError("Building Development failed (\(build.terminationStatus)).")
        }
    }

    func serve(port: Int, directory: URL) async throws {
        let log = try openLog(directory.appending(path: "development.log"))
        defer { try? log.close() }

        var options = PlatformOptions()
        options.teardownSequence = [.gracefulShutDown(allowedDurationToNextStep: .seconds(5))]
        let server = try await Subprocess.run(
            .path(.init(self.root.appending(path: ".build/debug/Development").path)),
            arguments: ["--hostname", "127.0.0.1", "--port", String(port)],
            environment: .inherit.updating(["VAPOR_ENV": "development"]),
            workingDirectory: .init(self.root.path),
            platformOptions: options,
            output: .fileDescriptor(.init(rawValue: log.fileDescriptor), closeAfterSpawningProcess: false),
            error: .combinedWithOutput
        )
        throw ValidationError("Development exited early (\(server.terminationStatus)). See development.log.")
    }

    func waitForEcho(port: Int) async throws {
        let url = URL(string: "http://127.0.0.1:\(port)/autobahn/echo")!
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            do {
                let (_, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 2))
                guard let http = response as? HTTPURLResponse, http.statusCode == 426,
                    http.value(forHTTPHeaderField: "Upgrade")?.lowercased() == "websocket"
                else {
                    throw ValidationError("Development did not offer WebSocket at \(url). Check the WebSockets trait.")
                }
                return
            } catch URLError.cannotConnectToHost {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        throw ValidationError("Development did not start within 20 seconds. See development.log.")
    }
}

/// Ask the OS for a free local port without depending on Development's log format.
func loopbackPort() throws -> Int {
    #if canImport(Darwin)
    let stream = SOCK_STREAM
    #else
    let stream = Int32(SOCK_STREAM.rawValue)
    #endif
    let fd = socket(AF_INET, stream, 0)
    guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    defer { _ = close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    try withUnsafeMutablePointer(to: &address) { pointer in
        try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            guard bind(fd, $0, length) == 0, getsockname(fd, $0, &length) == 0 else {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
        }
    }
    return Int(UInt16(bigEndian: address.sin_port))
}
