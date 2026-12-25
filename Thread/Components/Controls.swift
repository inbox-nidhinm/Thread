import SwiftUI
import AppKit
import Theme

/// Label above, then a chunky track the full width of the panel with the value
/// drawn inside its right-hand end. The thumb is the right end of one white
/// pill that grows with the value, not a knob.
///
/// `range` is only what the track spans. Typing a value outside it is allowed
/// everywhere a slider has a field beside it; the pill simply pins at the end.
struct SliderRow<Accessory: View>: View {
    let label: String
    let value: Double
    let range: ClosedRange<Double>
    var readout: (Double) -> String = { "\(Int($0.rounded()))" }
    /// Called on every step of a drag. The first call of a drag comes after
    /// `onBegin`, so the owner can open one continuous undo step.
    var onChange: (Double) -> Void
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    /// Sits at the end of the label's line, such as a stopwatch.
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            HStack(spacing: 0) {
                Text(label)
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                accessory()
            }
            PillTrack(value: value, range: range, readout: readout(value),
                      onChange: onChange, onBegin: onBegin, onEnd: onEnd)
        }
        .padding(.vertical, Theme.space2)
    }
}

private struct PillTrack: View {
    let value: Double
    let range: ClosedRange<Double>
    let readout: String
    var onChange: (Double) -> Void
    var onBegin: () -> Void
    var onEnd: () -> Void

    /// Where in the thumb the drag started, so grabbing it by an edge does not
    /// snap its centre to the pointer. A press on the bare track seeds it with
    /// half the thumb, which makes a click on the track a jump-to.
    @State private var grab: CGFloat?
    @State private var hovering = false

    private let thumbWidth: CGFloat = 16
    private let readoutWidth: CGFloat = 46
    private let inset: CGFloat = 2

    var body: some View {
        GeometryReader { geo in
            let travel = max(geo.size.width - thumbWidth - inset * 2, 1)
            let span = max(range.upperBound - range.lowerBound, .leastNonzeroMagnitude)
            let t = min(max((value - range.lowerBound) / span, 0), 1)
            let fillRight = inset + thumbWidth + travel * CGFloat(t)
            // Once the fill reaches the number, the number goes dark instead of
            // disappearing white on white.
            let onFill = fillRight > geo.size.width - readoutWidth - 4

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.surfaceSunken)
                    .overlay(Capsule().strokeBorder(Theme.borderControl, lineWidth: Theme.hairline))

                // Covered area and handle in one shape, so there is no seam
                // between two fills.
                Capsule()
                    .fill(Theme.fillKnob)
                    .shadow(color: Theme.knobShadow, radius: 1, y: 1)
                    .frame(width: thumbWidth + travel * CGFloat(t), height: Theme.track - inset * 2)
                    .overlay(alignment: .trailing) {
                        RoundedRectangle(cornerRadius: Theme.radiusGrip)
                            .fill(hovering || grab != nil ? Theme.grip : .clear)
                            .frame(width: Theme.gripWidth, height: Theme.gripHeight)
                            .padding(.trailing, thumbWidth / 2 - Theme.gripWidth / 2)
                    }
                    .padding(.leading, inset)

                Text(readout)
                    .font(ThemeFont.label)
                    .monospacedDigit()
                    .foregroundStyle(onFill ? Theme.textOnFill : Theme.inkSecondary)
                    .lineLimit(1)
                    .frame(width: readoutWidth, alignment: .trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, Theme.space10)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let thumbX = inset + travel * CGFloat(t)
                        if grab == nil {
                            let onThumb = g.startLocation.x >= thumbX && g.startLocation.x <= thumbX + thumbWidth
                            grab = onThumb ? g.startLocation.x - thumbX : thumbWidth / 2
                            onBegin()
                        }
                        let x = min(max(g.location.x - (grab ?? 0) - inset, 0), travel)
                        onChange(range.lowerBound + Double(x / travel) * span)
                    }
                    .onEnded { _ in
                        grab = nil
                        onEnd()
                    }
            )
        }
        .frame(height: Theme.track)
    }
}

extension SliderRow where Accessory == EmptyView {
    init(label: String, value: Double, range: ClosedRange<Double>, readout: @escaping (Double) -> String = { "\(Int($0.rounded()))" },
         onChange: @escaping (Double) -> Void, onBegin: @escaping () -> Void = {}, onEnd: @escaping () -> Void = {}) {
        self.init(label: label, value: value, range: range, readout: readout, onChange: onChange,
                  onBegin: onBegin, onEnd: onEnd, accessory: { EmptyView() })
    }
}

/// The switch (the re-DS page's Twine / Switch): a 32 by 20 pill, purple when
/// on and grey when off, its white knob 2 in from the end it rests at.
struct PillToggle: View {
    let isOn: Bool
    /// What it switches, for VoiceOver: the row's name.
    var label = ""
    /// On for some of the layers it stands for and off for others: the knob
    /// rests in the middle.
    var mixed = false
    let toggle: () -> Void

    @State private var hovering = false

    var body: some View {
        let inset = (Theme.switchHeight - Theme.switchKnob) / 2
        Button(action: toggle) {
            ZStack(alignment: mixed ? .center : isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn && !mixed ? (hovering ? Theme.fillAccentHover : Theme.fillAccent) : Theme.fillNeutral)
                Circle()
                    .fill(Theme.fillKnob)
                    .shadow(color: Theme.knobShadow, radius: 1, y: 1)
                    .frame(width: Theme.switchKnob, height: Theme.switchKnob)
                    .padding(.horizontal, inset)
            }
            .frame(width: Theme.switchWidth, height: Theme.switchHeight)
            .animation(.easeOut(duration: 0.16), value: isOn)
            .animation(.easeOut(duration: 0.16), value: mixed)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .accessibilityValue(mixed ? "Mixed" : isOn ? "On" : "Off")
    }
}

struct ToggleRow: View {
    let label: String
    let isOn: Bool
    var mixed = false
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: Theme.space8) {
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            PillToggle(isOn: isOn, label: label, mixed: mixed, toggle: toggle)
        }
        .frame(height: Theme.panelRow)
    }
}

