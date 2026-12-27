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

    private func info(_ label: String, _ row: Int) {
        guard let table = find(NSTableView.self, in: window.contentView), row < table.numberOfRows else { print("PROBE \(label): no row"); return }
        let r = table.rect(ofRow: row), v = table.visibleRect
        print("PROBE \(label): rows=\(table.numberOfRows) want=\(row) selected=\(table.selectedRow) rowY=\(r.minY) h=\(r.height) view=\(v.minY)...\(v.maxY) doc=\(table.frame.height) VISIBLE=\(v.contains(NSPoint(x: v.midX, y: r.midY)))")
    }

    func testAScroll() throws {
        let saved = SidebarState.loadExpanded()
        defer { SidebarState.saveExpanded(saved); probeScrollMode = 0 }
        for mode in [0, 1, 2, 3, 4] {
            for n in [8, 14, 24, 40] {
                probeScrollMode = mode
                let space = Space(name: "Work", emoji: "🛠")
                let projects = [
                    Project(name: "aaa", directory: "/tmp", workstreams: many(n, "a"), lastAccessedAt: .distantPast, spaceID: space.id),
                    Project(name: "zzz", directory: "/tmp", workstreams: many(3, "z"), spaceID: space.id),
                ]
                SidebarState.saveExpanded(Set(projects.map(\.id)))
                let m = model(projects, space: space)
                show(m)
                info("mode \(mode) n=\(n) before", n + 2)
                m.selection = .workstream(projects[1].workstreams[0].id)
                settle(0.6)
                info("mode \(mode) n=\(n) at 0.6", n + 2)
                settle(1)
                info("mode \(mode) n=\(n) at 1.6", n + 2)
                window.close()
            }
        }
    }

    func testBCreateOutOfView() throws {
        let saved = SidebarState.loadExpanded()
        defer { SidebarState.saveExpanded(saved); probeScrollMode = 0 }
        for mode in [0, 1, 2] {
            for n in [14, 24] {
                probeScrollMode = mode
                let space = Space(name: "Work", emoji: "🛠")
                let projects = [
                    Project(name: "aaa", directory: "/tmp", workstreams: many(n, "a"), lastAccessedAt: .distantPast, spaceID: space.id),
                    Project(name: "zzz", directory: try repo(), workstreams: many(3, "z"), spaceID: space.id),
                ]
                SidebarState.saveExpanded(Set(projects.map(\.id)))
                let m = model(projects, space: space)
                show(m)
                let sheet = try openSheet()
                type("Fix the login bug", sheet)
                key("\r", 36, [], sheet)
                _ = watchFlight("create mode \(mode) n=\(n)")
                settle(1.5)
                info("create mode \(mode) n=\(n)", n + 2)
                m.created.forEach { FirstPromptStore.remove(for: $0.id) }
                window.close()
            }
        }
    }

    func testCAgainAtOnce() throws {
        for delay in [0.0, 0.002] {
            let space = Space(name: "Work", emoji: "🛠")
            let m = model([Project(name: "aaa", directory: try repo(), workstreams: many(3, "a"), spaceID: space.id)], space: space)
            m.selection = .project(m.projects[0].id)
            show(m)
            let sheet = try openSheet()
            type("First", sheet)
            key("\r", 36, [], sheet)
            if delay > 0 { settle(delay) }
            NotificationCenter.default.post(name: .addNew, object: nil)
            for _ in 0 ..< 5 {
                settle(1)
                print("PROBE again \(delay): alpha=\(window.attachedSheet?.alphaValue ?? -1)")
            }
            m.created.forEach { FirstPromptStore.remove(for: $0.id) }
            window.close()
        }
    }
}
