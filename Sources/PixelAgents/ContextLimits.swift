// ABOUTME: Maps harness model identifiers to their context-window token limits.

import Foundation

enum ContextLimits {
    static let defaultLimit = 200_000
    static let extendedLimit = 1_000_000

    /// Where quality has started to slip on long sessions, and a good time to
    /// compact. Floors the context meter at orange whatever the window.
    static let qualityCautionThreshold = 200_000

    /// Red line: leaves room to compact by hand before Claude Code
    /// auto-compacts current 1M models (near 400k since Claude Code 2.1.334).
    static let qualityCriticalThreshold = 300_000

    /// 1M for a "[1m]" / "-1m" tag or a natively-1M model, mirroring Claude
    /// Code's own list: any fable or mythos, opus ≥ 4.7, sonnet ≥ 5,
    /// haiku ≥ 5.5. Case-insensitive; anything else is 200k.
    // ponytail: hand-kept copy of Claude Code's list, drifts with new models;
    // read context_window.context_window_size from the hooks (2.1.345+) instead.
    static func limitTokens(forModel modelID: String?) -> Int {
        guard let lowered = modelID?.lowercased() else { return defaultLimit }
        if lowered.contains("[1m]") || lowered.contains("-1m") { return extendedLimit }
        // A minor is 1–2 digits not followed by another, so the date in
        // "claude-sonnet-4-20250514" is not read as one.
        let firstOneMillion = ["fable": (0, 0), "mythos": (0, 0), "opus": (4, 7), "sonnet": (5, 0), "haiku": (5, 5)]
        guard let match = lowered.firstMatch(of: #/claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?!\d)/#),
              let since = firstOneMillion[String(match.1)],
              let major = Int(match.2)
        else { return defaultLimit }
        let minor = match.3.flatMap { Int($0) } ?? 0
        return (major, minor) >= since ? extendedLimit : defaultLimit
    }
}