/// A check mark and its name, for a setting that is simply on or off in a
/// section that already names what it is about, such as Clip content. The
/// whole row is the button.
struct CheckRow: View {
    let label: String
    let isOn: Bool
    let toggle: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Theme.space8) {
                RoundedRectangle(cornerRadius: Theme.radiusSwatchMark + 2)
                    .fill(isOn ? Theme.fillAccent : Theme.surfaceElevated)
                    .overlay(RoundedRectangle(cornerRadius: Theme.radiusSwatchMark + 2)
                        .strokeBorder(isOn ? .clear : hovering ? Theme.inkTertiary : Theme.borderControl, lineWidth: Theme.hairline))
                    .overlay {
                        if isOn {
                            IconView(.check, size: Theme.checkbox - 2, lineWidth: Theme.checkStroke)
                                .foregroundStyle(Theme.inkOnAccent)
                        }
                    }
                    .frame(width: Theme.checkbox, height: Theme.checkbox)
                Text(label)
                    .font(ThemeFont.label)
                    .foregroundStyle(hovering ? Theme.inkPrimary : Theme.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: Theme.panelRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The hover highlight of a row that has one highlight for the whole row,
/// moved to the spot under the pointer, as the tool bar and every row of
/// tabs have (`SegmentRow`).
struct GlideHover<Spot: Hashable> {
    /// What the pointer is over.
    var hovered: Spot?
    /// Where the highlight sits: the spot hovered, or after the pointer
    /// leaves, the last one, while it fades there.
    var place: Spot?
}

extension Binding {
    /// Moving from one spot to the next slides the highlight there; coming
    /// onto the row, it appears where the pointer is rather than sliding in
    /// from where it last faded. Leaving waits a moment, since the next
    /// spot's arrival may come just after, and only then fades it, if
    /// nothing has taken it since.
    @MainActor
    func hover<Spot: Hashable>(_ spot: Spot, _ inside: Bool) where Value == GlideHover<Spot> {
        if inside {
            if wrappedValue.hovered == nil {
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { wrappedValue.place = spot }
            }
            withAnimation(Theme.hoverGlide) {
                wrappedValue.place = spot
                wrappedValue.hovered = spot
            }
        } else if wrappedValue.hovered == spot {
            DispatchQueue.main.asyncAfter(deadline: .now() + Theme.hoverLinger) {
                guard wrappedValue.hovered == spot else { return }
                withAnimation(Theme.hoverGlide) { wrappedValue.hovered = nil }
            }
        }
    }
}

/// A switch of mutually exclusive words or icons (the re-DS page's Twine /
/// Tab): a pill track on the sunken ground with a half-point control line
/// and no padding, the chosen side a pill the track's full height, filled
/// and outlined in the control line's colour, its word in the primary ink.
/// Every option is as wide as the others, so nothing moves when the choice
/// changes (the user's request, 11 December 2026: the chosen side hugging
/// its word shifted the row). Unlabelled: it sits under a header that
/// already names it. One hover highlight slides from option to
/// option under the pointer, and the chosen pill slides to the next option
/// picked (the user's choice, 2 October 2026), both drawn behind the row
/// rather than by each option.
struct SegmentRow<Value: Hashable>: View {
    let selection: Value
    let options: [Value]
    let title: (Value) -> String
    /// Drawn in place of each title, which becomes its tooltip.
    var icon: ((Value) -> Icon)? = nil
    /// What VoiceOver and the tooltip say, where the shown title is a sign
    /// (the case setting's em dash for As typed).
    var spoken: ((Value) -> String)? = nil
    var height: CGFloat = Theme.control
    var iconSize: CGFloat = Theme.iconRow
    let select: (Value) -> Void

    @State private var glide = GlideHover<Int>()
    /// Each option's box in the row. The hover and the boxes go by each
    /// option's place in `options`: keyed by the option itself, the compiler
    /// cannot vouch its hashing runs safely where SwiftUI keeps state.
    @State private var frames: [Int: CGRect] = [:]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let option = options[i]
                Segment(title: title(option), spoken: spoken?(option), icon: icon?(option), iconSize: iconSize, isOn: option == selection,
                        isHovered: glide.hovered == i) { select(option) }
                    .onHover { $glide.hover(i, $0) }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(segmentSpace)) } action: { frames[i] = $0 }
            }
        }
        .coordinateSpace(.named(segmentSpace))
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if let place = glide.place, let box = frames[place], options.firstIndex(of: selection) != place {
                    highlight(Theme.fillHighlight, box)
                        .opacity(glide.hovered == nil ? 0 : 1)
                }
                if let i = options.firstIndex(of: selection), let box = frames[i] {
                    highlight(Theme.borderControl, box)
                        .overlay(alignment: .topLeading) {
                            Capsule().strokeBorder(Theme.borderControl, lineWidth: Theme.hairline)
                                .frame(width: box.width, height: box.height)
                                .offset(x: box.minX, y: box.minY)
                        }
                }
            }
        }
        // The chosen pill and its words change together.
        .animation(Theme.hoverGlide, value: selection)
        .frame(height: height)
        .background(Capsule().fill(Theme.surfaceSunken))
        .overlay(Capsule().strokeBorder(Theme.borderControl, lineWidth: Theme.hairline))
    }

    private func highlight(_ fill: Color, _ box: CGRect) -> some View {
        Capsule()
            .fill(fill)
            .frame(width: box.width, height: box.height)
            .offset(x: box.minX, y: box.minY)
    }
}

/// The space a `SegmentRow` measures its options in. Outside the generic
/// type, which cannot hold a stored constant.
nonisolated private let segmentSpace = "segments"

