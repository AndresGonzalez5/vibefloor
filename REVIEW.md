# Review instructions

Review-only rules for this app. Project conventions live in `AGENTS.md` (`CLAUDE.md` points to it), and the reasons behind the terminal and sidebar code in `docs/terminal-spawning.md` and `docs/agent-roster.md`. This file only says what to flag, at what severity, and what to skip. The rules come from defects found in this app. When the same miss shows up twice, add a rule here.

## What Important means here

Important means fix before merging. The app deletes directories, runs commands and keeps long agent sessions alive, so reserve it for changes that could lose the user's work, run something they did not approve, stop something they left running, or show a state that is not true. Concretely:

### Losing work

- A delete that can reach the project's own directory, or any path not checked to be a worktree. That covers `git worktree remove --force`, `removeItem`, `branch -D`, `reset --hard` and `clean -fd`. A workstream has no `worktreePath` until its worktree exists. Falling back to the project directory is fine to open a terminal, never to delete.
- A delete that carries on after git refused it, or a "nothing to lose" check that passes because git failed. `GitOperations.run` returns nil on any error, and nil is not the same as "no changes".
- A destructive action with no confirmation, or a confirmation that does not say what will be lost.
- A live agent, terminal or dev server stopped by something passive: switching workstream, tab or Space, a refresh, or a command that came out different when rebuilt. Coming back to a workspace uses `attachAgentSurface`. `ensureSurface` kills the running process, so it is only for an explicit restart.
- A change to `Project`, `Workstream` or another saved type that older saved data cannot decode. `ProjectStore.load` returns an empty list on any error, and the next save overwrites the real one. New fields are optional or read with `decodeIfPresent`. `Project` has no custom decoder, so a default value on a non-optional field is not enough.
- A first prompt that can be lost or sent twice. `FirstPromptStore` keeps it until Claude has taken it; resume, retry, respawn and tmux all rerun the same command.
- A write to a file the user owns (`~/.claude/settings.json`, `~/.config/opencode/`, `.git/info/exclude`) that drops entries that are not ours, overwrites a file it could not parse, or is not atomic.

### Running commands

- A command that comes from the repository and can run without `ScriptTrust.isApproved`. This covers every config file and key, not only setup, run and teardown. A new command also has to be part of `ScriptTrust.fingerprint`, or editing it keeps the old approval.
- A path, branch, name or prompt placed in a shell string without `CommandBuilder.shellQuote`, or passed to git where a leading `-` would be read as an option. Prefer `Process` with an argument array.
- A shell command that only works in zsh. Users also have bash and Fish: operators belong in the inner `sh -c`, quoted with `shellQuote(_:forShell:)`.
- Permission prompts skipped in a workstream where the user did not ask for it. Quick actions skip them on purpose.
- The hook listener bound to anything but loopback, or a hook event that does more than update status. Any process on the Mac can post to it.
- JavaScript enabled in the Markdown view, or the embedded browser opening anything but `http` and `https`.
- Data sent off the Mac. This fork removed crash reporting and usage analytics; a merge from upstream can bring them back.
- Prompt text, file contents or secrets in a log, including `LaunchLogger`.

### Processes and state

- A process that outlives its workstream. Stopping, restarting, removing and purging all have to end the tmux session, the process tree and the run-state file. `WorkstreamArchiver` does this in `remove`, `purge` and `killRunProcesses`, so something new has to be added to all three.
- An old dev server's teardown that deletes the new one's state. Run-state files carry a `generation`; use `removeIfGenerationMatches`.
- `waitUntilExit()` called before reading the pipes, when the output can pass 64 KB. The child blocks on the full pipe and both wait forever. `GitOperations.run` reads first.
- Git, `gh`, `ps` or large file reads added on the main thread, where a big repository freezes the window.
- A background result applied after the user moved on to another workstream, mode or file, with no check that it is still the current one.
- A loading or busy state that only one event can clear. If that event is lost, the screen is stuck.
- An agent state with no way out when its end event never arrives. Claude sends no `Stop` when the user interrupts it, and `ff-hook` drops events that take over a second.
- A quick action, a subagent or another session changing the main agent's row, roster or saved session id.
- A Ghostty surface used after `destroy()` or off the main thread, or a surface, web view or file watcher kept after its tab or workstream is gone.
- `factoryfloor-opencode.js` changed without raising `pluginVersion` in `OpencodePluginInstaller`. People who already have the plugin never get the change.

A change that matches one of these is Important even when the fix is small. Everything else is Nit at most.

## Pre-existing

If the defect is not introduced by this diff, report it as Pre-existing, never as Important. Do not report it when `TODO.md` or the PR already covers it, unless this diff makes it worse.

This repository is public. With `--comment`, leave out any security problem that is already on `main` and report it only in the terminal.

## Cap the nits

Report at most three Nits per review. Prefer, in this order:

