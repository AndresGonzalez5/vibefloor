// ABOUTME: The effort levels Claude Code takes, in order, and the one new workstreams start on.
// ABOUTME: Picks the --effort value the installed CLI understands, or none for older versions.

import Foundation

/// Lowest first: `next` and `launchValue` follow this order.
enum ClaudeEffort: String, Codable, CaseIterable, Sendable {
    case low
    case medium
    case high
    case extraHigh = "xhigh"
    case max

    /// The user default holding the level the new-workstream sheet starts on.
    static let defaultStorageKey = "factoryfloor.defaultEffort"

    /// Reads the stored default. High until one is set.
    init(storedDefault: String) {
        self = ClaudeEffort(rawValue: storedDefault) ?? .high
    }

    var displayName: String {
        switch self {
        case .low:
            return NSLocalizedString("Low", comment: "Claude Code effort level")
        case .medium:
            return NSLocalizedString("Medium", comment: "Claude Code effort level")
        case .high:
            return NSLocalizedString("High", comment: "Claude Code effort level")
        case .extraHigh:
            return NSLocalizedString("Extra high", comment: "Claude Code effort level")
        case .max:
            return NSLocalizedString("Max", comment: "Claude Code effort level")
        }
    }

    /// One level up, and from Max back to Low.
    var next: ClaudeEffort {
        let all = Self.allCases
        return all[(position + 1) % all.count]
    }

    private var position: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }

    /// The levels `claude --help` lists for `--effort`, as in
    /// "(low, medium, high, xhigh, max)". Empty before the flag existed.
    static func supportedLevels(inHelp help: String) -> Set<ClaudeEffort> {
        guard let flag = help.range(of: "--effort") else { return [] }
        let list = help[flag.upperBound...].drop { $0 != "(" }.prefix { $0 != ")" }
        return Set(list.split { !$0.isLetter }.compactMap { ClaudeEffort(rawValue: String($0)) })
    }

    /// The value to pass to `--effort`: this level, or the closest one below it
    /// that the CLI has, which is also what Claude Code does when the model lacks
    /// a level. Nil when there is none, so Claude starts without the flag.
    func launchValue(supported: Set<ClaudeEffort>) -> String? {
        Self.allCases.prefix(position + 1).last(where: supported.contains)?.rawValue
    }
}
