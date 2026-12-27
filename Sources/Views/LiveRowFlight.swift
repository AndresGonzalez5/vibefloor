// ABOUTME: Flies the new-workstream sheet's card to the sidebar row it becomes.
// ABOUTME: Draws in a click-through window of its own, so the sheet and the list stay ordinary.

import AppKit
import SwiftUI

// MARK: - Where things are on screen

/// Remembers the view it sits behind, to read its frame on screen at any time.
@MainActor
final class ScreenProbe {
    fileprivate(set) weak var view: NSView?

    var frame: NSRect? {
        guard let view, let window = view.window else { return nil }
        return window.convertToScreen(view.convert(view.bounds, to: nil))
    }

    /// The frame, if nearly all of it is scrolled into view.
    var visibleFrame: NSRect? {
        guard let view, !view.isHiddenOrHasHiddenAncestor, view.bounds.height > 0,
              view.visibleRect.height >= view.bounds.height * 0.9
        else { return nil }
        return frame
    }
}

/// Put in a view's background to have `probe` follow it.
struct ScreenProbeView: NSViewRepresentable {
    let probe: ScreenProbe

    func makeNSView(context _: Context) -> PassthroughView {
        PassthroughView(probe: probe)
    }

    func updateNSView(_ view: PassthroughView, context _: Context) {
        view.probe = probe
    }

    /// Reports itself once it is in a window: SwiftUI may make one that it
    /// throws away without ever showing it.
    final class PassthroughView: NSView {
        fileprivate var probe: ScreenProbe {
            didSet { report() }
        }

        init(probe: ScreenProbe) {
            self.probe = probe
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        private func report() {
            if window != nil { probe.view = self }
        }

        override func hitTest(_: NSPoint) -> NSView? {
            nil
        }
    }
}

// MARK: - What the card looks like on the way

/// Where the card and what's on it are, from the top left of the flight's window.
struct LiveRowLayout: Equatable {
    var card: CGRect
    var portrait: CGRect
    /// The title and branch, centered vertically.
    var text: CGRect
    var textScale: CGFloat
    var cornerRadius: CGFloat

    private static let rowPortraitSize: CGFloat = 38
    private static let rowSpacing: CGFloat = 6

    /// Sheets are much rounder from macOS 26 on.
    private static var sheetCornerRadius: CGFloat {
        if #available(macOS 26, *) { 26 } else { 10 }
    }

    /// The layout of the sheet, from its frame and its portrait's.
    static func sheet(card: CGRect, portrait: CGRect) -> LiveRowLayout {
        let textX = portrait.maxX + 26
        return LiveRowLayout(
            card: card,
            portrait: portrait,
            text: CGRect(x: textX, y: portrait.minY, width: card.maxX - textX - 18, height: portrait.height),
            textScale: 14.0 / 11.0,
            cornerRadius: sheetCornerRadius
        )
    }

    /// The layout of a sidebar row, matching `WorkstreamRow`.
    static func row(_ frame: CGRect) -> LiveRowLayout {
        let textX = frame.minX + rowPortraitSize + rowSpacing
        return LiveRowLayout(
            card: frame.insetBy(dx: -6, dy: -3),
            portrait: CGRect(
                x: frame.minX,
                y: frame.midY - rowPortraitSize / 2,
                width: rowPortraitSize,
                height: rowPortraitSize
            ),
            text: CGRect(x: textX, y: frame.minY, width: max(frame.maxX - textX, 0), height: frame.height),
            textScale: 1,
            cornerRadius: 6
        )
    }

    func interpolated(to end: LiveRowLayout, by amount: CGFloat) -> LiveRowLayout {
        func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
            from + (to - from) * amount
        }
        func mix(_ from: CGRect, _ to: CGRect) -> CGRect {
            CGRect(
                x: mix(from.minX, to.minX),
                y: mix(from.minY, to.minY),
                width: mix(from.width, to.width),
                height: mix(from.height, to.height)
            )
        }
        return LiveRowLayout(
            card: mix(card, end.card),
            portrait: mix(portrait, end.portrait),
            text: mix(text, end.text),
            textScale: mix(textScale, end.textScale),
            cornerRadius: mix(cornerRadius, end.cornerRadius)
        )
    }
}

/// How far the flight is. Counts the time actually drawn, so a busy main thread
/// slows it down rather than making it jump.
struct LiveRowClock {
    /// How long the sheet's controls take to fade off the card before it leaves.
    static let liftOff: TimeInterval = 0.1
    static let flight: TimeInterval = 0.4
    /// How long to wait for the row to show up before giving up on it.
    static let patience: TimeInterval = 0.6
    static let giveUp: TimeInterval = 0.16
    private static let longestStep: TimeInterval = 1.0 / 30

