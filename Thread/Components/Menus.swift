import SwiftUI
import AppKit
import Observation
import Theme

/// One line of the app's own menu.
struct MenuEntry: Identifiable {
    enum Kind {
        /// `icon` is drawn where a tick would go, for menus of things with
        /// icons of their own, such as the kinds of action.
        case item(title: String, icon: Icon?, checked: Bool, disabled: Bool, action: () -> Void)
        case separator
        /// A small label naming the group of items under it.
        case header(String)
        /// A row that opens more entries beside the menu: on hover, a click,
        /// the right arrow or Return.
        case submenu(title: String, icon: Icon?, entries: [MenuEntry])
    }

    let id = UUID()
    let kind: Kind
    /// An item's keys, shown at its end on one key cap, as the Keyboard
    /// Shortcuts card draws them.
    var shortcut: String? = nil
    /// What cannot easily be undone (Delete, Move to Trash): drawn in the
    /// danger ink, on the danger highlight under the pointer.
    var danger = false
    /// The choice in force, drawn as a selected row in place of a tick, for
    /// menus that pick one of a few things (the shape tools).
    var current = false

    static func item(_ title: String, icon: Icon? = nil, checked: Bool = false, disabled: Bool = false,
                     shortcut: String? = nil, danger: Bool = false, _ action: @escaping () -> Void) -> MenuEntry {
        MenuEntry(kind: .item(title: title, icon: icon, checked: checked, disabled: disabled, action: action),
                  shortcut: shortcut, danger: danger)
    }

    /// One of a few choices, the one in force lit as a selected row, its
    /// key on a cap at the row's end.
    static func choice(_ title: String, icon: Icon? = nil, key: String, current: Bool,
                       _ action: @escaping () -> Void) -> MenuEntry {
        MenuEntry(kind: .item(title: title, icon: icon, checked: false, disabled: false, action: action),
                  shortcut: key, current: current)
    }

    static let separator = MenuEntry(kind: .separator)

    static func header(_ title: String) -> MenuEntry { MenuEntry(kind: .header(title)) }

    static func submenu(_ title: String, icon: Icon? = nil, _ entries: [MenuEntry]) -> MenuEntry {
        MenuEntry(kind: .submenu(title: title, icon: icon, entries: entries))
    }

    /// The title of an entry that can be picked: an item that is not
    /// switched off, or a submenu with something in it.
    var pickableTitle: String? {
        switch kind {
        case .item(let title, _, _, false, _): title
        case .submenu(let title, _, let entries) where !entries.isEmpty: title
        default: nil
        }
    }
}

/// The menu that is up in a window, if any.
///
/// The app draws its own menus, from the same card as the panels, rather than
/// using `NSMenu`: a system menu brings its own corner, highlight and
/// material, in a window that draws all three itself. One host per window,
/// so opening a menu anywhere closes the one already up. A menu opened from
/// inside a card (the stroke settings' Trim menu) goes over the card and
/// leaves it up: closing the menu goes back to the card.
@MainActor
@Observable
final class MenuHost {
    private(set) var entries: [MenuEntry] = []
    /// Where the menu's top-left goes, in the window's own coordinates with
    /// the origin at the top-left.
    private(set) var origin: CGPoint = .zero
    /// When true, `origin.y` is where the menu's bottom edge goes, for menus
    /// raised from a bar along the bottom of the window.
    private(set) var growsUp = false
    /// A card raised by a control, such as the colour picker, drawn on the
    /// same layer as menus and put away the same way, and where it goes.
    private(set) var popup: AnyView?
    private(set) var popupOrigin: CGPoint = .zero
    var isOpen: Bool { !entries.isEmpty || popup != nil }

    /// The row of the open menu that the pointer or the arrow keys are on,
    /// as its place in `entries`: the one Return picks.
    var highlighted: Int?

