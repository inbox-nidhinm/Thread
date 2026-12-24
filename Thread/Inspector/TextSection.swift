import SwiftUI
import Theme
import ThreadModel
import ThreadTwine

/// The selected texts' type, brought over from Twine's Text section (the
/// user, 23 December 2026) without its box sizing and its settings button,
/// and with the colour in it, which Twine has in a Fill section. The words
/// are typed on the viewer. Every change goes to all the texts selected as
/// one undo step, and what they do not share reads Mixed.
struct TextSection: View {
    let editor: EditorModel
    let clips: [Clip]

    @Environment(MenuHost.self) private var menus
    @State private var fontFrame: CGRect = .zero

    private var texts: [ClipText] { clips.compactMap(\.text) }

    var body: some View {
        if let text = texts.first {
            VStack(alignment: .leading, spacing: Theme.space8) {
                HeaderRow(title: "Text") {}
                VStack(alignment: .leading, spacing: Theme.space8) {
                    fontButton
                    HStack(spacing: Theme.space8) {
                        MenuField(value: texts.shared(\.fontWeight).map(Self.weightName) ?? UnitField.mixedText, entries: weightEntries)
                            .accessibilityHint(Text("Weight"))
                        UnitField(value: text.fontSize, decimals: 1, suffix: "px", accepts: ClipText.fontSizes.contains,
                                  mixed: texts.shared(\.fontSize) == nil) { size in edit("Change Type Size") { $0.fontSize = size } }
                            .frame(width: Theme.textSideColumn)
                            .accessibilityLabel("Type size")
                    }
                    alignmentTray
                    colour(text)
                }
                .gridBody()
            }
            .padding(.bottom, Theme.panelPad)
        }
    }

    /// The colour and how see-through it is, side by side as Twine's fills
    /// have them. The picker changes both.
    private func colour(_ text: ClipText) -> some View {
        let now = RGBA(hex: text.colour) ?? RGBA(1, 1, 1)
        return HStack(spacing: Theme.space8) {
            ColourField(color: now, mixed: texts.shared { RGBA(hex: $0.colour)?.hex6 } == nil,
                        onChange: { picked in edit("Change Colour") { $0.colour = Self.written(picked) } },
                        onBegin: { editor.beginLive() }, onEnd: { editor.endLive() })
            UnitField(value: now.a * 100, decimals: 0, suffix: "%", accepts: { (0...100).contains($0) },
                      mixed: texts.shared { RGBA(hex: $0.colour)?.a } == nil) { share in
                edit("Change Colour") {
                    var colour = RGBA(hex: $0.colour) ?? now
                    colour.a = share / 100
                    $0.colour = Self.written(colour)
                }
            }
            .frame(width: Theme.textSideColumn)
            .accessibilityLabel("Colour opacity")
        }
    }

    private static func written(_ colour: RGBA) -> String {
        "#" + colour.hex6 + (colour.a < 1 ? String(format: "%02X", Int((max(colour.a, 0) * 255).rounded())) : "")
    }