    private(set) var waited: TimeInterval = 0
    private(set) var flown: TimeInterval = 0
    private(set) var fadedOut: TimeInterval = 0

    mutating func advance(by elapsed: TimeInterval, rowIsVisible: Bool) {
        if fadedOut > 0 {
            fadedOut += min(elapsed, Self.longestStep)
        } else if flown > 0 || (rowIsVisible && waited >= Self.liftOff) {
            flown += min(elapsed, Self.longestStep)
        } else {
            waited += min(elapsed, Self.longestStep)
            if waited >= Self.patience { fadedOut = .ulpOfOne }
        }
    }

    /// 1 on the sheet, 0 once the card is ready to leave.
    var controlsOpacity: Double {
        1 - min(waited / Self.liftOff, 1)
    }

    /// Quick away from the sheet, slow into the row.
    var progress: Double {
        UnitCurve.bezier(
            startControlPoint: UnitPoint(x: 0.3, y: 0.7),
            endControlPoint: UnitPoint(x: 0.2, y: 1)
        ).value(at: min(flown / Self.flight, 1))
    }

    /// The row takes over while the card is all but there.
    var showsRow: Bool {
        flown >= Self.flight * 0.7 || fadedOut > 0
    }

    var cardOpacity: Double {
        if fadedOut > 0 { return 1 - min(fadedOut / Self.giveUp, 1) }
        return 1 - max(min((flown / Self.flight - 0.7) / 0.3, 1), 0)
    }

    var isOver: Bool {
        flown >= Self.flight || fadedOut >= Self.giveUp
    }
}

// MARK: - The flight

@MainActor
final class LiveRowFlight: NSObject, ObservableObject {
    struct Passenger {
        let workstreamID: UUID
        let harness: CodingHarness
        let title: String
        let subtitle: String?
    }

    /// The workstream whose row stays blank while its card is on the way.
    @Published private(set) var hiddenRowID: UUID?
    /// The workstream whose row carries `rowProbe`.
    @Published private(set) var landingID: UUID?

    let cardProbe = ScreenProbe()
    let portraitProbe = ScreenProbe()
    let rowProbe = ScreenProbe()

    private var window: FlightWindow?
    private let scene = LiveRowScene()
    private var clock = LiveRowClock()
    private var start: LiveRowLayout?
    private var lastRow: NSRect?
    private var displayLink: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    private weak var hiddenSheet: NSWindow?
    private let reducesMotion: () -> Bool

    init(reducesMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.reducesMotion = reducesMotion
        super.init()
    }

    /// Takes the card off the sheet, which must still be open, and sends it to
    /// the row of `passenger` as soon as that shows up. Does nothing with Reduce
    /// Motion on, or without a sheet on screen: the row is then simply there.
    func launch(_ passenger: Passenger) {
        land()
        restoreSheet()
        guard !reducesMotion(),
              let sheet = cardProbe.view?.window, let parent = sheet.sheetParent, parent.isVisible,
              let card = cardProbe.frame, let portrait = portraitProbe.frame
        else { return }

        let window = FlightWindow(frame: parent.frame.union(card))
        let start = LiveRowLayout.sheet(card: window.fromScreen(card), portrait: window.fromScreen(portrait))
        scene.passenger = passenger
        scene.controls = sheet.contentView.flatMap { Self.picture(of: $0) }
        scene.controlsOpacity = 1
        scene.cardOpacity = 1
        scene.layout = start
        scene.rowTextWidth = nil

        let hosting = NSHostingView(rootView: LiveRowSceneView(scene: scene))
        hosting.sizingOptions = []
        window.contentView = hosting
        parent.addChildWindow(window, ordered: .above)
        window.order(.above, relativeTo: sheet.windowNumber)
        window.displayIfNeeded()

        // The card stands in for the sheet from here; the sheet still closes as usual.
        sheet.alphaValue = 0
        hiddenSheet = sheet
        self.window = window
        self.start = start
        clock = LiveRowClock()
        lastRow = nil
        lastFrame = nil
        rowProbe.view = nil
        landingID = passenger.workstreamID
        hiddenRowID = passenger.workstreamID

        let link = hosting.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link

        // Should the display stop calling, the row must not stay blank.
        let id = passenger.workstreamID
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak sheet] in
            guard let self else { return }
            if landingID == id { land() }
            if let sheet, hiddenSheet === sheet { restoreSheet() }
        }
    }

    /// Ends the flight at once if it is carrying this workstream.
    func cancel(workstreamID: UUID) {
        if landingID == workstreamID { land() }
    }

    /// Call when the sheet is gone or opens again: SwiftUI may use the same
    /// window for the next one.
    func restoreSheet() {
        hiddenSheet?.alphaValue = 1
        hiddenSheet = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let elapsed = lastFrame.map { link.timestamp - $0 } ?? 0
        lastFrame = link.timestamp
        advance(by: elapsed)
    }

    func advance(by elapsed: TimeInterval) {
        guard let window, let start else { return }
        // The list may still be scrolling to the row, so look every time.
        let row = rowProbe.visibleFrame
        if let row { lastRow = row }
        clock.advance(by: elapsed, rowIsVisible: row != nil)

        scene.controlsOpacity = clock.controlsOpacity
        scene.cardOpacity = clock.cardOpacity
        if let lastRow {
            let end = LiveRowLayout.row(window.fromScreen(lastRow))
            scene.rowTextWidth = end.text.width
            scene.layout = start.interpolated(to: end, by: clock.progress)
        }
        if clock.showsRow, hiddenRowID != nil {
            withAnimation(.easeOut(duration: 0.12)) { hiddenRowID = nil }
        }
        if clock.isOver { land() }
    }

    private func land() {
        displayLink?.invalidate()
        displayLink = nil
        if let window {
            window.parent?.removeChildWindow(window)
            window.orderOut(nil)
            window.contentView = nil
        }
        window = nil
        start = nil
        scene.controls = nil
        // One still closing would flash back; `restoreSheet` follows once it is gone.
        if hiddenSheet?.sheetParent == nil { restoreSheet() }
        if hiddenRowID != nil { hiddenRowID = nil }
        if landingID != nil { landingID = nil }
    }

    private static func picture(of view: NSView) -> NSImage? {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        return image
    }
}

