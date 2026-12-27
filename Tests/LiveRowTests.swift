// ABOUTME: Tests the new-workstream card's flight to the sidebar and the title the new row shows.
// ABOUTME: Covers its timing, where it lands, giving up without a row, and a real sheet.

import AppKit
@testable import FactoryFloor
import SwiftUI
import XCTest

final class LiveRowTitleTests: XCTestCase {
    func testTitleIsThePromptsFirstLineWithText() {
        XCTAssertEqual(Workstream.promptTitle(from: "\n  \n  Fix the login bug  \nIt fails on Safari"), "Fix the login bug")
        XCTAssertEqual(Workstream.promptTitle(from: "one\r\ntwo"), "one")
        XCTAssertNil(Workstream.promptTitle(from: " \n "))
        XCTAssertEqual(Workstream.promptTitle(from: String(repeating: "a", count: 500))?.count, 120)
    }

    func testLinksAreLeftOutOfTheTitle() {
        XCTAssertEqual(Workstream.promptTitle(from: "Fix this https://linear.app/x/issue/CRM-1 today"), "Fix this today")
        XCTAssertEqual(Workstream.promptTitle(from: "https://example.com/thread\nReply to it"), "Reply to it")
        XCTAssertNil(Workstream.promptTitle(from: "https://example.com/thread"))
    }

    func testARenameWinsOverThePromptsTitle() {
        var workstream = Workstream(name: "fix-login", promptTitle: "Fix the login bug")
        XCTAssertEqual(workstream.sidebarPromptTitle, "Fix the login bug")

        workstream.displayName = "Login"
        XCTAssertNil(workstream.sidebarPromptTitle)
        workstream.displayName = " "
        XCTAssertEqual(workstream.sidebarPromptTitle, "Fix the login bug")
    }

    func testTheTitleIsSavedAndOlderWorkstreamsStillLoad() throws {
        let saved = try JSONEncoder().encode(Workstream(name: "fix-login", promptTitle: "Fix the login bug"))
        XCTAssertEqual(try JSONDecoder().decode(Workstream.self, from: saved).promptTitle, "Fix the login bug")

        var older = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        older["promptTitle"] = nil
        let data = try JSONSerialization.data(withJSONObject: older)
        XCTAssertNil(try JSONDecoder().decode(Workstream.self, from: data).promptTitle)
    }

    func testNextAgentGoesAround() {
        XCTAssertEqual(CodingHarness.claudeCode.next, .opencode)
        XCTAssertEqual(CodingHarness.opencode.next, .claudeCode)
    }
}

final class LiveRowClockTests: XCTestCase {
    private let frame: TimeInterval = 1.0 / 60

    private func run(_ clock: inout LiveRowClock, for duration: TimeInterval, rowIsVisible: Bool) {
        for _ in 0 ..< Int((duration / frame).rounded(.up)) where !clock.isOver {
            clock.advance(by: frame, rowIsVisible: rowIsVisible)
        }
    }

    func testControlsFadeBeforeTheCardLeaves() {
        var clock = LiveRowClock()
        XCTAssertEqual(clock.controlsOpacity, 1)

        while clock.flown == 0 {
            clock.advance(by: frame, rowIsVisible: true)
        }
        XCTAssertEqual(clock.controlsOpacity, 0, accuracy: 0.001)
        XCTAssertFalse(clock.showsRow)
    }

    func testTheRowTakesOverBeforeTheCardIsGone() {
        var clock = LiveRowClock()
        while !clock.showsRow {
            clock.advance(by: frame, rowIsVisible: true)
        }
        XCTAssertGreaterThan(clock.progress, 0.95)
        XCTAssertGreaterThan(clock.cardOpacity, 0.8)

        run(&clock, for: 1, rowIsVisible: true)
        XCTAssertTrue(clock.isOver)
        XCTAssertEqual(clock.progress, 1, accuracy: 0.001)
        XCTAssertEqual(clock.cardOpacity, 0, accuracy: 0.001)
    }

    func testWithoutARowTheCardFadesWhereItIs() {
        var clock = LiveRowClock()
        run(&clock, for: LiveRowClock.patience + frame, rowIsVisible: false)
        XCTAssertTrue(clock.showsRow)
        XCTAssertEqual(clock.progress, 0, accuracy: 0.001)

        run(&clock, for: 1, rowIsVisible: false)
        XCTAssertTrue(clock.isOver)
    }

    func testALongPauseDoesNotSkipTheFlight() {
        var clock = LiveRowClock()
        while clock.flown == 0 {
            clock.advance(by: frame, rowIsVisible: true)
        }
        clock.advance(by: 2, rowIsVisible: true)

        XCTAssertLessThan(clock.flown, 0.1)
    }

    func testTheCardEndsExactlyOnTheRow() {
        let sheet = LiveRowLayout.sheet(
            card: CGRect(x: 300, y: 100, width: 480, height: 320),
            portrait: CGRect(x: 322, y: 160, width: 64, height: 64)
        )
        let row = LiveRowLayout.row(CGRect(x: 20, y: 200, width: 200, height: 40))

        XCTAssertEqual(sheet.interpolated(to: row, by: 0), sheet)
        XCTAssertEqual(sheet.interpolated(to: row, by: 1), row)
        XCTAssertEqual(row.portrait, CGRect(x: 20, y: 201, width: 38, height: 38))
        XCTAssertEqual(row.text.minX, 64)
    }
}

