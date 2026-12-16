// ABOUTME: Tests for workspace tab restoration and custom tab reordering.
// ABOUTME: Verifies only fixed tabs are restored and custom tabs reorder deterministically.

import AppKit
@testable import FactoryFloor
import XCTest

final class WorkspaceTabSnapshotTests: XCTestCase {
    func testSaveAndRestore() {
        let workstreamID = UUID()
        let terminalID = derivedUUID(from: workstreamID, salt: "terminal-1")
        let browserID = derivedUUID(from: workstreamID, salt: "browser-1")
        let tabs: [WorkspaceTab] = [.info, .agent, .terminal(terminalID), .browser(browserID)]

        let snapshot = WorkspaceTabSnapshot(
            tabs: tabs,
            terminalCount: 1,
            browserCount: 1,
            editorCount: 0,
            activeTab: .terminal(terminalID),
            browserTitles: [browserID: "localhost"],
            terminalTitles: [terminalID: "zsh"],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        XCTAssertEqual(snapshot.tabs, tabs)
        XCTAssertEqual(snapshot.terminalCount, 1)
        XCTAssertEqual(snapshot.browserCount, 1)
        XCTAssertEqual(snapshot.activeTab, .terminal(terminalID))
        XCTAssertEqual(snapshot.browserTitles[browserID], "localhost")
        XCTAssertEqual(snapshot.terminalTitles[terminalID], "zsh")
    }

    func testReconcileFiltersDeadTerminals() {
        let workstreamID = UUID()
        let liveTerminalID = derivedUUID(from: workstreamID, salt: "terminal-1")
        let deadTerminalID = derivedUUID(from: workstreamID, salt: "terminal-2")
        let browserID = derivedUUID(from: workstreamID, salt: "browser-1")

        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent, .terminal(liveTerminalID), .terminal(deadTerminalID), .browser(browserID)],
            terminalCount: 2,
            browserCount: 1,
            editorCount: 0,
            activeTab: .terminal(deadTerminalID),
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        let reconciled = snapshot.reconciled(liveSurfaceIDs: [liveTerminalID])

        XCTAssertEqual(reconciled.tabs, [.info, .agent, .terminal(liveTerminalID), .browser(browserID)])
        XCTAssertEqual(reconciled.terminalCount, 2) // count preserved for ID generation
        XCTAssertEqual(reconciled.activeTab, .agent) // fell back since dead terminal was active
    }

    func testReconcilePreservesActiveTabWhenAlive() {
        let workstreamID = UUID()
        let terminalID = derivedUUID(from: workstreamID, salt: "terminal-1")

        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent, .terminal(terminalID)],
            terminalCount: 1,
            browserCount: 0,
            editorCount: 0,
            activeTab: .terminal(terminalID),
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        let reconciled = snapshot.reconciled(liveSurfaceIDs: [terminalID])

