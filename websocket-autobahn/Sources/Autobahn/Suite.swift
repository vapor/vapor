import ArgumentParser
import Foundation

enum Profile: String, CaseIterable, ExpressibleByArgument {
    case core, limits, compression, full

    // These counts belong to the pinned Autobahn Testsuite image.
    var suites: [Suite] {
        switch self {
        case .core: [Suite(name: "core", cases: ["*"], excluded: ["9.*", "12.*", "13.*"], count: 247)]
        case .limits: [Suite(name: "limits", cases: ["9.*"], count: 54)]
        case .compression: [Suite(name: "compression", cases: ["12.*", "13.*"], count: 216)]
        case .full: Self.core.suites + Self.limits.suites + Self.compression.suites
        }
    }
}

struct Suite: Sendable {
    let name: String
    let cases: [String]
    let excluded: [String]
    let count: Int

    init(name: String, cases: [String], excluded: [String] = [], count: Int) {
        self.name = name
        self.cases = cases
        self.excluded = excluded
        self.count = count
    }

    init(cases: [String]) {
        let unique = Set(cases)
        self.init(name: "custom", cases: unique.sorted(), count: unique.count)
    }

    func configuration(port: Int) throws -> Data {
        #if os(Linux)
        let host = "127.0.0.1"
        #else
        let host = "host.docker.internal"
        #endif
        let spec: [String: Any] = [
            "outdir": "/reports",
            "servers": [["agent": "Vapor", "url": "ws://\(host):\(port)/autobahn/echo"]],
            "cases": self.cases,
            "exclude-cases": self.excluded,
            "exclude-agent-cases": [:],
        ]
        return try JSONSerialization.data(withJSONObject: spec, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

struct Report {
    struct Result: Decodable {
        let behavior: String
        let behaviorClose: String
        let remoteCloseCode: Int?

        func outcome(for id: String) -> String {
            guard ["OK", "INFORMATIONAL"].contains(self.behaviorClose) else { return "failed" }
            switch self.behavior {
            case "OK", "NON-STRICT", "INFORMATIONAL":
                return self.behavior
            case "UNIMPLEMENTED" where id.hasPrefix("12.") || id.hasPrefix("13."):
                return "compression skipped"
            default:
                return "failed"
            }
        }
    }

    let suite: Suite
    let results: [String: Result]
    let counts: [String: Int]

    init(suite: Suite, data: Data) throws {
        let index = try JSONDecoder().decode([String: [String: Result]].self, from: data)
        self.suite = suite
        self.results = index["Vapor"] ?? [:]
        self.counts = Dictionary(grouping: self.results) { id, result in result.outcome(for: id) }.mapValues(\.count)
    }

    var status: Int32 {
        // wstest can exit successfully after losing the server partway through.
        guard self.results.count == self.suite.count else { return 2 }
        if self.suite.name == "custom", Set(self.results.keys) != Set(self.suite.cases) { return 2 }
        return self.counts["failed"] == nil ? 0 : 1
    }

    func printSummary() {
        let summary = self.counts.map { "\($0.value) \($0.key)" }.sorted().joined(separator: ", ")
        print("\(self.results.count)/\(self.suite.count) cases reported. \(summary)")
        for (id, result) in self.results.sorted(by: { $0.key.compare($1.key, options: .numeric) == .orderedAscending })
        where result.outcome(for: id) == "failed" {
            let code = result.remoteCloseCode.map(String.init) ?? "none"
            print("  \(id): \(result.behavior), close \(result.behaviorClose) (code \(code))")
        }
        if self.status == 2 { print("Incomplete suite. Check autobahn.log and development.log.") }
    }
}
