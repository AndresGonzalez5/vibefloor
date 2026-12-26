// ABOUTME: Holds a new workstream's first prompt in a private file until its Coding Agent starts.
// ABOUTME: The launch command claims the file, so the prompt is sent once and stays out of commands and logs.

import Foundation

enum FirstPromptStore {
    static var directory: URL {
        AppConstants.cacheDirectory.appendingPathComponent("first-prompts", isDirectory: true)
    }

    static func fileURL(for workstreamID: UUID) -> URL {
        directory.appendingPathComponent(workstreamID.uuidString.lowercased())
    }

    /// Where the launch moves the file to claim it. Only one launch can win the move.
    private static func claimedURL(for workstreamID: UUID) -> URL {
        fileURL(for: workstreamID).appendingPathExtension("sent")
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
        try? FileManager.default.removeItem(at: claimedURL(for: workstreamID))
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

    /// `command` as it should start the agent: with the saved prompt when one
    /// is waiting, unchanged otherwise.
    static func launchCommand(_ command: String, for workstreamID: UUID) -> String {
        guard isPending(for: workstreamID) else { return command }
        return claimingCommand(command, promptPath: fileURL(for: workstreamID).path, claimedPath: claimedURL(for: workstreamID).path)
    }

    /// POSIX sh that moves the prompt file aside, then runs `command` with its
    /// text as the last argument. tmux and the app rerun the same string when
    /// the agent exits; by then the file is gone and `command` runs without it.
    private static func claimingCommand(_ command: String, promptPath: String, claimedPath: String) -> String {
        let prompt = CommandBuilder.shellQuote(promptPath)
        let claimed = CommandBuilder.shellQuote(claimedPath)
        return "if mv -f \(prompt) \(claimed) 2>/dev/null; "
            + "then p=$(cat \(claimed)); rm -f \(claimed); \(command) -- \"$p\"; "
            + "else \(command); fi"
    }
}
