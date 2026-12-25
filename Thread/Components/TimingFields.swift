import AppKit
import SwiftUI
import Theme
import ThreadModel

/// A colour as Twine's picker edits it: red, green, blue and opacity, 0 to 1.
nonisolated struct RGBA: Hashable, Sendable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    /// `#RRGGBB` or `#RRGGBBAA`, with or without the hash.
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt64(text, radix: 16) else { return nil }
        let v = text.count == 8 ? value : (value << 8) | 0xFF
        self.init(Double((v >> 24) & 0xFF) / 255, Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255,
                  Double(v & 0xFF) / 255)
    }

    /// What a hex field takes, as Figma's does: one digit fills all six,
    /// two repeat three times, three double each.
    init?(typed: String) {
        var text = typed.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard !text.isEmpty, text.allSatisfy(\.isHexDigit) else { return nil }
        switch text.count {
        case 1: text = String(repeating: text, count: 6)
        case 2: text = String(repeating: text, count: 3)
        case 3: text = text.map { "\($0)\($0)" }.joined()
        default: break
        }
        self.init(hex: text)
    }

    init(_ ns: NSColor) {
        let c = ns.usingColorSpace(.sRGB) ?? ns
        self.init(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent), Double(c.alphaComponent))
    }

    /// Six digits, upper case, no hash.
    var hex6: String {
        func byte(_ c: Double) -> Int { Int((min(max(c, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    var opaque: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
}

/// A length typed as timecode (`01:32:12`, or `112`), committed on Return or
/// on leaving the field; what is not a time puts the old one back. A click
/// selects the part it lands on, the minutes, seconds or frames, so one can
/// be typed over without the rest (the user, 23 December 2026).
struct TimecodeField: View {
    let value: Rational
    let rate: FrameRate
    /// Whether hours show. The project's own answer, so every time in it
    /// reads the same way (`EditorModel.showsHours`).
    var hours = true
    /// Whether the length was set here. One that only follows from something
    /// else is greyed until the field is typed in, but is there to be edited
    /// all the same.
    var isSet = true
    /// Several clips with different lengths: greyed `Mixed`.
    var mixed = false
    var accepts: (Rational) -> Bool = { _ in true }
    let commit: (Rational) -> Void

    @State private var text = ""
    /// Counts commits, so the field can read the value back after each, as
    /// `UnitField` does.
    @State private var commits = 0
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(UnitField.mixedText).foregroundStyle(Theme.inkTertiary))
            .textFieldStyle(.plain)
            .font(ThemeFont.label)
            .monospacedDigit()
            .foregroundStyle(isSet || focused ? Theme.inkPrimary : Theme.inkTertiary)
            .autocorrectionDisabled()
            .liftedFieldText()
            .focused($focused)
            .onSubmit(UnitField.returned)
            .onExitCommand {
                text = shown
                UnitField.leaveField()
            }
            .onChange(of: focused) { _, now in if !now { apply() } }
            .onAppear { text = shown }
            // Follows the value unless the field holds typing of its own.
            .onChange(of: shown) { old, now in if !focused || text == old { text = now } }
            .onChange(of: commits) { _, _ in text = shown }
            .modifier(FieldInsets())
            .frame(height: Theme.control)
            .frame(maxWidth: .infinity)
            .fieldGround()
            .focusRing(focused)
            .overlay {
                if !focused {
                    ClickToType(focus: { ScrubSurface.focus { focused = true } }, part: { Timecode.part(of: $0, at: $1) })
                }
            }
    }

    private var shown: String { mixed ? "" : Timecode.string(value, rate: rate, hours: hours) }

    private func apply() {
        // Left reading what it was showing, nothing was typed. A length that
        // is not a whole number of frames shows rounded down, so committing
        // it would change the clip on a mere click in and out.
        if text != shown, let typed = Timecode.time(text, rate: rate), typed != value || mixed, accepts(typed) { commit(typed) }
        commits += 1
    }
}

/// A colour's fields, Twine's: the square of it, which opens the picker, its
/// hex, and how see-through it is where it can be.
struct ColourFields: View {
    let color: RGBA
    var title = "Colour"
    /// Several clips with different colours, or different opacities: the
    /// field reads `Mixed`.
    var mixed = false
    var mixedOpacity = false
    /// Sets the opacity, 0 to 1. Nil for a colour that is always solid.
    var setOpacity: ((Double) -> Void)? = nil
    let onChange: (RGBA) -> Void
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}

    var body: some View {
        HStack(spacing: Theme.space6) {
            ColorWell(color: color, title: title, onChange: onChange, onBegin: onBegin, onEnd: onEnd)
            HexField(color: color, mixed: mixed, commit: onChange)
            if let setOpacity {
                // Too narrow for `Mixed` and the unit both.
                UnitField(value: color.a * 100, decimals: 0, suffix: mixedOpacity ? "" : "%", accepts: { (0...100).contains($0) },
                          mixed: mixedOpacity) { setOpacity($0 / 100) }
                    .frame(width: Theme.colourOpacity)
                    .accessibilityLabel("Colour opacity")
            }
        }
    }
}

/// A plain square of colour, as high as a field, that opens Twine's colour
/// picker beside the inspector.
struct ColorWell: View {
    let color: RGBA
    /// What the picker's card is called.
    var title = "Colour"
    /// Every step of a drag in the picker. The first arrives after `onBegin`,
    /// and `onEnd` comes when the drag lets go, so a drag is one undo step.
    let onChange: (RGBA) -> Void
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}

    @Environment(MenuHost.self) private var menus
    @Environment(\.projectColours) private var projectColours
    @State private var hovering = false
    @State private var frame: CGRect = .zero

    var body: some View {
        Button {
            // Beside the well, towards the viewer, level with it.
            let x = frame.minX - Theme.cardWidth - Theme.floatGap * 2
            let swatches = projectColours()
            menus.showPopup(at: CGPoint(x: x, y: frame.minY - Theme.pickerLift)) {
                PopupCard(title: title, width: Theme.cardWidth) {
                    ColorPicker(color: color, projectColours: swatches, onChange: onChange, onBegin: onBegin, onEnd: onEnd)
                }
            }
        } label: {
            RoundedRectangle(cornerRadius: Theme.radiusControl)
                .fill(color.opaque)
                .frame(width: Theme.control, height: Theme.control)
                // The hairline answers the pointer, not the fill: a hover that
                // tinted the square would be showing the wrong colour.
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusControl)
                    .strokeBorder(hovering ? Theme.edgeHover : Theme.edge, lineWidth: Theme.hairline))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .accessibilityLabel(title)
    }
}