/// One option of a `SegmentRow`, which draws its highlights.
private struct Segment: View {
    let title: String
    var spoken: String? = nil
    var icon: Icon? = nil
    var iconSize: CGFloat = Theme.iconRow
    let isOn: Bool
    let isHovered: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let icon {
                    IconView(icon, size: iconSize)
                } else {
                    Text(title)
                        .font(ThemeFont.label)
                        .lineLimit(1)
                        .padding(.horizontal, Theme.space6)
                }
            }
                .foregroundStyle(isOn || isHovered ? Theme.inkPrimary : Theme.inkSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tip(icon == nil ? spoken ?? "" : title)
        .accessibilityLabel(spoken ?? title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A number with its name inside the box, such as `W 1920`.
///
/// Values arrive as a plain number and leave through `commit`, so every edit
/// reaches the document as a command. The field never clamps to a slider's
/// range: anything `accepts` allows is taken. A suffix such as `s` or `%` is
/// shown after the number and may be typed or left off.
struct UnitField: View {
    var unit: String = ""
    /// Drawn in place of the name, such as the arc on a joined arc field.
    var icon: Icon? = nil
    /// What the field is, in one or two words: its tooltip, which points at
    /// the letters or the icon. None for a field with its name beside it.
    var name: String = ""
    /// Square inside a `JoinedFields`, which rounds the whole.
    var corner: CGFloat = Theme.radiusControl
    let value: Double
    var decimals: Int = 0
    var suffix: String = ""
    /// How much a point of dragging across the field changes it; nil is
    /// `ScrubSurface.step(for:)`.
    var step: Double? = nil
    var accepts: (Double) -> Bool = { _ in true }
    /// Several layers with different values: reads `Mixed` until a number
    /// is typed, nudged or dragged, which `value` starts from.
    var mixed = false
    /// For a field standing for several layers: a typed change to the number
    /// (`+10`, `*2`) goes to each from its own, where `commit` would give
    /// them all one. Nil for a field with one number behind it.
    var commitEach: (((Double) -> Double) -> Void)? = nil
    /// A word some numbers read as, such as `C` for a centred pan, and the
    /// words that may be typed for numbers (`L20`, `-inf`).
    var word: ((Double) -> String?)? = nil
    var reads: ((String) -> Double?)? = nil
    let commit: (Double) -> Void

    @State private var text = ""
    /// Counts commits, so the field can read the value back after each.
    @State private var commits = 0
    @FocusState private var focused: Bool
    @Environment(\.scrubbing) private var scrubbing

    var body: some View {
        HStack(spacing: Theme.space6) {
            if let icon {
                IconView(icon, size: Theme.iconRow)
                    .foregroundStyle(Theme.inkTertiary)
                    .tip(name)
            } else if !unit.isEmpty {
                // Never cut short: the number gives way first.
                Text(unit)
                    .font(ThemeFont.unit)
                    .foregroundStyle(Theme.inkTertiary)
                    .fixedSize()
                    .tip(name)
            }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(ThemeFont.label)
                .monospacedDigit()
                .foregroundStyle(Theme.inkPrimary)
                .liftedFieldText()
                .focused($focused)
                .onSubmit(UnitField.returned)
                .onExitCommand {
                    text = shown(value)
                    Self.leaveField()
                }
                .onChange(of: focused) { _, now in
                    if now && mixed { text = "" }
                    if !now { apply() }
                }
                .onAppear { text = shown(value) }
                // Follows the value unless the field holds typing of its own.
                .onChange(of: value) { old, now in
                    if !focused || text == format(old) || text == Self.mixedText { text = shown(now) }
                }
                // After a commit, what the project took, which is not always
                // what was typed: a time lands on a frame, a number is held
                // to a limit, a change is refused. Read a turn later, when
                // `value` is the new one.
                .onChange(of: commits) { _, _ in text = shown(value) }
                .onChange(of: mixed) { if !focused { text = shown(value) } }
                .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                    nudge(by: ArrowNudge.amount(press, step: step, suffix: suffix))
                    return .handled
                }
            // The unit stays put at the end, typed or not.
            if !suffix.isEmpty { UnitSuffix(suffix) }
        }
        .modifier(FieldInsets(trailingPart: true))
        .frame(height: Theme.control)
        .frame(maxWidth: .infinity)
        .fieldGround(corner: corner)
        .focusRing(focused, corner: corner)
        // A click anywhere in the box, its letter included, starts typing;
        // a drag across it changes the number.
        .overlay {
            if !focused {
                ScrubSurface(start: { value }, step: step ?? ScrubSurface.step(for: suffix), accepts: accepts,
                             commit: commit, focus: { ScrubSurface.focus { focused = true } }, scrubbing: scrubbing,
                             name: name, identifier: icon != nil ? Theme.iconRow + Theme.space10 * 2 : unit.isEmpty ? nil : Theme.control)
            }
        }
    }

    /// The number alone: its unit is drawn beside it.
    private func format(_ v: Double) -> String {
        if let word = word?(v) { return word }
        return decimals == 0 ? String(Int(saturating: v.rounded())) : Self.trimmed(v, decimals)
    }

    /// Whether a typed or dragged number is one a project can hold: finite,
    /// and within the limit files, pastes and AI apps are held to. Past
    /// it, whole numbers no longer fit an `Int` (typing twenty digits
    /// stopped the app) and drawing has nothing sensible to do.
    static func holds(_ v: Double) -> Bool { v.isFinite && abs(v) <= FileSafety.limit }

    static let mixedText = "Mixed"

    /// What the field reads while nothing is typed in it.
    private func shown(_ v: Double) -> String { mixed ? Self.mixedText : format(v) }

    /// Up or down arrow: from the number typed (or showing) by `delta`.
    private func nudge(by delta: Double) {
        let from = number(in: text) ?? value
        let v = ArrowNudge.rounded(from + delta, decimals: decimals)
        guard UnitField.holds(v), accepts(v) else { NSSound.beep(); return }
        if mixed || abs(v - value) > .ulpOfOne { commit(v) }
        text = format(v)
    }

    /// The typed text as a number, its unit left off.
    private func number(in text: String) -> Double? {
        var typed = text.trimmingCharacters(in: .whitespaces)
        if !suffix.isEmpty, typed.hasSuffix(suffix) { typed.removeLast(suffix.count) }
        if let read = reads?(typed.trimmingCharacters(in: .whitespaces)) { return read }
        return NumberExpression.value(of: typed, from: value)
    }

    /// Up to `decimals` places, with trailing zeros dropped, so 5 reads `5`
    /// and 2.5 reads `2.5` rather than `2.50`.
    static func trimmed(_ v: Double, _ decimals: Int) -> String {
        var s = String(format: "%.\(decimals)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    private func apply() {
        var typed = text.trimmingCharacters(in: .whitespaces)
        if !suffix.isEmpty, typed.hasSuffix(suffix) { typed.removeLast(suffix.count) }
        typed = typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        // Left reading what it was showing, nothing was typed. The number
        // shown is often rounded (100.25 reads 100.2), so committing it would
        // change the value on a mere click in and out, and with several
        // layers or actions selected give them all the first one's.
        let untouched = !mixed && typed == format(value)
        // Several layers and a change typed (`+10`, `*2`): each takes it
        // from its own number.
        if !untouched, let commitEach, let change = NumberExpression.change(in: typed) {
            commitEach(change)
            text = shown(value)
            commits += 1
            return
        }
        // A sum (`100+20`) or a change to the number there (`*2`) is worked
        // out first. Past the field's range, the nearest number it takes
        // (150% is 100%), as dragging rests at the limit: the old number
        // used to come back without a word.
        let typedNumber = reads?(typed) ?? NumberExpression.value(of: typed, from: value)
        let number = untouched ? nil : typedNumber.flatMap { v in
            Self.holds(v) ? (accepts(v) ? v : Self.nearest(to: v, from: value, decimals: decimals, accepts: accepts)) : nil
        }
        if let v = number, mixed || abs(v - value) > .ulpOfOne {
            commit(v)
            // The new value, not `value`: that still holds the old one until
            // the view updates, and showing it would put the old number back
            // the moment the field lost focus.
            text = format(v)
            commits += 1
        } else {
            // A number that is no use at all says so.
            if !untouched, typedNumber != nil, number == nil { NSSound.beep() }
            text = shown(value)
        }
    }

    /// The number nearest `wanted` that a field takes, looking between it
    /// and `current` (which the field holds, so takes): found by halving,
    /// as a field's range is only known by asking. Nil when nothing nearer
    /// than `current` is taken, or the limit itself is not (a field that
    /// must stay above zero).
    static func nearest(to wanted: Double, from current: Double, decimals: Int, accepts: (Double) -> Bool) -> Double? {
        guard current.isFinite, accepts(current) else { return nil }
        var taken = current, refused = wanted
        for _ in 0..<60 {
            let middle = (taken + refused) / 2
            if accepts(middle) { taken = middle } else { refused = middle }
        }
        let rounded = ArrowNudge.rounded(taken, decimals: max(decimals, 3))
        guard accepts(rounded), abs(rounded - current) > 1e-9 else { return nil }
        return rounded
    }

    /// Return or Escape in a field: the keyboard goes back to the timeline,
    /// so the next key is a shortcut again. Leaving is what commits, as a
    /// click elsewhere does, so Return only leaves (committing first as well
    /// would add a typed `+10` twice), and Escape puts the old value back
    /// before it does.
    static func leaveField() {
        let window = MainWindow.window
        window.makeFirstResponder(window.preferredResponder)
    }

    /// Return in a field, a turn later: AppKit gives a field its keyboard
    /// back after Return when nothing else has taken it, as in the cards,
    /// where nothing behind may.
    static func returned() { DispatchQueue.main.async { leaveField() } }
}

/// A number that may be left empty. Empty shows `placeholder` greyed, the
/// value the field falls back to; typing a number sets it, and deleting the
/// number empties it again.
struct OptionalField: View {
    var unit: String = ""
    /// Drawn in place of the name, as in `UnitField`.
    var icon: Icon? = nil
    let value: Double?
    let placeholder: Double
    var decimals: Int = 0
    var suffix: String = ""
    var step: Double? = nil
    var accepts: (Double) -> Bool = { _ in true }
    /// Several layers with different values: greyed `Mixed` in place of the
    /// placeholder, with `value` nil.
    var mixed = false
    /// Nil when the field is emptied.
    let commit: (Double?) -> Void

    @State private var text = ""
    @State private var commits = 0
    @FocusState private var focused: Bool
    @Environment(\.scrubbing) private var scrubbing

    var body: some View {
        HStack(spacing: Theme.space6) {
            if let icon {
                IconView(icon, size: Theme.iconRow)
                    .foregroundStyle(Theme.inkTertiary)
            } else if !unit.isEmpty {
                // Never cut short: the number gives way first.
                Text(unit)
                    .font(ThemeFont.unit)
                    .foregroundStyle(Theme.inkTertiary)
                    .fixedSize()
            }
            TextField("", text: $text, prompt: Text(mixed ? UnitField.mixedText : format(placeholder)).foregroundStyle(Theme.inkTertiary))
                .textFieldStyle(.plain)
                .font(ThemeFont.label)
                .monospacedDigit()
                .foregroundStyle(Theme.inkPrimary)
                .liftedFieldText()
                .focused($focused)
                .onSubmit(UnitField.returned)
                .onExitCommand {
                    text = value.map(format) ?? ""
                    UnitField.leaveField()
                }
                .onChange(of: focused) { _, now in if !now { apply() } }
                .onAppear { text = value.map(format) ?? "" }
                .onChange(of: value) { old, now in
                    if !focused || text == (old.map(format) ?? "") { text = now.map(format) ?? "" }
                }
                // After a commit, what the project took (see `UnitField`).
                .onChange(of: commits) { _, _ in text = value.map(format) ?? "" }
                .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                    nudge(by: ArrowNudge.amount(press, step: step, suffix: suffix))
                    return .handled
                }
            if !suffix.isEmpty { UnitSuffix(suffix) }
        }
        .padding(.leading, Theme.space10)
        .padding(.trailing, Theme.space8)
        .frame(height: Theme.control)
        .frame(maxWidth: .infinity)
        .fieldGround()
        .focusRing(focused)
        // A click starts typing; a drag changes the number, from the one
        // it falls back to while empty.
        .overlay {
            if !focused {
                ScrubSurface(start: { value ?? placeholder }, step: step ?? ScrubSurface.step(for: suffix),
                             accepts: accepts, commit: { commit($0) },
                             focus: { ScrubSurface.focus { focused = true } }, scrubbing: scrubbing)
            }
        }
    }

    private func format(_ v: Double) -> String {
        decimals == 0 ? String(Int(saturating: v.rounded())) : UnitField.trimmed(v, decimals)
    }

    /// Up or down arrow: from the number typed, or the one it falls back to
    /// while empty, by `delta`.
    private func nudge(by delta: Double) {
        var typed = text.trimmingCharacters(in: .whitespaces)
        if !suffix.isEmpty, typed.hasSuffix(suffix) { typed.removeLast(suffix.count) }
        let from = NumberExpression.value(of: typed, from: value ?? placeholder) ?? value ?? placeholder
        let v = ArrowNudge.rounded(from + delta, decimals: decimals)
        guard UnitField.holds(v), accepts(v) else { NSSound.beep(); return }
        if value.map({ abs($0 - v) > .ulpOfOne }) ?? true { commit(v) }
        text = format(v)
    }

    private func apply() {
        var typed = text.trimmingCharacters(in: .whitespaces)
        if !suffix.isEmpty, typed.hasSuffix(suffix) { typed.removeLast(suffix.count) }
        typed = typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if typed.isEmpty {
            if value != nil { commit(nil) }
            text = ""
        } else if let typedNumber = NumberExpression.value(of: typed, from: value ?? placeholder), UnitField.holds(typedNumber),
                  let v = accepts(typedNumber) ? typedNumber
                      : UnitField.nearest(to: typedNumber, from: value ?? placeholder, decimals: decimals, accepts: accepts) {
            // Left reading what it was showing, nothing was typed: the
            // number shown may be rounded, and must not replace the value.
            if value.map({ typed != format($0) && abs($0 - v) > .ulpOfOne }) ?? true {
                commit(v)
                commits += 1
            }
            text = format(v)
        } else {
            if NumberExpression.value(of: typed, from: value ?? placeholder) != nil { NSSound.beep() }
            text = value.map(format) ?? ""
        }
    }
}

/// The up and down arrows in a number field, as in Figma: a step each
/// press, eight with Shift. A step is a whole unit (a pixel, a degree, a
/// percent), a tenth of a second for times, or the field's own finer step
/// where it has one (an easing curve's numbers, which run from 0 to 1).
enum ArrowNudge {
    static let shiftTimes: Double = 8

    static func amount(_ press: KeyPress, step: Double?, suffix: String) -> Double {
        let one = step ?? (suffix == "s" ? 0.1 : 1)
        let size = press.modifiers.contains(.shift) ? one * shiftTimes : one
        return press.key == .upArrow ? size : -size
    }

    /// Held to the places the field shows, so tenths added over and over
    /// never drift to 0.30000000000000004.
    static func rounded(_ v: Double, decimals: Int) -> Double {
        let scale = pow(10, Double(max(decimals, 0)))
        return (v * scale).rounded() / scale
    }
}

/// A name on the left and a control filling the rest, for rows where the
/// control cannot carry its own name.
struct LabeledRow<Content: View>: View {
    let label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: Theme.space8) {
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
                .frame(width: Theme.labelWidth, alignment: .leading)
            content()
        }
        .frame(height: Theme.panelRow)
    }
}

