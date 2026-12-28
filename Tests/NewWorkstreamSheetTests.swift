// ABOUTME: Tests the new-workstream sheet's keyboard behavior in a real window.
// ABOUTME: Covers initial focus, Return, Shift+Return, Tab, ⌘E, Escape and the OpenCode layout.

import AppKit
@testable import FactoryFloor
import SwiftUI
import XCTest

@MainActor
final class NewWorkstreamSheetTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var draft: NewWorkstreamDraft
        let projects = [Project(name: "vibefloor", directory: "/vibefloor"), Project(name: "sachem", directory: "/sachem")]
        var created = 0
        var cancelled = 0

        init() {
            draft = NewWorkstreamDraft(projectID: projects[0].id)
        }
    }

    private struct Fixture: View {
        @ObservedObject var model: Model

        var body: some View {
            NewWorkstreamSheet(
                draft: $model.draft,
                projects: model.projects,
                error: "",
                onCreate: { model.created += 1 },
                onCancel: { model.cancelled += 1 }
            )
        }
    }

    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        windows.forEach { $0.close() }
        windows = []
    }

    private func show(_ model: Model) -> NSWindow {
        let hosting = NSHostingView(rootView: Fixture(model: model))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        windows.append(window)
        window.makeKeyAndOrderFront(nil)
        settle()
        return window
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    private func press(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: keyCode
        ))
        if modifiers.contains(.command) {
            XCTAssertTrue(window.performKeyEquivalent(with: event))
        } else {
            window.sendEvent(event)
        }
        settle()
    }

    private func promptView(in window: NSWindow) -> PromptTextView? {
        func find(_ view: NSView) -> PromptTextView? {
            if let match = view as? PromptTextView { return match }
            return view.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find)
    }

    /// The text field being edited, through its field editor.
    private func focusedTextField(in window: NSWindow) -> NSTextField? {
        (window.firstResponder as? NSTextView)?.delegate as? NSTextField
    }

    func testPromptHasTheKeyboardWhenTheSheetOpens() {
        let window = show(Model())

        XCTAssertNotNil(promptView(in: window))
        XCTAssertTrue(window.firstResponder === promptView(in: window))
    }

    func testTypingFillsTheDraftAndReturnCreatesOnce() throws {
        let model = Model()
        let window = show(model)
        promptView(in: window)?.insertText("fix it", replacementRange: NSRange(location: NSNotFound, length: 0))

        try press("\r", keyCode: 36, in: window)

        XCTAssertEqual(model.draft.prompt, "fix it")
        XCTAssertEqual(model.created, 1)
    }

    func testShiftReturnAddsALine() throws {
        let model = Model()
        model.draft.prompt = "fix it"
        let window = show(model)

        try press("\r", keyCode: 36, modifiers: .shift, in: window)

        XCTAssertEqual(model.draft.prompt, "fix it\n")
        XCTAssertEqual(model.created, 0)
    }

    func testTabMovesToTheNameAndNeverSwitchesTheAgent() throws {
        let model = Model()
        let window = show(model)

        try press("\t", keyCode: 48, in: window)

        XCTAssertNotNil(focusedTextField(in: window), "first responder: \(String(describing: window.firstResponder))")
        XCTAssertEqual(model.draft.prompt, "")
        XCTAssertEqual(model.draft.harness, .claudeCode)
    }

    func testCommandECyclesThroughEveryEffortFromThePrompt() throws {
        let model = Model()
        let window = show(model)

        for expected in [ClaudeEffort.extraHigh, .max, .low, .medium, .high] {
            try press("e", keyCode: 14, modifiers: .command, in: window)
            XCTAssertEqual(model.draft.effort, expected)
        }
    }

    /// The sheet is 460 wide with 20 of padding, and ⌘E sits after the picker.
    func testEveryEffortNameFitsInEachLanguage() throws {
        for language in ["en", "es", "ca", "de", "sv"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            let names = ["Low", "Medium", "High", "Extra high", "Max"].map {
                bundle.localizedString(forKey: $0, value: "missing", table: nil)
            }
            XCTAssertFalse(names.contains("missing"), language)

            let picker = NSSegmentedControl(labels: names, trackingMode: .selectOne, target: nil, action: nil)
            XCTAssertLessThan(picker.fittingSize.width, 385, language)
        }
    }

    func testEscapeCancelsAndLeavesTheTextInTheDraft() throws {
        let model = Model()
        model.draft.prompt = "fix it"
        let window = show(model)

        try press("\u{1B}", keyCode: 53, in: window)

        XCTAssertEqual(model.cancelled, 1)
        XCTAssertEqual(model.draft.prompt, "fix it")
    }

    func testOpenCodeHidesThePrompt() {
        let model = Model()
        let window = show(model)

        model.draft.harness = .opencode
        settle()

        XCTAssertNil(promptView(in: window))
    }
}
