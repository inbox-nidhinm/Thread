import SwiftUI
import Theme

/// The glyph every bar button is drawn from, shared so the plain button and
/// the tool button cannot drift apart.
struct BarGlyph: View {
    let icon: Icon
    var isOn: Bool = false
    var hovering: Bool = false
    var disabled: Bool = false
    var size: CGFloat = Theme.control
    var iconBox: CGFloat = Theme.icon
    /// What a hover lifts to: the soft highlight.
    var hoverFill: Color = Theme.fillHighlight
    /// What shows the button is on (the tool in hand, looping): the strong
    /// highlight, never a colour.
    var onFill: Color = Theme.fillHighlightStrong
    /// The icon in full white without being on, as the pause button is
    /// while playing.
    var lit: Bool = false
    /// Hover whitens the icon (with a clear `hoverFill`) rather than
    /// lifting a fill behind it.
    var hoverLights: Bool = false

    private var fill: Color {
        if isOn { return onFill }
        return hovering && !disabled ? hoverFill : .clear
    }

    var body: some View {
        IconView(icon, size: iconBox)
            .frame(width: size, height: size)
            .foregroundStyle(isOn ? Theme.inkPrimary
                             : disabled ? Theme.inkTertiary.opacity(0.4)
                             : lit || (hoverLights && hovering) ? Theme.inkPrimary
                             : Theme.inkSecondary)
            .background(RoundedRectangle(cornerRadius: Theme.radius(forButton: size)).fill(fill))
            .contentShape(Rectangle())
    }
}

struct BarButton: View {
    let icon: Icon
    var help: String
    var isOn: Bool = false
    var disabled: Bool = false
    var size: CGFloat = Theme.control
    var iconBox: CGFloat = Theme.icon
    var hoverFill: Color = Theme.fillHighlight
    var onFill: Color = Theme.fillHighlightStrong
    var lit: Bool = false
    var hoverLights: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            BarGlyph(icon: icon, isOn: isOn, hovering: hovering, disabled: disabled,
                     size: size, iconBox: iconBox, hoverFill: hoverFill, onFill: onFill, lit: lit, hoverLights: hoverLights)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The six kinds of pill button (the re-DS page's Twine / Button).
enum PillKind {
    /// Near-black, light in dark: the one thing a screen is for (Export,
    /// Create new).
    case primary
    /// A half-point outline and no fill: most buttons in panels.
    case outline
    /// The highlight's fill.
    case soft
    /// Words alone, grey until the pointer comes.
    case ghost
    /// Purple, for what turns something on.
    case accent
    /// What cannot be undone (Delete for Good).
    case danger

    var fill: Color {
        switch self {
        case .primary: Theme.fillPrimary
        case .outline, .ghost: .clear
        case .soft: Theme.fillHighlight
        case .accent: Theme.fillAccent
        case .danger: Theme.fillDanger
        }
    }

    var hoverFill: Color {
        switch self {
        case .primary: Theme.fillPrimaryHover
        case .outline, .ghost: Theme.fillHighlight
        case .soft: Theme.fillHighlightStrong
        case .accent: Theme.fillAccentHover
        case .danger: Theme.fillDangerHover
        }
    }

    /// The kinds on a coloured fill, whose word is semibold, as Export's was.
    var isFilled: Bool { self == .primary || self == .accent || self == .danger }

    var ink: Color {
        switch self {
        case .primary: Theme.inkPrimaryInverse
        case .outline, .soft: Theme.inkPrimary
        case .ghost: Theme.inkSecondary
        case .accent, .danger: Theme.inkOnAccent
        }
    }
}

/// A pill: 32 high, 14 in at each end, an icon and a word 6 apart.
/// `wide` stretches it across its column with the words centred. `small` is
/// Thread DS's S size.
struct PillButton: View {
    let title: String
    var icon: Icon?
    var kind: PillKind = .outline
    var wide: Bool = false
    var disabled: Bool = false
    var height: CGFloat = Theme.button
    var small: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: small ? Theme.space5 : Theme.space6) {
                if let icon { IconView(icon, size: small ? Theme.buttonSmallIcon : Theme.icon) }
                Text(title).font(kind.isFilled ? ThemeFont.labelStrong : ThemeFont.label).lineLimit(1).fixedSize()
            }
            .foregroundStyle(kind == .ghost && hovering && !disabled ? Theme.inkPrimary : kind.ink)
            .padding(.leading, small ? (icon == nil ? Theme.space12 : Theme.space7) : Theme.space14)
            .padding(.trailing, small ? Theme.space12 : Theme.space14)
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(height: small ? Theme.buttonSmall : height)
            .background(Capsule().fill(hovering && !disabled ? kind.hoverFill : kind.fill))
            .overlay {
                if kind == .outline { Capsule().strokeBorder(Theme.borderControl, lineWidth: Theme.hairline) }
            }
            .opacity(disabled ? 0.4 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}

/// A wide button with a word on it, for panels, where an icon alone would be
/// a riddle: an outline pill across its column.
struct PanelButton: View {
    let title: String
    var icon: Icon?
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        PillButton(title: title, icon: icon, kind: .outline, wide: true, disabled: disabled, action: action)
    }
}

/// The button at the head of the inspector, beside Project Settings: Export,
/// a primary pill.
struct HeadButton: View {
    let title: String
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        PillButton(title: title, kind: .primary, disabled: disabled, action: action)
    }
}

/// The one button that does a panel's main thing: Export, a primary pill
/// across its column. `quiet` makes it an outline pill in the same place,
/// for what is not the main thing (Cancel while exporting).
struct PrimaryButton: View {
    let title: String
    var disabled: Bool = false
    var quiet: Bool = false
    let action: () -> Void

    var body: some View {
        PillButton(title: title, kind: quiet ? .outline : .primary, wide: true, disabled: disabled,
                   height: Theme.primaryButton, action: action)
    }
}

/// A small square glyph button for panel headers and rows, which lights its
/// ground only under the pointer. Its icon reads as the other controls' do
/// while it can be used; only a button that cannot is dimmed.
struct IconButton: View {
    let icon: Icon
    var help: String
    var size: CGFloat = Theme.iconButton
    var iconBox: CGFloat = Theme.iconRow
    /// Under the pointer. A button on a row that is lit itself takes the
    /// strong highlight, so it still shows against the row.
    var hoverFill: Color = Theme.fillHighlight
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            IconView(icon, size: iconBox)
                .foregroundStyle(!isEnabled ? Theme.inkTertiary : hovering ? Theme.inkPrimary : Theme.inkSecondary)
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                    .fill(hovering && isEnabled ? hoverFill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// One of the two buttons that choose cards or a list (the re-DS page's
/// View switch): each its icon and name, the two the same width so nothing
/// moves when the choice changes (the user's request, 11 December 2026),
/// the chosen one a pill the track's full height.
struct ViewModeButton: View {
    let icon: Icon
    let title: String
    let help: String
    let on: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.space6) {
                IconView(icon, size: Theme.iconRow)
                Text(title).font(ThemeFont.label).fixedSize()
            }
            .foregroundStyle(on || hovering ? Theme.inkPrimary : Theme.inkSecondary)
            .frame(width: Theme.homeViewTab, height: Theme.button)
            .background(Capsule().fill(on ? Theme.borderControl : .clear))
            .overlay(Capsule().strokeBorder(on ? Theme.borderControl : .clear, lineWidth: Theme.hairline))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