/// A name above and controls filling the whole width under it, as Easing
/// sits over its menu: for rows of two fields that need the room, such as
/// an action's From and To.
struct StackedRow<Accessory: View, Content: View>: View {
    let label: String
    /// When set, the name is a menu of these, such as To or By.
    var menu: [MenuEntry]? = nil
    /// Swaps an action's From and To: a button in the button column level
    /// with the name, between the two rows.
    var swap: (() -> Void)? = nil
    /// A button that acts on the fields, such as emptying them or linking
    /// them, in the button column level with them.
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    init(label: String, menu: [MenuEntry]? = nil, swap: (() -> Void)? = nil, @ViewBuilder accessory: @escaping () -> Accessory,
         @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.menu = menu
        self.swap = swap
        self.accessory = accessory
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            HStack(spacing: Theme.space4) {
                if let menu {
                    MenuLabel(title: label, entries: menu)
                } else {
                    Text(label)
                        .font(ThemeFont.label)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .rowButton { if let swap { SwapButton(action: swap) } }
            .frame(height: 14)
            if Accessory.self == EmptyView.self {
                fields
            } else {
                fields.rowButton { accessory() }
            }
        }
    }

    private var fields: some View {
        HStack(spacing: Theme.space8) { content() }
            .frame(height: Theme.panelRow)
    }
}

extension StackedRow where Accessory == EmptyView {
    init(label: String, menu: [MenuEntry]? = nil, swap: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.init(label: label, menu: menu, swap: swap, accessory: { EmptyView() }, content: content)
    }
}

/// Swaps an action's From and To, so it plays backwards.
struct SwapButton: View {
    let action: () -> Void

