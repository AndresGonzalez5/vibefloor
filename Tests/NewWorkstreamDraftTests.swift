// ABOUTME: Tests how the new-workstream sheet opens, keeps drafts and comes back after a failure.
// ABOUTME: Covers the default project and effort, Escape and overlapping sheets.

@testable import FactoryFloor
import XCTest

final class NewWorkstreamDraftTests: XCTestCase {
    private let projectA = UUID()
    private let projectB = UUID()

    private func open(
        _ state: inout NewWorkstreamSheetState,
        project: UUID,
        pins: Bool = false,
        existing: [UUID]? = nil,
        bypass: Bool? = nil,
        effort: ClaudeEffort = .high
    ) {
        state.open(
            projectID: project,
            pinsProject: pins,
            existingProjectIDs: existing ?? [projectA, projectB],
            bypassPermissions: bypass,
            defaultHarness: .claudeCode,
            defaultEffort: effort
        )
    }

    // MARK: - Default project

    func testStartsInTheCurrentProject() {
        let old = Project(name: "old", directory: "/old", lastAccessedAt: .distantPast)
        let recent = Project(name: "recent", directory: "/recent", lastAccessedAt: Date())

        XCTAssertEqual(defaultNewWorkstreamProjectID(current: old.id, projects: [old, recent]), old.id)
    }

    func testStartsInTheLastProjectUsedWhenNothingIsSelected() {
        let old = Project(name: "old", directory: "/old", lastAccessedAt: .distantPast)
        let recent = Project(name: "recent", directory: "/recent", lastAccessedAt: Date())

        XCTAssertEqual(defaultNewWorkstreamProjectID(current: nil, projects: [old, recent]), recent.id)
        XCTAssertNil(defaultNewWorkstreamProjectID(current: nil, projects: []))
    }

    // MARK: - Drafts

    func testCancelKeepsTheDraftForTheNextTime() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        state.draft.effort = .extraHigh
        state.cancel()
        state.didDismiss()
        XCTAssertFalse(state.isPresented)

