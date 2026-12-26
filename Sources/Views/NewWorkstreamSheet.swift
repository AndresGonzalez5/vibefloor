// ABOUTME: Sheet for creating a workstream: project, first prompt, effort, name and Coding Agent.
// ABOUTME: Return creates, Shift+Return adds a line, ⌘E switches effort, Escape keeps the draft.

import SwiftUI

struct NewWorkstreamSheet: View {
    @Binding var draft: NewWorkstreamDraft
    /// The projects the menu lists, in the sidebar's order.
    let projects: [Project]
    let error: String
    let onCreate: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Text("New Workstream")
                .font(.headline)

            Divider()
                .opacity(0.35)

            field("Project") {
                Picker("Project", selection: $draft.projectID) {
                    ForEach(projects) { project in
                        Text(verbatim: project.name).tag(Optional(project.id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            // OpenCode takes neither a first prompt nor an effort level here.
            if draft.harness == .claudeCode {
                field("What should the agent do?") { promptField }
                effortRow
            }

            nameField

            field("Coding Agent") {
                HarnessPicker(selection: $draft.harness)
            }

            if !error.isEmpty {
                Text(verbatim: error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create", action: onCreate)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var promptField: some View {
        PromptEditor(
            text: $draft.prompt,
            accessibilityLabel: NSLocalizedString("What should the agent do?", comment: "Label of the first-prompt field"),
            onSubmit: onCreate,
            onCancel: onCancel
        )
        .frame(height: 110)
        .overlay(alignment: .topLeading) {
            if draft.prompt.isEmpty {
                Text("Paste a Slack or Linear link, or describe the task")
                    .foregroundStyle(.tertiary)
                    // Lines up with the text view's inset and line padding.
                    .padding(.leading, 9)
                    .padding(.top, 6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.primary.opacity(0.15))
                .allowsHitTesting(false)
        }
    }

    private var effortRow: some View {
        HStack(spacing: 8) {
            Text("Effort")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
            Picker("Effort", selection: $draft.effort) {
                ForEach(ClaudeEffort.allCases, id: \.self) { effort in
                    Text(verbatim: effort.displayName).tag(effort)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Button {
                draft.effort = draft.effort.toggled
            } label: {
                Text(verbatim: "\u{2318}E")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("e", modifiers: .command)
            .help(Text("Switch effort"))
            .accessibilityLabel(Text("Switch effort"))
            Spacer()
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("Workstream name")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help(Text("Leave blank for a random name. This becomes the branch and worktree name."))
                    .accessibilityLabel(Text("More info"))
            }
            TextField("Workstream name", text: $draft.name, prompt: Text("Name (optional)"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .onSubmit(onCreate)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func field(_ title: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
