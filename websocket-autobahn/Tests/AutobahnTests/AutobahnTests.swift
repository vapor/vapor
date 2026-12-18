import Foundation
import Testing

@testable import Autobahn

@Test("Full runs all three profiles in order")
func profiles() throws {
    let profiles = Profile.full.suites
    #expect(profiles.map(\.name) == ["core", "limits", "compression"])
    #expect(profiles.map(\.count) == [247, 54, 216])
    let data = try profiles[0].configuration(port: 8765)
    let config = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(config["cases"] as? [String] == ["*"])
    #expect(config["exclude-cases"] as? [String] == ["9.*", "12.*", "13.*"])
    let servers = try #require(config["servers"] as? [[String: String]])
    #expect(servers.first?["agent"] == "Vapor")
    #expect(servers.first?["url"]?.hasSuffix(":8765/autobahn/echo") == true)
}

@Test("Select cases once and reject invalid combinations")
func selectCases() throws {
    let command = try Autobahn.parse(["--cases", "1.1.1", "2.1", "2.1", "--skip-build"])
    #expect(command.skipBuild)
    #expect(Suite(cases: command.cases).cases == ["1.1.1", "2.1"])
    #expect(throws: (any Error).self) { try Autobahn.parse(["--cases", "1.*"]) }
    #expect(throws: (any Error).self) { try Autobahn.parse(["limits", "--cases", "9.1.1"]) }
}

@Test(
    "Only OK and informational results pass both checks",
    arguments: [
        ("OK", "OK", 0),
        ("INFORMATIONAL", "INFORMATIONAL", 0),
        ("OK", "INFORMATIONAL", 0),
        ("INFORMATIONAL", "OK", 0),
        ("NON-STRICT", "OK", 1),
        ("OK", "NON-STRICT", 1),
        ("NON-STRICT", "INFORMATIONAL", 1),
        ("INFORMATIONAL", "FAILED", 1),
        ("UNIMPLEMENTED", "OK", 1),
        ("OK", "WRONG CODE", 1),
        ("UNKNOWN", "OK", 1),
    ]
)
func strictResults(behavior: String, close: String, expected: Int) throws {
    let data = Data(
        #"{"Vapor":{"3.2":{"behavior":"\#(behavior)","behaviorClose":"\#(close)"}}}"#.utf8)
    let report = try Report(suite: Suite(cases: ["3.2"]), data: data)
    #expect(report.status == Int32(expected))
}

@Test("Missing compression support and failed close checks fail the suite")
func outcomes() throws {
    let data = Data(
        #"""
        {
            "Vapor": {
                "1.1.1": {"behavior":"OK", "behaviorClose":"OK", "remoteCloseCode":1000},
                "3.2": {"behavior":"NON-STRICT", "behaviorClose":"OK"},
                "7.1.6": {"behavior":"INFORMATIONAL", "behaviorClose":"INFORMATIONAL"},
                "12.1.1": {"behavior":"UNIMPLEMENTED", "behaviorClose":"OK"},
                "13.1.1": {"behavior":"UNIMPLEMENTED", "behaviorClose":"FAILED"},
                "9.1.4": {"behavior":"FAILED", "behaviorClose":"FAILED", "remoteCloseCode":1009},
                "5.1": {"behavior":"OK", "behaviorClose":"WRONG CODE"},
                "4.1.1": {"behavior":"UNIMPLEMENTED", "behaviorClose":"OK"}
            }
        }
        """#.utf8)
    let suite = Suite(cases: ["1.1.1", "3.2", "7.1.6", "12.1.1", "13.1.1", "9.1.4", "5.1", "4.1.1"])
    let report = try Report(suite: suite, data: data)
    #expect(report.status == 1)
    #expect(report.counts == ["OK": 1, "NON-STRICT": 1, "INFORMATIONAL": 1, "failed": 5])
}

@Test("Missing, partial and mismatched results cannot pass")
func completeness() throws {
    let data = Data(#"{"Vapor":{"2.1":{"behavior":"OK","behaviorClose":"OK"}}}"#.utf8)
    let suite = Suite(cases: ["2.1"])
    #expect(try Report(suite: suite, data: data).status == 0)
    #expect(try Report(suite: suite, data: Data("{}".utf8)).status == 2)
    #expect(try Report(suite: Suite(cases: ["2.2"]), data: data).status == 2)
    #expect(try Report(suite: Suite(cases: ["2.1", "2.2"]), data: data).status == 2)
    #expect(throws: DecodingError.self) { try Report(suite: suite, data: Data("bad report".utf8)) }
}