/// Covers the main window without ever taking a click or the keyboard.
private final class FlightWindow: NSWindow {
    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        setAccessibilityElement(false)
    }

    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }

    /// Leaves the frame as it is: AppKit would push it off the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect {
        frameRect
    }

    func fromScreen(_ rect: NSRect) -> CGRect {
        CGRect(x: rect.minX - frame.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}

// MARK: - Drawing it

@MainActor
private final class LiveRowScene: ObservableObject {
    @Published var passenger: LiveRowFlight.Passenger?
    @Published var controls: NSImage?
    @Published var controlsOpacity = 1.0
    @Published var cardOpacity = 1.0
    @Published var layout: LiveRowLayout?
    /// The width the row gives its text, so lines break there as they will at the end.
    @Published var rowTextWidth: CGFloat?
}

private struct LiveRowSceneView: View {
    @ObservedObject var scene: LiveRowScene

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let layout = scene.layout, let passenger = scene.passenger {
                card(layout)
                LiveRowPortrait(harness: passenger.harness, size: layout.portrait.width)
                    .offset(x: layout.portrait.minX, y: layout.portrait.minY)
                text(passenger, in: layout)
                    .opacity(1 - scene.controlsOpacity)
            }
        }
        .opacity(scene.cardOpacity)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// What a sheet looks like over its window: from macOS 26 on it is grayer
    /// than `windowBackgroundColor` in light mode.
    private static let sheetColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .windowBackgroundColor : NSColor(white: 0.922, alpha: 1)
    })

    private func card(_ layout: LiveRowLayout) -> some View {
        RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                    .fill(Self.sheetColor)
                    .opacity(scene.controlsOpacity)
            }
            .overlay {
                RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12))
            }
            .shadow(color: .black.opacity(0.28), radius: 16, y: 8)
            .overlay {
                if let controls = scene.controls, scene.controlsOpacity > 0 {
                    Image(nsImage: controls)
                        .resizable()
                        .opacity(scene.controlsOpacity)
                }
            }
            .frame(width: layout.card.width, height: layout.card.height)
            .offset(x: layout.card.minX, y: layout.card.minY)
    }

    /// Set as the row sets it and scaled up, so the lines never reflow on the way.
    private func text(_ passenger: LiveRowFlight.Passenger, in layout: LiveRowLayout) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: passenger.title)
                .font(.system(size: 11))
                .lineLimit(2)
            if let subtitle = passenger.subtitle {
                Text(verbatim: subtitle)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(width: scene.rowTextWidth ?? layout.text.width / layout.textScale, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .scaleEffect(layout.textScale, anchor: .leading)
        .frame(height: layout.text.height)
        .offset(x: layout.text.minX, y: layout.text.minY)
    }
}
