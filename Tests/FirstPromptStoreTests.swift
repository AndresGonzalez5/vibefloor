// ABOUTME: Tests that a workstream's first prompt reaches the agent intact, once, and stays private.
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
        XCTAssertEqual(FirstPromptStore.launchCommand("claude --session-id x", for: workstreamID), "claude --session-id x")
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

        let command = FirstPromptStore.launchCommand("claude --session-id x", for: workstreamID)
        XCTAssertNotEqual(command, "claude --session-id x")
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

    func testResumedSessionLeavesThePromptAlone() throws {
        try FirstPromptStore.save("fix the login bug", for: workstreamID)
        let claude = try makeFakeClaude(resumeWorks: true)

        try run(agentCommand(claude: claude, shell: "/bin/bash"))

        XCTAssertEqual(try calls(), [["--resume", "id"]])
        XCTAssertTrue(FirstPromptStore.isPending(for: workstreamID))
    }

    /// Runs the same command string twice, as tmux and the app do when the agent exits.
    private func assertPromptsArriveOnce(shell: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let claude = try makeFakeClaude(resumeWorks: false)
        for prompt in Self.prompts {
            try? FileManager.default.removeItem(at: logURL)
            try FirstPromptStore.save(prompt, for: workstreamID)
            let command = agentCommand(claude: claude, shell: shell)

            try run(command)
            XCTAssertFalse(FirstPromptStore.isPending(for: workstreamID), file: file, line: line)
            try run(command)

            let label = String(prompt.prefix(40))
            XCTAssertEqual(try calls(), [
                ["--resume", "id"],
                ["--session-id", "id", "--effort", "xhigh", "--", prompt],
                ["--resume", "id"],
                ["--session-id", "id", "--effort", "xhigh"],
            ], label, file: file, line: line)
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: FirstPromptStore.directory.path)
            .filter { $0.hasPrefix(workstreamID.uuidString.lowercased()) }
        XCTAssertEqual(leftovers, [], file: file, line: line)
    }

    /// The shape `buildClaudeCommand` gives the agent: resume first, else start fresh.
    private func agentCommand(claude: URL, shell: String) -> String {
        let executable = CommandBuilder.shellQuote(claude.path)
        var resume = CommandBuilder(executable)
        resume.option("--resume", "id")
        var fresh = CommandBuilder(executable)
        fresh.option("--session-id", "id")
        fresh.option("--effort", "xhigh")
        return CommandBuilder.withFallback(
            resume.command,
            FirstPromptStore.launchCommand(fresh.command, for: workstreamID),
            message: "Starting new session...",
            shell: shell
        )
    }

    private var logURL: URL {
        sandbox.appendingPathComponent("calls")
    }

    /// Logs each call's arguments, NUL-separated, with an empty record after the last.
    private func makeFakeClaude(resumeWorks: Bool) throws -> URL {
        let url = sandbox.appendingPathComponent("fake claude")
        let script = """
        #!/bin/sh
        printf '%s\\0' "$@" >> \(CommandBuilder.shellQuote(logURL.path))
        printf 'END\\0' >> \(CommandBuilder.shellQuote(logURL.path))
        if [ "$1" = --resume ]; then exit \(resumeWorks ? 0 : 1); fi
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

    /// Ghostty hands the command to sh.
    private func run(_ command: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
    }
}
