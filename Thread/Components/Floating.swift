import SwiftUI
import AppKit
import Theme

extension View {
    /// The card every pop-up, menu and dialog is drawn on: elevated, with a
    /// half-point hairline and a soft shadow. Each one floats over the
    /// canvas, so each needs its own edge: a border alone reads as a seam and a
    /// shadow alone as a smudge. A card lying flat on a page, as Settings'
    /// are, takes no shadow.
    func floatingPanel(corner: CGFloat = Theme.radiusPanel, shadow: Bool = true, fill: Color = Theme.surfaceElevated) -> some View {
        // The cursor area sits behind the fill, where it can never take a click.
        // It is there to claim the app's arrow back from a canvas underneath.
        background(CursorArea())
            // Grained inside the background rather than over the finished card,
            // so the texture stays under the labels and glyphs.
            .background(RoundedRectangle(cornerRadius: corner)
                .fill(fill)
                .grained()
                .clipShape(RoundedRectangle(cornerRadius: corner)))
            .overlay(RoundedRectangle(cornerRadius: corner)
                .strokeBorder(Theme.borderHairline, lineWidth: Theme.hairline))
            .clipShape(RoundedRectangle(cornerRadius: corner))
            .shadow(color: shadow ? Theme.shadow : .clear, radius: shadow ? Theme.shadowNearRadius : 0, y: shadow ? Theme.shadowNearY : 0)
            .shadow(color: shadow ? Theme.shadow : .clear, radius: shadow ? Theme.shadowRadius : 0, y: shadow ? Theme.shadowY : 0)
    }
}

extension View {
    /// A panel that meets its neighbours edge to edge (8 December 2026):
    /// the sunken ground with no corners, border or shadow of its own, and
    /// a hairline along the one `edge` where it meets the canvas.
    func flushPanel(edge: Edge) -> some View {
        background(CursorArea())
            .background(Theme.surfaceSunken.grained())
            .overlay(alignment: Alignment(edge)) {
                Rectangle().fill(Theme.borderHairline)
                    .frame(width: edge == .leading || edge == .trailing ? Theme.hairline : nil,
                           height: edge == .top || edge == .bottom ? Theme.hairline : nil)
                    .allowsHitTesting(false)
            }
            .clipped()
    }
}

private extension Alignment {
    init(_ edge: Edge) {
        switch edge {
        case .top: self = .top
        case .bottom: self = .bottom
        case .leading: self = .leading
        case .trailing: self = .trailing
        }
    }
}

/// Gives the area it covers the app's arrow (or another pointer).
///
/// A canvas that fills the window sets its tool's cursor over its whole
/// bounds, including the parts covered by floating panels. AppKit resolves
/// cursor rects per view and the topmost wins, so a panel that carries one of
/// these takes the arrow back without the canvas knowing where panels are.
struct CursorArea: NSViewRepresentable {
    var cursor: NSCursor = Cursors.arrow

    func makeNSView(context: Context) -> Area {
        let view = Area()
        view.cursor = cursor
        return view
    }

    func updateNSView(_ view: Area, context: Context) {
        if view.cursor !== cursor {
            view.cursor = cursor
            view.window?.invalidateCursorRects(for: view)
        }
    }

    final class Area: NSView {
        var cursor: NSCursor = Cursors.arrow

        override func resetCursorRects() {
            discardCursorRects()
            addCursorRect(bounds, cursor: cursor)
        }

        /// Never takes a click from the controls it sits behind.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// A titled card raised by a control, built from the panel's own parts rather
/// than `NSPopover`, which always draws an arrow and a light backing.
struct PopupCard<Accessory: View, Content: View>: View {
    let title: String
    var width: CGFloat = Theme.panelWidth
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    var body: some View {
        CardChrome(width: width, header: {
            Text(title)
                .font(ThemeFont.labelStrong)
                .foregroundStyle(Theme.inkPrimary)
            Spacer(minLength: 0)
            accessory()
        }, content: content)
    }
}

/// A raised card's parts: a header row over a ruled line, then its content,
/// on a floating panel in the panels' own ground, as Twine's, so a card
/// raised from the inspector reads as a piece of it. `PopupCard` puts a title in the header; a card with
/// pages puts `CardTab`s there instead, as Figma's type settings do.
struct CardChrome<Header: View, Content: View>: View {
    var width: CGFloat = Theme.panelWidth
    /// From the card's edge to the header's first thing. Tabs sit further
    /// out, so their words line up with the content under them.
    var headerInset: CGFloat = Theme.panelPad
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: () -> Content

