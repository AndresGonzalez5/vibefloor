// ABOUTME: What the new-workstream sheet holds, and when it opens, closes and comes back.
// ABOUTME: Keeps a cancelled draft for the next ⌘N and returns a failed one with its error.

import Foundation

struct NewWorkstreamDraft: Equatable {
    var projectID: UUID?
    var prompt = ""
    var effort: ClaudeEffort = .high
    var name = ""
    /// The random name the sheet shows, used when `name` is left blank. Empty
    /// until the sheet picks one.
    var suggestedName = ""
    var harness: CodingHarness = .claudeCode
    /// Nil follows the default in Settings.
    var bypassPermissions: Bool?

    /// Whether there is anything typed worth keeping.
    var hasText: Bool {
        !(prompt + name).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// OpenCode takes neither a first prompt nor an effort level here.
    var takesPrompt: Bool {
        harness == .claudeCode
    }

    /// A draft with just the task typed before switching to an agent that won't
    /// get it, back on the one that will. Nil when nothing would be lost.
    var unsentTask: NewWorkstreamDraft? {
        guard !takesPrompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return NewWorkstreamDraft(projectID: projectID, prompt: prompt, effort: effort)
    }

    /// Picks a random name unless the one it has is still free.
    mutating func suggestName(avoiding taken: Set<String>) {
        guard suggestedName.isEmpty || taken.contains(suggestedName) else { return }
        suggestedName = NameGenerator.generate(avoiding: taken)
    }
}

/// The project a new workstream starts in when nothing names one: the current
/// project, else the last one used.
func defaultNewWorkstreamProjectID(current: UUID?, projects: [Project]) -> UUID? {
    if let current, projects.contains(where: { $0.id == current }) { return current }
    return projects.max { $0.lastAccessedAt < $1.lastAccessedAt }?.id
}

/// The projects the sheet's menu lists: the current space's, with `ownProjectID`
/// on top when the sheet opened on a project of another space.
func newWorkstreamMenuProjectIDs(inSpace: [UUID], ownProjectID: UUID?) -> [UUID] {
    guard let ownProjectID, !inSpace.contains(ownProjectID) else { return inSpace }
    return [ownProjectID] + inSpace
}

struct NewWorkstreamSheetState {
    var isPresented = false
    var draft = NewWorkstreamDraft()
    var error = ""
    /// The project the sheet opened on. The menu keeps it listed after another is picked.
    private(set) var openedProjectID: UUID?

    /// Cancelled drafts, newest last. In memory only.
    private var kept: [NewWorkstreamDraft] = []
    /// Drafts whose worktree failed while the sheet was still on screen.
    private var failed: [(draft: NewWorkstreamDraft, error: String)] = []
    /// Stays true through the closing animation, when a new sheet can't open yet.
    private var isOnScreen = false

    /// Opens the sheet, with the last cancelled draft if there is one.
    /// - Parameters:
    ///   - projectID: the project to start on when no draft brings its own.
    ///   - pinsProject: use `projectID` even over the draft's project, for a
    ///     project's own + button.
    ///   - existingProjectIDs: every project, whatever its space. A draft keeps
    ///     its own project unless that one is gone.
    mutating func open(
        projectID: UUID,
        pinsProject: Bool,
        existingProjectIDs: [UUID],
        bypassPermissions: Bool?,
        defaultHarness: CodingHarness,
        defaultEffort: ClaudeEffort
    ) {
        guard !isPresented else { return }
        if let keptDraft = kept.popLast() {
            draft = keptDraft
            let draftProjectExists = draft.projectID.map(existingProjectIDs.contains) ?? false
            if pinsProject || !draftProjectExists { draft.projectID = projectID }
        } else {
            draft = NewWorkstreamDraft(projectID: projectID, effort: defaultEffort, harness: defaultHarness)
        }
        // Permissions come from the button that opened the sheet, never from an
        // older draft: the sheet doesn't show them.
        draft.bypassPermissions = bypassPermissions
        present(error: "")
    }

    /// Closes the sheet, keeping whatever was typed for the next time.
    mutating func cancel() {
        guard isPresented else { return }
        if draft.hasText { kept.append(draft) }
        isPresented = false
    }

    /// Closes the sheet because the workstream is being created. A task its
    /// agent won't get waits for the next time.
    mutating func submit() {
        guard isPresented else { return }
        if let unsentTask = draft.unsentTask { kept.append(unsentTask) }
        isPresented = false
    }

    /// Brings a draft back with the reason it failed, once the sheet is free.
    mutating func fail(_ draft: NewWorkstreamDraft, error: String) {
        // The returned draft has the task that `submit` set aside.
        if let unsentTask = draft.unsentTask, let index = kept.lastIndex(of: unsentTask) {
            kept.remove(at: index)
        }
        failed.append((draft, error))
        if !isOnScreen { presentNextFailure() }
    }

    /// Call once the sheet is off screen. It may have been reopened meanwhile.
    mutating func didDismiss() {
        isOnScreen = isPresented
        if !isOnScreen { presentNextFailure() }
    }

    private mutating func presentNextFailure() {
        guard !failed.isEmpty else { return }
        let next = failed.removeFirst()
        draft = next.draft
        present(error: next.error)
    }

    private mutating func present(error: String) {
        self.error = error
        openedProjectID = draft.projectID
        isPresented = true
        isOnScreen = true
    }
}