        open(&state, project: projectB)
        XCTAssertTrue(state.isPresented)
        XCTAssertEqual(state.draft.prompt, "fix the login bug")
        XCTAssertEqual(state.draft.effort, .extraHigh)
        XCTAssertEqual(state.draft.projectID, projectA, "The draft was written for this project")
    }

    func testAProjectsOwnButtonWinsOverTheDraftsProject() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        state.cancel()

        open(&state, project: projectB, pins: true)
        XCTAssertEqual(state.draft.prompt, "fix the login bug")
        XCTAssertEqual(state.draft.projectID, projectB)
    }

    func testDraftForAProjectThatIsGoneUsesTheCurrentOne() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        state.cancel()

        open(&state, project: projectB, existing: [projectB])
        XCTAssertEqual(state.draft.projectID, projectB)
    }

    /// Escape, switch to a space without project A, then ⌘N.
    func testDraftFromAnotherSpaceKeepsItsProjectAndTheMenuListsIt() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        state.cancel()

        open(&state, project: projectB)
        XCTAssertEqual(state.draft.projectID, projectA)
        XCTAssertEqual(menu(state, inSpace: [projectB]), [projectA, projectB])

        // Picking another project must not take the first one off the menu.
        state.draft.projectID = projectB
        XCTAssertEqual(menu(state, inSpace: [projectB]), [projectA, projectB])
    }

    func testMenuListsOnlyTheSpacesProjectsOtherwise() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)

        XCTAssertEqual(menu(state, inSpace: [projectB, projectA]), [projectB, projectA])
    }

    private func menu(_ state: NewWorkstreamSheetState, inSpace: [UUID]) -> [UUID] {
        newWorkstreamMenuProjectIDs(inSpace: inSpace, ownProjectID: state.openedProjectID)
    }

    func testCreatingOrClearingDropsTheDraftAndItsEffort() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        state.draft.effort = .extraHigh
        state.submit()
        state.didDismiss()

        open(&state, project: projectA)
        XCTAssertEqual(state.draft, NewWorkstreamDraft(projectID: projectA))
        XCTAssertEqual(state.draft.effort, .high)

        state.draft.effort = .extraHigh
        state.draft.prompt = " \n"
        state.cancel()
        open(&state, project: projectA)
        XCTAssertEqual(state.draft.effort, .high)
    }

    func testANewSheetStartsOnTheDefaultEffortAndADraftKeepsItsOwn() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA, effort: .medium)
        XCTAssertEqual(state.draft.effort, .medium)
        state.draft.prompt = "fix the login bug"
        state.draft.effort = .low
        state.cancel()

        open(&state, project: projectA, effort: .max)
        XCTAssertEqual(state.draft.effort, .low)
        state.submit()

        open(&state, project: projectA, effort: .max)
        XCTAssertEqual(state.draft.effort, .max)
    }

    func testFullPermissionsAreNotCarriedByAKeptDraft() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA, pins: true, bypass: true)
        XCTAssertEqual(state.draft.bypassPermissions, true)
        state.draft.prompt = "fix the login bug"
        state.cancel()

        open(&state, project: projectA)
        XCTAssertNil(state.draft.bypassPermissions)
    }

    func testOpeningAgainWhileOpenKeepsWhatIsTyped() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        open(&state, project: projectB)

        XCTAssertEqual(state.draft.prompt, "fix the login bug")
        XCTAssertEqual(state.draft.projectID, projectA)
    }

    // MARK: - A task OpenCode won't get

    func testATaskTypedBeforeSwitchingToOpenCodeWaitsForTheNextWorkstream() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA, bypass: true)
        state.draft.prompt = "fix the login bug"
        state.draft.effort = .extraHigh
        state.draft.name = "login"
        state.draft.harness = .opencode
        state.submit()
        state.didDismiss()

        open(&state, project: projectB)
        XCTAssertEqual(
            state.draft,
            NewWorkstreamDraft(projectID: projectA, prompt: "fix the login bug", effort: .extraHigh),
            "Only the task comes back, on the agent that takes it"
        )

        // Created this time, so it is not kept again.
        state.submit()
        state.didDismiss()
        open(&state, project: projectA)
        XCTAssertEqual(state.draft, NewWorkstreamDraft(projectID: projectA))
    }

    func testOpenCodeWithoutATaskKeepsNothing() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = " \n"
        state.draft.name = "login"
        state.draft.harness = .opencode
        XCTAssertNil(state.draft.unsentTask)
        state.submit()
        state.didDismiss()

        open(&state, project: projectA)
        XCTAssertEqual(state.draft, NewWorkstreamDraft(projectID: projectA))
    }

    func testAFailedOpenCodeWorkstreamKeepsItsTaskOnce() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        state.draft.harness = .opencode
        state.draft.suggestedName = "red-fox"
        var returned = state.draft
        returned.suggestedName = ""
        state.submit()
        state.didDismiss()

        state.fail(returned, error: "no worktree")
        XCTAssertEqual(state.draft, returned)

        state.cancel()
        state.didDismiss()
        open(&state, project: projectA)
        XCTAssertEqual(state.draft.prompt, "fix the login bug")
        state.draft.prompt = ""
        state.cancel()
        open(&state, project: projectA)
        XCTAssertEqual(state.draft.prompt, "", "There was only one copy")
    }

    // MARK: - Names

    func testARandomNameStaysUntilItIsTaken() {
        var draft = NewWorkstreamDraft()
        draft.suggestName(avoiding: [])
        let first = draft.suggestedName
        XCTAssertFalse(first.isEmpty)

        draft.suggestName(avoiding: ["another-name"])
        XCTAssertEqual(draft.suggestedName, first)

        draft.suggestName(avoiding: [first])
        XCTAssertNotEqual(draft.suggestedName, first)
        XCTAssertFalse(draft.hasText, "A name nobody typed is no reason to keep a draft")
    }

    // MARK: - Failures

    func testFailureBringsTheSheetBackWithTheErrorAndThePrompt() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        state.draft.name = "login"
        let sent = state.draft
        state.submit()
        state.didDismiss()

        state.fail(sent, error: "no worktree")
        XCTAssertTrue(state.isPresented)
        XCTAssertEqual(state.draft, sent)
        XCTAssertEqual(state.error, "no worktree")
    }

    func testFailureDuringTheClosingAnimationWaitsForIt() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "fix the login bug"
        let sent = state.draft
        state.submit()

        state.fail(sent, error: "no worktree")
        XCTAssertFalse(state.isPresented)
        state.didDismiss()
        XCTAssertTrue(state.isPresented)
        XCTAssertEqual(state.draft, sent)
    }

    func testFailureNeverReplacesASheetBeingFilledIn() {
        var state = NewWorkstreamSheetState()
        open(&state, project: projectA)
        state.draft.prompt = "first"
        let first = state.draft
        state.submit()
        // Reopened before the first sheet finished closing.
        open(&state, project: projectA)
        state.didDismiss()
        state.draft.prompt = "second"

        state.fail(first, error: "no worktree")
        XCTAssertEqual(state.draft.prompt, "second")

        state.cancel()
        state.didDismiss()
        XCTAssertEqual(state.draft.prompt, "first")
        XCTAssertEqual(state.error, "no worktree")

        state.submit()
        state.didDismiss()
        open(&state, project: projectA)
        XCTAssertEqual(state.draft.prompt, "second", "The cancelled draft is still there")
        XCTAssertEqual(state.error, "")
    }
}
