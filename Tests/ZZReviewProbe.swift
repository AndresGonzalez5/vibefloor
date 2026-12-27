// ABOUTME: Temporary: drives the real sidebar and the live row dialog to check review findings.
// ABOUTME: Never merged; lives on a scratch branch only.

import AppKit
@testable import FactoryFloor
import SwiftUI
import XCTest

@MainActor
final class ZZReviewProbe: XCTestCase {
    @MainActor
    final class Model: ObservableObject {
        @Published var projects: [Project] = []
        @Published var spaces: [Space] = []
        @Published var current = ""
        @Published var selection: SidebarSelection?
        @Published var columns: NavigationSplitViewVisibility = .all
        var created: [Workstream] = []
        let env = AppEnvironment()
        let surfaces = TerminalSurfaceCache()
        let checker = UpdateChecker()
        let updater = Updater()
    }

    struct Shell: View {
        @ObservedObject var model: Model
        var body: some View {
            NavigationSplitView(columnVisibility: $model.columns) {
                ProjectSidebar(
                    projects: $model.projects, spaces: $model.spaces,
                    currentSpaceID: $model.current, selection: $model.selection,
                    onProjectsChanged: {}, onSpacesChanged: {}
                )
                .navigationSplitViewColumnWidth(min: 160, ideal: 240, max: 350)
            } detail: { Color(nsColor: .textBackgroundColor) }
                .environmentObject(model.surfaces)
                .environmentObject(model.env)
                .environmentObject(model.checker)
                .environmentObject(model.updater)
                .environmentObject(WorkstreamAgentStateTracker.shared)
                .onReceive(NotificationCenter.default.publisher(for: .workstreamCreated)) { note in
                    guard let id = note.userInfo?["projectID"] as? UUID,
                          let workstream = note.userInfo?["workstream"] as? Workstream,
                          let index = model.projects.firstIndex(where: { $0.id == id }) else { return }
                    model.projects[index].workstreams.append(workstream)
                    model.created.append(workstream)
                    model.selection = .workstream(workstream.id)
                }
                .onReceive(NotificationCenter.default.publisher(for: .workstreamCreationFailed)) { note in
                    guard let id = note.userInfo?["projectID"] as? UUID,
                          let wsID = note.userInfo?["workstreamID"] as? UUID,
                          let index = model.projects.firstIndex(where: { $0.id == id }) else { return }
                    model.projects[index].workstreams.removeAll { $0.id == wsID }
                    model.selection = .project(id)
                }
        }
    }

    private func settle(_ t: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }

    private func find<T: NSView>(_: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        return view.subviews.lazy.compactMap { self.find(T.self, in: $0) }.first
    }

    private func key(_ chars: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = [], _ window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        if mods.contains(.command) { _ = window.performKeyEquivalent(with: event) } else { window.sendEvent(event) }
    }

    private func repo(commit: Bool = true) throws -> String {
        let dir = "/tmp/review-repo-\(UUID().uuidString.prefix(6))"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        let make = commit ? "git -c user.name=a -c user.email=a@b.c commit -q --allow-empty -m a" : "true"
        p.arguments = ["-c", "mkdir -p \(dir) && cd \(dir) && git init -q -b main && \(make)"]
        try p.run()
        p.waitUntilExit()
        return dir
    }

    private var window: NSWindow!
    override func tearDown() async throws { window?.close(); window = nil; settle(0.3) }

