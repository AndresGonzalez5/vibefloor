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
        XCTAssertEqual(try resumeArguments(transcript: [Line.prompt, Line.reply("low")]), "--effort low")
        XCTAssertEqual(try resumeArguments(transcript: []), "--effort low")
        XCTAssertEqual(try resumeArguments(transcript: nil), "--effort low")
    }

    func testAResumedSessionWithoutAnEffortGetsNone() throws {
        XCTAssertEqual(try resumeArguments(transcript: [Line.prompt, Line.reply("low")], effort: nil), "")
    }

    /// Whether Claude saved the level (`/effort high`) or not (`/effort max`).
    func testAResumedSessionKeepsALevelPickedWithEffort() throws {
        let saved = Line.output("Set effort level to high (saved as your default for new sessions): Comprehensive")
        let thisSessionOnly = Line.output("Set effort level to max (this session only): Maximum capability")

        XCTAssertEqual(try resumeArguments(transcript: [Line.reply("low"), saved]), "--effort high")
        XCTAssertEqual(try resumeArguments(transcript: [Line.reply("low"), thisSessionOnly]), "--effort max")
        XCTAssertEqual(try resumeArguments(transcript: [thisSessionOnly, Line.prompt, Line.reply("max")]), "--effort max")
        XCTAssertEqual(try resumeArguments(transcript: [Line.reply("low"), Line.output("Cancelled")]), "--effort low")
    }

    func testEffortAutoGoesBackToClaudesOwnDefault() throws {
        let auto = Line.output("Effort level set to auto")

        XCTAssertEqual(try resumeArguments(transcript: [Line.reply("low"), auto]), "")
        XCTAssertEqual(try resumeArguments(transcript: [auto, Line.prompt, Line.reply("medium")]), "--effort medium")
    }

    /// Changing only the model keeps the level, and its answer then names none.
    func testAResumedSessionKeepsItsLevelAfterAModelChange() throws {
        let sameLevel = Line.output("Set model to `Opus 5.6` and saved as your default for new sessions")
        let newLevel = Line.output("Set model to `Opus 5.6 (default)` and saved as your default for new sessions with `high` effort")

        XCTAssertEqual(try resumeArguments(transcript: [Line.reply("max"), sameLevel], effort: "max"), "--effort max")
        XCTAssertEqual(try resumeArguments(transcript: [Line.reply("max"), newLevel], effort: "max"), "--effort high")
    }

    /// The model picker on ⌥P and Shift+Up write nothing, but the next reply has the level.
    func testAResumedSessionKeepsALevelThatOnlyTheRepliesShow() throws {
        XCTAssertEqual(
            try resumeArguments(transcript: [Line.prompt, Line.reply("low"), Line.prompt, Line.reply("xhigh")]),
            "--effort xhigh"
        )
    }

    func testLevelsForASingleTurnAreNotKept() throws {
        let transcript = [
            Line.prompt, Line.reply("medium"),
            Line.prompt, Line.ultrathink, Line.reply("xhigh"),
            Line.reply("max", extra: #""attributionSkill":"deep","#),
            Line.reply("high", extra: #""isSidechain":true,"#),
        ]

        XCTAssertEqual(try resumeArguments(transcript: transcript), "--effort medium")
        XCTAssertEqual(try resumeArguments(transcript: transcript + [Line.prompt, Line.reply("high")]), "--effort high")
    }

    func testTheLevelAToolIsGivenIsNotTaken() throws {
        XCTAssertEqual(try resumeArguments(transcript: [Line.reply("medium", toolEffort: "max")]), "--effort medium")
    }

    /// A session about this very code quotes these lines, with escaped quotes.
    func testALevelInsideAMessageIsNotTaken() throws {
        let quoted = #"{"type":"user","message":{"content":"{\"type\":\"assistant\",\"effort\":\"max\"} <local-command-stdout>Set effort level to max "}}"#

        XCTAssertEqual(try resumeArguments(transcript: [Line.reply("low"), quoted]), "--effort low")
    }

    /// Lines as Claude Code writes them in a transcript, without the fields that don't matter here.
    private enum Line {
        static let prompt = #"{"type":"user","message":{"role":"user","content":"fix it"},"promptSource":"typed"}"#
        static let ultrathink = #"{"attachment":{"type":"ultrathink_effort"},"type":"attachment"}"#

        /// `toolEffort` is the level of a tool in the reply, such as the Agent tool.
        static func reply(_ level: String, extra: String = "", toolEffort: String = "low") -> String {
            #"{"message":{"role":"assistant","content":[{"type":"tool_use","input":{"effort":"\#(toolEffort)"}}]},\#(extra)"#
                + #""type":"assistant","uuid":"74ab","effort":"\#(level)","perTurnEffort":"\#(level)","madeBy":"model"}"#
        }

        static func output(_ text: String) -> String {
            #"{"type":"user","message":{"role":"user","content":"<local-command-stdout>\#(text)</local-command-stdout>"}}"#
        }
    }

    /// Runs the resume command in sh, with `echo` for Claude, and returns what
    /// follows `--resume <id>`. A nil transcript leaves the session without one.
    private func resumeArguments(transcript: [String]?, effort: String? = "low") throws -> String {
        let config = FileManager.default.temporaryDirectory.appendingPathComponent("claude config \(UUID())")
        defer { try? FileManager.default.removeItem(at: config) }
        let session = id.uuidString.lowercased()
        let project = config.appendingPathComponent("projects/-some-worktree")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try transcript?.map { $0 + "\n" }.joined()
            .write(to: project.appendingPathComponent("\(session).jsonl"), atomically: true, encoding: .utf8)
        XCTAssertNotNil(ClaudeLaunch.lastEffortScript)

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
