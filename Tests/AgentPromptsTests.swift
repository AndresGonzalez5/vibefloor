// ABOUTME: Tests for AgentPrompts: splitting the prompts text and the keys
// ABOUTME: handled while the Coding Agent's prompt list is open.

import AppKit
@testable import FactoryFloor
import XCTest

final class AgentPromptsTests: XCTestCase {
    // MARK: - Parsing

    func testBlankLinesSeparatePromptsAndInnerLinesAreKept() {
        let text = "  first\nstill first  \n\n   \n\nsecond\n \t \nthird\n\n"
        XCTAssertEqual(AgentPrompts.parse(text), ["first\nstill first", "second", "third"])
    }

    func testEmptyTextHasNoPrompts() {
        XCTAssertEqual(AgentPrompts.parse(""), [])
        XCTAssertEqual(AgentPrompts.parse("\n  \n\n"), [])
    }

    func testOnlyTheFirstNineAreKept() {
        let text = (1 ... 12).map { "p\($0)" }.joined(separator: "\n\n")
        XCTAssertEqual(AgentPrompts.parse(text), (1 ... 9).map { "p\($0)" })
    }

    func testDefaultTextParsesToSevenPrompts() {
        let prompts = AgentPrompts.parse(AgentPrompts.defaultText)
        XCTAssertEqual(prompts.count, 7)
        XCTAssertTrue(prompts[0].contains("\n"))
        XCTAssertEqual(prompts[4], "commit and push")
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
