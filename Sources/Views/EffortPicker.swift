// ABOUTME: Segmented picker with every Claude Code effort level by name.
// ABOUTME: Reused in the new-workstream sheet and Settings.

import SwiftUI

struct EffortPicker: View {
    @Binding var selection: ClaudeEffort

    var body: some View {
        Picker("Effort", selection: $selection) {
            ForEach(ClaudeEffort.allCases, id: \.self) { effort in
                Text(verbatim: effort.displayName).tag(effort)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }
}
