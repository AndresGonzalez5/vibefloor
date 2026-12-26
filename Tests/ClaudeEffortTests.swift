// ABOUTME: Tests which --effort value a workstream starts with for each Claude Code version.
// ABOUTME: Covers the cycle, the stored default, and CLIs without the flag or without some levels.

@testable import FactoryFloor
import XCTest

final class ClaudeEffortTests: XCTestCase {
    func testOlderCLIWithoutTheFlagStartsWithoutEffort() {
        let supported = ClaudeEffort.supportedLevels(inHelp: "--name <name>  Set a display name")

        XCTAssertEqual(supported, [])
        XCTAssertNil(ClaudeEffort.high.launchValue(supported: supported))
        XCTAssertNil(ClaudeEffort.extraHigh.launchValue(supported: supported))
    }

    func testALevelTheCLILacksFallsBackToTheClosestOneBelow() {
        let supported = ClaudeEffort.supportedLevels(inHelp: "--effort <level>  Effort level (low, medium, high, max)")

        XCTAssertEqual(supported, [.low, .medium, .high, .max])
        XCTAssertEqual(ClaudeEffort.extraHigh.launchValue(supported: supported), "high")
        XCTAssertEqual(ClaudeEffort.max.launchValue(supported: supported), "max")
        XCTAssertNil(ClaudeEffort.low.launchValue(supported: [.high]))
    }

    /// The text of `claude --help` around the flag, line break included.
    func testCurrentCLITakesEveryLevel() {
        let supported = ClaudeEffort.supportedLevels(inHelp: """
          --debug-file <path>       Write debug logs (implicitly enables debug mode, high detail)
          --effort <level>          Effort level for the current session (low, medium,
                                    high, xhigh, max)
          --fallback-model <model>  Fall back (only works with --print)
        """)

        XCTAssertEqual(supported, Set(ClaudeEffort.allCases))
        XCTAssertEqual(
            ClaudeEffort.allCases.map { $0.launchValue(supported: supported) },
            ["low", "medium", "high", "xhigh", "max"]
        )
    }

    func testCyclesThroughEveryLevelAndBackToTheFirst() {
        XCTAssertEqual(ClaudeEffort.high.next, .extraHigh)
        XCTAssertEqual(ClaudeEffort.extraHigh.next, .max)
        XCTAssertEqual(ClaudeEffort.max.next, .low)
        XCTAssertEqual(ClaudeEffort.low.next, .medium)
        XCTAssertEqual(ClaudeEffort.medium.next, .high)
    }

    func testDefaultIsHighUntilOneIsSet() {
        XCTAssertEqual(ClaudeEffort(storedDefault: ""), .high)
        XCTAssertEqual(ClaudeEffort(storedDefault: "ultra"), .high)
        XCTAssertEqual(ClaudeEffort(storedDefault: "low"), .low)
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