        XCTAssertEqual(reconciled.tabs, [.info, .agent, .terminal(terminalID)])
        XCTAssertEqual(reconciled.activeTab, .terminal(terminalID))
    }

    func testReconciledPreservesRunState() {
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent],
            terminalCount: 0,
            browserCount: 0,
            editorCount: 0,
            activeTab: .agent,
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: true,
            runStoppedManually: false
        )

        let reconciled = snapshot.reconciled(liveSurfaceIDs: [])

        XCTAssertTrue(reconciled.runStarted)
        XCTAssertFalse(reconciled.runStoppedManually)
    }

    func testReconciledPreservesRunGenerationAndOwner() {
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent],
            terminalCount: 0,
            browserCount: 0,
            editorCount: 0,
            activeTab: .agent,
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: true,
            runStoppedManually: false,
            runGeneration: 4,
            runOwner: .info
        )

        let reconciled = snapshot.reconciled(liveSurfaceIDs: [])

        // The generation must survive workspace switches so the rebuilt run
        // command addresses the same surface as the live session.
        XCTAssertEqual(reconciled.runGeneration, 4)
        XCTAssertEqual(reconciled.runOwner, .info)
    }

    func testReconcileKeepsBrowserTabsRegardlessOfSurfaces() {
        let browserID = UUID()

        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent, .browser(browserID)],
            terminalCount: 0,
            browserCount: 1,
            editorCount: 0,
            activeTab: .browser(browserID),
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        // Empty live surfaces - browser should still survive
        let reconciled = snapshot.reconciled(liveSurfaceIDs: [])

        XCTAssertEqual(reconciled.tabs, [.info, .agent, .browser(browserID)])
        XCTAssertEqual(reconciled.activeTab, .browser(browserID))
    }

    func testStartupStatePreservesRestoredSnapshot() {
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent],
            terminalCount: 0,
            browserCount: 0,
            editorCount: 0,
            activeTab: .agent,
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: true,
            runStoppedManually: false
        )

        let state = startupWorkspaceTabState(
            snapshot: snapshot,
            savedTab: nil
        )

        // Migration inserts the fixed Changes tab after Agent; run state and the
        // active tab selection are preserved.
        XCTAssertEqual(state.tabs, [.info, .agent, .changes])
        XCTAssertEqual(state.activeTab, .agent)
        XCTAssertTrue(state.runStarted)
    }

    func testStartupStateUsesSavedFixedTabWithoutSnapshot() {
        let state = startupWorkspaceTabState(
            snapshot: nil,
            savedTab: .agent
        )

        // The default tab set now includes the fixed Changes tab after Agent.
        XCTAssertEqual(state.tabs, [.info, .agent, .changes])
        XCTAssertEqual(state.activeTab, .agent)
    }

    func testStartupStateOpensOnAgentWithoutSavedState() {
        let state = startupWorkspaceTabState(snapshot: nil, savedTab: nil)

        // A new workstream opens on the Coding Agent, not on Info.
        XCTAssertEqual(state.tabs, [.info, .agent, .changes])
        XCTAssertEqual(state.activeTab, .agent)
    }

    func testStartupStateMigrationInsertsChangesAfterAgent() {
        // A snapshot persisted before the Changes tab existed.
        let terminalID = UUID()
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent, .terminal(terminalID)],
            terminalCount: 1,
            browserCount: 0,
            editorCount: 0,
            activeTab: .agent,
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        let state = startupWorkspaceTabState(snapshot: snapshot, savedTab: nil)

        // .changes inserted immediately after .agent; other tabs and order preserved.
        XCTAssertEqual(state.tabs, [.info, .agent, .changes, .terminal(terminalID)])
    }

    func testStartupStateMigrationIsIdempotent() {
        // A snapshot that already contains .changes must be left unchanged (no duplicate).
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent, .changes],
            terminalCount: 0,
            browserCount: 0,
            editorCount: 0,
            activeTab: .changes,
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        let state = startupWorkspaceTabState(snapshot: snapshot, savedTab: nil)

        XCTAssertEqual(state.tabs, [.info, .agent, .changes])
        XCTAssertEqual(state.tabs.filter { $0 == .changes }.count, 1)
    }

    func testStartupStateMigrationPreservesActiveTab() {
        // A saved active terminal tab must stay active across migration.
        let terminalID = UUID()
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent, .terminal(terminalID)],
            terminalCount: 1,
            browserCount: 0,
            editorCount: 0,
            activeTab: .terminal(terminalID),
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        let state = startupWorkspaceTabState(snapshot: snapshot, savedTab: nil)

        XCTAssertEqual(state.tabs, [.info, .agent, .changes, .terminal(terminalID)])
        XCTAssertEqual(state.activeTab, .terminal(terminalID))
    }

    func testShouldAutoFocusAgentOnlyWhenNothingToRestore() {
        let terminalID = UUID()
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent, .terminal(terminalID)],
            terminalCount: 1,
            browserCount: 0,
            editorCount: 0,
            activeTab: .terminal(terminalID),
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        XCTAssertTrue(shouldAutoFocusAgent(snapshot: nil, savedTab: nil))
        XCTAssertFalse(shouldAutoFocusAgent(snapshot: snapshot, savedTab: nil))
        XCTAssertFalse(shouldAutoFocusAgent(snapshot: nil, savedTab: .agent))
        XCTAssertFalse(shouldAutoFocusAgent(snapshot: snapshot, savedTab: .info))
    }

    func testStartupStateMigrationInsertsChangesWhenAgentMissing() {
        // Defensive: if .agent is somehow absent, .changes still gets inserted (idempotently)
        // at a sensible fixed index without crashing.
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info],
            terminalCount: 0,
            browserCount: 0,
            editorCount: 0,
            activeTab: .info,
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        let state = startupWorkspaceTabState(snapshot: snapshot, savedTab: nil)

        XCTAssertTrue(state.tabs.contains(.changes))
        XCTAssertEqual(state.tabs.filter { $0 == .changes }.count, 1)
        XCTAssertEqual(state.activeTab, .info)
    }

    func testStartupStateMigrationStillFiltersEnvironmentTabs() {
        // The pre-merge environment-tab filtering must remain: a persisted snapshot
        // that contained an editor tab (not restorable) is dropped, and .changes is added.
        let editorID = UUID()
        let snapshot = WorkspaceTabSnapshot(
            tabs: [.info, .agent, .editor(editorID)],
            terminalCount: 0,
            browserCount: 0,
            editorCount: 1,
            activeTab: .editor(editorID),
            browserTitles: [:],
            terminalTitles: [:],
            editorFilePaths: [:],
            runStarted: false,
            runStoppedManually: false
        )

        let state = startupWorkspaceTabState(snapshot: snapshot, savedTab: nil)

        // Editor tab filtered out; .changes inserted after .agent; active falls back to .info.
        XCTAssertEqual(state.tabs, [.info, .agent, .changes])
        XCTAssertEqual(state.activeTab, .info)
    }

    func testWorkspaceEnvironmentUsesSuppliedDefaultBranch() throws {
        let workstreamID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))

        let vars = workspaceEnvironmentVariables(
            workstreamID: workstreamID,
            projectName: "app",
            workstreamName: "task",
            projectDirectory: "/app",
            workingDirectory: "/app/task",
            port: 3000,
            agentTeams: false,
            defaultBranch: "develop",
            scriptSource: "conductor.json"
        )

        XCTAssertEqual(vars["FF_DEFAULT_BRANCH"], "develop")
        XCTAssertEqual(vars["CONDUCTOR_DEFAULT_BRANCH"], "develop")
    }
}

