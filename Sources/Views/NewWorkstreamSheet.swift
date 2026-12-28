// ABOUTME: Sheet for creating a workstream, laid out as the sidebar row it is about to become.
// ABOUTME: Return creates, Shift+Return adds a line, ⌘E changes effort, ⌘G switches agent, Escape keeps the draft.

import SwiftUI

struct NewWorkstreamSheet: View {
    @Binding var draft: NewWorkstreamDraft
    /// The projects the menu lists, in the sidebar's order.
    let projects: [Project]
    let error: String
    /// Follows where the card and its portrait are, so they can fly to the sidebar.
    var flight: LiveRowFlight?
    let onCreate: () -> Void
    let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isNameFocused: Bool
    /// The names that spin past while the button picks another one.
    @State private var rollingName: String?
    @State private var rollTask: Task<Void, Never>?
    @State private var rolls = 0
    @State private var shakes: CGFloat = 0

    private var takenNames: Set<String> {
        let project = projects.first { $0.id == draft.projectID }
        return Set(project?.workstreams.map(\.name) ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            crumb

            HStack(alignment: .top, spacing: 14) {
                agentButton

                VStack(alignment: .leading, spacing: 10) {
                    if draft.takesPrompt { promptField }
                    nameRow
                    statusLine
                    if draft.takesPrompt {
                        effortRow
                    } else {
                        openCodeNote
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !error.isEmpty {
                Text(verbatim: error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(Shake(animatableData: shakes))
            }

            HStack {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create", action: onCreate)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(draft.harness.brandColor)
            }
        }
        .padding(18)
        .frame(width: 480)
        .background {
            if let flight { ScreenProbeView(probe: flight.cardProbe) }
        }
        .onAppear {
            draft.suggestName(avoiding: takenNames)
            if !draft.takesPrompt { isNameFocused = true }
        }
        .onDisappear { rollTask?.cancel() }
        // A draft that comes back while the sheet is still up has no name yet.
        .onChange(of: draft.suggestedName) { draft.suggestName(avoiding: takenNames) }
        .onChange(of: draft.projectID) { draft.suggestName(avoiding: takenNames) }
        .onChange(of: draft.harness) {
            // The prompt takes the keyboard by itself when it comes back.
            if !draft.takesPrompt { isNameFocused = true }
        }
        .onChange(of: error) {
            guard !error.isEmpty, !reduceMotion else { return }
            withAnimation(.linear(duration: 0.28)) { shakes += 1 }
        }
    }

    // MARK: - Where it goes

    private var crumb: some View {
        HStack(spacing: 6) {
            Picker("Project", selection: $draft.projectID) {
                ForEach(projects) { project in
                    Text(verbatim: project.name).tag(Optional(project.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .frame(maxWidth: 270, alignment: .leading)
            .clipped()
            Text(verbatim: "/")
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("New Workstream")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
        }
        .font(.system(size: 12, design: .monospaced))
        .fixedSize()
    }

    // MARK: - Who does it

    /// The agent the row will show. Pressing it brings in the other one.
    private var agentButton: some View {
        VStack(spacing: 6) {
            Button(action: switchAgent) {
                LiveRowPortrait(harness: draft.harness, size: 64)
                    .id(draft.harness)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    // Leaves a gap around the badge, whatever the sheet is made of.
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .frame(width: 28, height: 28)
                            .offset(x: 6, y: 6)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .overlay(alignment: .bottomTrailing) {
                        LiveRowPortrait.sprite(for: draft.harness.next)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.primary.opacity(0.08)))
                            .offset(x: 4, y: 4)
                    }
                    .background {
                        if let flight { ScreenProbeView(probe: flight.portraitProbe) }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("g", modifiers: .command)
            .help(Text("Switch agent"))
            .accessibilityLabel(Text("Coding Agent"))
            .accessibilityValue(Text(verbatim: draft.harness.displayName))
            .accessibilityHint(Text("Switch agent"))

            keyHint("G")
        }
        .frame(width: 72)
        .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.35), value: draft.harness)
    }

    private func switchAgent() {
        draft.harness = draft.harness.next
    }

    private func keyHint(_ key: String) -> some View {
        Text(verbatim: "\u{2318}\(key)")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private var statusLine: some View {
        HStack(spacing: 5) {
            Circle()
                .strokeBorder(.secondary, lineWidth: 1)
                .frame(width: 7, height: 7)
            Text("Ready")
                .foregroundStyle(.secondary)
            Text(verbatim: "·")
                .foregroundStyle(.tertiary)
            Text(verbatim: draft.harness.displayName)
                .fontWeight(.semibold)
                .foregroundStyle(draft.harness.brandColor)
        }
        .font(.system(size: 11, design: .monospaced))
        .accessibilityElement(children: .combine)
    }

    // MARK: - What it does

    private var promptField: some View {
        PromptEditor(
            text: $draft.prompt,
            font: .systemFont(ofSize: 14, weight: .medium),
            accessibilityLabel: NSLocalizedString("What should the agent do?", comment: "Label of the first-prompt field"),
            onSubmit: onCreate,
            onCancel: onCancel
        )
        .frame(height: 92)
        .overlay(alignment: .topLeading) {
            if draft.prompt.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("What should the agent do?")
                        .font(.system(size: 14, weight: .medium))
                    Text("Paste a Slack or Linear link, or describe the task")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.tertiary)
                // Lines up with the text view's inset and line padding.
                .padding(.leading, 9)
                .padding(.top, 6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color.primary.opacity(0.15))
                .allowsHitTesting(false)
        }
    }

    private var openCodeNote: Text {
        if draft.unsentTask != nil {
            return Text("OpenCode won't get the task you typed. It stays here for your next new workstream.")
        }
        return Text("OpenCode takes no first prompt or effort here. It opens ready for you to type.")
    }

    private var effortRow: some View {
        HStack(spacing: 10) {
            EffortMeter(selection: $draft.effort, color: draft.harness.brandColor)
            Button {
                draft.effort = draft.effort.next
            } label: {
                keyHint("E")
            }
            .buttonStyle(.plain)
            .keyboardShortcut("e", modifiers: .command)
            .help(Text("Switch effort"))
            .accessibilityLabel(Text("Switch effort"))
        }
    }

    // MARK: - Its name

    private var nameRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            TextField(
                "Workstream name",
                text: $draft.name,
                prompt: Text(verbatim: rollingName ?? draft.suggestedName).foregroundStyle(.secondary)
            )
            .labelsHidden()
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .focused($isNameFocused)
            .onSubmit(onCreate)
            .padding(.vertical, 4)
            .overlay(alignment: .bottom) { nameUnderline }
            .help(Text("Leave blank to use the name shown. It becomes the branch and worktree name."))
            .accessibilityHint(Text("Leave blank to use the name shown. It becomes the branch and worktree name."))

            Button(action: rollName) {
                Image(systemName: "die.face.5")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(Double(rolls) * 180))
                    .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.3), value: rolls)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text("Another random name"))
            .accessibilityLabel(Text("Another random name"))
        }
    }

    private var nameUnderline: some View {
        HorizontalLine()
            .stroke(
                isNameFocused ? AnyShapeStyle(draft.harness.brandColor) : AnyShapeStyle(Color.primary.opacity(0.25)),
                style: StrokeStyle(lineWidth: 1, dash: isNameFocused ? [] : [3, 3])
            )
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    /// Picks another random name. The real one is set at once, so Return never
    /// waits for the names spinning past.
    private func rollName() {
        rollTask?.cancel()
        rollingName = nil
        draft.name = ""
        draft.suggestedName = NameGenerator.generate(avoiding: takenNames.union([draft.suggestedName]))
        AccessibilityNotification.Announcement(draft.suggestedName).post()
        guard !reduceMotion else { return }
        rolls += 1
        rollTask = Task { @MainActor in
            for _ in 0 ..< 5 {
                rollingName = NameGenerator.generate(avoiding: [])
                try? await Task.sleep(for: .milliseconds(45))
                if Task.isCancelled { return }
            }
            rollingName = nil
        }
    }
}

private struct HorizontalLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

/// One quick side-to-side shake each time `animatableData` goes up by one.
private struct Shake: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size _: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 4 * sin(animatableData * 4 * .pi), y: 0))
    }
}