extension EnvironmentValues {
    /// The colours the open project uses, for the colour picker's swatches.
    @Entry var projectColours = ProjectColours { [] }
}

/// Reads the open project's colours when a colour picker opens. It reads the
/// project as it is then, so one reader is as good as another, and views
/// reading it never need redrawing when the window hands it a new one.
struct ProjectColours: Equatable {
    let read: @MainActor () -> [RGBA]

    init(_ read: @escaping @MainActor () -> [RGBA]) { self.read = read }

    @MainActor func callAsFunction() -> [RGBA] { read() }

    static func == (_: ProjectColours, _: ProjectColours) -> Bool { true }
}

/// Six hex digits after a hash, typed, as Twine's: commits on Return or on
/// leaving the field, filling out a short entry, and puts the old value back
/// if what was typed is not a colour.
struct HexField: View {
    let color: RGBA
    /// Several clips with different colours: reads `Mixed`.
    var mixed = false
    let commit: (RGBA) -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Theme.space2) {
            // In a square as wide as the field is high, as Twine's names are.
            Text("#")
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkTertiary)
                .frame(width: Theme.control, height: Theme.control)
                .accessibilityLabel("Hex colour")
            TextField("", text: $text, prompt: Text(mixed ? UnitField.mixedText : "").foregroundStyle(Theme.inkPrimary))
                .textFieldStyle(.plain)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .autocorrectionDisabled()
                .liftedFieldText()
                .focused($focused)
                .onSubmit(UnitField.returned)
                .onExitCommand {
                    text = shown
                    UnitField.leaveField()
                }
                .onChange(of: focused) { _, now in if !now { apply() } }
                .onAppear { text = shown }
                .onChange(of: shown) { old, now in if !focused || text == old { text = now } }
        }
        .modifier(FieldInsets(identified: true))
        .frame(height: Theme.control)
        .frame(maxWidth: .infinity)
        .fieldGround()
        .focusRing(focused)
        .overlay {
            if !focused { ClickToType { ScrubSurface.focus { focused = true } } }
        }
    }

    private var shown: String { mixed ? "" : color.hex6 }

    private func apply() {
        if var parsed = RGBA(typed: text) {
            // Eight digits carry an opacity (#FF000080, as CSS and Figma
            // write it), which is kept; six or fewer leave the colour's own.
            let carriesAlpha = text.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }.count == 8
            if !carriesAlpha { parsed.a = color.a }
            // Compared as the six digits shown, not as exact numbers, so a
            // click in and out never rounds a colour.
            if parsed.hex6 != color.hex6 || mixed || (carriesAlpha && abs(parsed.a - color.a) > 0.002) { commit(parsed) }
            text = parsed.hex6
        } else {
            text = shown
        }
    }
}