    /// The submenu that is out, beside the row of `entries` it came from
    /// (`subParent`), if one is. Only one level: no menu needs more.
    private(set) var subEntries: [MenuEntry] = []
    private(set) var subParent: Int?
    /// That row's frame in the window, from its top-left: the submenu
    /// stands beside it.
    private(set) var subAnchor: CGRect = .zero
    /// The submenu's row the pointer or the arrow keys are on. While it is
    /// set the arrow keys move in the submenu.
    var subHighlighted: Int?
    /// Where each submenu row of the open menu is, told by the card as it
    /// lays them out, so the keyboard can open one too. Not watched.
    @ObservationIgnored var rowFrames: [Int: CGRect] = [:]

    /// The card's frame in the window, from its top-left, told by the layer
    /// that draws it. Not watched: nothing is drawn from it.
    @ObservationIgnored var popupFrame: CGRect = .zero
    /// Where the card just closed by a press outside it had been raised, so
    /// the control that raised it, if the press was on it, does not raise
    /// it straight back.
    @ObservationIgnored private var justClosed: CGPoint?
    /// Asked on a press over the canvas: true keeps the card up, as a
    /// gradient's card stays while its line is dragged there.
    @ObservationIgnored private var popupStays: (() -> Bool)?

    /// A card alone is up that stays for presses on the canvas.
    var staysOverCanvas: Bool { popup != nil && entries.isEmpty && popupStays?() == true }

    /// A menu, over the card that is up if any: nothing outside a menu can
    /// be clicked while it is up, as with a system menu.
    func show(_ entries: [MenuEntry], at origin: CGPoint, growsUp: Bool = false) {
        self.entries = entries
        self.origin = origin
        self.growsUp = growsUp
        highlighted = nil
        rowFrames = [:]
        closeSubmenu()
    }

    /// Opens the submenu of the row at `index`, if it is one, lighting the
    /// row while the submenu is out.
    func openSubmenu(at index: Int) {
        guard entries.indices.contains(index), case .submenu(_, _, let inner) = entries[index].kind,
              !inner.isEmpty else { return closeSubmenu() }
        highlighted = index
        guard subParent != index else { return }
        subEntries = inner
        subParent = index
        subAnchor = rowFrames[index] ?? .zero
        subHighlighted = nil
    }

    func closeSubmenu() {
        guard subParent != nil || !subEntries.isEmpty else { return }
        subEntries = []
        subParent = nil
        subHighlighted = nil
    }

    func showPopup<Content: View>(at origin: CGPoint, staysOverCanvas: (() -> Bool)? = nil,
                                  @ViewBuilder _ content: () -> Content) {
        // The press that closed the card was on the control that raises
        // it: the click closes it, as a second click on a control should.
        if let closed = justClosed, closed == origin {
            justClosed = nil
            return
        }
        entries = []
        closeSubmenu()
        popup = AnyView(content())
        popupOrigin = origin
        popupFrame = .zero
        popupStays = staysOverCanvas
    }

    /// Puts the menu away, and the card under it if there is no menu.
    func dismiss() {
        if !entries.isEmpty, popup != nil { return closeMenu() }
        entries = []
        closeSubmenu()
        popup = nil
    }

    /// Puts only the menu away, leaving any card it came from.
    func closeMenu() {
        entries = []
        highlighted = nil
        closeSubmenu()
    }

    /// A press in the window at `point` (from its top-left), before it is
    /// handled. A card with no menu over it goes away when the press is
    /// outside it, and the press carries on to whatever it landed on: with
    /// a colour picker open, a click on another swatch, another layer or a
    /// number used to do nothing but close the picker, and took a second
    /// click. A menu still takes the click that closes it, as menus do.
    func pressed(at point: CGPoint, onCanvas: Bool = false) {
        justClosed = nil
        guard popup != nil, entries.isEmpty, popupFrame != .zero, !popupFrame.contains(point) else { return }
        if onCanvas, popupStays?() == true { return }
        justClosed = popupOrigin
        popup = nil
    }

