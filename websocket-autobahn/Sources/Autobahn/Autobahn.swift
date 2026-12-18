import ArgumentParser
import Dispatch
import Foundation

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

@main
struct Autobahn: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run the Autobahn WebSocket conformance client against Vapor Development."
    )

    @Argument(help: "Test profile (default: core).")
    var profile: Profile?

    @Option(parsing: .upToNextOption, help: "Run individual numeric case IDs, e.g. --cases 1.1.1 6.4.1.")
    var cases: [String] = []

    @Flag(help: "Use the existing Development debug build.")
    var skipBuild = false

    mutating func validate() throws {
        guard !self.cases.isEmpty else { return }
        guard self.profile == nil, self.cases.allSatisfy({ $0.wholeMatch(of: /[0-9]+(\.[0-9]+)+/) != nil }) else {
            throw ValidationError("Supply numeric case IDs with --cases and omit the profile.")
        }
    }

    func run() async throws {
        // Let Subprocess shut down Development and remove the container on Ctrl-C.
        let task = Task { try await self.runSuites() }
        let signals = [SIGINT, SIGTERM].map { number in
            _ = signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { task.cancel() }
            source.resume()
            return source
        }
        defer { for source in signals { source.cancel() } }
        do {
            try await task.value
        } catch {
            if task.isCancelled { throw ExitCode(130) }
            throw error
        }
    }

    private func runSuites() async throws {
        let suites = self.cases.isEmpty ? (self.profile ?? .core).suites : [Suite(cases: self.cases)]
        let start = ContinuousClock.now
        let runner = Runner()
        if !self.skipBuild {
            try await runner.build()
        }
        var status: Int32 = 0
        for suite in suites {
            try Task.checkCancellation()
            let result = try await runner.run(suite)
            status = max(status, result)
        }
        print("Total elapsed: \(elapsed(since: start))")
        if status != 0 { throw ExitCode(status) }
    }
}
