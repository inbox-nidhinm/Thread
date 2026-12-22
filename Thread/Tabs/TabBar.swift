import SwiftUI
import AppKit
import Theme

/// The bar along the window's top (8 December 2026): the traffic lights,
/// Home's tab, a tab for each open project, and the plus button, which
/// opens the New project tab (`NewTab.swift`), and at the right end a
/// search button, which raises the ⌘K card.
///
/// Home and every project draw one of these at their top, so each tab's
/// views cover the whole window as before, menus and all: the bars read the
/// same list (`OpenProjects`), so swapping tabs shows no change in the bar.
///
/// Its cells run the bar's full height with a hairline between each
/// (9 December 2026, the user's drawing), on a ground a little lighter
/// than the canvas. A project's tab is as wide as its name, with room for
/// the close button that hovering shows.
struct TabBar: View {
    @State private var hovered: ObjectIdentifier?
    @State private var newTabHover = false
    /// Each tab's width as laid out, for working out where a dragged tab is.
    @State private var widths: [ObjectIdentifier: CGFloat] = [:]
    /// The tab being dragged, where its left edge was when picked up (from
    /// the first tab's left edge) and how far it has gone.
    @State private var dragged: ObjectIdentifier?
    @State private var dragOrigin: CGFloat = 0
    @State private var dragX: CGFloat = 0

    private var open: OpenProjects { .shared }

    var body: some View {
        // Renames redraw the names.
        let _ = open.names
        HStack(spacing: 0) {
            divider
            homeTab
            divider
            // The tabs, the plus and the empty stretch after it: when the
            // names do not all fit, the widest tabs give way first.
            TabStrip {
                ForEach(Array(open.tabs.enumerated()), id: \.element.id) { index, document in
                    projectTab(document, at: index)
                }
                if open.hasNewTab {
                    newProjectTab
                }
                cell(icon: .plus, help: "New Tab (⌥⌘T)") { open.showNewTab() }
                divider
            }
            divider
            cell(icon: .search, help: "Search (⌘K)") { Self.showSearch() }
        }
        .padding(.leading, Theme.tabBarLead)
        .frame(height: Theme.tabBarHeight)
        // Kept to the left, and never wider than the window, however many
        // tabs there are: without the least width the bar pushed the whole
        // window's content out past its edges.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .background(WindowDragArea())
        .background(Theme.surfaceSunken.grained())
        .background(CursorArea())
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline)
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.borderHairline).frame(width: Theme.hairline)
    }

    // MARK: Cells

    /// A square cell holding one icon: the plus and search.
    private func cell(icon: Icon, help: String, action: @escaping () -> Void) -> some View {
        IconCell(icon: icon, help: help, on: false, action: action)
    }

    private var homeTab: some View {
        IconCell(icon: .home, help: "Home (⌘1)", on: open.showsHome) { open.showHome() }
            .accessibilityLabel("Home")
    }

    // MARK: Project tabs

    /// A named tab with the close button that hovering shows, and the
    /// hairline after it.
    private func namedTab(_ name: String, on: Bool, over: Bool, closes: Bool, dot: Bool = false,
                          show: @escaping () -> Void, close: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                Button(action: show) {
                    HStack(spacing: Theme.space6) {
                        // A project tagged Production on Home: a dot before
                        // its name, the accent on the showing tab, grey on
                        // the others.
                        if dot {
                            Circle()
                                .fill(on ? Theme.fillAccent : Theme.inkTertiary)
                                .frame(width: Theme.tabDot, height: Theme.tabDot)
                        }
                        Text(name)
                            .font(ThemeFont.label)
                            .foregroundStyle(on ? Theme.inkPrimary : Theme.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            // As wide as its name up to the widest, and
                            // narrower, its end cut, when `TabStrip` has
                            // less to give.
                            .frame(minWidth: Theme.tabNarrowestName, maxWidth: Theme.tabWidestName, alignment: .leading)
                    }
                        .padding(.leading, Theme.tabPad)
                        // The close button's room, kept whether or not it
                        // shows, so a tab never changes width under the pointer.
                        .padding(.trailing, Theme.tabClose + Theme.space10)
                        .frame(height: Theme.tabBarHeight)
                        .background(on ? Theme.surfaceGround : over ? Theme.fillHighlight : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(name)

                if closes {
                    IconButton(icon: .close, help: "Close Tab (⌘W)", size: Theme.tabClose, iconBox: Theme.iconSmall, action: close)
                        .padding(.trailing, Theme.space6)
                }
            }
            divider
        }
    }

    /// The New project tab, after the last project: never dragged.
    private var newProjectTab: some View {
        namedTab("New project", on: open.showsNewTab, over: newTabHover, closes: newTabHover,
                 show: { open.showNewTab() }, close: { open.closeNewTab() })
            .onHover { newTabHover = $0 }
    }

    private func projectTab(_ document: ProjectDocument, at index: Int) -> some View {
        let id = document.id
        let over = hovered == id
        let isDragged = dragged == id
        return namedTab(document.name, on: open.active === document, over: over, closes: over && !isDragged,
                        dot: HomeWindowController.shared.library.isLatest(document.fileURL),
                        show: { open.show(document) }, close: { open.close(document) })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[id] = $0 }
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .offset(x: isDragged ? dragOrigin + dragX - left(of: index) : 0)
        .zIndex(isDragged ? 1 : 0)
        // Dragged sideways, a tab changes places with a neighbour once it
        // is past that neighbour's middle; Home stays first.
        .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag in
                guard let now = open.tabs.firstIndex(of: document) else { return }
                if dragged != id {
                    dragged = id
                    dragOrigin = left(of: now)
                }
                dragX = drag.translation.width
                let leading = dragOrigin + dragX
                let trailing = leading + width(at: now)
                var wanted = now
                if now + 1 < open.tabs.count, trailing > left(of: now + 1) + width(at: now + 1) / 2 {
                    wanted = now + 1
                } else if now > 0, leading < left(of: now - 1) + width(at: now - 1) / 2 {
                    wanted = now - 1
                }
                if wanted != now {
                    withAnimation(.easeOut(duration: 0.15)) { open.move(from: now, to: wanted) }
                }
            }
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.15)) {
                    dragged = nil
                    dragX = 0
                }
            })
    }

    private func width(at index: Int) -> CGFloat {
        guard open.tabs.indices.contains(index) else { return 0 }
        return widths[open.tabs[index].id] ?? 0
    }

    /// Where the tab at `index` starts, from the first tab's left edge.
    private func left(of index: Int) -> CGFloat {
        (0..<index).reduce(0) { $0 + width(at: $1) }
    }

    // MARK: Search

    /// The ⌘K search card of the tab showing: a project's, the New project
    /// tab's, or Home's.
    static func showSearch() {
        if let editor = OpenProjects.shared.activeEditor {
            editor.showSearch(nil)
        } else if OpenProjects.shared.showsNewTab {
            NewTabController.shared.showSearch(nil)
        } else {
            HomeWindowController.shared.showSearch(nil)
        }
    }
}