    var body: some View {
        IconButton(icon: .swap, help: "Swap", action: action)
    }
}

/// A row's name that is also a menu: the name with a small chevron, lighter
/// under the pointer, opening its choices just below it.
struct MenuLabel: View {
    let title: String
    let entries: [MenuEntry]

    @Environment(MenuHost.self) private var menus
    @State private var frame: CGRect = .zero
    @State private var hovering = false

    var body: some View {
        Button {
            menus.show(entries, at: CGPoint(x: frame.minX, y: frame.maxY + 4))
        } label: {
            HStack(spacing: Theme.space2) {
                Text(title)
                    .font(ThemeFont.label)
                    .lineLimit(1)
                IconView(.chevronDown, size: 11)
            }
            .foregroundStyle(hovering ? Theme.inkPrimary : Theme.inkSecondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

struct ReadoutRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: Theme.space8) {
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
            Spacer(minLength: 0)
            Text(value)
                .font(ThemeFont.caption)
                .foregroundStyle(Theme.inkTertiary)
        }
        .frame(height: 20)
    }
}

/// Between one section and the next, running the panel's full width.
struct PanelDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.borderHairline)
            .frame(height: Theme.hairline)
    }
}

/// A section's name, and when it folds, a chevron that says which way it is.
/// The whole row is the button when it folds, so a click anywhere on it works.
struct SectionHeader: View {
    let title: String
    /// From the panel's side to the title: the panel's padding, or further
    /// in where the panel sets its own (the layers panel).
    var inset: CGFloat = Theme.panelPad
    var isOpen: Bool? = nil
    var toggle: () -> Void = {}

