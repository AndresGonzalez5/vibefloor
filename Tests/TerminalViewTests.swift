// ABOUTME: Tests for terminal input coordinate conversion, consumed key modifiers and sidebar key routing.
// ABOUTME: Verifies Ghostty's top-left Y axis, that Option acting as Alt is not consumed, and how key routing finds the sidebar list.

import Cocoa
@testable import FactoryFloor
import SwiftUI
import XCTest

@MainActor
final class TerminalViewTests: XCTestCase {
    func testGhosttyMousePointFlipsYAxis() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))

        let point = TerminalView.ghosttyMousePoint(from: NSPoint(x: 25, y: 30), in: view)

        XCTAssertEqual(point.x, 25)
        XCTAssertEqual(point.y, 90)
    }

    /// Option acting as Alt must not count as consumed, or Ghostty drops the
    /// ESC prefix and Option+P types a plain "p".
    func testOptionAsAltIsNotConsumed() {
        // Option+P with option-as-alt: the translation mods lack .option.
        XCTAssertEqual(TerminalView.consumedFlags(event: [.option], translation: []), [])
        // Option composing a character (option-as-alt off): option is consumed.
        XCTAssertEqual(
            TerminalView.consumedFlags(event: [.option, .shift], translation: [.option, .shift]), [.option, .shift])
        // Control and command never translate text; no translation falls back to the event.
        XCTAssertEqual(TerminalView.consumedFlags(event: [.control, .command, .shift], translation: nil), [.shift])
    }

    func testIsInSidebarColumnOnlyForTheFirstSplitViewColumn() {
        let split = NSSplitView()
        let sidebar = NSView()
        let detail = NSView()
        split.addArrangedSubview(sidebar)
        split.addArrangedSubview(detail)
        let sidebarList = NSTableView()
        let detailList = NSTableView()
        sidebar.addSubview(sidebarList)
        detail.addSubview(detailList)

        XCTAssertTrue(isInSidebarColumn(sidebarList))
        XCTAssertFalse(isInSidebarColumn(detailList))
        XCTAssertFalse(isInSidebarColumn(NSTableView()))
    }

    /// The sidebar key routing in AppDelegate only fires when the sidebar
    /// list is an NSTableView in the split view's first column (on macOS 26
    /// it is SwiftUIOutlineListView, an NSOutlineView).
    func testSidebarListIsATableViewInTheSidebarColumn() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: SidebarFixture())
        window.contentView?.layoutSubtreeIfNeeded()

        func firstTable(in view: NSView) -> NSTableView? {
            view as? NSTableView ?? view.subviews.lazy.compactMap(firstTable).first
        }
        let list = try XCTUnwrap(firstTable(in: XCTUnwrap(window.contentView)))
        XCTAssertTrue(isInSidebarColumn(list))
    }
}

private struct SidebarFixture: View {
    @State private var selection: Int?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(0 ..< 3, id: \.self) { Text(verbatim: "Row \($0)") }
            }
            .listStyle(.sidebar)
        } detail: {
            Color.clear
        }
    }
}
