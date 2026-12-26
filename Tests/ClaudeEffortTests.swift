// ABOUTME: Tests which --effort value a workstream starts with for each Claude Code version.
// ABOUTME: Covers CLIs without the flag, without Extra high, and with both.

@testable import FactoryFloor
import XCTest

final class ClaudeEffortTests: XCTestCase {
    func testOlderCLIWithoutTheFlagStartsWithoutEffort() {
        let supported = ClaudeEffort.supportedLevels(inHelp: "--name <name>  Set a display name")

        XCTAssertEqual(supported, [])
        XCTAssertNil(ClaudeEffort.high.launchValue(supported: supported))
        XCTAssertNil(ClaudeEffort.extraHigh.launchValue(supported: supported))
    }

    func testExtraHighFallsBackToHighWhenTheCLILacksIt() {
        let supported = ClaudeEffort.supportedLevels(inHelp: "--effort <level>  Effort level (low, medium, high)")

        XCTAssertEqual(ClaudeEffort.high.launchValue(supported: supported), "high")
        XCTAssertEqual(ClaudeEffort.extraHigh.launchValue(supported: supported), "high")
    }

    func testCurrentCLITakesBothLevels() {
        let supported = ClaudeEffort.supportedLevels(inHelp: "--effort <level>  (low, medium, high, xhigh, max)")

        XCTAssertEqual(ClaudeEffort.high.launchValue(supported: supported), "high")
        XCTAssertEqual(ClaudeEffort.extraHigh.launchValue(supported: supported), "xhigh")
    }

    func testEffortSurvivesSavingTheWorkstream() throws {
        let workstream = Workstream(name: "coral-reef", effort: .extraHigh)
        let decoded = try JSONDecoder().decode(Workstream.self, from: JSONEncoder().encode(workstream))

        XCTAssertEqual(decoded.effort, .extraHigh)
    }

    func testWorkstreamSavedWithoutOrWithAnUnknownEffortStillLoads() throws {
        let encoded = try JSONEncoder().encode(Workstream(name: "coral-reef"))
        XCTAssertNil(try JSONDecoder().decode(Workstream.self, from: encoded).effort)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json["effort"] = "ultra"
        let unknown = try JSONSerialization.data(withJSONObject: json)
        XCTAssertNil(try JSONDecoder().decode(Workstream.self, from: unknown).effort)
    }
}
