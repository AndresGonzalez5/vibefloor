// ABOUTME: Horizontal context meter (bar + token count) used on the
// ABOUTME: workstream row and on roster subagent cards.

import SwiftUI

/// Context usage indicator whose color reflects the worse of two pressures,
/// staying deliberately neutral while healthy so it never pulls attention:
///
/// - *Capacity*: share of the (inferred) model window — gray <60%,
///   orange <85%, red at/above. Only bites on 200k-window models.
/// - *Quality*: absolute token count — orange from
///   `ContextLimits.qualityCautionThreshold` (200k), red from
///   `qualityCriticalThreshold` (300k), whatever the window.
///
/// The fill runs toward the red line, not the window (`fillFraction`): full
/// means 300k on a 1M model, or the whole window on a 200k one.
///
/// - `.compact`: fixed 40×3pt capsule with the token count beneath.
/// - `.bar`: flexible track filling the available width with the token
///   count ("188k") trailing.
struct ContextMeter: View {
    enum Style {
        case compact
        case bar
    }

    let usage: WorkstreamAgentStateTracker.ContextUsage
    var style: Style = .compact

    private var fraction: Double {
        min(max(usage.fraction, 0), 1)
    }

    // MARK: Severity

    /// 0 = green, 1 = orange, 2 = red. Internal + pure for unit testing.
    ///
    /// Quality thresholds are absolute, not relative to the window: past
    /// 200k the meter reads orange even on a roomy window, past 300k red —
    /// response quality decays in absolute terms long before a large
    /// window is actually full. Capacity escalates independently.
    static func severity(fraction: Double, usedTokens: Int) -> Int {
        var severity = 0
        if fraction >= 0.85 {
            severity = 2
        } else if fraction >= 0.6 {
            severity = 1
        }
        if usedTokens >= ContextLimits.qualityCautionThreshold {
            severity = max(severity, 1)
        }
        if usedTokens >= ContextLimits.qualityCriticalThreshold {
            severity = max(severity, 2)
        }
        return severity
    }

    /// Gray (calm) / orange / red. Internal + pure for unit testing.
    ///
    /// Gray on purpose: a healthy meter is uninteresting information and
    /// shouldn't compete with the state colors elsewhere in the sidebar.
    static func severityColor(_ severity: Int) -> Color {
        [.gray, .orange, .red][min(max(severity, 0), 2)]
    }

    private var fillColor: Color {
        Self.severityColor(Self.severity(fraction: fraction, usedTokens: usage.usedTokens))
    }

    // MARK: Fill

    /// Share of the way to the red line: used / min(window, 300k), clamped
    /// to 0…1. Internal + pure for unit testing.
    static func fillFraction(usedTokens: Int, limitTokens: Int) -> Double {
        let scale = min(limitTokens, ContextLimits.qualityCriticalThreshold)
        guard scale > 0 else { return 0 }
        return min(max(Double(usedTokens) / Double(scale), 0), 1)
    }

    private var fill: Double {
        Self.fillFraction(usedTokens: usage.usedTokens, limitTokens: usage.limitTokens)
    }

    // MARK: Labels

    /// Compact token count: 999 → "999", 12_340 → "12.3k",
    /// 145_234 → "145k", 1_234_567 → "1.2M".
    static func compactTokenCount(_ tokens: Int) -> String {
        let tokens = max(tokens, 0)
        switch tokens {
        case ..<1_000: return "\(tokens)"
        case ..<100_000: return String(format: "%.1fk", Double(tokens) / 1_000)
        case ..<1_000_000: return "\(tokens / 1_000)k"
        default: return String(format: "%.1fM", Double(tokens) / 1_000_000)
        }
    }

    var body: some View {
        switch style {
        case .compact:
            VStack(alignment: .trailing, spacing: 2) {
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.quaternary)
                        .frame(width: 40, height: 3)
                    Capsule()
                        .fill(fillColor)
                        .frame(width: 40 * fill, height: 3)
                }
                Text(Self.compactTokenCount(usage.usedTokens))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .help(helpText)

        case .bar:
            HStack(spacing: 4) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.quaternary)
                        Capsule()
                            .fill(fillColor)
                            .frame(width: max(0, proxy.size.width * fill))
                    }
                }
                .frame(height: 3)
                Text(Self.compactTokenCount(usage.usedTokens))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .help(barHelpText)
        }
    }

    private var helpText: String {
        NSLocalizedString("Context window usage", comment: "Tooltip for the per-agent context meter")
    }

    private var barHelpText: String {
        String(
            format: NSLocalizedString(
                "Context: %lld tokens",
                comment: "Tooltip for the workstream context bar: exact token count"),
            usage.usedTokens)
    }
}