    /// A key pressed while a menu is up: the arrows move through it, Return
    /// or Space picks, a letter goes to the next item starting with it, and
    /// Escape closes it. The right arrow, Return or Space opens a submenu
    /// and goes into it, and the left arrow comes back out. Every key is
    /// the menu's while it is up, so none reaches the canvas behind it
    /// (Delete used to delete the selection). False when no menu is up,
    /// and the key is someone else's.
    func key(_ event: NSEvent) -> Bool {
        guard !entries.isEmpty else { return false }
        let inSubmenu = subParent != nil && subHighlighted != nil
        switch event.keyCode {
        case 125, 126:
            let by = event.keyCode == 125 ? 1 : -1
            if inSubmenu {
                subHighlighted = Self.step(subEntries, from: subHighlighted, by: by)
            } else {
                highlighted = Self.step(entries, from: highlighted, by: by)
                if subParent != nil, subParent != highlighted { closeSubmenu() }
            }
        case 123: if subParent != nil { closeSubmenu() }
        case 124: if !inSubmenu { enterSubmenu() }
        case 36, 76, 49:
            if inSubmenu {
                if let at = subHighlighted, subEntries.indices.contains(at), case .item(_, _, _, false, let action) = subEntries[at].kind {
                    dismiss()
                    action()
                }
            } else if let at = highlighted, entries.indices.contains(at) {
                switch entries[at].kind {
                case .item(_, _, _, false, let action):
                    dismiss()
                    action()
                case .submenu: enterSubmenu()
                default: break
                }
            }
        case 53: dismiss()
        default:
            if let letter = event.charactersIgnoringModifiers?.lowercased(), letter.count == 1, letter != " " {
                if inSubmenu {
                    subHighlighted = Self.next(subEntries, after: subHighlighted, startingWith: letter) ?? subHighlighted
                } else {
                    highlighted = Self.next(entries, after: highlighted, startingWith: letter) ?? highlighted
                    if subParent != nil, subParent != highlighted { closeSubmenu() }
                }
            }
        }
        return true
    }

    /// Opens the highlighted row's submenu and lights its first row.
    private func enterSubmenu() {
        guard let at = highlighted else { return }
        openSubmenu(at: at)
        guard subParent == at else { return }
        subHighlighted = Self.step(subEntries, from: nil, by: 1)
    }

    /// The row after `from` by `by` that can be picked, round the ends.
    private static func step(_ list: [MenuEntry], from: Int?, by: Int) -> Int? {
        let pickable = list.indices.filter { list[$0].pickableTitle != nil }
        guard !pickable.isEmpty else { return from }
        guard let now = from, let at = pickable.firstIndex(of: now) else {
            return by > 0 ? pickable.first : pickable.last
        }
        return pickable[(at + by + pickable.count) % pickable.count]
    }

    /// The next row after `after` whose title starts with `letter`.
    private static func next(_ list: [MenuEntry], after: Int?, startingWith letter: String) -> Int? {
        let start = (after ?? -1) + 1
        let order = Array(start ..< list.count) + Array(0 ..< min(start, list.count))
        return order.first { list[$0].pickableTitle?.lowercased().hasPrefix(letter) == true }
    }
}

/// Draws the open menu over everything else in the window. Put one at the
/// root of each window's view tree, above the content.
struct MenuLayer: View {
    @Environment(MenuHost.self) private var menus

