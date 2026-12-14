// ABOUTME: Tests for AgentPrompts: named prompt storage and the keys
// ABOUTME: handled while the Coding Agent's prompt list is open.

import AppKit
@testable import FactoryFloor
import XCTest

final class AgentPromptsTests: XCTestCase {
    // MARK: - Storage

    func testSpecialCharactersAndBlankLinesSurviveStorage() {
        let text = "# Heading\n\nsay \"hi\" `ls $HOME` 🚀\n\n\nlast line"
        let prompts = [AgentPrompt(id: UUID(), name: "odd # name", text: text)]
        XCTAssertEqual(AgentPrompts.decode(AgentPrompts.encode(prompts)), prompts)
    }

    func testEmptyListStaysEmpty() {
        XCTAssertEqual(AgentPrompts.decode(AgentPrompts.encode([])), [])
    }

    func testUnreadableStorageGivesDefaults() {
        XCTAssertEqual(AgentPrompts.decode(""), AgentPrompts.defaults)
        XCTAssertEqual(AgentPrompts.decode("not json"), AgentPrompts.defaults)
    }

    func testDefaultsKeepTheirIDsAcrossDecodes() {
        XCTAssertEqual(AgentPrompts.decode("").map(\.id), AgentPrompts.decode("").map(\.id))
    }

    func testBlankTextIsNotUsed() {
        let prompts = [AgentPrompt(id: UUID(), name: "x", text: " \n\t"), AgentPrompt(id: UUID(), name: "", text: "go")]
        XCTAssertEqual(AgentPrompts.usable(prompts).map(\.text), ["go"])
    }

    func testAtMostNineAreUsed() {
        let prompts = (1 ... 12).map { AgentPrompt(id: UUID(), name: "", text: "p\($0)") }
        XCTAssertEqual(AgentPrompts.usable(prompts).map(\.text), (1 ... 9).map { "p\($0)" })
    }

    func testLabelFallsBackToTextWhenNameIsBlank() {
        XCTAssertEqual(AgentPrompt(id: UUID(), name: "  fix  ", text: "a\nb").label, "fix")
        XCTAssertEqual(AgentPrompt(id: UUID(), name: "   ", text: "a\nb").label, "a b")
        XCTAssertEqual(AgentPrompt(id: UUID(), name: "", text: "\n\na\r\nb").label, "a b")
    }

    func testDecodesStoredFormat() {
        let json = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"n","text":"t"}]"#
        XCTAssertEqual(AgentPrompts.decode(json), [AgentPrompt(id: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!, name: "n", text: "t")])
    }

    func testDefaultsAreSevenNamedPrompts() {
        XCTAssertEqual(AgentPrompts.defaults.map(\.name), ["triage → tell me", "triage → fix", "triage → comments (es)", "edge cases?", "commit and push", "mark ready", "monitor deploy"])
        XCTAssertEqual(AgentPrompts.defaults[4].text, "commit and push")
    }

    // MARK: - Keys

    private func action(_ chars: String, _ modifiers: NSEvent.ModifierFlags = [], count: Int = 3) -> AgentPrompts.KeyAction {
        AgentPrompts.keyAction(characters: chars, modifiers: modifiers, promptCount: count)
    }

    func testDigitWithinCountTypesThatPrompt() {
        XCTAssertEqual(action("1"), .type(0))
        XCTAssertEqual(action("3"), .type(2))
    }

    func testOtherKeysCloseAndPassThrough() {
        XCTAssertEqual(action("4"), .closeAndPassThrough)
        XCTAssertEqual(action("0"), .closeAndPassThrough)
        XCTAssertEqual(action("a"), .closeAndPassThrough)
        XCTAssertEqual(action("1", .shift), .closeAndPassThrough)
        XCTAssertEqual(action("1", count: 0), .closeAndPassThrough)
    }

    func testEscapeCloses() {
        XCTAssertEqual(action("\u{1b}"), .close)
    }

    func testCommandKeysPassThroughWithoutClosing() {
        XCTAssertEqual(action("2", .command), .passThrough)
        XCTAssertEqual(action("\r", .command), .passThrough)
    }
}