final class WorkspaceTabStateTests: XCTestCase {
    func testCommandBracketShortcutsAreHandledBeforeTerminalInput() {
        XCTAssertEqual(
            commandKeyNotification(charactersIgnoringModifiers: "[", modifierFlags: [.command]),
            .prevWorkstream
        )
        XCTAssertEqual(
            commandKeyNotification(charactersIgnoringModifiers: "]", modifierFlags: [.command]),
            .nextWorkstream
        )
        XCTAssertEqual(
            commandKeyNotification(charactersIgnoringModifiers: "[", modifierFlags: [.command, .shift]),
            .prevTab
        )
        XCTAssertEqual(
            commandKeyNotification(charactersIgnoringModifiers: "]", modifierFlags: [.command, .shift]),
            .nextTab
        )
        // What macOS actually reports for ⇧⌘[ / ⇧⌘] on a US layout.
        XCTAssertEqual(
            commandKeyNotification(charactersIgnoringModifiers: "{", modifierFlags: [.command, .shift]),
            .prevTab
        )
        XCTAssertEqual(
            commandKeyNotification(charactersIgnoringModifiers: "}", modifierFlags: [.command, .shift]),
            .nextTab
        )
        XCTAssertEqual(
            commandKeyNotification(charactersIgnoringModifiers: "w", modifierFlags: [.command]),
            .closeTerminal
        )
    }

    func testCommandBracketShortcutsIgnoreOptionAndControlChords() {
        XCTAssertNil(commandKeyNotification(charactersIgnoringModifiers: "[", modifierFlags: [.command, .option]))
        XCTAssertNil(commandKeyNotification(charactersIgnoringModifiers: "[", modifierFlags: [.command, .control]))
        XCTAssertNil(commandKeyNotification(charactersIgnoringModifiers: "{", modifierFlags: [.command, .option, .shift]))
        XCTAssertNil(commandKeyNotification(charactersIgnoringModifiers: "x", modifierFlags: [.command]))
    }

    func testCustomTabsPersistAsInfo() {
        XCTAssertEqual(RestorableWorkspaceTab(activeTab: .terminal(UUID())), .info)
        XCTAssertEqual(RestorableWorkspaceTab(activeTab: .browser(UUID())), .info)
    }

