// ABOUTME: Temporary: pictures of the live row dialog for a look at the real thing.
// ABOUTME: Never merged; lives on a scratch branch only.

import AppKit
@testable import FactoryFloor
import SwiftUI
import XCTest

@MainActor
final class ZZLiveRowPictures: XCTestCase {
    @MainActor
    private final class Model: ObservableObject {
        @Published var projects: [Project] = []
        @Published var spaces: [Space] = []
        @Published var current = ""
        @Published var selection: SidebarSelection?
        let env = AppEnvironment()
        let surfaces = TerminalSurfaceCache()
        let checker = UpdateChecker()
        let updater = Updater()
    }

    private struct Shell: View {
        @ObservedObject var model: Model
        var body: some View {
            NavigationSplitView {
                ProjectSidebar(
                    projects: $model.projects,
                    spaces: $model.spaces,
                    currentSpaceID: $model.current,
                    selection: $model.selection,
                    onProjectsChanged: {},
                    onSpacesChanged: {}
                )
                .navigationSplitViewColumnWidth(min: 160, ideal: 240, max: 350)
            } detail: {
                Color(nsColor: .textBackgroundColor)
            }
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
                model.selection = .workstream(workstream.id)
            }
        }
    }

    private func settle(_ t: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(t))
    }

    /// The workflow's loop takes the picture while this thread stands still.
    private func shoot(_ name: String) {
        CATransaction.flush()
        let request = "/tmp/shots/\(name).req"
        FileManager.default.createFile(atPath: request, contents: nil)
        for _ in 0 ..< 100 where FileManager.default.fileExists(atPath: request) {
            usleep(50000)
        }
    }

    private func key(_ chars: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = [], _ window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) else { return }
        if mods.contains(.command) { _ = window.performKeyEquivalent(with: event) } else { window.sendEvent(event) }
    }

    private func promptView(_ view: NSView?) -> PromptTextView? {
        guard let view else { return nil }
        if let match = view as? PromptTextView { return match }
        return view.subviews.lazy.compactMap { self.promptView($0) }.first
    }

    private func gitRepo() throws -> String {
        let dir = "/tmp/live-row-repo-\(UUID().uuidString.prefix(6))"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "mkdir -p \(dir) && cd \(dir) && git init -q -b main && git -c user.name=a -c user.email=a@b.c commit -q --allow-empty -m a"]
        try p.run()
        p.waitUntilExit()
        return dir
    }

    func testPictures() throws {
        guard FileManager.default.fileExists(atPath: "/tmp/shots") else { return }
        NSApp.activate(ignoringOtherApps: true)
        let repo = try gitRepo()
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            let model = Model()
            let space = Space(name: "Work", emoji: "🛠")
            model.spaces = [space]
            model.current = space.id.uuidString
            let old = [
                Workstream(name: "scan-clever-parser", harness: .claudeCode, promptTitle: "Tidy the settings screen"),
                Workstream(name: "deploy-quiet-router", harness: .opencode),
            ]
            let project = Project(name: "vibefloor", directory: repo, workstreams: old, spaceID: space.id)
            model.projects = [project, Project(name: "sachem", directory: repo, workstreams: [Workstream(name: "patch-warm-cache")], spaceID: space.id)]
            model.selection = .project(project.id)
            let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 1000, height: 640), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Shell(model: model))
            window.makeKeyAndOrderFront(nil)
            window.level = .floating
            settle(1.5)
            NotificationCenter.default.post(name: .addNew, object: nil)
            settle(1.2)
            guard let sheet = window.attachedSheet else { XCTFail("no sheet"); return }
            shoot("\(mode)-1-empty")
            promptView(sheet.contentView)?.insertText("Make the new workstream dialog feel like the sidebar, with the portrait and the effort meter", replacementRange: NSRange(location: NSNotFound, length: 0))
            settle(0.3)
            shoot("\(mode)-2-typed")
            key("g", 5, .command, sheet)
            settle(0.8)
            shoot("\(mode)-3-opencode")
            key("g", 5, .command, sheet)
            key("e", 14, .command, sheet)
            settle(0.8)
            shoot("\(mode)-4-back")
            key("\r", 36, [], sheet)
            print("PROBE children \(window.childWindows?.count ?? 0) sheet alpha \(sheet.alphaValue)")
            shoot("\(mode)-5-f00")
            for i in 1 ... 22 {
                settle(0.03)
                shoot("\(mode)-5-f\(String(format: "%02d", i))")
            }
            settle(1)
            shoot("\(mode)-6-landed")
            print("PROBE after: sheet \(String(describing: window.attachedSheet)) names \(model.projects[0].workstreams.map(\.name))")
            window.close()
            settle(0.5)
        }
        NSApp.appearance = nil
    }
}
