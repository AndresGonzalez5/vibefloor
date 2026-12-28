// ABOUTME: Builds the command that starts Claude Code in a workstream: resume its session, else start one.
// ABOUTME: Only a new session gets the first prompt; a resumed one keeps the effort it was last using.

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

    /// Claude forgets `--effort` when a session closes, so resuming passes it again:
    /// the level the session was last using, which `ff-last-effort` reads from its
    /// transcript. tmux, Retry and a respawn rerun the same string, so the script
    /// runs in it, and the level the workstream started on stands in if it can't.
    private var resumedEffort: String? {
        effort.map { effort in
            let option = "--effort \(CommandBuilder.shellQuote(effort))"
            guard let script = Self.lastEffortScript else { return option }
            let arguments = "\(workstreamID.uuidString.lowercased()) \(CommandBuilder.shellQuote(effort))"
            return "$(sh \(CommandBuilder.shellQuote(script.path)) \(arguments) 2>/dev/null || echo \(option))"
        }
    }

    static let lastEffortScript = Bundle.main.url(forResource: "ff-last-effort", withExtension: nil, subdirectory: "Scripts")
        ?? Bundle.main.url(forResource: "ff-last-effort", withExtension: nil)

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
