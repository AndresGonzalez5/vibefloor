// ABOUTME: Builds the command that starts Claude Code in a workstream: resume its session, else start one.
// ABOUTME: Only a new session gets the first prompt; both keep the chosen effort until one is picked inside Claude.

import Foundation

struct ClaudeLaunch {
    /// Path of the `claude` executable, quoted for sh if it needs it.
    var executable: String
    /// Doubles as the Claude session id.
    var workstreamID: UUID
    /// Nil when the CLI has no `--name`.
    var sessionName: String?
    var usesTmuxTeammates = false
    var bypassPermissions = false
    var effort: String?
    var systemPrompt: String?

    var resume: String {
        let command = [session("--resume").command, resumedEffort].compactMap(\.self).joined(separator: " ")
        return FirstPromptStore.resumeCommand(command, for: workstreamID)
    }

    var start: String {
        var command = session("--session-id")
        if let effort { command.option("--effort", effort) }
        return FirstPromptStore.startCommand(command.command, for: workstreamID)
    }

    /// Claude forgets `--effort` when a session closes, so resuming passes it again,
    /// unless the session has used /effort or /model. Those save the picked level
    /// in Claude's own settings, and the flag would undo it. tmux, Retry and a
    /// respawn rerun the same string, so sh does the check.
    private var resumedEffort: String? {
        effort.map { effort in
            "$(grep -qs -e '<command-name>/effort<' -e '<command-name>/model<' \(Self.transcript(of: workstreamID))"
                + " || echo --effort \(CommandBuilder.shellQuote(effort)))"
        }
    }

    /// Where Claude keeps a session's transcript, as an sh pattern: the folder is
    /// named after the working directory.
    static func transcript(of workstreamID: UUID) -> String {
        "\"${CLAUDE_CONFIG_DIR:-$HOME/.claude}\"/projects/*/\(workstreamID.uuidString.lowercased()).jsonl"
    }

    func command(shell: String = CommandBuilder.userShell) -> String {
        CommandBuilder.withFallback(resume, start, message: "Starting new session...", shell: shell)
    }

    private func session(_ flag: String) -> CommandBuilder {
        var command = CommandBuilder(executable)
        command.option(flag, workstreamID.uuidString.lowercased())
        if let sessionName { command.option("--name", sessionName) }
        if usesTmuxTeammates { command.option("--teammate-mode", "tmux") }
        if bypassPermissions { command.flag("--dangerously-skip-permissions") }
        if let systemPrompt { command.option("--append-system-prompt", systemPrompt) }
        return command
    }
}
