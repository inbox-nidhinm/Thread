import SwiftUI
import Theme

/// What the notice at the top of the screen says, and whether it is a plain note,
/// work under way (with how far through, when known) or work just done.
struct Notice: Equatable {
    enum State: Equatable {
        case note
        case working(Double?)
        case done
    }

    var text: String
    var state: State
}

struct NoticeCard: View {
    let notice: Notice
    let dismiss: () -> Void
    /// Told while the pointer rests on the card, which keeps it up.
    var hold: (Bool) -> Void = { _ in }

    var body: some View {
        HStack(spacing: Theme.space8) {
            switch notice.state {
            case .note: EmptyView()
            case .working(let fraction): Loader(fraction: fraction)
            case .done: IconView(.check, size: Theme.loader, lineWidth: Theme.checkStroke)
                    .foregroundStyle(Theme.inkAccent)
            }
            Text(notice.text)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(4)
                .frame(maxWidth: 420, alignment: .leading)
            IconButton(icon: .close, help: "Dismiss", action: dismiss)
        }
        .fixedSize()
        .padding(.leading, Theme.panelPad)
        .padding(.trailing, Theme.barPad)
        .padding(.vertical, Theme.barPad)
        .floatingPanel()
        .onHover(perform: hold)
        .animation(.easeOut(duration: 0.18), value: notice)
    }
}

/// A ring filling as work goes on, or, while how far it has got is not
/// known, a part of one turning.
private struct Loader: View {
    let fraction: Double?

    var body: some View {
        ZStack {
            Circle().stroke(Theme.fillHighlightStrong, lineWidth: Theme.loaderLine)
            if let fraction {
                arc(to: fraction)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.3), value: fraction)
            } else {
                TimelineView(.animation) { context in
                    let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
                    arc(to: 0.28).rotationEffect(.degrees(turn * 360 - 90))
                }
            }
        }
        .frame(width: Theme.loader, height: Theme.loader)
    }

    private func arc(to end: Double) -> some View {
        Circle()
            .trim(from: 0, to: end)
            .stroke(Theme.inkAccent, style: StrokeStyle(lineWidth: Theme.loaderLine, lineCap: .round))
    }
}