- A user-facing string missing from one of the five locales, or passed as `String` to a view that shows it with `Text(title)`: SwiftUI does not translate it. No check in CI catches either one.
- A keyboard shortcut changed in only some of the places `AGENTS.md` lists. The Monaco editor also needs it, in `performKeyEquivalent` in `MonacoEditorView.swift`, or the editor swallows the key.
- Behavior that no longer matches `AGENTS.md`, `docs/terminal-spawning.md` or `docs/agent-roster.md`.
- A `try?` that hides a failure the user needs to know about.
- The same rule or cleanup written in two places, when the copies already differ or the next change has to touch both.
- A `!`, `as!` or `try!` that a real value can break, or a `nonisolated(unsafe)` or `@unchecked Sendable` without what makes it safe. Name the value or the thread.
- An animation that repeats forever and is attached to a view that can move.
- A guard or fallback for a case no caller can produce.
- A comment that only repeats what the code does. Comments explain why.

## Do not report

- Anything CI already enforces: a failing build or a failing test.
- Formatting. SwiftFormat is set up in the commit hooks (`prek.toml`).
- Naming or style preferences without a concrete cost, file length, and refactors outside the scope of the PR.
- Missing tests as a finding on its own.
- The app not being sandboxed. It needs git, terminals and the file system.
- Code that arrives unchanged in a merge from upstream (`alltuner/factoryfloor`). Review how the conflicts were resolved and what the merge does to this fork's own features.
- `ghostty/` beyond the pinned commit, `CHANGELOG.md`, version bumps from release-please, and images.
- Product or design decisions. If a behavior looks intentional but questionable, ask in the summary instead of filing a finding.

## Evidence

- Every finding cites `file:line` and the concrete steps or state that break it: what the user clicks, what is still running, and what is lost or shown wrong.
- Open the file and its callers before reporting; do not infer behavior from names.
- Before reporting, look for the guard, confirmation or test that may already cover the case, including in other files.
- A claim about how SwiftUI, AppKit, Ghostty, tmux, git or Claude Code behaves needs the source or the docs. Otherwise phrase it as a question.
- `docs/architecture-security-review.md` describes version 0.1.65. Check the code before relying on it.

## Always check

- The workspace view is rebuilt for each workstream, so its `@State` is lost on a switch. What must survive goes in `WorkspaceTabSnapshot`, together with everything that makes it true: a restored "running" flag without its command shows Stop over nothing.
- `onChange` does not fire when a restored value equals the current one.
- `refreshRepoInfo` ignores calls within 5 seconds of the last one. After something the user did, pass `force: true`.
- New worktrees start from the branch `pickDefaultBranch` chooses, which can be `origin/development`. Whatever fetches has to fetch that same branch.
- Opening a workstream starts its agent. Navigation that lands on one the user did not choose starts work they did not ask for.
- Tmux mode, Fish, OpenCode, and a project with no remote are the paths that get tested least. Say which of them the change affects.
- Both agents share the hook listener but send different events. A change to agent state has to hold for Claude Code and for OpenCode.
- Events are matched to a workstream by path. Both sides go through `WorkstreamAgentStateTracker.normalize`.
- Two Claude sessions in one worktree share a single main run. It is a known limit in `TODO.md`.
- With Shift held, `charactersIgnoringModifiers` gives the shifted character: `{`, not `[`.
- In the terminal, consumed modifiers come from the translated event. Taking them from the original event breaks Option as Alt.
- CI runs the unit tests on Intel and never opens the app. For a change on screen, the PR should say what was checked by hand.
- After a merge from upstream, check that nothing this fork removed is back and that every path that runs repository commands still asks for approval.

## Path rules

| Paths | Check first |
|---|---|
| `Sources/Models/GitOperations.swift`, `Sources/Models/WorkstreamArchiver.swift` | What gets deleted, what happens when git fails, the branch it starts from |
| `Sources/Models/Project.swift`, `Sources/Views/ContentView.swift` | Old saved data still loads, workstreams with no worktree yet |
| `Sources/Models/ScriptConfig.swift`, `Sources/Models/ScriptTrust.swift`, `Sources/Vibe/` | Approval before anything from the repository runs |
| `Sources/Models/CommandBuilder.swift`, `Sources/Models/TmuxSession.swift`, `Sources/Models/ClaudeLaunch.swift`, `Sources/Models/FirstPromptStore.swift` | Quoting in every shell, resume or fresh start, prompt sent once |
| `Sources/Models/RunState.swift`, `Sources/Launcher/` | Processes left behind, generations, ports |
| `Sources/Terminal/`, `Sources/Views/TerminalContainerView.swift` | Live processes kept, surface lifetime, key events, state restored on return |
| `Sources/PixelAgents/`, `Sources/Models/WorkstreamAgentStateTracker.swift` | Lost events, which session an event belongs to, both agents |
| `Sources/PixelAgents/HookInstaller.swift`, `Sources/PixelAgents/OpencodePluginInstaller.swift` | The user's own settings kept, plugin version |
| `Resources/Scripts/` | Plain `sh`, never blocks or fails the agent, `FF_HOOK_DISABLE` respected |
| `Sources/Views/ChangesView.swift`, `Sources/Views/EditorView.swift`, `editor/` | Unsaved edits, discard or trash, stale loads |
| `Localization/` | The same keys in all five locales |
| `.github/workflows/`, `scripts/` | Secrets, pinned versions, signing |
