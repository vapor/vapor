import ArgumentParser
import Foundation
import Subprocess

struct Runner: Sendable {
    // Locate the two packages even when SwiftPM runs the CLI from a different directory.
    private let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var root: URL { self.package.deletingLastPathComponent() }

    // Autobahn Testsuite 25.10.1, built for Linux amd64.
    private let image = "crossbario/autobahn-testsuite@sha256:519915fb568b04c9383f70a1c405ae3ff44ab9e35835b085239c258b6fac3074"

    func run(_ suite: Suite) async throws -> Int32 {
        let directory = self.package.appending(path: "reports/\(suite.name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        print("Reports and logs: \(directory.path)")
        let port = try loopbackPort()
        try suite.configuration(port: port).write(to: directory.appending(path: "fuzzingclient.json"))

        // The client finishing, an early server exit and the timeout all end the other tasks.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await self.serve(port: port, directory: directory) }
            group.addTask {
                try await self.waitForEcho(port: port)
                try await self.runClient(in: directory)
            }
            group.addTask {
                // Each compression case exchanges 1,000 messages, some in 256-byte fragments.
                let minutes = suite.cases.contains { $0.hasPrefix("12.") || $0.hasPrefix("13.") } ? 60 : 15
                try await Task.sleep(for: .seconds(minutes * 60))
                throw ValidationError("Autobahn timed out after \(minutes) minutes. See autobahn.log.")
            }
            defer { group.cancelAll() }
            try await group.next()
        }
        let report = try Report(suite: suite, data: Data(contentsOf: directory.appending(path: "index.json")))
        report.printSummary()
        print("Report: \(directory.appending(path: "index.html").path)")
        return report.status
    }

    private func runClient(in directory: URL) async throws {
        let log = try openLog(directory.appending(path: "autobahn.log"))
        defer { try? log.close() }
        let id = "vapor-autobahn-\(UUID().uuidString)"
        var args = ["create", "--name", id, "--platform", "linux/amd64"]
        #if os(Linux)
        args += ["--network", "host"]
        #endif
        args += [
            "-e", "PYPY_GC_NURSERY=4M", "-e", "PYTHONUNBUFFERED=1",
            self.image, "wstest", "-m", "fuzzingclient", "-s", "/config/fuzzingclient.json",
        ]
        do {
            try await docker(args, log: log)
            // Copy only the spec into the container. No host mount or shared directory is needed.
            try await docker(["cp", directory.appending(path: "fuzzingclient.json").path, "\(id):/config/"], log: log)
            print("Running Autobahn. See autobahn.log for progress.")
            let start = ContinuousClock.now
            try await docker(["start", "-a", id], log: log)
            print("Autobahn took \(elapsed(since: start))")
            try await docker(["cp", "\(id):/reports/.", directory.path], log: log)
        } catch {
            // Cleanup must still run if the parent task timed out or was cancelled.
            try? await Task { try await docker(["rm", "-f", id], log: log) }.value
            throw error
        }
        try await Task { try await docker(["rm", "-f", id], log: log) }.value
    }
}

private func docker(_ arguments: [String], log: FileHandle) async throws {
    let result = try await Subprocess.run(
        .name("docker"), arguments: .init(arguments),
        output: .fileDescriptor(.init(rawValue: log.fileDescriptor), closeAfterSpawningProcess: false),
        error: .combinedWithOutput
    )
    guard result.terminationStatus.isSuccess else {
        throw ValidationError("docker \(arguments[0]) failed (\(result.terminationStatus)). See autobahn.log.")
    }
}

func openLog(_ url: URL) throws -> FileHandle {
    try Data().write(to: url)
    return try FileHandle(forWritingTo: url)
}

func elapsed(since start: ContinuousClock.Instant) -> String {
    let duration = start.duration(to: .now).components
    return String(format: "%.1fs", Double(duration.seconds) + Double(duration.attoseconds) / 1e18)
}