    private var alignmentTray: some View {
        HStack(spacing: Theme.space1) {
            ForEach(ClipText.Alignment.allCases, id: \.self) { side in
                TrayButton(icon: Self.icon(side), help: "Align \(Self.title(side))", isOn: texts.shared(\.alignment) == side) {
                    edit("Align Text") { $0.alignment = side }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusControl))
    }

    /// The family, opening the font list. One this Mac does not have shows
    /// struck through, and the text draws in the system font.
    private var fontButton: some View {
        let family = texts.shared(\.fontFamily)
        let installed = family.map(TextFonts.isInstalled) ?? true
        return Button {
            // Beside the field, towards the viewer, as the colour picker is.
            let x = fontFrame.minX - Theme.cardWidth - Theme.floatGap * 2
            menus.showPopup(at: CGPoint(x: x, y: fontFrame.minY - Theme.pickerLift)) {
                FontList(current: family ?? "") { picked in
                    menus.dismiss()
                    edit("Change Font") { $0.fontFamily = picked }
                    editor.textView?.takeKeys()
                }
            }
        } label: {
            HStack(spacing: Theme.space6) {
                Text(family ?? UnitField.mixedText)
                    .font(ThemeFont.label)
                    .foregroundStyle(installed ? Theme.inkPrimary : Theme.inkTertiary)
                    .strikethrough(!installed)
                    .lineLimit(1)
                Spacer(minLength: 0)
                IconView(.chevronDown, size: Theme.iconRow)
                    .foregroundStyle(Theme.inkSecondary)
            }
            .padding(.leading, Theme.space10)
            .padding(.trailing, Theme.space8)
            .frame(height: Theme.control)
            .frame(maxWidth: .infinity)
            .fieldGround()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { fontFrame = $0 }
        .tip(installed ? "" : "Not installed")
        .accessibilityHint(Text("Font family"))
    }

    private func weightEntries() -> [MenuEntry] {
        stride(from: 100, through: 900, by: 100).map { w in
            .item(Self.weightName(w), checked: w == texts.shared(\.fontWeight)) { edit("Change Weight") { $0.fontWeight = w } }
        }
    }

    private func edit(_ name: String, _ change: (inout ClipText) -> Void) {
        editor.setText(Set(clips.map(\.id)), name, change)
    }

    private static func weightName(_ weight: Int) -> String {
        switch weight {
        case ..<150: "Thin"
        case ..<250: "Extra Light"
        case ..<350: "Light"
        case ..<450: "Regular"
        case ..<550: "Medium"
        case ..<650: "Semibold"
        case ..<750: "Bold"
        case ..<850: "Extra Bold"
        default: "Black"
        }
    }

    private static func icon(_ side: ClipText.Alignment) -> Icon {
        switch side {
        case .left: .textAlignLeft
        case .center: .textAlignCenter
        case .right: .textAlignRight
        }
    }

    private static func title(_ side: ClipText.Alignment) -> String {
        switch side {
        case .left: "left"
        case .center: "centre"
        case .right: "right"
        }
    }
}

/// Every font family on this Mac, each shown in itself, with a search box
/// (Twine's).
private struct FontList: View {
    let current: String
    let pick: (String) -> Void

    @State private var search = ""
    /// The row the arrow keys are on, which Return picks.
    @State private var highlighted: String?
    @FocusState private var searching: Bool
    @State private var families = [TextFonts.system] + TextFonts.families
        .filter { !$0.hasPrefix(".") && $0 != TextFonts.system }
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

    var body: some View {
        PopupCard(title: "Font", width: Theme.cardWidth) {
            TextField("Search", text: $search)
                .textFieldStyle(.plain)
                .font(ThemeFont.label)
                .focused($searching)
                .padding(.horizontal, Theme.space8)
                .frame(height: Theme.control)
                .fieldGround()
                .focusRing(searching)
                .onAppear { searching = true }
                // Return takes the row the arrows are on, or the first match.
                .onSubmit { if let family = highlighted ?? shown.first { pick(family) } }
                .onChange(of: search) { _, _ in highlighted = nil }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
            ScrollViewReader { list in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shown, id: \.self) { family in
                            FontRow(family: family, isCurrent: isCurrent(family), isHighlighted: family == highlighted) { pick(family) }
                                .id(family)
                        }
                    }
                }
                .frame(height: Theme.fontList)
                // Opens at the font in use, not at A with it far out of sight.
                .onAppear {
                    let inUse = families.first(where: isCurrent)
                    DispatchQueue.main.async { if let inUse { list.scrollTo(inUse, anchor: .center) } }
                }
                .onChange(of: highlighted) { _, family in if let family { list.scrollTo(family) } }
            }
        }
    }

    private func isCurrent(_ family: String) -> Bool { family.caseInsensitiveCompare(current) == .orderedSame }

    private func move(_ by: Int) -> KeyPress.Result {
        let list = shown
        guard !list.isEmpty else { return .handled }
        let from = highlighted ?? (search.isEmpty ? list.first(where: isCurrent) : nil)
        let at = from.flatMap(list.firstIndex(of:))
        highlighted = list[min(max((at ?? (by > 0 ? -1 : list.count)) + by, 0), list.count - 1)]
        return .handled
    }

    private var shown: [String] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? families : families.filter { $0.localizedCaseInsensitiveContains(query) }
    }
}

private struct FontRow: View {
    let family: String
    let isCurrent: Bool
    let isHighlighted: Bool
    let pick: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: Theme.space6) {
                Text(family)
                    .font(family == TextFonts.system ? .system(size: Theme.fontSample) : .custom(family, size: Theme.fontSample))
                    .lineLimit(1)
                Spacer(minLength: 0)
                // At the end, as in menus.
                if isCurrent { IconView(.check, size: Theme.iconRow).foregroundStyle(Theme.inkSecondary) }
            }
            .foregroundStyle(Theme.inkPrimary)
            .padding(.horizontal, Theme.space8)
            .frame(height: Theme.control)
            .background(RoundedRectangle(cornerRadius: Theme.radiusRow).fill(hovering || isHighlighted ? Theme.fillHighlight : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// One button in a tray of them (Twine's): raised, lighter under the
/// pointer, and on when it is the choice in force, drawn as a segmented
/// row's chosen pill is.
private struct TrayButton: View {
    let icon: Icon
    let help: String
    let isOn: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            IconView(icon, size: Theme.iconRow)
                .foregroundStyle(isOn || hovering ? Theme.inkPrimary : Theme.inkSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: Theme.control)
                .background(hovering && !isOn ? Theme.fillHighlight : .clear)
                .background {
                    if isOn {
                        RoundedRectangle(cornerRadius: Theme.radiusControl)
                            .fill(Theme.fillHighlightStrong)
                            .overlay(RoundedRectangle(cornerRadius: Theme.radiusControl).strokeBorder(Theme.borderControl, lineWidth: Theme.hairline))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .tip(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension Collection {
    /// The value every element has, or nil when they differ or there are none.
    func shared<T: Equatable>(_ value: (Element) -> T) -> T? {
        guard let first = first.map(value) else { return nil }
        return allSatisfy { value($0) == first } ? first : nil
    }
}
