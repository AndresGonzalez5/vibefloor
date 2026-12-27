// ABOUTME: Multi-line plain-text field for writing a prompt, backed by NSTextView.
// ABOUTME: Return submits, Shift+Return adds a line, Tab moves to the next field, Escape cancels.

import AppKit
import SwiftUI

struct PromptEditor: NSViewRepresentable {
    @Binding var text: String
    var font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    let accessibilityLabel: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = PromptTextView(frame: .zero)
        textView.delegate = context.coordinator
        textView.string = text
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = font
        textView.textContainerInset = NSSize(width: 4, height: 6)
        // The agent should get exactly what was typed or pasted.
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.setAccessibilityLabel(accessibilityLabel)

        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let textView = scrollView.documentView as? PromptTextView else { return }
        textView.onSubmit = onSubmit
        textView.onCancel = onCancel
        // Replacing the string would drop text an input method is still composing.
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}

/// Text view that takes the keyboard when it appears and hands Return, Tab and
/// Escape to the sheet around it.
final class PromptTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?

    private static let returnKeyCodes: Set<UInt16> = [36, 76]

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        // Next turn: the sheet picks its own first responder while it opens.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window?.makeFirstResponder(self)
            setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        }
    }

    override func keyDown(with event: NSEvent) {
        // While an input method is composing, Return belongs to it.
        guard Self.returnKeyCodes.contains(event.keyCode), !hasMarkedText() else {
            super.keyDown(with: event)
            return
        }
        switch event.modifierFlags.intersection([.shift, .control, .option, .command]) {
        case []:
            onSubmit?()
        case .shift:
            insertNewline(nil)
        default:
            super.keyDown(with: event)
        }
    }

    override func insertTab(_: Any?) {
        window?.selectNextKeyView(self)
    }

    override func insertBacktab(_: Any?) {
        window?.selectPreviousKeyView(self)
    }

    override func cancelOperation(_: Any?) {
        onCancel?()
    }
}