@MainActor
final class LiveRowFlightTests: XCTestCase {
    @MainActor
    private final class Model: ObservableObject {
        @Published var showsSheet = false
        @Published var draft = NewWorkstreamDraft(prompt: "Fix the login bug")
        let flight: LiveRowFlight
        let project = Project(name: "vibefloor", directory: "/vibefloor")
        let workstreamID = UUID()

        init(reducesMotion: Bool = false) {
            flight = LiveRowFlight(reducesMotion: { reducesMotion })
        }
    }

    /// A list with the row, as in the sidebar, and the sheet over it.
    private struct Fixture: View {
        @ObservedObject var model: Model
        @ObservedObject var flight: LiveRowFlight
        var hasRow = true

        var body: some View {
            HStack(spacing: 0) {
                List {
                    Text(verbatim: "vibefloor")
                    if hasRow {
                        Text(verbatim: "Fix the login bug")
                            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                            .opacity(flight.hiddenRowID == model.workstreamID ? 0 : 1)
                            .background {
                                if flight.landingID == model.workstreamID { ScreenProbeView(probe: flight.rowProbe) }
                            }
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 240)
                Color.clear
            }
            .frame(width: 900, height: 600)
            .sheet(isPresented: $model.showsSheet, onDismiss: { flight.restoreSheet() }) {
                NewWorkstreamSheet(
                    draft: $model.draft,
                    projects: [model.project],
                    error: "",
                    flight: flight,
                    onCreate: {},
                    onCancel: {}
                )
            }
        }
    }

    private var window: NSWindow?

    override func tearDown() async throws {
        window?.close()
        window = nil
    }

    private func settle(_ duration: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(duration))
    }

    private func open(_ model: Model, hasRow: Bool = true) throws -> (window: NSWindow, sheet: NSWindow) {
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 900, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Fixture(model: model, flight: model.flight, hasRow: hasRow))
        self.window = window
        window.makeKeyAndOrderFront(nil)
        settle(0.3)
        model.showsSheet = true
        // The runner can be slow to put the sheet up.
        for _ in 0 ..< 50 where window.attachedSheet == nil || model.flight.portraitProbe.frame == nil {
            settle(0.2)
        }
        settle(0.5)
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertNotNil(model.flight.cardProbe.frame, "The card is on screen")
        XCTAssertNotNil(model.flight.portraitProbe.frame, "The portrait is on screen")
        XCTAssertTrue(model.flight.cardProbe.view?.window === sheet, "\(String(describing: model.flight.cardProbe.view?.window)) in \(sheet)")
        XCTAssertTrue(sheet.sheetParent === window)
        XCTAssertTrue(window.isVisible)
        return (window, sheet)
    }

    private func launch(_ model: Model) {
        model.flight.launch(LiveRowFlight.Passenger(
            workstreamID: model.workstreamID,
            harness: .claudeCode,
            title: "Fix the login bug",
            subtitle: "fix-login"
        ))
        model.showsSheet = false
    }

    func testTheCardLeavesTheSheetAndTheRowShowsUpAtTheEnd() throws {
        let model = Model()
        let (window, sheet) = try open(model)

        launch(model)
        XCTAssertEqual(model.flight.hiddenRowID, model.workstreamID)
        XCTAssertEqual(sheet.alphaValue, 0)
        let flightWindow = try XCTUnwrap(window.childWindows?.first { $0 !== sheet })
        XCTAssertFalse(flightWindow.canBecomeKey)
        XCTAssertTrue(flightWindow.ignoresMouseEvents)

        settle(0.05)
        XCTAssertNotNil(model.flight.rowProbe.visibleFrame, "The row is where the card is going")

        settle(2)
        XCTAssertNil(model.flight.hiddenRowID)
        XCTAssertNil(model.flight.landingID)
        XCTAssertFalse(flightWindow.isVisible)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(sheet.alphaValue, 1)
    }

    func testTheNextSheetIsVisible() throws {
        let model = Model()
        let (window, _) = try open(model)
        launch(model)
        settle(1.5)

        model.showsSheet = true
        settle(1)

        XCTAssertEqual(try XCTUnwrap(window.attachedSheet).alphaValue, 1)
    }

    func testAFailedWorkstreamEndsItsFlight() throws {
        let model = Model()
        let (_, sheet) = try open(model)
        launch(model)

        model.flight.cancel(workstreamID: UUID())
        XCTAssertNotNil(model.flight.hiddenRowID)
        model.flight.cancel(workstreamID: model.workstreamID)

        XCTAssertNil(model.flight.hiddenRowID)
        settle(1.5)
        XCTAssertEqual(sheet.alphaValue, 1)
    }

    func testWithoutARowTheFlightStillEnds() throws {
        let model = Model()
        _ = try open(model, hasRow: false)
        launch(model)
        settle(2)

        XCTAssertNil(model.flight.hiddenRowID)
        XCTAssertNil(model.flight.landingID)
    }

    func testReduceMotionJustClosesTheSheet() throws {
        let model = Model(reducesMotion: true)
        let (_, sheet) = try open(model)
        launch(model)

        XCTAssertNil(model.flight.hiddenRowID)
        XCTAssertEqual(sheet.alphaValue, 1)
    }

    func testWithoutASheetNothingIsHidden() {
        let model = Model()
        launch(model)

        XCTAssertNil(model.flight.hiddenRowID)
    }
}
