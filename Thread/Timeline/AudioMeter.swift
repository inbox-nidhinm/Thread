import SwiftUI
import Theme

/// The stereo peak meter beside the tracks (Thread DS page 232:2): a bar a
/// side from -60 dB at the bottom to 0 at the top, calm up to -12, warm to
/// -3 and hot above, a peak held 1.5 seconds, and a light over each bar that
/// lights when the sound went over the ceiling and stays until clicked.
/// It reads what is heard, after the limiter, from `SoundPlayer.level()`.
struct AudioMeter: View {
    let editor: EditorModel
    @State private var meter = MeterState()

    var body: some View {
        // Updated with the screen while anything is heard or still falling.
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !editor.isPlaying && meter.isAtRest)) { context in
            Canvas { gc, size in
                meter.step(editor.player?.level() ?? (0, 0, false), at: context.date.timeIntervalSinceReferenceDate)
                draw(in: &gc, size: size)
            }
        }
        .frame(width: Theme.meterWidth)
        .padding(.top, Theme.ruler)
        .contentShape(Rectangle())
        .onTapGesture { meter.clearOvers() }
        .help("What is heard, left and right, in decibels. A light at the top shows the sound went over the ceiling; click to clear it")
    }

    private func draw(in gc: inout GraphicsContext, size: CGSize) {
        let top = Theme.meterTop, bottom = size.height - Theme.meterBottom
        guard bottom > top else { return }
        func y(_ db: Double) -> CGFloat { bottom - CGFloat((db - MeterState.floor) / -MeterState.floor) * (bottom - top) }
        for side in 0..<2 {
            let x = Theme.meterLead + CGFloat(side) * (Theme.meterBar + Theme.meterBarGap)
            let bar = CGRect(x: x, y: top, width: Theme.meterBar, height: bottom - top)
            gc.fill(Path(bar), with: .color(Theme.surfaceSunken))
            gc.stroke(Path(bar.insetBy(dx: Theme.hairline / 2, dy: Theme.hairline / 2)), with: .color(Theme.borderControl),
                      lineWidth: Theme.hairline)
            // The level, a zone at a time.
            let level = meter.levels[side]
            for (from, to, colour) in [(MeterState.floor, -12.0, Theme.fillMeterLow), (-12.0, -3.0, Theme.fillMeterMid),
                                       (-3.0, 0.0, Theme.fillMeterHigh)] where level > from {
                let upper = y(min(level, to)), lower = y(from)
                gc.fill(Path(CGRect(x: x, y: upper, width: Theme.meterBar, height: lower - upper)), with: .color(colour))
            }
            let held = meter.holds[side]
            if held > MeterState.floor {
                let colour = held > -3 ? Theme.fillMeterHigh : held > -12 ? Theme.fillMeterMid : Theme.fillMeterLow
                gc.fill(Path(CGRect(x: x, y: y(held), width: Theme.meterBar, height: Theme.meterPeakLine)), with: .color(colour))
            }
            let light = CGRect(x: x, y: Theme.meterTop - Theme.meterClipLight - 2, width: Theme.meterClipLight, height: Theme.meterClipLight)
            gc.fill(Path(roundedRect: light, cornerRadius: Theme.meterClipRadius),
                    with: .color(meter.overs[side] ? Theme.fillMeterHigh : Theme.borderControl))
        }
        // The scale, without minus signs, each figure centred on its level.
        let scaleX = Theme.meterWidth - Theme.meterScale / 2
        for db in [0.0, -6, -12, -24, -48] {
            let text = Text("\(Int(-db))").font(ThemeFont.caption).foregroundStyle(Theme.inkTertiary)
            gc.draw(text, at: CGPoint(x: scaleX, y: y(db)), anchor: .center)
        }
    }
}

/// What the meter shows: each side's level falling at a steady rate after a
/// peak, the highest peak of the last 1.5 seconds, and whether it went over.
@MainActor
final class MeterState {
    static let floor = -60.0
    /// How fast the bars fall, in decibels a second.
    static let fall = 24.0
    static let hold = 1.5

    private(set) var levels = [floor, floor]
    private(set) var holds = [floor, floor]
    private(set) var overs = [false, false]
    private var heldAt = [0.0, 0.0]
    private var last = 0.0

    var isAtRest: Bool { levels.allSatisfy { $0 <= Self.floor } && holds.allSatisfy { $0 <= Self.floor } }

    func step(_ heard: (left: Float, right: Float, over: Bool), at now: Double) {
        let elapsed = last == 0 ? 0 : min(now - last, 0.25)
        last = now
        for (side, peak) in [heard.left, heard.right].enumerated() {
            let db = peak > 0 ? max(20 * log10(Double(peak)), Self.floor) : Self.floor
            levels[side] = max(db, levels[side] - Self.fall * elapsed)
            if db >= holds[side] || now - heldAt[side] > Self.hold {
                holds[side] = db
                heldAt[side] = now
            }
            if heard.over { overs[side] = true }
        }
    }

    func clearOvers() { overs = [false, false] }
}