    var body: some View {
        if menus.isOpen {
            GeometryReader { geo in
                // Copied out first: alignment guides run in closures that may
                // not reach back into the host or the proxy.
                let bounds = geo.size
                ZStack(alignment: .topLeading) {
                    // A click anywhere outside a menu puts it away and does
                    // nothing else, as a system menu would. A card alone has
                    // no such ground: a press outside it closes it from the
                    // window (`MenuHost.pressed`) and carries on.
                    if !menus.entries.isEmpty && menus.popup == nil {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { menus.dismiss() }
                    }

                    // A card alone still needs something the size of the
                    // window beside it: alignment guides place a view
                    // against its siblings, and with none the card sat in
                    // the window's top-left corner (since cards began
                    // letting presses through, v0.2.63). It takes no presses.
                    if menus.popup != nil && menus.entries.isEmpty {
                        Color.clear.allowsHitTesting(false)
                    }
                    if let popup = menus.popup {
                        placed(AnyView(popup.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) }
                                           action: { menus.popupFrame = $0 }),
                               at: menus.popupOrigin, growsUp: false, in: bounds)
                    }
                    if !menus.entries.isEmpty {
                        if menus.popup != nil {
                            // Over a card: a click on the card away from the
                            // menu only puts the menu away.
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { menus.closeMenu() }
                        }
                        placed(AnyView(MenuCard(entries: menus.entries) { menus.dismiss() }),
                               at: menus.origin, growsUp: menus.growsUp, in: bounds)
                    }
                    if !menus.subEntries.isEmpty {
                        beside(AnyView(MenuCard(entries: menus.subEntries, isSubmenu: true) { menus.dismiss() }),
                               row: menus.subAnchor, in: bounds)
                    }
                }
                .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
            }
            .ignoresSafeArea()
            .onExitCommand { menus.dismiss() }
        }
    }

    /// A card kept inside the window, its top-left at `origin` (its bottom
    /// there when `growsUp`).
    private func placed(_ card: AnyView, at origin: CGPoint, growsUp: Bool, in bounds: CGSize) -> some View {
        let inset = Theme.floatInset
        return card
            .fixedSize()
            .alignmentGuide(.leading) { d in
                -min(origin.x, max(bounds.width - d.width - inset, 0))
            }
            .alignmentGuide(.top) { d in
                let top = growsUp ? origin.y - d.height : origin.y
                return -min(max(top, inset), max(bounds.height - d.height - inset, 0))
            }
    }

    /// A submenu beside the row it came from, its first row level with
    /// that row: to the right, or to the left when the right has no room.
    private func beside(_ card: AnyView, row: CGRect, in bounds: CGSize) -> some View {
        let inset = Theme.floatInset
        // From the row's edge out past the menu's own padding, and a hair
        // more, so the two cards' edges do not meet.
        let reach = Theme.menuPad + Theme.space2
        return card
            .fixedSize()
            .alignmentGuide(.leading) { d in
                let right = row.maxX + reach
                let x = right + d.width + inset <= bounds.width ? right : max(row.minX - reach - d.width, inset)
                return -x
            }
            .alignmentGuide(.top) { d in
                -min(max(row.minY - Theme.menuPad, inset), max(bounds.height - d.height - inset, 0))
            }
    }
}

private struct MenuCard: View {
    let entries: [MenuEntry]
    /// The card beside another's row, whose highlight is `subHighlighted`.
    var isSubmenu = false
    let close: () -> Void

    @Environment(MenuHost.self) private var menus

    private func isLit(_ index: Int) -> Bool {
        isSubmenu ? menus.subHighlighted == index : menus.highlighted == index
    }