    func testEnvironmentRestoresToInfo() {
        XCTAssertEqual(RestorableWorkspaceTab.environment.workspaceTab(), .info)
    }

    func testChangesTabRoundTrips() {
        // init(activeTab:) maps .changes -> .changes, persists with its own raw value,
        // and workspaceTab() maps back to .changes.
        let restorable = RestorableWorkspaceTab(activeTab: .changes)
        XCTAssertEqual(restorable, .changes)
        XCTAssertEqual(restorable.rawValue, "changes")
        XCTAssertEqual(restorable.workspaceTab(), .changes)
    }

    func testReorderedCustomTabsKeepsFixedTabsInPlace() throws {
        let terminalA = try WorkspaceTab.terminal(XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")))
        let browserB = try WorkspaceTab.browser(XCTUnwrap(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")))
        let terminalC = try WorkspaceTab.terminal(XCTUnwrap(UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")))
        let tabs: [WorkspaceTab] = [.info, .agent, terminalA, browserB, terminalC]

        let reordered = reorderedCustomTabs(tabs, dragging: terminalC, to: terminalA)

        XCTAssertEqual(reordered, [.info, .agent, terminalC, terminalA, browserB])
    }

    func testClosingOnlyCustomTabReturnsToAgent() {
        // Closed a terminal at index 3; only the fixed tabs remain.
        XCTAssertEqual(tabAfterClosing(remaining: [.info, .agent, .changes], closedIndex: 3), .agent)
    }

    func testClosingFirstOfTwoCustomTabsSelectsTheOther() throws {
        let terminalB = try WorkspaceTab.terminal(XCTUnwrap(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")))
        // Closed a terminal at index 3, terminalB moved into its place.
        XCTAssertEqual(tabAfterClosing(remaining: [.info, .agent, .changes, terminalB], closedIndex: 3), terminalB)
    }

    func testClosingLastOfTwoCustomTabsSelectsThePreviousOne() throws {
        let terminalA = try WorkspaceTab.terminal(XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")))
        // Closed the tab at index 4; terminalA before it remains.
        XCTAssertEqual(tabAfterClosing(remaining: [.info, .agent, .changes, terminalA], closedIndex: 4), terminalA)
    }

    func testRenderableWorkstreamIDKeepsOnlySelectedReadyWorkstream() throws {
        let selectedID = try XCTUnwrap(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"))
        let previousID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let nextID = try XCTUnwrap(UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC"))
        let unreadyID = try XCTUnwrap(UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD"))
        let project = Project(
            name: "app",
            directory: "/app",
            workstreams: [
                Workstream(name: "selected", worktreePath: "/app/selected", id: selectedID, lastAccessedAt: Date(timeIntervalSince1970: 40)),
                Workstream(name: "previous", worktreePath: "/app/previous", id: previousID, lastAccessedAt: Date(timeIntervalSince1970: 50)),
                Workstream(name: "next", worktreePath: "/app/next", id: nextID, lastAccessedAt: Date(timeIntervalSince1970: 30)),
                Workstream(name: "unready", id: unreadyID, lastAccessedAt: Date(timeIntervalSince1970: 20)),
            ]
        )

        let id = renderableWorkstreamID(
            in: project,
            selectedWorkstreamID: selectedID,
            pathExists: { _ in true }
        )

        XCTAssertEqual(id, selectedID)
    }

    func testRenderableWorkstreamIDSkipsUnreadySelection() throws {
        let selectedID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let project = Project(
            name: "app",
            directory: "/app",
            workstreams: [
                Workstream(name: "selected", id: selectedID),
            ]
        )

        let id = renderableWorkstreamID(in: project, selectedWorkstreamID: selectedID)

        XCTAssertNil(id)
    }

    func testRenderableWorkstreamIDSkipsMissingWorktreePath() throws {
        let selectedID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let project = Project(
            name: "app",
            directory: "/app",
            workstreams: [
                Workstream(name: "selected", worktreePath: "/app/missing", id: selectedID),
            ]
        )

        let id = renderableWorkstreamID(
            in: project,
            selectedWorkstreamID: selectedID,
            pathExists: { _ in false }
        )

        XCTAssertNil(id)
    }

    func testCycleWorkstreamWrapsToPreviousExistingWorktree() throws {
        let firstID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let missingID = try XCTUnwrap(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"))
        let previousID = try XCTUnwrap(UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC"))
        let project = Project(
            name: "app",
            directory: "/app",
            workstreams: [
                Workstream(name: "first", worktreePath: "/app/first", id: firstID, lastAccessedAt: Date(timeIntervalSince1970: 30)),
                Workstream(name: "missing", worktreePath: "/app/missing", id: missingID, lastAccessedAt: Date(timeIntervalSince1970: 20)),
                Workstream(name: "previous", worktreePath: "/app/previous", id: previousID, lastAccessedAt: Date(timeIntervalSince1970: 10)),
            ]
        )

        let id = cycledWorkstreamID(
            in: project,
            selectedWorkstreamID: firstID,
            direction: -1,
            pathExists: { $0 != "/app/missing" }
        )

        XCTAssertEqual(id, previousID)
    }

    func testNextWaitingWorkstreamStaysInCurrentSpace() {
        let work = UUID(), personal = UUID()
        let workA = Workstream(name: "a"), workB = Workstream(name: "b"), home = Workstream(name: "home")
        let projects = [
            Project(name: "work", directory: "/work", workstreams: [workA, workB], spaceID: work),
            Project(name: "personal", directory: "/personal", workstreams: [home], spaceID: personal),
        ]
        let queue = [workA.id, home.id, workB.id]

        XCTAssertEqual(nextWaitingWorkstreamID(queue: queue, projects: projects, spaceID: work, current: nil), workA.id)
        XCTAssertEqual(nextWaitingWorkstreamID(queue: queue, projects: projects, spaceID: work, current: workA.id), workB.id)
        XCTAssertEqual(nextWaitingWorkstreamID(queue: queue, projects: projects, spaceID: work, current: workB.id), workA.id)
        XCTAssertEqual(nextWaitingWorkstreamID(queue: queue, projects: projects, spaceID: personal, current: workA.id), home.id)
    }

    func testNextWaitingWorkstreamIsNilWhenOnlyOtherSpacesWait() {
        let work = UUID(), personal = UUID()
        let home = Workstream(name: "home")
        let projects = [
            Project(name: "work", directory: "/work", workstreams: [Workstream(name: "a")], spaceID: work),
            Project(name: "personal", directory: "/personal", workstreams: [home], spaceID: personal),
        ]

        XCTAssertNil(nextWaitingWorkstreamID(queue: [home.id], projects: projects, spaceID: work, current: nil))
    }
}

final class SidebarExpansionTests: XCTestCase {
    func testSelectionExpansionAddsSelectedProject() throws {
        let selectedProjectID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let existingProjectID = try XCTUnwrap(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"))

        let expanded = expandedProjectIDs(
            afterSelecting: .project(selectedProjectID),
            current: [existingProjectID],
            projectIDByWorkstreamID: [:]
        )

        XCTAssertEqual(expanded, [existingProjectID, selectedProjectID])
    }

    func testSelectionExpansionAddsParentProjectForWorkstream() throws {
        let workstreamID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let projectID = try XCTUnwrap(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"))

        let expanded = expandedProjectIDs(
            afterSelecting: .workstream(workstreamID),
            current: [],
            projectIDByWorkstreamID: [workstreamID: projectID]
        )

        XCTAssertEqual(expanded, [projectID])
    }

    func testSelectionExpansionIgnoresMissingWorkstreamParent() throws {
        let workstreamID = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))

        let expanded = expandedProjectIDs(
            afterSelecting: .workstream(workstreamID),
            current: [],
            projectIDByWorkstreamID: [:]
        )

        XCTAssertEqual(expanded, [])
    }

    private func spaceSwitchFixture() throws -> (space: UUID, old: Workstream, recent: Workstream, elsewhere: Workstream, projects: [Project]) {
        let space = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let otherSpace = try XCTUnwrap(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"))
        let old = Workstream(name: "old", lastAccessedAt: Date(timeIntervalSince1970: 10))
        let recent = Workstream(name: "recent", lastAccessedAt: Date(timeIntervalSince1970: 30))
        let elsewhere = Workstream(name: "elsewhere", lastAccessedAt: Date(timeIntervalSince1970: 50))
        let projects = [
            Project(name: "a", directory: "/a", workstreams: [old], lastAccessedAt: Date(timeIntervalSince1970: 10), spaceID: space),
            Project(name: "b", directory: "/b", workstreams: [recent], lastAccessedAt: Date(timeIntervalSince1970: 20), spaceID: space),
            Project(name: "c", directory: "/c", workstreams: [elsewhere], spaceID: otherSpace),
        ]
        return (space, old, recent, elsewhere, projects)
    }

    func testSpaceSwitchReopensRememberedWorkstream() throws {
        let f = try spaceSwitchFixture()

        let selection = selectionAfterSpaceSwitch(to: f.space, projects: f.projects, rememberedWorkstreamID: f.old.id)

        XCTAssertEqual(selection, .workstream(f.old.id))
    }

    /// Never another workstream: opening one would start its Coding Agent.
    func testSpaceSwitchFallsBackToMostRecentProjectWhenNothingRemembered() throws {
        let f = try spaceSwitchFixture()
        let newest = f.projects[1].id

        XCTAssertEqual(selectionAfterSpaceSwitch(to: f.space, projects: f.projects, rememberedWorkstreamID: UUID()), .project(newest))
        XCTAssertEqual(selectionAfterSpaceSwitch(to: f.space, projects: f.projects, rememberedWorkstreamID: f.elsewhere.id), .project(newest))
        XCTAssertEqual(selectionAfterSpaceSwitch(to: f.space, projects: f.projects, rememberedWorkstreamID: nil), .project(newest))
    }

    func testSpaceSwitchToEmptySpaceSelectsNothing() throws {
        let f = try spaceSwitchFixture()

        XCTAssertNil(selectionAfterSpaceSwitch(to: UUID(), projects: f.projects, rememberedWorkstreamID: f.old.id))
    }

    private func sidebarGroupsFixture() throws -> (space: UUID, projects: [Project]) {
        let space = try XCTUnwrap(UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"))
        let otherSpace = try XCTUnwrap(UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB"))
        let projects = [
            Project(name: "zeta", directory: "/zeta", workstreams: [Workstream(name: "z1")], spaceID: space),
            Project(name: "Alpha", directory: "/alpha", spaceID: space),
            Project(name: "beta", directory: "/beta", workstreams: [Workstream(name: "b1")], spaceID: space),
            Project(name: "gamma", directory: "/gamma", spaceID: space),
            Project(name: "elsewhere", directory: "/elsewhere", workstreams: [Workstream(name: "e1")], spaceID: otherSpace),
        ]
        return (space, projects)
    }

    func testSidebarGroupsPutProjectsWithWorkstreamsFirst() throws {
        let f = try sidebarGroupsFixture()

        let groups = sidebarProjectGroups(projects: f.projects, space: f.space)

        XCTAssertEqual(groups.active, [f.projects[2].id, f.projects[0].id]) // beta, zeta
        XCTAssertEqual(groups.quiet, [f.projects[1].id, f.projects[3].id]) // Alpha, gamma
    }

    func testProjectMovesToActiveWhenItGainsAWorkstream() throws {
        var f = try sidebarGroupsFixture()
        f.projects[1].workstreams.append(Workstream(name: "a1"))

        let groups = sidebarProjectGroups(projects: f.projects, space: f.space)

        XCTAssertEqual(groups.active, [f.projects[1].id, f.projects[2].id, f.projects[0].id]) // Alpha, beta, zeta
        XCTAssertEqual(groups.quiet, [f.projects[3].id]) // gamma
    }

    func testVisibleQuietProjects() throws {
        let f = try sidebarGroupsFixture()
        let groups = sidebarProjectGroups(projects: f.projects, space: f.space)
        let quiet = groups.quiet

        XCTAssertEqual(visibleQuietProjectIDs(quiet: quiet, showAll: true, selection: nil), quiet)
        XCTAssertEqual(visibleQuietProjectIDs(quiet: quiet, showAll: false, selection: .project(quiet[1])), [quiet[1]])
        XCTAssertEqual(visibleQuietProjectIDs(quiet: quiet, showAll: false, selection: .project(groups.active[0])), [])
        XCTAssertEqual(visibleQuietProjectIDs(quiet: quiet, showAll: false, selection: .workstream(UUID())), [])
        XCTAssertEqual(visibleQuietProjectIDs(quiet: quiet, showAll: false, selection: nil), [])
    }
}