    /// The window's menus, which put a pop-up away. Absent where a card is
    /// shown some other way, which then has no close button.
    @Environment(MenuHost.self) private var menus: MenuHost?

    var body: some View {
        VStack(spacing: 0) {
            // The re-DS pop-up: its title, and a close button at its end.
            HStack(spacing: Theme.space6) {
                header()
                if let menus {
                    IconButton(icon: .close, help: "Close (Esc)") { menus.dismiss() }
                }
            }
                .padding(.leading, headerInset)
                .padding(.trailing, menus == nil ? Theme.panelPad : Theme.popupCloseInset)
                .frame(height: Theme.cardHeader)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }

            VStack(alignment: .leading, spacing: Theme.popupGap) { content() }
                .padding([.top, .horizontal], Theme.panelPad)
                .padding(.bottom, Theme.popupFoot)
        }
        .frame(width: width)
        .floatingPanel(fill: Theme.surfaceSunken)
    }
}

/// One page's name in a card's header: a small button, the current one on
/// the strong highlight (the re-DS page's rule). Not a segmented switch.
struct CardTab: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    @State private var hovering = false

    /// How far a tab's ground reaches past its words.
    static let pad = Theme.space8

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(isOn ? ThemeFont.labelStrong : ThemeFont.label)
                .foregroundStyle(isOn || hovering ? Theme.inkPrimary : Theme.inkSecondary)
                .padding(.horizontal, Self.pad)
                .frame(height: Theme.control)
                .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                    .fill(isOn ? Theme.fillHighlightStrong : hovering ? Theme.fillHighlight : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension PopupCard where Accessory == EmptyView {
    init(title: String, width: CGFloat = Theme.panelWidth, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, width: width, accessory: { EmptyView() }, content: content)
    }
}

/// A row in the list down the left of a reading card (Version History's
/// builds, Keyboard Shortcuts' groups), as Home's sidebar rows are: 32
/// high and 8 round, the chosen one heavier on the soft highlight, with an
/// optional number in a pill before its name, every pill one width so the
/// names line up (the user's request, 12 December 2026).
struct SheetSidebarRow: View {
    let title: String
    var number: String? = nil
    let isOn: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.space8) {
                if let number {
                    Text(number)
                        .font(ThemeFont.caption)
                        .monospacedDigit()
                        .foregroundStyle(isOn ? Theme.inkPrimary : Theme.inkSecondary)
                        .frame(width: Theme.readingNumberPill, height: Theme.readingNumberPillHeight)
                        .background(Capsule().fill(Theme.fillHighlightStrong))
                }
                Text(title)
                    .font(isOn ? ThemeFont.labelMedium : ThemeFont.label)
                    .foregroundStyle(isOn ? Theme.inkPrimary : Theme.inkSecondaryStrong)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.homeRowPad)
            .frame(height: Theme.listRow)
            .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
                .fill(isOn || hovering ? Theme.fillHighlight : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A card over the dimmed window with its pages listed down the left and the
/// chosen one beside them, as Twine's Keyboard Shortcuts and Version History
/// are. The arrow keys go through the pages; Escape, the close button or a
/// click outside puts it away.
struct SidebarSheet<Content: View>: View {
    let title: String
    let pages: [String]
    let shown: String
    let sidebar: CGFloat
    let column: CGFloat
    let height: CGFloat
    /// Round the page; none for one that scrolls, which pads itself.
    var inset: CGFloat = Theme.dialogPad
    let show: (String) -> Void
    let dismiss: () -> Void
    @ViewBuilder var content: () -> Content

    /// Held while the card is up, so the arrow keys reach it.
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            Button(action: dismiss) { Theme.badge.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack {
                    Text(title)
                        .font(ThemeFont.labelStrong)
                        .foregroundStyle(Theme.inkPrimary)
                    Spacer(minLength: 0)
                    IconButton(icon: .close, help: "Close (Esc)", action: dismiss)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.leading, Theme.dialogPad)
                .padding(.trailing, Theme.sheetCloseInset)
                .frame(height: Theme.sheetHeader)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }
                HStack(spacing: 0) {
                    VStack(spacing: Theme.homeSidebarGap) {
                        ForEach(pages, id: \.self) { page in
                            SheetSidebarRow(title: page, isOn: page == shown) { show(page) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Theme.homeSidebarInset)
                    .frame(width: sidebar)
                    Rectangle().fill(Theme.borderHairline).frame(width: Theme.hairline)
                    content()
                        .padding(inset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .frame(width: sidebar + column, height: height)
            .floatingPanel(corner: Theme.radiusDialog)
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onAppear { focused = true }
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                guard let i = pages.firstIndex(of: shown) else { return .ignored }
                show(pages[min(max(i + (press.key == .upArrow ? -1 : 1), 0), pages.count - 1)])
                return .handled
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// Places the window's traffic lights where any other control in the left
/// panel sits: the panel's inset plus its content padding, from the corner.
///
/// AppKit lays the buttons out again whenever the title bar changes: on
/// resize, on becoming key, and in a document window every time the title or
/// the edited state changes. So `keepPlaced` watches the buttons' frames and
/// puts them back. It does that a turn later rather than from inside AppKit's
/// own layout, once per burst of changes, and gives up after a few tries that
/// do not stick. Moving them synchronously from the notification recursed until
/// the app crashed, and an empty toolbar that let AppKit place them instead
/// broke hit testing in the inspector.
enum TrafficLights {
    /// From the window's left edge: the tab bar keeps their room
    /// (`Theme.tabBarLead`). Down from the top they are centred in it.
    static let inset = Theme.trafficLightsInset

    private static var pending: Set<ObjectIdentifier> = []
    private static var misses: [ObjectIdentifier: Int] = [:]

    static func keepPlaced(in window: NSWindow) {
        for button in buttons(of: window) {
            button.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: button,
                                                   queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    if let window { schedule(window) }
                }
            }
        }
        schedule(window)
    }

    private static func buttons(of window: NSWindow) -> [NSButton] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
    }

    private static func schedule(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard !pending.contains(key), misses[key, default: 0] < 3 else { return }
        pending.insert(key)
        DispatchQueue.main.async { [weak window] in
            pending.remove(key)
            guard let window else { return }
            if place(in: window) { misses[key] = 0 } else { misses[key, default: 0] += 1 }
        }
    }

    /// Resets the give-up count, for events after which placing should work
    /// again, such as the window coming on screen.
    static func retry(in window: NSWindow) {
        misses[ObjectIdentifier(window)] = 0
        schedule(window)
    }

    /// Returns true if the buttons are where they belong afterwards.
    @discardableResult
    private static func place(in window: NSWindow) -> Bool {
        let buttons = buttons(of: window)
        let top = ((Theme.tabBarHeight - (buttons.first?.frame.height ?? 0)) / 2).rounded()
        guard let close = buttons.first, let bar = close.superview, bar.frame.height > top else { return false }
        // The title bar view is not flipped, so further down is a smaller y.
        let wantedMaxY = bar.frame.height - top
        let dy = wantedMaxY - close.frame.maxY
        let dx = inset - close.frame.minX
        if abs(dx) <= 0.5 && abs(dy) <= 0.5 { return true }
        for button in buttons {
            button.setFrameOrigin(CGPoint(x: button.frame.minX + dx, y: button.frame.minY + dy))
        }
        return abs(close.frame.minX - inset) <= 0.5 && abs(close.frame.maxY - wantedMaxY) <= 0.5
    }
}

/// A window with no visible title bar: the content runs to the top edge and
/// the traffic lights float over it.
///
/// A click anywhere that is not the text field being edited ends the edit, the
/// way clicking away from a field does in Figma. AppKit's default keeps a
/// field focused through clicks on anything that cannot itself take focus,
/// which in a window of buttons and a canvas is almost everything.
final class ChromelessWindow: NSWindow {
    /// What gets the keyboard when nothing else wants it: the canvas, in a
    /// project window, so tool letters and the delete key work after a click
    /// on a panel button.
    weak var preferredResponder: NSResponder?

    /// The smallest the window may be, which nothing can lower: SwiftUI's
    /// hosting views set the window's smallest to zero whenever their
    /// content goes in, sizing options or not (5 October 2026, when windows
    /// could be dragged to half the width), so every setter keeps to this.
    var sizeFloor = NSSize.zero {
        didSet {
            minSize = minSize
            contentMinSize = contentMinSize
        }
    }

    override var minSize: NSSize {
        get { super.minSize }
        set { super.minSize = NSSize(width: max(newValue.width, sizeFloor.width), height: max(newValue.height, sizeFloor.height)) }
    }

    override var contentMinSize: NSSize {
        get { super.contentMinSize }
        set {
            super.contentMinSize = NSSize(width: max(newValue.width, sizeFloor.width), height: max(newValue.height, sizeFloor.height))
        }
    }

    /// Whether a drag that undoes as one step is open in the project
    /// showing. Set by the canvas, which knows the project.
    var isDragOpen: () -> Bool = { false }
    /// Closes such a drag's undo step. Called on every press: a press
    /// cannot begin while a drag is held, so a step still open then belongs
    /// to a drag whose mouse-up never came.
    var closeStaleDrag: () -> Void = {}

    /// While a drag is held, keys wait: Delete, Return or Undo in the
    /// middle of a drag would run a command inside its undo step, and the
    /// steps would then undo out of order. Escape passes, as it cancels the
    /// drag. The mouse is asked, not remembered, so a drag that never ended
    /// cannot leave the keyboard dead.
    private var holdsDrag: Bool { NSEvent.pressedMouseButtons & 1 != 0 && isDragOpen() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if holdsDrag, event.keyCode != 53 { return true }
        if tabKeys(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    /// The tab bar's keys (Command-1 to Command-9, Control-Tab), asked
    /// before anything in the window, a text field included. Set by the
    /// window's controller.
    var tabKeys: (NSEvent) -> Bool = { _ in false }

    /// The menus and cards of whatever the window is showing (the editor or
    /// the home screen), set by its controller.
    weak var menus: MenuHost?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { closeStaleDrag() }
        if event.type == .keyDown, event.keyCode != 53, holdsDrag { return }
        // An open card closes on a press outside it, which then carries on;
        // an open menu takes every key.
        if event.type == .leftMouseDown || event.type == .rightMouseDown, let menus, let content = contentView {
            let p = content.convert(event.locationInWindow, from: nil)
            menus.pressed(at: CGPoint(x: p.x, y: content.isFlipped ? p.y : content.bounds.height - p.y),
                          onCanvas: isOverCanvas(event.locationInWindow))
        }
        if event.type == .keyDown, let menus, menus.key(event) { return }
        // Control-Tab may come as a plain key rather than a key equivalent;
        // a text field would take it to move between fields.
        if event.type == .keyDown, event.keyCode == 48, event.modifierFlags.contains(.control), tabKeys(event) { return }
        if event.type == .leftMouseDown || event.type == .rightMouseDown,
           let fieldEditor = firstResponder as? NSText,
           let field = fieldEditor.delegate as? NSView {
            let hit = viewUnder(event.locationInWindow)
            if hit.map({ !$0.isDescendant(of: field) }) ?? true {
                // Resigning commits the field, the same as pressing Return.
                makeFirstResponder(preferredResponder)
            }
        }
        super.sendEvent(event)
    }

    /// Whether a press at a point in window coordinates lands on the canvas
    /// or on something drawn inside it.
    private func isOverCanvas(_ locationInWindow: NSPoint) -> Bool {
        var view = viewUnder(locationInWindow)
        while let v = view {
            if v is TimelineNSView { return true }
            view = v.superview
        }
        return false
    }

    /// The frontmost view at a point in window coordinates, as a click there
    /// would find it. `hitTest` takes its point in the view's superview's
    /// coordinates: for the content view that is the window's frame view,
    /// which runs upward, whereas the content view itself runs downward.
    /// Converting into the content view instead mirrors the point top to
    /// bottom, which once made hover fail over the top of the canvas.
    func viewUnder(_ locationInWindow: NSPoint) -> NSView? {
        guard let content = contentView else { return nil }
        return content.hitTest(content.superview?.convert(locationInWindow, from: nil) ?? locationInWindow)
    }

    /// Nothing is focused when a window opens. Left alone, AppKit hands the
    /// keyboard to the first text field it finds, and typing then goes into
    /// the composition's width.
    func clearInitialFocus() {
        DispatchQueue.main.async { [weak self] in self?.makeFirstResponder(self?.preferredResponder) }
    }
}

func makeChromelessWindow(size: NSSize, minSize: NSSize) -> ChromelessWindow {
    let window = ChromelessWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.backgroundColor = NSColor(Theme.surfaceGround)
    window.sizeFloor = minSize
    window.isRestorable = false
    window.center()
    TrafficLights.keepPlaced(in: window)
    return window
}