    /// The pointer came onto a row or left it. In the menu, a row that is
    /// not the open submenu's puts the submenu away, and a submenu row
    /// opens its own; leaving the open submenu's row keeps it lit, as the
    /// pointer is on its way to the submenu.
    private func hover(_ index: Int, _ inside: Bool) {
        if isSubmenu {
            if inside { menus.subHighlighted = index } else if menus.subHighlighted == index { menus.subHighlighted = nil }
            return
        }
        if inside {
            if case .submenu = entries[index].kind {
                menus.openSubmenu(at: index)
            } else {
                menus.closeSubmenu()
                menus.highlighted = index
            }
        } else if menus.highlighted == index, menus.subParent != index {
            menus.highlighted = nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                switch entry.kind {
                case .separator:
                    Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)
                        .padding(.vertical, Theme.space4).padding(.horizontal, Theme.space8)
                case .header(let title):
                    Text(title)
                        .font(ThemeFont.caption)
                        .foregroundStyle(Theme.inkTertiary)
                        .padding(.horizontal, Theme.space8)
                        .padding(.bottom, Theme.space2)
                        .frame(height: Theme.menuLabel, alignment: .bottomLeading)
                case let .item(title, icon, checked, disabled, action):
                    // One highlight for the pointer and the arrow keys.
                    MenuItemRow(title: title, icon: icon, checked: checked, disabled: disabled, shortcut: entry.shortcut,
                                current: entry.current, danger: entry.danger,
                                lit: isLit(index), hover: { hover(index, $0) }) {
                        close()
                        action()
                    }
                case let .submenu(title, icon, inner):
                    // A click opens it too, for a pointer that came in
                    // too fast for hover.
                    MenuItemRow(title: title, icon: icon, checked: false, disabled: inner.isEmpty, opensMore: true,
                                lit: isLit(index), hover: { hover(index, $0) }) {
                        menus.openSubmenu(at: index)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        if !isSubmenu { menus.rowFrames[index] = frame }
                    }
                }
            }
        }
        .padding(Theme.menuPad)
        .frame(minWidth: Theme.menuMinWidth, alignment: .leading)
        .floatingPanel(corner: Theme.radiusMenu, fill: Theme.surfaceElevated)
    }
}

private struct MenuItemRow: View {
    let title: String
    let icon: Icon?
    let checked: Bool
    let disabled: Bool
    var shortcut: String? = nil
    /// The choice in force: drawn selected, on the strong highlight.
    var current = false
    var danger = false
    /// A submenu's row, with a chevron at its end.
    var opensMore = false
    /// Whether the pointer or the arrow keys are on this row.
    var lit = false
    var hover: (Bool) -> Void = { _ in }
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // A tick goes at the row's end, after its words (the user's
            // choice, 11 December 2026): no row keeps an empty space at its
            // start for a tick it may never show.
            HStack(spacing: Theme.space8) {
                if let icon {
                    IconView(icon, size: Theme.iconRow)
                }
                Text(title)
                    .font(ThemeFont.label)
                    .lineLimit(1)
                Spacer(minLength: shortcut == nil && !checked ? 0 : Theme.space20)
                if checked {
                    IconView(.check, size: Theme.iconRow)
                        .foregroundStyle(Theme.inkSecondary)
                }
                if let shortcut { KeyCap(shortcut) }
                if opensMore {
                    Spacer(minLength: Theme.space20)
                    IconView(.chevronRight, size: Theme.iconRow)
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
            .foregroundStyle(danger ? Theme.inkDanger : Theme.inkPrimary)
            .opacity(disabled ? 0.4 : 1)
            .padding(.horizontal, Theme.space8)
            .frame(height: Theme.control)
            .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
                .fill(current ? Theme.fillHighlightStrong
                      : !lit || disabled ? .clear : danger ? Theme.fillDangerHighlight : Theme.fillHighlight))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover(perform: hover)
    }
}

/// One key, or a whole shortcut, or a word for what the mouse does: the
/// Keyboard Shortcuts card's keys, and every menu item's shortcut. A key sits
/// on a muted cap, the soft highlight with a hairline round it, a step smaller
/// than the row's words and in the strong grey, as Twine's; a mouse word has
/// no cap.
struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }

    /// Mouse words read as words, not keys.
    private var isGesture: Bool { key.first?.isLowercase == true }

    var body: some View {
        if isGesture {
            Text(key)
                .font(ThemeFont.caption)
                .foregroundStyle(Theme.inkTertiary)
                .lineLimit(1)
                .fixedSize()
                .frame(minHeight: Theme.keyCap)
        } else {
            Text(key)
                .font(ThemeFont.caption)
                .foregroundStyle(Theme.inkSecondaryStrong)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Theme.space6)
                .frame(minWidth: Theme.keyCap, minHeight: Theme.keyCap)
                .background(RoundedRectangle(cornerRadius: Theme.radiusKey).fill(Theme.fillHighlight))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusKey)
                    .strokeBorder(Theme.borderHairline, lineWidth: Theme.hairline))
        }
    }
}

