// ABOUTME: Tests that a workstream's first prompt reaches the agent intact, once, stays private and isn't lost.
// ABOUTME: Runs the real launch command through sh and login shells against a fake claude.

@testable import FactoryFloor
import XCTest

final class FirstPromptStoreTests: XCTestCase {
    private var workstreamID = UUID()
    private var sandbox = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        workstreamID = UUID()
        // The space checks that paths are quoted.
        sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("first prompt \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }

    override func tearDown() {
        FirstPromptStore.remove(for: workstreamID)
        try? FileManager.default.removeItem(at: sandbox)
    }

    // MARK: - File

    func testBlankPromptSavesNothing() throws {
        try FirstPromptStore.save(" \n\t ", for: workstreamID)

        XCTAssertFalse(FirstPromptStore.isPending(for: workstreamID))
        XCTAssertEqual(FirstPromptStore.resumeCommand("claude --resume x", for: workstreamID), "claude --resume x")
        XCTAssertEqual(FirstPromptStore.startCommand("claude --session-id x", for: workstreamID), "claude --session-id x")
    }

    func testFileIsReadableOnlyByTheUser() throws {
        try FirstPromptStore.save("fix the login bug", for: workstreamID)

        let fm = FileManager.default
        let file = try fm.attributesOfItem(atPath: FirstPromptStore.fileURL(for: workstreamID).path)
        let directory = try fm.attributesOfItem(atPath: FirstPromptStore.directory.path)
        XCTAssertEqual(file[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(directory[.posixPermissions] as? Int, 0o700)
    }

    func testRemoveDropsAnUnsentPrompt() throws {
        try FirstPromptStore.save("fix the login bug", for: workstreamID)
        FirstPromptStore.remove(for: workstreamID)

        XCTAssertFalse(FirstPromptStore.isPending(for: workstreamID))
    }

    /// `claude -- doctor` runs the doctor subcommand instead of prompting.
    func testLoneWordIsPaddedSoItIsNotASubcommand() {
        XCTAssertEqual(FirstPromptStore.fileContents(for: "doctor\n"), "doctor ")
        XCTAssertEqual(FirstPromptStore.fileContents(for: " fix it \n"), "fix it")
        XCTAssertEqual(FirstPromptStore.fileContents(for: "a\0b c"), "ab c")
    }

    func testCommandNeverContainsThePromptText() throws {
        try FirstPromptStore.save("secret-token-in-a-paste", for: workstreamID)

        let command = launch(claude: URL(fileURLWithPath: "/usr/bin/claude")).command(shell: "/bin/zsh")
        XCTAssertTrue(command.contains("first-prompts"))
        XCTAssertFalse(command.contains("secret-token-in-a-paste"))
    }

    // MARK: - Launch

    private static let prompts = [
        "fix the login bug",
        "it's \"quoted\" $HOME `id` $(id) \\ back\\\\slash !hist %s %%",
        "first line\nsecond line\n\n  indented\twith a tab",
        "-p --help",
        "'; touch /tmp/should-not-exist; '",
        "(a) {b} [c]* ? ~ #{pane_id} #(date) ; \\; end;",
        "diseño 🚀 日本語",
        String(repeating: "a long paste with 'quotes' and $vars\n", count: 5000) + "end",
    ]

    func testPromptArrivesIntactAndOnceThroughZsh() throws {
        try assertPromptsArriveOnce(shell: "/bin/zsh")
    }

    func testPromptArrivesIntactAndOnceThroughBash() throws {
        try assertPromptsArriveOnce(shell: "/bin/bash")
    }

    func testPromptArrivesIntactAndOnceThroughFish() throws {
        let fish = "/opt/homebrew/bin/fish"
        guard FileManager.default.fileExists(atPath: fish) else { throw XCTSkip("Fish not installed at \(fish)") }
        try assertPromptsArriveOnce(shell: fish)
    }

    /// Claude is missing, crashes, or is closed at its trust or login screen.
    func testLaunchThatNeverTakesThePromptKeepsItForTheNextOne() throws {
        try FirstPromptStore.save("fix the login bug", for: workstreamID)
        let claude = try makeFakeClaude()
        let command = launch(claude: claude).command(shell: "/bin/bash")

        try setNextStarts([.quitsBeforeThePrompt, .crashes, .takesThePrompt])
        for _ in 1 ... 2 {
            try run(command)
            XCTAssertTrue(FirstPromptStore.isPending(for: workstreamID))
        }
        try FileManager.default.moveItem(at: claude, to: sandbox.appendingPathComponent("moved"))
        XCTAssertEqual(try run(command), 127)
        XCTAssertTrue(FirstPromptStore.isPending(for: workstreamID))

        try FileManager.default.moveItem(at: sandbox.appendingPathComponent("moved"), to: claude)
        try run(command)
        XCTAssertFalse(FirstPromptStore.isPending(for: workstreamID))
        try run(command)
        XCTAssertEqual(try promptsReceived(), ["fix the login bug", "fix the login bug", "fix the login bug", nil])
    }

    /// The app or the Mac can stop while Claude works, before the command gets to clean up.
    func testTakenPromptIsNotSentAgainAfterTheLaunchIsKilled() throws {
        try FirstPromptStore.save("fix the login bug", for: workstreamID)
        let claude = try makeFakeClaude()
        try writeTranscript()

        try run(launch(claude: claude).command(shell: "/bin/bash"))

        XCTAssertFalse(FirstPromptStore.isPending(for: workstreamID))
        XCTAssertEqual(try promptsReceived(), [nil])
    }

    func testHookDropsThePromptOnceClaudeTakesIt() throws {
        try FirstPromptStore.save("fix the login bug", for: workstreamID)

        try runHook(event: "SessionStart")
        XCTAssertTrue(FirstPromptStore.isPending(for: workstreamID))

        try runHook(event: "UserPromptSubmit")
        XCTAssertFalse(FirstPromptStore.isPending(for: workstreamID))
    }

    func testLaunchTellsTheHookWhereThePromptIs() throws {
        try FirstPromptStore.save("fix the login bug", for: workstreamID)
        let claude = try makeFakeClaude()
        try setNextStarts([.crashes])

        try run(launch(claude: claude).command(shell: "/bin/bash"))

        let path = try String(contentsOf: sandbox.appendingPathComponent("prompt-path"), encoding: .utf8)
        XCTAssertEqual(path, FirstPromptStore.fileURL(for: workstreamID).path)
    }

    /// Runs the same command string twice, as tmux and the app do when the agent exits.
    private func assertPromptsArriveOnce(shell: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let claude = try makeFakeClaude()
        let id = workstreamID.uuidString.lowercased()
        for prompt in Self.prompts {
            try? FileManager.default.removeItem(at: logURL)
            try? FileManager.default.removeItem(at: configURL)
            try FirstPromptStore.save(prompt, for: workstreamID)
            try setNextStarts([.takesThePrompt])
            let command = launch(claude: claude).command(shell: shell)

            try run(command)
            XCTAssertFalse(FirstPromptStore.isPending(for: workstreamID), file: file, line: line)
            try run(command)

            let label = String(prompt.prefix(40))
            XCTAssertEqual(try calls(), [
                ["--resume", id, "--effort", "xhigh"],
                ["--session-id", id, "--effort", "xhigh", "--", prompt],
                ["--resume", id, "--effort", "xhigh"],
                ["--session-id", id, "--effort", "xhigh"],
            ], label, file: file, line: line)
        }
    }

    private func launch(claude: URL) -> ClaudeLaunch {
        ClaudeLaunch(executable: CommandBuilder.shellQuote(claude.path), workstreamID: workstreamID, effort: "xhigh")
    }

    // MARK: - Fake claude

    private enum Start: String {
        case quitsBeforeThePrompt = "0"
        case crashes = "1"
        case takesThePrompt = "take"
    }

    private var logURL: URL {
        sandbox.appendingPathComponent("calls")
    }

    /// Stands in for `~/.claude`.
    private var configURL: URL {
        sandbox.appendingPathComponent("claude config")
    }

    private var startsURL: URL {
        sandbox.appendingPathComponent("starts")
    }

    /// What the next `--session-id` runs do. Later ones quit with status 0.
    private func setNextStarts(_ starts: [Start]) throws {
        try starts.map { $0.rawValue + "\n" }.joined().write(to: startsURL, atomically: true, encoding: .utf8)
    }

    private func writeTranscript() throws {
        let project = configURL.appendingPathComponent("projects/-some-worktree")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try "{}".write(to: project.appendingPathComponent("\(workstreamID.uuidString.lowercased()).jsonl"), atomically: true, encoding: .utf8)
    }

    /// Logs each call's arguments, NUL-separated, with an empty record after
    /// the last. Never resumes, so that every run gets to start a session.
    private func makeFakeClaude() throws -> URL {
        let url = sandbox.appendingPathComponent("fake claude")
        let log = CommandBuilder.shellQuote(logURL.path)
        let starts = CommandBuilder.shellQuote(startsURL.path)
        let script = """
        #!/bin/sh
        printf '%s\\0' "$@" >> \(log)
        printf 'END\\0' >> \(log)
        if [ "$1" = --resume ]; then exit 1; fi
        printf '%s' "$FF_FIRST_PROMPT" > \(CommandBuilder.shellQuote(sandbox.appendingPathComponent("prompt-path").path))
        next=$(head -n 1 \(starts) 2>/dev/null)
        tail -n +2 \(starts) > \(starts).rest 2>/dev/null && mv \(starts).rest \(starts)
        if [ "$next" = take ]; then
          mkdir -p "$CLAUDE_CONFIG_DIR/projects/-some-worktree"
          echo '{}' > "$CLAUDE_CONFIG_DIR/projects/-some-worktree/$2.jsonl"
          exit 0
        fi
        exit ${next:-0}
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    private func calls() throws -> [[String]] {
        let log = try String(contentsOf: logURL, encoding: .utf8)
        var result: [[String]] = []
        var current: [String] = []
        for argument in log.components(separatedBy: "\0").dropLast() {
            if argument == "END" {
                result.append(current)
                current = []
            } else {
                current.append(argument)
            }
        }
        return result
    }

    /// The prompt each new session got, or nil for one started without.
    private func promptsReceived() throws -> [String?] {
        try calls().filter { $0.first == "--session-id" }.map { call in
            call.firstIndex(of: "--").map { call[$0 + 1] }
        }
    }

    // MARK: - Processes

    /// Ghostty hands the command to sh.
    @discardableResult
    private func run(_ command: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ProcessInfo.processInfo.environment.merging(["CLAUDE_CONFIG_DIR": configURL.path]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Runs the bundled hook script as Claude does, with no app listening.
    private func runHook(event: String) throws {
        let input = sandbox.appendingPathComponent("hook-input")
        try #"{"session_id":"x","hook_event_name":"\#(event)","prompt":"fix it"}"#.write(to: input, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Resources/Scripts/ff-hook").path,
        ]
        process.environment = ["HOME": sandbox.path, "PATH": "/usr/bin:/bin", "FF_FIRST_PROMPT": FirstPromptStore.fileURL(for: workstreamID).path]
        process.standardInput = try FileHandle(forReadingFrom: input)
        try process.run()
        process.waitUntilExit()
    }
}
