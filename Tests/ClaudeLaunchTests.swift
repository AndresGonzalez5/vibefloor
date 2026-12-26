// ABOUTME: Tests the command that resumes a workstream's Claude session or starts a new one.
// ABOUTME: Covers which effort level each gets and which flags both share.

@testable import FactoryFloor
import XCTest

final class ClaudeLaunchTests: XCTestCase {
    private let id = UUID()

    func testANewSessionGetsTheEffort() {
        let launch = ClaudeLaunch(executable: "claude", workstreamID: id, effort: "xhigh")

        XCTAssertEqual(launch.start, "claude --session-id \(id.uuidString.lowercased()) --effort xhigh")
    }

    func testAResumedSessionKeepsTheEffortItStartedOn() throws {
        XCTAssertEqual(try resumeArguments(transcript: "fix the login bug"), "--effort low")
    }

    /// `--effort` on a resumed session would undo the level picked there.
    func testAResumedSessionKeepsAnEffortPickedInsideClaude() throws {
        XCTAssertEqual(try resumeArguments(transcript: "<command-name>/effort</command-name>"), "")
        XCTAssertEqual(try resumeArguments(transcript: "<command-name>/model</command-name>"), "")
    }

    func testAResumedSessionWithoutAnEffortGetsNone() throws {
        XCTAssertEqual(try resumeArguments(transcript: "fix the login bug", effort: nil), "")
    }

    /// Runs the resume command in sh, with `echo` for Claude, and returns what
    /// follows `--resume <id>`.
    private func resumeArguments(transcript: String, effort: String? = "low") throws -> String {
        let config = FileManager.default.temporaryDirectory.appendingPathComponent("claude config \(UUID())")
        defer { try? FileManager.default.removeItem(at: config) }
        let session = id.uuidString.lowercased()
        let project = config.appendingPathComponent("projects/-some-worktree")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try "{\"content\":\"\(transcript)\"}\n"
            .write(to: project.appendingPathComponent("\(session).jsonl"), atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ClaudeLaunch(executable: "echo", workstreamID: id, effort: effort).resume]
        process.environment = ["CLAUDE_CONFIG_DIR": config.path, "PATH": "/usr/bin:/bin"]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()

        let line = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let prefix = "--resume \(session)"
        XCTAssertTrue(line.hasPrefix(prefix), line)
        return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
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
