import SwiftUI
import Theme
import ThreadModel

/// The transitions, under the media: a tile each, to drag onto a clip (the
/// user, 25 December 2026). Weave DS has no tile for them yet, so each is a
/// media tile with a plain drawing for its picture.
struct TransitionLibrary: View {
    let editor: EditorModel
    @State private var hovered: ThreadModel.Transition.Kind?

    var body: some View {
        // As high as its tiles, and scrolled where the panel is shorter.
        ViewThatFits(in: .vertical) {
            tiles
            ScrollView { tiles }
        }
    }

    private var tiles: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.space8), count: 2), spacing: Theme.space8) {
            ForEach(ThreadModel.Transition.Kind.allCases, id: \.self) { kind in
                TransitionTile(kind: kind, isHovered: hovered == kind)
                    .onHover { inside in
                        if inside { hovered = kind } else if hovered == kind { hovered = nil }
                    }
                    .onDrag { NSItemProvider(object: TransitionDrag.text(kind) as NSString) }
            }
        }
        .padding([.horizontal, .bottom], Theme.panelPad)
    }
}

private struct TransitionTile: View {
    let kind: ThreadModel.Transition.Kind
    let isHovered: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            TransitionPicture(kind: kind)
            Text(kind.title)
                .font(ThemeFont.labelMedium)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.space2)
                .padding(.bottom, Theme.space2)
        }
        .padding(Theme.space4)
        .background(isHovered ? Theme.fillHighlight : .clear, in: RoundedRectangle(cornerRadius: Theme.radiusTile))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One clip's colour giving way to the next one's from left to right: into
/// each other, through black, or at a hard edge.
private struct TransitionPicture: View {
    let kind: ThreadModel.Transition.Kind

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusTilePicture)
        shape
            .fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
            .aspectRatio(Theme.mediaTileAspect, contentMode: .fit)
            .overlay(shape.strokeBorder(Theme.borderHairline, lineWidth: Theme.hairline))
    }

    private var stops: [Gradient.Stop] {
        let from = Theme.fillClipVideo, to = Theme.fillClipHandle
        let dip = (RGBA(hex: ThreadModel.Transition().colour) ?? RGBA(0, 0, 0)).opaque
        switch kind {
        case .crossDissolve: return [.init(color: from, location: 0), .init(color: to, location: 1)]
        case .dipToColour: return [.init(color: from, location: 0), .init(color: dip, location: 0.5), .init(color: to, location: 1)]
        case .wipe: return [.init(color: from, location: 0.5), .init(color: to, location: 0.5)]
        }
    }
}

/// A transition dragged out of the library carries its kind as text.
enum TransitionDrag {
    static let prefix = "thread-transition:"

    static func text(_ kind: ThreadModel.Transition.Kind) -> String { prefix + kind.rawValue }

    static func kind(_ text: String) -> ThreadModel.Transition.Kind? {
        text.hasPrefix(prefix) ? .init(rawValue: String(text.dropFirst(prefix.count))) : nil
    }
}