/// Lays the tabs and the plus button out from the left and takes the rest
/// of the bar (11 December 2026). Each is as wide as it asks while all fit;
/// when they do not, the widest are narrowed to one shared width, down to
/// each one's least, so short names stay whole as long as they can. Past
/// that the last ones run off the end, cut by the bar.
private struct TabStrip: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = proposal.height ?? Theme.tabBarHeight
        let asked = subviews.reduce(0) { $0 + $1.sizeThatFits(ProposedViewSize(width: nil, height: height)).width }
        return CGSize(width: proposal.width ?? asked, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = Self.widths(for: subviews, in: bounds.width, height: bounds.height)
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width
        }
    }

    private static func widths(for subviews: Subviews, in room: CGFloat, height: CGFloat) -> [CGFloat] {
        let asked = subviews.map { $0.sizeThatFits(ProposedViewSize(width: nil, height: height)).width }
        guard asked.reduce(0, +) > room else { return asked }
        let least = zip(subviews, asked).map { min($1, $0.sizeThatFits(ProposedViewSize(width: 0, height: height)).width) }
        func fitted(_ limit: CGFloat) -> [CGFloat] {
            zip(asked, least).map { min($0, max($1, limit)) }
        }
        // The shared width at which they just fit, found by halving.
        var low: CGFloat = 0
        var high = asked.max() ?? 0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if fitted(middle).reduce(0, +) > room { high = middle } else { low = middle }
        }
        return fitted(low)
    }
}

/// A square cell of the tab bar with one icon: Home, the plus, search.
private struct IconCell: View {
    let icon: Icon
    let help: String
    let on: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            IconView(icon, size: Theme.iconRow)
                .foregroundStyle(on || hovering ? Theme.inkPrimary : Theme.inkSecondary)
                .frame(width: Theme.tabSquare, height: Theme.tabBarHeight)
                .background(on ? Theme.surfaceGround : hovering ? Theme.fillHighlight : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

extension ProjectDocument: Identifiable {
    var id: ObjectIdentifier { ObjectIdentifier(self) }
}

/// The bar's empty stretches move the window, as a title bar does, and a
/// double-click there zooms it.
private struct WindowDragArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
            .onTapGesture(count: 2) { MainWindow.window.performZoom(nil) }
    }
}
