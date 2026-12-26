// ABOUTME: Holds a new workstream's first prompt in a private file until Claude has taken it.
// ABOUTME: A launch that fails keeps the file, so the prompt isn't lost, and a taken prompt is never sent again.

import Foundation

enum FirstPromptStore {
    static var directory: URL {
        AppConstants.cacheDirectory.appendingPathComponent("first-prompts", isDirectory: true)
    }

    static func fileURL(for workstreamID: UUID) -> URL {
        directory.appendingPathComponent(workstreamID.uuidString.lowercased())
    }

    /// Saves the prompt for the workstream's first launch. A blank one saves nothing.
    static func save(_ prompt: String, for workstreamID: UUID) throws {
        guard let contents = fileContents(for: prompt) else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = fileURL(for: workstreamID).path
        guard fm.createFile(atPath: path, contents: Data(contents.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path])
        }
    }

    static func isPending(for workstreamID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: workstreamID).path)
    }

    static func remove(for workstreamID: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: workstreamID))
    }

    /// What goes in the file, or nil for a blank prompt.
    static func fileContents(for prompt: String) -> String? {
        // A command argument can't carry NUL.
        let trimmed = prompt
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Claude Code runs a lone word such as "doctor" or "update" as a
        // subcommand, even after `--`. A trailing space keeps it a prompt.
        return trimmed.contains(where: \.isWhitespace) ? trimmed : trimmed + " "
    }

    // Two signs say that Claude has taken the prompt, and either one deletes the
    // file: `ff-hook` does it on UserPromptSubmit, and the launch command does it
    // when the session has a transcript, which Claude writes with its first
    // prompt. A launch that stops earlier (no `claude`, a crash, quitting at the
    // trust or login screen) leaves neither, so the next one sends the prompt.
    //
    // tmux, Retry and a respawn rerun the same string, so sh does these checks.

    /// The resume command, which first drops a prompt that was already taken.
    static func resumeCommand(_ command: String, for workstreamID: UUID) -> String {
        guard isPending(for: workstreamID) else { return command }
        let transcript = "\"${CLAUDE_CONFIG_DIR:-$HOME/.claude}\"/projects/*/\(workstreamID.uuidString.lowercased()).jsonl"
        return "taken() { ls \(transcript) >/dev/null 2>&1 && rm -f \(quotedPath(for: workstreamID)); }; "
            + "taken; \(command)"
    }

    /// The command for a new session, with the prompt as its last argument
    /// while the file is there. Runs in the same sh as `resumeCommand`.
    static func startCommand(_ command: String, for workstreamID: UUID) -> String {
        guard isPending(for: workstreamID) else { return command }
        let path = quotedPath(for: workstreamID)
        return "if p=$(cat \(path) 2>/dev/null); "
            + "then FF_FIRST_PROMPT=\(path) \(command) -- \"$p\"; s=$?; taken; exit $s; "
            + "else \(command); fi"
    }

    private static func quotedPath(for workstreamID: UUID) -> String {
        CommandBuilder.shellQuote(fileURL(for: workstreamID).path)
    }
}