    var body: some View {
        if isOpen != nil {
            Button { withAnimation(.easeOut(duration: 0.14)) { toggle() } } label: { row }
                .buttonStyle(.plain)
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: Theme.space6) {
            Text(title)
                .font(ThemeFont.labelStrong)
                .foregroundStyle(Theme.inkPrimary)
            Spacer(minLength: 0)
            if let isOpen {
                IconView(.chevronDown, size: Theme.iconRow)
                    .foregroundStyle(Theme.inkSecondary)
                    .rotationEffect(.degrees(isOpen ? 0 : -90))
            }
        }
        .padding(.leading, inset)
        .padding(.trailing, Theme.panelPad)
        .frame(height: Theme.button)
        .contentShape(Rectangle())
    }
}

/// A whole number with minus and plus either side, for counts where a slider
/// would be silly: a polygon's sides, a star's points.
struct StepRow: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    let commit: (Int) -> Void

    var body: some View {
        HStack(spacing: Theme.space8) {
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: Theme.labelWidth, alignment: .leading)
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                StepButton(icon: .minus, disabled: value <= range.lowerBound) { commit(max(range.lowerBound, value - 1)) }
                Text("\(value)")
                    .font(ThemeFont.label)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkPrimary)
                    .frame(width: 28)
                StepButton(icon: .plus, disabled: value >= range.upperBound) { commit(min(range.upperBound, value + 1)) }
            }
            .fieldGround()
        }
        .frame(height: Theme.panelRow)
    }
}

private struct StepButton: View {
    let icon: Icon
    let disabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            IconView(icon, size: Theme.iconRow)
                .foregroundStyle(disabled ? Theme.inkTertiary.opacity(0.4)
                                 : hovering ? Theme.inkPrimary : Theme.inkSecondary)
                .frame(width: Theme.rowIconButton, height: Theme.control)
                .background(RoundedRectangle(cornerRadius: Theme.radiusControl)
                    .fill(hovering && !disabled ? Theme.fillHighlight : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
    }
}

/// A section's title with actions at its end, such as adding a fill. For
/// sections that do not fold.
struct HeaderRow<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(spacing: Theme.space2) {
            Text(title)
                .font(ThemeFont.labelStrong)
                .foregroundStyle(Theme.inkPrimary)
            Spacer(minLength: 0)
            accessory()
        }
        .padding(.leading, Theme.panelPad)
        .padding(.trailing, Theme.buttonInset)
        .frame(height: Theme.button)
    }
}

// MARK: - The inspector's grid

/// Lifts a text field's text by `Theme.fieldTextLift` screen pixels, so what
/// is typed sits centred in its box as a label's words do.
private struct LiftedFieldText: ViewModifier {
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        content.offset(y: -Theme.fieldTextLift / max(scale, 1))
    }
}

extension View {
    func liftedFieldText() -> some View { modifier(LiftedFieldText()) }
}

extension View {
    /// A section's body on the inspector's grid: its rows start and stop at
    /// the panel's inset. A row with a button (`rowButton`) stops short of
    /// the button column, which lines up with the section headers' add and
    /// remove buttons; a row without one takes the whole width (the user's
    /// choice, 30 November 2026).
    func gridBody() -> some View {
        padding(.horizontal, Theme.panelPad)
    }

    /// A section's space under its rows. A section with nothing but its
    /// header (no stroke, no effects) splits it above and below instead, so
    /// the name sits centred between the dividers, at the same height.
    func sectionPadding(empty: Bool = false) -> some View {
        padding(.top, empty ? Theme.panelPad / 2 : 0)
            .padding(.bottom, empty ? Theme.panelPad / 2 : Theme.panelPad)
    }

    /// A row with a button that acts on it, placed in the button column
    /// level with the row: the row stops short of the column, and the
    /// button reaches out past the grid body's inset to `buttonInset`, where
    /// the headers' buttons sit.
    func rowButton<Button: View>(alignment: VerticalAlignment = .center,
                                 @ViewBuilder _ button: () -> Button) -> some View {
        HStack(alignment: alignment, spacing: Theme.columnGap) {
            frame(maxWidth: .infinity)
            // Holds the column's width even when the button is not showing,
            // so a row whose button comes and goes keeps its width.
            ZStack {
                Color.clear.frame(width: Theme.iconButton, height: 1)
                button()
            }
            .frame(width: Theme.iconButton)
        }
        .padding(.trailing, Theme.buttonInset - Theme.panelPad)
    }

    /// A row that stops short of the button column with no button in it:
    /// a field alone in half a row under rows that have buttons, so it
    /// stays as wide as the fields above it.
    func holdsButtonColumn() -> some View {
        rowButton { EmptyView() }
    }
}

/// Several fields joined into one box, as Figma's fill row holds a colour's
/// hex and its opacity in one field. The fields inside draw no box of their
/// own (`fieldGround` reads `joinedField`), so give them `corner: 0`.
struct JoinedFields<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 0) { content() }
            .environment(\.joinedField, true)
            .fieldGround()
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusControl))
    }
}

extension EnvironmentValues {
    /// Inside a `JoinedFields`, whose box the fields share.
    @Entry var joinedField = false
}

/// A number field's unit, such as px or %, fixed at its end.
struct UnitSuffix: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(ThemeFont.unit)
            .foregroundStyle(Theme.inkTertiary)
            .lineLimit(1)
            .fixedSize()
    }
}

extension View {
    /// A field's box (the re-DS page's Twine / Field): the elevated surface
    /// with a half-point line fainter than the panels' hairline. Nothing
    /// inside a `JoinedFields`, which draws one box round them all.
    func fieldGround(corner: CGFloat = Theme.radiusControl) -> some View {
        modifier(FieldGround(corner: corner))
    }

