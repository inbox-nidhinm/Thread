import SwiftUI
import AppKit
import Theme

// Thread's own tooltip, Twine's (the user, 23 December 2026; "Thread /
// Tooltip, small" in Thread DS). A dark box with a small pointer towards the
// control, saying what the control is in one or two words, half a second after
// the pointer comes onto it, and at once when the pointer comes from a control
// whose tooltip was showing. Every tooltip in the app is this one:
// `.tip("Rename")`, never `.help`, and a number field shows its name through
// its drag surface (`ScrubView`).

extension View {
    /// What a control is, in one or two words, with its shortcut after it
    /// where it has one. Never an explanation, and none at all on a control
    /// with its name beside it (`docs/decisions/app.md`).
    func tip(_ text: String) -> some View { modifier(Tip(text: text)) }
}

extension EnvironmentValues {
    /// The tooltip of the nearest `.tip` above, which a number field inside
    /// takes as its name when it has none of its own: its drag surface lies
    /// over it and shows the tooltip itself.
    @Entry var tipName: String = ""
}

private struct Tip: ViewModifier {
    let text: String
    /// Whose tooltip it is, and the view that says where it is. The view is
    /// only there while the pointer is on the control, so a list of
    /// thousands of rows makes none.
    @State private var owner = TipOwner()
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background { if hovering && !text.isEmpty { TipAnchor(owner: owner, text: text) } }
            .onHover { over in
                hovering = over
                if !over { Tips.shared.leave(owner) }
            }
            .onDisappear { Tips.shared.leave(owner) }
            .environment(\.tipName, text)
            .accessibilityHint(Text(text))
    }
}

/// Stands for one control in `Tips`.
final class TipOwner {}

/// A view as large as the control, behind it: where the tooltip points.
/// It comes with the pointer and tells `Tips` once it is in the window.
private struct TipAnchor: NSViewRepresentable {
    let owner: TipOwner
    let text: String

    func makeNSView(context: Context) -> TipAnchorView { TipAnchorView() }

    func updateNSView(_ view: TipAnchorView, context: Context) {
        view.owner = owner
        view.text = text
        view.tell()
    }

    static func dismantleNSView(_ view: TipAnchorView, coordinator: ()) {
        if let owner = view.owner { Tips.shared.leave(owner) }
    }
}

final class TipAnchorView: NSView {
    var owner: TipOwner?
    var text = ""

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tell()
    }

    func tell() {
        guard let owner, window != nil, !text.isEmpty else { return }
        Tips.shared.enter(owner, view: self, text: text)
    }
}

/// The one tooltip on screen: who the pointer is on, its wait, and
/// the small window the tooltip is drawn in.
@MainActor
final class Tips {
    static let shared = Tips()

    private struct Entry {
        weak var view: NSView?
        var text: String
        /// The part of the view the pointer points at, in the view's own
        /// coordinates: a field's identifier square. Nil is the whole view.
        var target: NSRect?
        /// A field: its tooltip starts where the field does when it is too
        /// long to sit centred on the square.
        var isField: Bool
        var order: Int
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var count = 0
    /// Whose tooltip is waiting or showing.
    private var current: ObjectIdentifier?
    /// The control whose tooltip a press, a key or a scroll put away: it
    /// stays away until the pointer has left the control and come back.
    private var spent: ObjectIdentifier?
    /// Until when the next tooltip shows at once: one was showing as the
    /// pointer left its control, and the pointer is on its way to another.
    private var carriesUntil: Date?
    private var wait: DispatchWorkItem?
    private var panel: NSPanel?
    private var host: NSHostingView<TipBubble>?
    private var monitor: Any?

