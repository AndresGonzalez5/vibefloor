// ABOUTME: Builds the command that starts Claude Code in a workstream: resume its session, else start one.
// ABOUTME: Only a new session gets the chosen effort and the first prompt.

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
        FirstPromptStore.resumeCommand(session("--resume").command, for: workstreamID)
    }

    var start: String {
        var command = session("--session-id")
        // Not on resume: `--effort` would undo a level picked with /effort.
        if let effort { command.option("--effort", effort) }
        return FirstPromptStore.startCommand(command.command, for: workstreamID)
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
