// ABOUTME: Claude Code's effort levels as a five-bar meter that fills up to the chosen one.
// ABOUTME: Used in the new-workstream sheet; Settings keeps the segmented EffortPicker.

import SwiftUI

struct EffortMeter: View {
    @Binding var selection: ClaudeEffort
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var levels: [ClaudeEffort] {
        ClaudeEffort.allCases
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Text("Effort")
                    .foregroundStyle(.secondary)
                levelName
            }
            .font(.system(size: 12))
            .lineLimit(1)
            .fixedSize()

            HStack(spacing: 4) {
                ForEach(levels, id: \.self) { level in
                    bar(for: level)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.3), value: selection)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Effort"))
        .accessibilityValue(Text(verbatim: selection.displayName))
        .accessibilityAdjustableAction { direction in
            step(by: direction == .increment ? 1 : -1)
        }
    }

    /// As wide as the longest level name, so the bars don't move as it changes.
    private var levelName: some View {
        ZStack(alignment: .leading) {
            ForEach(levels, id: \.self) { level in
                Text(verbatim: level.displayName).hidden()
            }
            Text(verbatim: selection.displayName)
        }
        .fontWeight(.semibold)
        .animation(nil, value: selection)
    }

    private func bar(for level: ClaudeEffort) -> some View {
        Button {
            selection = level
        } label: {
            Capsule()
                .fill(fill(for: level))
                .frame(height: level == selection ? 10 : 6)
                .frame(maxWidth: .infinity)
                .frame(height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: level.displayName))
    }

    private func fill(for level: ClaudeEffort) -> Color {
        if level == selection { return color }
        return index(of: level) < index(of: selection) ? color.opacity(0.55) : Color.primary.opacity(0.12)
    }

    private func index(of level: ClaudeEffort) -> Int {
        levels.firstIndex(of: level) ?? 0
    }

    private func step(by offset: Int) {
        let target = index(of: selection) + offset
        if levels.indices.contains(target) { selection = levels[target] }
    }
}