    private init() {
        let center = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let source = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated { self?.clear(unlessFrom: source) }
            }
        }
    }

    /// The pointer is on a control. A field outranks whatever it sits in,
    /// and otherwise the last one come onto wins.
    func enter(_ owner: AnyObject, view: NSView, text: String, target: NSRect? = nil, isField: Bool = false) {
        let id = ObjectIdentifier(owner)
        if var known = entries[id] {
            // Still on it: only its words or its place may have changed.
            guard known.text != text || known.view !== view || known.target != target else { return }
            known.text = text
            known.view = view
            known.target = target
            entries[id] = known
            if current == id { settle(restart: true) }
            return
        }
        count += 1
        entries[id] = Entry(view: view, text: text, target: target, isField: isField, order: count)
        watch()
        settle()
    }

    func leave(_ owner: AnyObject) {
        let id = ObjectIdentifier(owner)
        guard entries.removeValue(forKey: id) != nil else { return }
        if spent == id { spent = nil }
        settle()
    }

    /// A press, a key or a scroll: the tooltip goes, and does not come back
    /// for this control until the pointer has left it.
    func dismiss() {
        guard let current else { return }
        spent = current
        carriesUntil = nil
        wait?.cancel()
        hide()
    }

    /// The app or a window stepped back. The tooltip's own window is never
    /// key, so its coming and going is not a reason to put it away.
    private func clear(unlessFrom source: ObjectIdentifier?) {
        if let panel, source == ObjectIdentifier(panel) { return }
        entries = [:]
        current = nil
        spent = nil
        carriesUntil = nil
        wait?.cancel()
        hide()
        unwatch()
    }

    /// Picks whose tooltip it is now and, when that changed, starts its wait.
    /// Once a tooltip has shown, the next control's shows at once, as long as
    /// the pointer reaches it within `Theme.tipCarry` of leaving the last.
    private func settle(restart: Bool = false) {
        entries = entries.filter { $0.value.view?.window != nil }
        let top = entries.max { a, b in
            (a.value.isField ? 1 : 0, a.value.order) < (b.value.isField ? 1 : 0, b.value.order)
        }?.key
        if entries.isEmpty { unwatch() }
        guard top != current || restart else { return }
        current = top
        wait?.cancel()
        if panel?.isVisible == true { carriesUntil = Date().addingTimeInterval(Theme.tipCarry) }
        hide()
        guard let top, top != spent else { return }
        let carried = carriesUntil.map { $0 > Date() } ?? false
        let work = DispatchWorkItem { [weak self] in self?.show(top, atOnce: carried) }
        wait = work
        // Never from inside the update that brought the pointer's news.
        DispatchQueue.main.asyncAfter(deadline: .now() + (carried ? 0 : Theme.tipDelay), execute: work)
    }

    private func show(_ id: ObjectIdentifier, atOnce: Bool = false) {
        guard current == id, let entry = entries[id], let view = entry.view, let window = view.window,
              NSApp.isActive || Tips.showsWithoutPointer else { return }
        // Where the control is on screen, and the part the pointer points at.
        let control = window.convertToScreen(view.convert(view.bounds, to: nil))
        let aim = window.convertToScreen(view.convert(entry.target ?? view.bounds, to: nil))
        // A missed leave: the pointer is no longer on the control.
        guard control.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation) || Tips.showsWithoutPointer else {
            entries[id] = nil
            return settle()
        }
        let (panel, host) = surface()
        panel.appearance = window.effectiveAppearance
        panel.hidesOnDeactivate = !Tips.showsWithoutPointer
        host.rootView = TipBubble(text: entry.text, pointerX: 0, above: false)
        let size = host.fittingSize

        // Inside the window it belongs to, and on the screen.
        var bounds = window.frame
        if let screen = window.screen?.visibleFrame { bounds = bounds.intersection(screen) }
        bounds = bounds.insetBy(dx: Theme.tipMargin, dy: Theme.tipMargin)

        var x = aim.midX - size.width / 2
        // A field's long name starts where the field does, so it stays in
        // its panel; a short one sits centred on the identifier's square.
        if entry.isField, entry.target != nil, control.minX - x > Theme.tipReach { x = control.minX }
        x = max(bounds.minX, min(x, bounds.maxX - size.width))
        let reach = Theme.radiusTip + Theme.tipPointerWidth / 2
        let pointerX = max(reach, min(aim.midX - x, size.width - reach))

        // Below the control, or above it when there is no room below.
        var y = control.minY - Theme.tipGap - size.height
        let above = y < bounds.minY
        if above { y = control.maxY + Theme.tipGap }

        host.rootView = TipBubble(text: entry.text, pointerX: pointerX, above: above)
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height), display: true)
        // One carried over from another control is there at once, unfaded.
        panel.alphaValue = atOnce ? 1 : 0
        panel.orderFront(nil)
        guard !atOnce else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Theme.tipFade
            panel.animator().alphaValue = 1
        }
    }

    private func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
    }

    /// The tooltip's window: no frame, no shadow, never key, and blind to
    /// the pointer, so it takes no click and no hover from what is under it.
    private func surface() -> (NSPanel, NSHostingView<TipBubble>) {
        if let panel, let host { return (panel, host) }
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: TipBubble(text: "", pointerX: 0, above: false))
        panel.contentView = host
        self.panel = panel
        self.host = host
        return (panel, host)
    }

    /// While the pointer is on a control with a tooltip, a press, a key or
    /// a scroll puts the tooltip away.
    private func watch() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            self?.dismiss()
            return event
        }
    }

    private func unwatch() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// The test copy shows a tooltip with no pointer on the control, and
    /// while it is not the app in front.
    static var showsWithoutPointer = false
    /// The tooltip's window, for the test copy to look at.
    var shownPanel: NSPanel? { panel?.isVisible == true ? panel : nil }
}

