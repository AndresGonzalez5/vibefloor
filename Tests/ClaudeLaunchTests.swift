// ABOUTME: Tests the command that resumes a workstream's Claude session or starts a new one.
// ABOUTME: Covers which of the two gets the effort level and which flags both share.

@testable import FactoryFloor
import XCTest

final class ClaudeLaunchTests: XCTestCase {
    private let id = UUID()

    /// `--effort` on a resumed session would undo a level picked with /effort.
    func testOnlyANewSessionGetsTheEffort() {
        let launch = ClaudeLaunch(executable: "claude", workstreamID: id, effort: "xhigh")
        let session = id.uuidString.lowercased()

        XCTAssertEqual(launch.resume, "claude --resume \(session)")
        XCTAssertEqual(launch.start, "claude --session-id \(session) --effort xhigh")
    }

    func testBothGetTheOtherFlags() {
        let launch = ClaudeLaunch(
            executable: "claude",
            workstreamID: id,
            sessionName: "coral reef",
            usesTmuxTeammates: true,
            bypassPermissions: true,
            systemPrompt: "stay here"
        )
        let session = id.uuidString.lowercased()
        let flags = "--name 'coral reef' --teammate-mode tmux --dangerously-skip-permissions --append-system-prompt 'stay here'"

        XCTAssertEqual(launch.resume, "claude --resume \(session) \(flags)")
        XCTAssertEqual(launch.start, "claude --session-id \(session) \(flags)")
    }
}
