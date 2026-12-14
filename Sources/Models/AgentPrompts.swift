// ABOUTME: The user's saved prompts for the Coding Agent, typed in from a numbered list.
// ABOUTME: Parses the prompts text and maps key presses while the list is open.

import AppKit

enum AgentPrompts {
    static let storageKey = "factoryfloor.prompts"
    /// userInfo key on `.focusAgent` marking a press of ⌘↩ (only that may toggle the list).
    static let fromKeyUserInfoKey = "fromKey"

    static let defaultText = """
    **Triage**: decide which findings are real and worth fixing (superpowers:receiving-code-review — verify, don't blindly comply).
    then tell me which you would fix

    **Triage**: decide which findings are real and worth fixing (superpowers:receiving-code-review — verify, don't blindly comply).
    then fix them

    **Triage**: decide which findings are real and worth fixing (superpowers:receiving-code-review — verify, don't blindly comply).
    Then, tell me what inline comments you would make, in conventional comment way, in spanish

    do you see any edge cases or things we might have missed with our QA before we make it ready for prod?

    commit and push

    mark the PR ready for review

    ok, we merged the prod PR to main, can you monitor it once it deploys?
    """

    /// Prompts are separated by one or more blank lines. Inner line breaks are kept.
    static func parse(_ text: String) -> [String] {
        var prompts: [String] = []
        var lines: [String] = []
        func flush() {
            let prompt = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !prompt.isEmpty { prompts.append(prompt) }
            lines = []
        }
        text.enumerateLines { line, _ in
            if line.trimmingCharacters(in: .whitespaces).isEmpty { flush() } else { lines.append(line) }
        }
        flush()
        return Array(prompts.prefix(9))
    }

    enum KeyAction: Equatable {
        case type(Int) // 0-based prompt index
        case close
        case closeAndPassThrough
        case passThrough
    }

    /// What a key press does while the list is open. ⌘ keys pass untouched so
    /// ⌘2 reaches the tab handler that toggles the list.
    static func keyAction(characters: String?, modifiers: NSEvent.ModifierFlags, promptCount: Int) -> KeyAction {
        let flags = modifiers.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) { return .passThrough }
        if characters == "\u{1b}" { return .close }
        if flags.isDisjoint(with: [.shift, .option, .control]),
           let characters, characters.count == 1,
           let digit = characters.first?.wholeNumberValue,
           digit >= 1, digit <= promptCount
        {
            return .type(digit - 1)
        }
        return .closeAndPassThrough
    }
}