/// The tooltip itself: the words in the label's size on `surfaceTooltip`,
/// with a pointer in its top edge (or its bottom one, above a control) and
/// a hairline round body and pointer as one shape.
struct TipBubble: View {
    let text: String
    /// The pointer's middle, from the tooltip's start.
    let pointerX: CGFloat
    /// The tooltip sits above its control, the pointer in its bottom edge.
    let above: Bool

    var body: some View {
        Text(text)
            .font(ThemeFont.label)
            .foregroundStyle(Theme.inkOnAccent)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Theme.space8)
            .padding(.vertical, Theme.space5)
            .padding(above ? .bottom : .top, Theme.tipPointerHeight)
            .background(TipShape(pointerX: pointerX, above: above).fill(Theme.surfaceTooltip))
            .overlay(TipShape(pointerX: pointerX, above: above, inset: Theme.hairline / 2)
                .stroke(Theme.borderHairline, lineWidth: Theme.hairline))
    }
}

/// A rounded box with a small pointer in one edge, its tip rounded, as one
/// outline. `inset` draws it that much inside, for a line kept within it.
nonisolated struct TipShape: Shape {
    var pointerX: CGFloat
    var above: Bool
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let high = Theme.tipPointerHeight
        let half = Theme.tipPointerWidth / 2
        let r = Theme.radiusTip - inset
        // Drawn with the pointer in the top edge, then turned over.
        let box = CGRect(x: rect.minX + inset, y: rect.minY + high + inset,
                         width: rect.width - inset * 2, height: rect.height - high - inset * 2)
        let tip = rect.minY + inset
        // The pointer's sides meet the edge a little inside its full width,
        // and its tip is a small curve, not a point.
        let foot = half - 0.8
        let round = high / 5
        var path = Path()
        path.move(to: CGPoint(x: box.minX + r, y: box.minY))
        path.addLine(to: CGPoint(x: pointerX - foot, y: box.minY))
        path.addLine(to: CGPoint(x: pointerX - round, y: tip + round))
        path.addCurve(to: CGPoint(x: pointerX + round, y: tip + round),
                      control1: CGPoint(x: pointerX - round * 0.4, y: tip + round * 0.3),
                      control2: CGPoint(x: pointerX + round * 0.4, y: tip + round * 0.3))
        path.addLine(to: CGPoint(x: pointerX + foot, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX - r, y: box.minY))
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.minY + r), radius: r)
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - r))
        path.addArc(tangent1End: CGPoint(x: box.maxX, y: box.maxY), tangent2End: CGPoint(x: box.maxX - r, y: box.maxY), radius: r)
        path.addLine(to: CGPoint(x: box.minX + r, y: box.maxY))
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.maxY), tangent2End: CGPoint(x: box.minX, y: box.maxY - r), radius: r)
        path.addLine(to: CGPoint(x: box.minX, y: box.minY + r))
        path.addArc(tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: box.minX + r, y: box.minY), radius: r)
        path.closeSubpath()
        guard above else { return path }
        return path.applying(CGAffineTransform(translationX: 0, y: rect.minY + rect.maxY).scaledBy(x: 1, y: -1))
    }
}