    private func show(_ model: Model) {
        window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 1000, height: 600), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Shell(model: model))
        window.makeKeyAndOrderFront(nil)
        settle(1.2)
    }

    private func openSheet() throws -> NSWindow {
        NotificationCenter.default.post(name: .addNew, object: nil)
        for _ in 0 ..< 30 where window.attachedSheet == nil { settle(0.1) }
        settle(0.8)
        return try XCTUnwrap(window.attachedSheet, "no sheet")
    }

    private func type(_ text: String, _ sheet: NSWindow) {
        find(PromptTextView.self, in: sheet.contentView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        settle(0.2)
    }

    private func flights() -> [NSWindow] {
        (window.childWindows ?? []).filter { String(describing: Swift.type(of: $0)).contains("FlightWindow") }
    }

    /// Runs until the flight's window is gone; returns how long it stayed.
    private func watchFlight(_ label: String) -> TimeInterval {
        let start = Date()
        let had = !flights().isEmpty
        while !flights().isEmpty, Date().timeIntervalSince(start) < 5 { settle(0.01) }
        let t = Date().timeIntervalSince(start)
        print("PROBE \(label): flight started=\(had) lasted=\(String(format: "%.2f", t))s")
        return t
    }

    private func selectedRowInfo(_ label: String) -> Bool {
        guard let table = find(NSTableView.self, in: window.contentView) else { print("PROBE \(label): no table"); return false }
        let row = table.selectedRow
        let rect = row >= 0 ? table.rect(ofRow: row) : .zero
        let visible = row >= 0 && table.visibleRect.contains(NSPoint(x: rect.midX, y: rect.midY))
        print("PROBE \(label): rows=\(table.numberOfRows) selected=\(row) rect=\(rect) visibleRect=\(table.visibleRect) visible=\(visible)")
        return visible
    }

    private func model(_ projects: [Project], space: Space) -> Model {
        let m = Model()
        m.spaces = [space]
        m.current = space.id.uuidString
        m.projects = projects
        return m
    }

    private func many(_ n: Int, _ prefix: String, old: Bool = true) -> [Workstream] {
        (0 ..< n).map { Workstream(name: "\(prefix)-\($0)", lastAccessedAt: Date().addingTimeInterval(-Double($0 + 1) * (old ? 6000 : 60))) }
    }

    // MARK: - Whole flow

    func test1NameShownIsNameCreatedAndPromptIsSavedOnce() throws {
        let space = Space(name: "Work", emoji: "🛠")
        let m = model([Project(name: "aaa", directory: try repo(), workstreams: many(3, "a"), spaceID: space.id)], space: space)
        m.selection = .project(m.projects[0].id)
        show(m)
        let sheet = try openSheet()
        type("Fix the login bug", sheet)
        key("e", 14, .command, sheet)
        settle(0.2)
        key("\r", 36, [], sheet)
        key("\r", 36, [], sheet)
        XCTAssertEqual(flights().count, 1)
        _ = watchFlight("visible row")
        settle(1.5)
        XCTAssertEqual(m.created.count, 1)
        let w = try XCTUnwrap(m.created.first)
        print("PROBE created name=\(w.name) effort=\(String(describing: w.effort)) title=\(String(describing: w.promptTitle))")
        XCTAssertEqual(try String(contentsOf: FirstPromptStore.fileURL(for: w.id), encoding: .utf8), "Fix the login bug")
        FirstPromptStore.remove(for: w.id)
        XCTAssertTrue(selectedRowInfo("visible row"))
        XCTAssertTrue(flights().isEmpty)
        XCTAssertNil(window.attachedSheet)
    }

    func test2OpenCodeDropsTheTypedPrompt() throws {
        let space = Space(name: "Work", emoji: "🛠")
        let m = model([Project(name: "aaa", directory: try repo(), workstreams: many(3, "a"), spaceID: space.id)], space: space)
        m.selection = .project(m.projects[0].id)
        show(m)
        var sheet = try openSheet()
        type("A long task I typed", sheet)
        key("g", 5, .command, sheet)
        settle(0.5)
        key("\r", 36, [], sheet)
        settle(2)
        let w = try XCTUnwrap(m.created.first)
        print("PROBE opencode harness=\(w.harness) pending=\(FirstPromptStore.isPending(for: w.id)) title=\(String(describing: w.promptTitle))")
        sheet = try openSheet()
        let next = find(PromptTextView.self, in: sheet.contentView)?.string
        print("PROBE opencode: next sheet's prompt=\(String(describing: next))")
        XCTAssertEqual(next, "A long task I typed", "The text comes back")
    }

    // MARK: - Rows out of view

    func test3RowOutOfViewIsScrolledTo() throws {
        let space = Space(name: "Work", emoji: "🛠")
        var projects = [Project(name: "aaa", directory: try repo(), workstreams: many(40, "a"), lastAccessedAt: .distantPast, spaceID: space.id)]
        projects.append(Project(name: "zzz", directory: try repo(), workstreams: many(3, "z"), spaceID: space.id))
        let saved = SidebarState.loadExpanded()
        defer { SidebarState.saveExpanded(saved) }
        SidebarState.saveExpanded(Set(projects.map(\.id)))
        let m = model(projects, space: space) // nothing selected: ⌘N goes to zzz, the last used
        show(m)
        let sheet = try openSheet()
        type("Fix the login bug", sheet)
        key("\r", 36, [], sheet)
        let t = watchFlight("row out of view")
        settle(1.5)
        XCTAssertEqual(m.created.count, 1)
        XCTAssertTrue(m.projects[1].workstreams.contains { $0.id == m.created.first?.id })
        if let id = m.created.first?.id { FirstPromptStore.remove(for: id) }
        XCTAssertTrue(selectedRowInfo("row out of view"), "The new row is scrolled into view")
        XCTAssertLessThan(t, 0.7)
    }

    func test4SelectingAWorkstreamOutOfViewScrollsToIt() throws {
        let space = Space(name: "Work", emoji: "🛠")
        let project = Project(name: "aaa", directory: "/tmp", workstreams: many(40, "a"), spaceID: space.id)
        let m = model([project], space: space)
        m.selection = .workstream(project.workstreams[0].id)
        show(m)
        m.selection = .project(project.id)
        settle(0.6)
        m.selection = .workstream(project.workstreams[39].id)
        settle(1.5)
        XCTAssertTrue(selectedRowInfo("plain selection"))
    }

    private enum Tag: Hashable { case row(UUID) }

    private struct Plain: View {
        let ids: [UUID]
        let byTag: Bool
        @State private var selection: Tag?
        var body: some View {
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(ids, id: \.self) { id in Text(verbatim: id.uuidString).frame(height: 38).tag(Tag.row(id)) }
                }
                .listStyle(.sidebar)
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        selection = .row(ids[39])
                        withAnimation {
                            if byTag { proxy.scrollTo(Tag.row(ids[39]), anchor: .center) } else { proxy.scrollTo(ids[39], anchor: .center) }
                        }
                    }
                }
            }
        }
    }

    func test5ScrollToByTagAgainstByID() {
        for byTag in [true, false] {
            window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 300, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Plain(ids: (0 ..< 40).map { _ in UUID() }, byTag: byTag))
            window.makeKeyAndOrderFront(nil)
            settle(2)
            _ = selectedRowInfo("plain list, scrollTo by \(byTag ? "tag" : "id")")
            window.close()
        }
    }

    func test6HiddenSidebar() throws {
        let space = Space(name: "Work", emoji: "🛠")
        let m = model([Project(name: "aaa", directory: try repo(), workstreams: many(3, "a"), spaceID: space.id)], space: space)
        m.selection = .project(m.projects[0].id)
        show(m)
        m.columns = .detailOnly
        settle(1)
        let sheet = try openSheet()
        type("Fix the login bug", sheet)
        key("\r", 36, [], sheet)
        _ = watchFlight("hidden sidebar")
        settle(1)
        XCTAssertEqual(m.created.count, 1)
        if let id = m.created.first?.id { FirstPromptStore.remove(for: id) }
    }

    // MARK: - Failure and speed

    func test7FailureBringsThePromptBackVisible() throws {
        let space = Space(name: "Work", emoji: "🛠")
        let m = model([Project(name: "aaa", directory: try repo(commit: false), workstreams: many(3, "a"), spaceID: space.id)], space: space)
        m.selection = .project(m.projects[0].id)
        show(m)
        let sheet = try openSheet()
        type("Fix the login bug", sheet)
        key("\r", 36, [], sheet)
        settle(4)
        let back = try XCTUnwrap(window.attachedSheet, "The sheet comes back")
        print("PROBE failure: alpha=\(back.alphaValue) prompt=\(String(describing: find(PromptTextView.self, in: back.contentView)?.string)) flights=\(flights().count) left=\(m.projects[0].workstreams.count)")
        XCTAssertEqual(back.alphaValue, 1)
        XCTAssertEqual(find(PromptTextView.self, in: back.contentView)?.string, "Fix the login bug")
        XCTAssertTrue(flights().isEmpty)
        XCTAssertFalse(FirstPromptStore.isPending(for: m.created[0].id))
    }

    func test8OpeningAgainDuringTheFlight() throws {
        let space = Space(name: "Work", emoji: "🛠")
        for delay in [0.0, 0.05, 0.15, 0.25, 0.4] {
            let m = model([Project(name: "aaa", directory: try repo(), workstreams: many(3, "a"), spaceID: space.id)], space: space)
            m.selection = .project(m.projects[0].id)
            show(m)
            let sheet = try openSheet()
            type("First", sheet)
            key("\r", 36, [], sheet)
            if delay > 0 { settle(delay) }
            NotificationCenter.default.post(name: .addNew, object: nil)
            settle(2.5)
            let again = window.attachedSheet
            print("PROBE again after \(delay): sheet=\(again != nil) alpha=\(again?.alphaValue ?? -1) prompt=\(String(describing: find(PromptTextView.self, in: again?.contentView)?.string)) created=\(m.created.count) flights=\(flights().count)")
            XCTAssertNotNil(again, "⌘N \(delay)s after Create opens the sheet")
            XCTAssertEqual(again?.alphaValue ?? 1, 1)
            m.created.forEach { FirstPromptStore.remove(for: $0.id) }
            window.close()
            settle(0.3)
        }
    }

    // MARK: - Small ones

    func test9RepeatedErrorAndClock() {
        for visible in [true, false] {
            var clock = LiveRowClock()
            var t = 0.0
            while !clock.isOver, t < 5 { clock.advance(by: 1.0 / 60, rowIsVisible: visible); t += 1.0 / 60 }
            print("PROBE clock rowIsVisible=\(visible): \(String(format: "%.2f", t))s")
        }
    }
}