/// A named choice that opens the app's menu just under itself. Shaped like a
/// slider row, name above and control across the panel, so it keeps the same
/// line down the column.
struct MenuRow: View {
    let label: String
    /// What the control reads when shut: the choice in force.
    let value: String
    let entries: () -> [MenuEntry]
    var isEnabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            MenuField(value: value, entries: entries, isEnabled: isEnabled)
        }
        .padding(.vertical, Theme.space2)
    }
}

/// The control of a `MenuRow` on its own, for choices sitting side by side
/// under one name.
struct MenuField: View {
    /// What the control reads when shut: the choice in force.
    let value: String
    let entries: () -> [MenuEntry]
    var isEnabled = true
    /// A field's height, level with number fields in one row.
    var height: CGFloat = Theme.control
    /// An outline pill, to sit among buttons, as Home's order menu does
    /// beside its Create button.
    var quiet = false

    @Environment(MenuHost.self) private var menus
    @State private var frame: CGRect = .zero
    @State private var hovering = false

    var body: some View {
        // A real button rather than a tap gesture, so a click always lands
        // and accessibility can press it.
        Button {
            // Flush with the control's left edge and just under it, so the
            // menu reads as having come out of it.
            menus.show(entries(), at: CGPoint(x: frame.minX, y: frame.maxY + 4))
        } label: {
            HStack(spacing: Theme.space6) {
                Text(value)
                    .font(ThemeFont.label)
                    .foregroundStyle(!isEnabled ? Theme.inkTertiary : quiet ? Theme.inkSecondary : Theme.inkPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                IconView(.chevronDown, size: Theme.iconRow)
                    .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.leading, Theme.space10)
            .padding(.trailing, Theme.space8)
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .background {
                if quiet {
                    Capsule().fill(hovering && isEnabled ? Theme.fillHighlight : .clear)
                        .overlay(Capsule().strokeBorder(Theme.borderControl, lineWidth: Theme.hairline))
                } else {
                    RoundedRectangle(cornerRadius: Theme.radiusControl)
                        .fill(Theme.surfaceElevated)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusControl)
                            .fill(hovering && isEnabled ? Theme.fillHighlight : .clear))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusControl)
                            .strokeBorder(Theme.borderField, lineWidth: Theme.hairline))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

extension View {
    /// Opens the app's menu at the pointer on a right-click or control-click.
    /// `behind` leaves what is inside its own menus: this one is for the room
    /// around them.
    func rightClickMenu(behind: Bool = false, _ entries: @escaping () -> [MenuEntry]) -> some View {
        modifier(RightClickMenu(behind: behind, entries: entries))
    }
}

private struct RightClickMenu: ViewModifier {
    let behind: Bool
    let entries: () -> [MenuEntry]
    @Environment(MenuHost.self) private var menus

    func body(content: Content) -> some View {
        content
            .background { if behind { catcher } }
            .overlay { if !behind { catcher } }
    }

    private var catcher: some View {
        RightClickCatcher { point in menus.show(entries(), at: point) }
    }
}

/// A transparent view that takes right-clicks and lets every other click
/// through to what is under it. SwiftUI has no right-click gesture of its own
/// besides `contextMenu`, which is the system menu.
private struct RightClickCatcher: NSViewRepresentable {
    let onRightClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> Catcher {
        let view = Catcher()
        view.onRightClick = onRightClick
        return view
    }

    func updateNSView(_ view: Catcher, context: Context) {
        view.onRightClick = onRightClick
    }

    final class Catcher: NSView {
        var onRightClick: (CGPoint) -> Void = { _ in }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let secondary = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return secondary ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { report(event) }

        override func mouseDown(with event: NSEvent) { report(event) }

        private func report(_ event: NSEvent) {
            guard let content = window?.contentView else { return }
            let p = content.convert(event.locationInWindow, from: nil)
            // SwiftUI's global space has its origin at the top-left.
            onRightClick(CGPoint(x: p.x, y: content.isFlipped ? p.y : content.bounds.height - p.y))
        }
    }
}
