// ABOUTME: The user's saved prompts for the Coding Agent, typed in from a numbered list.
// ABOUTME: Named prompts stored as JSON; also maps key presses while the list is open.

import AppKit

/// One saved prompt. `name` is optional; the list shows it instead of the text when set.
struct AgentPrompt: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var text: String

    /// What the list shows: the trimmed name, else the text on one line.
    var label: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : trimmed
    }
}

enum AgentPrompts {
    static let storageKey = "factoryfloor.agentPrompts"
    static let maxCount = 9
    /// userInfo key on `.focusAgent` marking a press of ⌘↩ (only that may toggle the list).
    static let fromKeyUserInfoKey = "fromKey"

    // A stored `let` so the default ids stay the same for the whole process.
    static let defaults: [AgentPrompt] = {
        let triage = "**Triage**: decide which findings are real and worth fixing (superpowers:receiving-code-review — verify, don't blindly comply).\n"
        return [
            ("triage → tell me", triage + "then tell me which you would fix"),
            ("triage → fix", triage + "then fix them"),
            ("triage → comments (es)", triage + "Then, tell me what inline comments you would make, in conventional comment way, in spanish"),
            ("edge cases?", "do you see any edge cases or things we might have missed with our QA before we make it ready for prod?"),
            ("commit and push", "commit and push"),
            ("mark ready", "mark the PR ready for review"),
            ("monitor deploy", "ok, we merged the prod PR to main, can you monitor it once it deploys?"),
        ].map { AgentPrompt(id: UUID(), name: $0.0, text: $0.1) }
    }()

    /// Empty or unreadable storage gives the defaults; anything else comes back as stored.
    static func decode(_ json: String) -> [AgentPrompt] {
        guard let data = json.data(using: .utf8),
              let prompts = try? JSONDecoder().decode([AgentPrompt].self, from: data)
        else { return defaults }
        return prompts
    }

    static func encode(_ prompts: [AgentPrompt]) -> String {
        guard let data = try? JSONEncoder().encode(prompts) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The prompts the list and number keys use: non-blank text, first `maxCount`.
    static func usable(_ prompts: [AgentPrompt]) -> [AgentPrompt] {
        Array(prompts.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.prefix(maxCount))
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