    /// A line in the accent round a field while it has the keyboard,
    /// so it is plain which one is being typed in.
    func focusRing(_ isFocused: Bool, corner: CGFloat = Theme.radiusControl) -> some View {
        overlay(RoundedRectangle(cornerRadius: corner)
            .strokeBorder(isFocused ? Theme.inkAccent : .clear, lineWidth: Theme.hairline * 2))
    }
}

private struct FieldGround: ViewModifier {
    let corner: CGFloat
    @Environment(\.joinedField) private var joined

    func body(content: Content) -> some View {
        if joined {
            content
        } else {
            content
                .background(RoundedRectangle(cornerRadius: corner).fill(Theme.surfaceElevated))
                .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Theme.borderField, lineWidth: Theme.hairline))
        }
    }
}

/// A field's insets: 10 before its words and 8 after, as Figma's field
/// has. Inside a `JoinedFields` the fields after the first sit closer, as
/// the trailing part of one field (a fill's opacity after its hex).
/// `identified` is for a field whose name has a square of its own at the
/// start, which sits flush with the box.
struct FieldInsets: ViewModifier {
    var trailingPart = false
    var identified = false
    @Environment(\.joinedField) private var joined

    func body(content: Content) -> some View {
        content
            .padding(.leading, identified ? 0 : joined ? (trailingPart ? Theme.space6 : Theme.space10) : Theme.space10)
            .padding(.trailing, joined && !trailingPart ? 0 : Theme.space8)
    }
}

// MARK: - Dragging numbers

/// What a number field's drag reports to, so the whole drag undoes as one
/// step. The inspector sets it; a field without it still drags, a step at
/// a time.
struct Scrubbing {
    let begin: (String) -> Void
    let end: () -> Void
}

extension EnvironmentValues {
    @Entry var scrubbing: Scrubbing? = nil
}

/// Laid over a number field while it is not being typed in: a drag across
/// it changes the number, as in Figma, and a click without a drag starts
/// typing with the number selected. Shift moves ten times as fast, Option a
/// tenth as fast. An AppKit view rather than a SwiftUI gesture, so every
/// press lands and the pointer stays the resize arrows throughout. The
/// pointer never meets the screen's edge while dragging (`ScrubPointer`).
struct ScrubSurface: NSViewRepresentable {
    let start: () -> Double
    let step: Double
    let accepts: (Double) -> Bool
    let commit: (Double) -> Void
    let focus: () -> Void
    let scrubbing: Scrubbing?
    /// What the field is, in a word or two: the tooltip over all of it.
    var name = ""
    /// How much of the field's start its letters or icon take, which the
    /// tooltip points at. Nil points at the whole field.
    var identifier: CGFloat? = nil

    /// Seconds move by hundredths a point; everything else by whole units:
    /// pixels, degrees, percent.
    static func step(for suffix: String) -> Double { suffix == "s" ? 0.01 : 1 }

    /// Gives the field the keyboard, then selects its number, so typing
    /// replaces it, as a click in Figma does.
    @MainActor static func focus(_ take: @escaping () -> Void) {
        take()
        DispatchQueue.main.async { NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil) }
    }

    func makeNSView(context: Context) -> ScrubView { ScrubView() }

    func updateNSView(_ view: ScrubView, context: Context) { view.surface = self }
}

/// Laid over a text field while it is not being typed in, so a click
/// gives it the keyboard with everything in it selected (through
/// `ScrubSurface.focus`), rather than a caret where the click landed.
struct ClickToType: NSViewRepresentable {
    let focus: () -> Void
    /// Which part of the text a click selects, given the text and the place
    /// in it nearest the pointer. Nil selects everything.
    var part: ((String, Int) -> NSRange)?

    func makeNSView(context: Context) -> ClickToTypeView { ClickToTypeView() }

    func updateNSView(_ view: ClickToTypeView, context: Context) {
        view.focus = focus
        view.part = part
    }
}

final class ClickToTypeView: NSView {
    var focus: (() -> Void)?
    var part: ((String, Int) -> NSRange)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    // Set on every move too, as `ScrubView` does, since SwiftUI puts its
    // arrow back.
    override func cursorUpdate(with event: NSEvent) { Cursors.text.set() }
    override func mouseMoved(with event: NSEvent) { Cursors.text.set() }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        // Kept from here: the view goes as soon as the field has the keyboard.
        let window = window, point = event.locationInWindow, part = part
        focus?()
        guard let part else { return }
        // After `ScrubSurface.focus` has selected everything.
        DispatchQueue.main.async {
            guard let editor = window?.firstResponder as? NSTextView else { return }
            let place = editor.characterIndexForInsertion(at: editor.convert(point, from: nil))
            editor.setSelectedRange(part(editor.string, place))
        }
    }
}

final class ScrubView: NSView {
    var surface: ScrubSurface? {
        didSet { if surface?.name != oldValue?.name || surface?.identifier != oldValue?.identifier { setTip() } }
    }
    /// The pointer is on the field, where a press would reach it.
    private var pointerInside = false

    private var pressX: CGFloat = 0
    private var lastX: CGFloat = 0
    /// The number as dragged, before rounding; nil until the pointer has
    /// moved far enough to count as a drag rather than a click.
    private var raw: Double?
    private var committed: Double = 0
    /// A press that moves less than this is a click.
    private let deadZone: CGFloat = 3
    /// The stand-in pointer while the real one is held still, nil when it
    /// is not (a posted drag, or the test copy).
    private var pointer: ScrubPointer?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .mouseMoved, .mouseEnteredAndExited,
                                                              .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    // SwiftUI puts its arrow back as the pointer moves, so the pointer is set
    // on every move, not only by a cursor rect.
    override func cursorUpdate(with event: NSEvent) { Cursors.resizeHorizontal.set() }
    override func mouseMoved(with event: NSEvent) {
        Cursors.resizeHorizontal.set()
        followTip(event)
    }

