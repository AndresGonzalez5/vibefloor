// ABOUTME: The effort levels a new workstream can start Claude Code on.
// ABOUTME: Picks the --effort value the installed CLI understands, or none for older versions.

import Foundation

enum ClaudeEffort: String, Codable, CaseIterable, Sendable {
    case high
    case extraHigh = "xhigh"

    var displayName: String {
        switch self {
        case .high:
            return NSLocalizedString("High", comment: "Claude Code effort level")
        case .extraHigh:
            return NSLocalizedString("Extra high", comment: "Claude Code effort level")
        }
    }

    var toggled: ClaudeEffort {
        self == .high ? .extraHigh : .high
    }

    /// The levels `claude --help` says this CLI takes. Empty before `--effort` existed.
    static func supportedLevels(inHelp help: String) -> Set<ClaudeEffort> {
        guard help.contains("--effort") else { return [] }
        return help.contains(ClaudeEffort.extraHigh.rawValue) ? [.high, .extraHigh] : [.high]
    }

    /// The value to pass to `--effort`, falling back to High on a CLI without
    /// Extra high. Nil when the CLI has no `--effort`, so it starts without one.
    func launchValue(supported: Set<ClaudeEffort>) -> String? {
        if supported.contains(self) { return rawValue }
        return supported.contains(.high) ? ClaudeEffort.high.rawValue : nil
    }
}