    override func mouseEntered(with event: NSEvent) { followTip(event) }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        setTip()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            pointerInside = false
            Tips.shared.leave(self)
        }
    }

    /// The field's name as its tooltip. The drag surface lies over the field,
    /// so it shows the tooltip itself, and only while a press here would reach
    /// it: not under a menu or a card drawn over it.
    private func followTip(_ event: NSEvent) {
        pointerInside = (window as? ChromelessWindow).map { $0.viewUnder(event.locationInWindow) === self } ?? true
        setTip()
    }

    private func setTip() {
        guard pointerInside, let surface, !surface.name.isEmpty, window != nil else { return Tips.shared.leave(self) }
        let target = surface.identifier.map { NSRect(x: 0, y: 0, width: min($0, bounds.width), height: bounds.height) }
        Tips.shared.enter(self, view: self, text: surface.name, target: target, isField: true)
    }

    override func mouseDown(with event: NSEvent) {
        pressX = event.locationInWindow.x
        lastX = pressX
        raw = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let surface else { return }
        let x = event.locationInWindow.x
        // The drag's first step: the stand-in starts where the pointer
        // already is, so this step's movement is not counted again.
        let starting = raw == nil
        if raw == nil {
            guard abs(x - pressX) > deadZone else { return }
            let start = surface.start()
            raw = start
            committed = start
            lastX = x
            surface.scrubbing?.begin("Change Value")
            // Only a real mouse moves the real pointer: posted drags carry
            // no movement of their own, and must never hold it still.
            #if !SELFTEST
            if event.deltaX != 0 || event.deltaY != 0 { pointer = ScrubPointer(at: NSEvent.mouseLocation, on: window?.screen) }
            #endif
        }
        Cursors.resizeHorizontal.set()
        // Held still, the pointer's place never changes: the mouse's own
        // movement drives the number, and the stand-in shows where it goes.
        var moved = x - lastX
        if let pointer, !starting {
            moved = event.deltaX
            pointer.move(by: event.deltaX, event.deltaY)
        }
        let flags = event.modifierFlags
        let fine = flags.contains(.option)
        let speed = flags.contains(.shift) ? 10 : fine ? 0.1 : 1
        let quantum = surface.step * (fine ? 0.1 : 1)
        var value = ((raw ?? committed) + Double(moved) * surface.step * speed)
        lastX = x
        value = (value / quantum).rounded() * quantum
        // Past a limit, it rests on the last value the field takes, so
        // dragging back moves it again at once.
        if !surface.accepts(value) {
            let back = committed > value ? quantum : -quantum
            var tries = 0
            while !surface.accepts(value) && tries < 10_000 {
                value += back
                tries += 1
            }
            if !surface.accepts(value) { value = committed }
        }
        raw = value
        guard abs(value - committed) > quantum / 2 else { return }
        committed = value
        surface.commit(value)
    }

    override func mouseUp(with event: NSEvent) {
        if raw == nil {
            surface?.focus()
        } else {
            surface?.scrubbing?.end()
        }
        raw = nil
        releasePointer()
    }

    // Taken away mid-drag (the inspector rebuilt, or the drag reached the
    // value that hides its own row), the pointer is let go all the same: it
    // must never stay hidden and held. The drag's undo step is closed too:
    // the mouse-up may never reach a view that has gone, and a step left
    // open takes in every edit after it, none of them undoable or saved.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        if raw != nil {
            surface?.scrubbing?.end()
            raw = nil
        }
        releasePointer()
    }

    private func releasePointer() {
        pointer?.release()
        pointer = nil
    }
}

/// While a number is dragged, the real pointer is hidden and held where
/// it is, so it never meets the edge of the screen and a drag can go on as
/// far as the number needs, as in Figma (5 October 2026). A stand-in, the
/// same resize arrows in a small window of its own, follows the mouse's
/// movement and comes back in from the opposite edge when it leaves one;
/// letting go puts the real pointer where the stand-in is. A local monitor
/// also lets go at any mouse up, wherever it lands, so the pointer is never
/// left held.
@MainActor
final class ScrubPointer {
    private var place: CGPoint
    private let bounds: CGRect
    private let window: NSWindow
    private let hotSpot: CGPoint
    private var monitor: Any?
    private var released = false

    /// Holds the pointer at `start` (screen points, y up), on `screen`.
    init(at start: CGPoint, on screen: NSScreen?) {
        place = start
        bounds = (screen ?? NSScreen.screens.first { $0.frame.contains(start) } ?? NSScreen.main)?.frame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let cursor = Cursors.resizeHorizontal
        hotSpot = cursor.hotSpot
        let size = cursor.image.size
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        let image = NSImageView(frame: CGRect(origin: .zero, size: size))
        image.image = cursor.image
        window.contentView = image
        CGAssociateMouseAndMouseCursorPosition(0)
        NSCursor.hide()
        place(window)
        window.orderFrontRegardless()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            self?.release()
            return event
        }
    }

    /// Follows the mouse's movement (AppKit's deltas, y down), coming back
    /// in from the far side past an edge.
    func move(by dx: CGFloat, _ dy: CGFloat) {
        place.x += dx
        place.y -= dy
        if place.x >= bounds.maxX { place.x -= bounds.width }
        if place.x < bounds.minX { place.x += bounds.width }
        if place.y >= bounds.maxY { place.y -= bounds.height }
        if place.y < bounds.minY { place.y += bounds.height }
        place(window)
    }

    /// Puts the real pointer where the stand-in is and shows it again.
    func release() {
        guard !released else { return }
        released = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        window.orderOut(nil)
        // The display's own coordinates run down from the top of the main screen.
        let top = NSScreen.screens.first?.frame.maxY ?? bounds.maxY
        CGWarpMouseCursorPosition(CGPoint(x: place.x, y: top - place.y))
        // Associating again also ends the moment the system ignores the
        // mouse after a warp.
        CGAssociateMouseAndMouseCursorPosition(1)
        NSCursor.unhide()
    }

    private func place(_ window: NSWindow) {
        // The image's hot spot, counted from its top-left, on the place.
        let size = window.frame.size
        window.setFrameOrigin(CGPoint(x: place.x - hotSpot.x, y: place.y - (size.height - hotSpot.y)))
    }
}
