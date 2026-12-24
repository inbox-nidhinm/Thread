import AVFoundation
import AppKit
import QuartzCore
import SwiftUI
import Theme
import ThreadEditing
import ThreadModel

/// Comments over the viewer, as Twine has them on its canvas (the user, 23
/// December 2026): their pins and brush lines, leaving a new one with the
/// Comment tool (a click puts a pin there, a drag draws a line with a pin at
/// its start), and the card a pin opens.
///
/// It covers the whole viewer panel, under the tool bar, so a pin or a card
/// near the picture's edge is whole; what it draws is never part of the
/// picture.
///
/// A comment shows while comments are not hidden (Shift-C), nothing plays,
/// it is not resolved, and the viewer is on its frame.
final class CommentsNSView: NSView {
    private let editor: EditorModel
    private let marks = CommentMarks()
    private var card: NSHostingView<CommentCard>?

    /// A press with the Comment tool under way: where it began in the view,
    /// the line since, and whether it has gone past a click's reach.
    private struct Press {
        let start: CGPoint
        var points: [CGPoint]
        var isDrag = false
    }
    private var press: Press?
    /// How far a press may wander and still be a click, as on Twine's canvas.
    private static let clickReach: CGFloat = 3

    /// One comment as it shows: its pin's tip and its line, in view points.
    struct Shown {
        let id: UUID
        let tip: CGPoint
        let line: [CGPoint]
    }

    init(editor: EditorModel) {
        self.editor = editor
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        layer?.addSublayer(marks)
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Following the editor

    private func follow() {
        withObservationTracking {
            // The playhead only while its frame's comments could show, or
            // every frame played would come through here.
            if !editor.isPlaying { _ = editor.commentMoment }
            _ = editor.sequence.comments
            _ = editor.sequence.format
            _ = editor.showsComments
            _ = editor.commentDraft
            _ = editor.openComment
            _ = editor.commentClosing
            _ = editor.hoveredComment
            _ = editor.tool
            _ = editor.version
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.redraw()
                self.window?.invalidateCursorRects(for: self)
                self.follow()
            }
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marks.frame = bounds
        CATransaction.commit()
        redraw()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    // MARK: Places

    /// Where the picture is in the view, as `ViewerPanel` lays it out.
    private var picture: CGRect { ViewerPanel.picture(of: editor.sequence.format, in: bounds.size) }

    private func toView(_ p: Comment.Point) -> CGPoint {
        CGPoint(x: picture.minX + p.x * picture.width, y: picture.minY + p.y * picture.height)
    }

    /// A view point as a place on the picture, to a hundred-thousandth of
    /// its size (a small part of a pixel), so lines take little room in the file.
    private func toPicture(_ p: CGPoint) -> Comment.Point {
        func share(_ v: CGFloat, _ size: CGFloat) -> Double { (Double(v / max(size, 1)) * 100_000).rounded() / 100_000 }
        return .init(share(p.x - picture.minX, picture.width), share(p.y - picture.minY, picture.height))
    }

    /// The comments showing now, and the one being written.
    private func shownComments() -> [Shown] {
        guard !editor.isPlaying else { return [] }
        var shown: [Comment] = []
        if editor.showsComments {
            let moment = editor.commentMoment, rate = editor.rate
            shown = editor.sequence.comments.filter { !$0.isResolved && $0.isAt(moment, rate: rate) }
        }
        if let draft = editor.commentDraft, draft.isAt(editor.commentMoment, rate: editor.rate) { shown.append(draft) }
        return shown.map { Shown(id: $0.id, tip: toView($0.point), line: $0.stroke.map(toView)) }
    }

    /// The comment whose pin is under a point, front-most first.
    private func comment(at p: CGPoint) -> UUID? {
        shownComments().last { CommentMarks.pinRect(tip: $0.tip).insetBy(dx: -Theme.commentPinReach, dy: -Theme.commentPinReach).contains(p) }?.id
    }

    /// A press here with the Comment tool leaves a comment.
    private func takesComment(at p: CGPoint) -> Bool {
        editor.tool == .comment && !editor.isPlaying && editor.version == nil && picture.contains(p)
    }

    /// It takes only what is a comment's: a pin, its card, or while one is
    /// open or the Comment tool is in hand, any press. The rest go to the
    /// text under it (`TextNSView`).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard hit === self else { return hit }
        if press != nil || editor.tool == .comment || editor.openComment != nil || editor.commentDraft != nil { return self }
        return comment(at: convert(point, from: superview)) == nil ? nil : self
    }

    // MARK: Pressing

    /// A press on a pin opens it in place, whatever tool is in hand; a press
    /// anywhere else while a comment is open closes it (a comment being
    /// written is kept if it has words) and does nothing more; with the
    /// Comment tool, a press begins a new comment.
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        // One shrinking back into its pin is done with at once.
        if editor.commentClosing {
            editor.openComment = nil
            editor.commentClosing = false
        }
        if let id = comment(at: p) {
            if id != editor.commentDraft?.id { open(id) }
            return
        }
        if editor.openComment != nil || editor.commentDraft != nil { return closeCard() }
        guard takesComment(at: p) else { return super.mouseDown(with: event) }
        press = Press(start: p, points: [p])
    }

    /// The brush line follows the pointer, a point at least a couple of
    /// points from the last.
    override func mouseDragged(with event: NSEvent) {
        guard var press, let last = press.points.last else { return super.mouseDragged(with: event) }
        let p = convert(event.locationInWindow, from: nil)
        if !press.isDrag {
            guard hypot(p.x - press.start.x, p.y - press.start.y) > Self.clickReach else { return }
            press.isDrag = true
        }
        guard hypot(p.x - last.x, p.y - last.y) >= 2 else { return }
        press.points.append(p)
        self.press = press
        redraw()
    }

    /// A press let go: a click puts the pin where it was pressed; a drag
    /// keeps its line, the pin where it began. Either way the card opens for
    /// the words, and the comment joins the project once it has some.
    override func mouseUp(with event: NSEvent) {
        guard let press else { return super.mouseUp(with: event) }
        self.press = nil
        let line = press.isDrag && press.points.count > 1 ? Self.smoothed(press.points).map(toPicture) : []
        editor.openComment = nil
        editor.commentDraft = Comment(text: "", time: editor.commentMoment, point: line.first ?? toPicture(press.start), stroke: line)
        redraw()
    }

    /// Opens a comment where its pin is: the pin (or the card it grew into
    /// under the pointer) grows into the open comment, which stays.
    private func open(_ id: UUID) {
        editor.finishCommentDraft()
        editor.openComment = id
        editor.commentClosing = false
        editor.hoveredComment = nil
        editor.hoverGrown = false
        redraw()
    }

    /// Puts the open comment away: it shrinks back into its pin, the way it
    /// grew. A comment being written is added if it has words (and shrinks
    /// into its new pin) and dropped if not. The keyboard goes back to the
    /// timeline.
    func closeCard() {
        let draft = editor.commentDraft?.id
        let posted = editor.finishCommentDraft()
        let closing = draft == nil ? editor.openComment : posted ? draft : nil
        window?.makeFirstResponder(editor.timelineView)
        guard let closing, shownComments().contains(where: { $0.id == closing }) else {
            editor.openComment = nil
            editor.commentClosing = false
            return redraw()
        }
        editor.openComment = closing
        editor.commentClosing = true
        redraw()
        DispatchQueue.main.asyncAfter(deadline: .now() + Theme.commentGrowLength) { [weak self] in
            guard let self, self.editor.commentClosing, self.editor.openComment == closing else { return }
            self.editor.openComment = nil
            self.editor.commentClosing = false
            self.redraw()
        }
    }

    // MARK: The pointer

    /// The pointer over a pin shows its comment, until it leaves the pin
    /// (for anywhere but the card). Leaving, the card shrinks back the way
    /// it grew, and the pin is drawn again once it has (unless the pointer
    /// came back to it meanwhile).
    private func hover(_ id: UUID?) {
        if let id {
            guard editor.hoveredComment != id || !editor.hoverGrown else { return }
            editor.hoveredComment = id
            editor.hoverGrown = true
            redraw()
        } else {
            guard let leaving = editor.hoveredComment, editor.hoverGrown else { return }
            editor.hoverGrown = false
            DispatchQueue.main.asyncAfter(deadline: .now() + Theme.commentGrowLength) { [weak self] in
                guard let self, self.editor.hoveredComment == leaving, !self.editor.hoverGrown else { return }
                self.editor.hoveredComment = nil
                self.redraw()
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        // Only while this is really the view under the pointer, not the tool
        // bar or a card floating over it.
        guard let top = (window as? ChromelessWindow)?.viewUnder(event.locationInWindow),
              top === self || top.isDescendant(of: self) else { return hover(nil) }
        // The app's arrow over a comment's card and its pin; the Comment
        // tool's bubble only where a new comment would go.
        if let card, !card.isHidden, top.isDescendant(of: card) { return Cursors.arrow.set() }
        let p = convert(event.locationInWindow, from: nil)
        if let id = comment(at: p) {
            hover(id)
            return Cursors.arrow.set()
        }
        hover(nil)
        (takesComment(at: p) ? Cursors.comment : Cursors.arrow).set()
    }

    override func mouseExited(with event: NSEvent) { hover(nil) }

    override func resetCursorRects() {
        discardCursorRects()
        guard editor.tool == .comment else { return }
        addCursorRect(bounds, cursor: Cursors.arrow)
        if !editor.isPlaying, editor.version == nil { addCursorRect(picture, cursor: Cursors.comment) }
    }

    // MARK: Drawing

    /// Draws the pins and lines, the line being drawn, and places the
    /// comment grown from its pin (open, being written, or under the
    /// pointer) on the pin's spot, leaving that pin out. An open comment
    /// whose pin has gone (the playhead moved off its frame, play began,
    /// comments were hidden) closes.
    func redraw() {
        var shown = shownComments()
        if let press, press.isDrag { shown.append(Shown(id: UUID(), tip: press.start, line: press.points)) }
        let open = editor.commentDraft?.id ?? editor.openComment
        // The pin grown into a card is not drawn: the card is it.
        let grown = open ?? editor.hoveredComment
        marks.update(shown, grown: grown, appearance: effectiveAppearance)
        let tip = shown.first { $0.id == grown }?.tip
        if open != nil, tip == nil {
            // Not while SwiftUI is updating the view that asked for this.
            DispatchQueue.main.async { [weak self] in
                guard let self, (self.editor.commentDraft?.id ?? self.editor.openComment) == open,
                      !self.shownComments().contains(where: { $0.id == open }) else { return }
                self.editor.finishCommentDraft()
                self.editor.openComment = nil
                self.editor.commentClosing = false
                self.redraw()
            }
        }
        placeCard(at: tip)
    }

    /// The card's view, made once, its bottom-left on the pin's: the card
    /// rises up and to the right of the spot as the pin does, held inside
    /// the viewer.
    private func placeCard(at tip: CGPoint?) {
        guard let tip else {
            card?.isHidden = true
            return
        }
        let card: NSHostingView<CommentCard>
        if let existing = self.card {
            card = existing
        } else {
            card = NSHostingView(rootView: CommentCard(editor: editor, close: { [weak self] in self?.closeCard() },
                                                       open: { [weak self] in self?.open($0) },
                                                       resized: { [weak self] in self?.redraw() }))
            card.sizingOptions = [.intrinsicContentSize]
            addSubview(card)
            self.card = card
        }
        card.isHidden = false
        let size = card.fittingSize
        let gap = Theme.space8
        let x = min(max(tip.x, bounds.minX + gap), max(bounds.maxX - gap - size.width, bounds.minX + gap))
        let y = min(max(tip.y - size.height, bounds.minY + gap), max(bounds.maxY - gap - size.height, bounds.minY + gap))
        let frame = CGRect(x: x, y: y, width: size.width, height: size.height).integral
        if card.frame != frame { card.frame = frame }
    }

    /// A drawn line made smooth: each point eased toward its neighbours
    /// twice, so the shake of a hand or a trackpad goes and the shape stays.
    private static func smoothed(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var p = points
        for _ in 0..<2 {
            var next = p
            for i in 1..<(p.count - 1) {
                next[i] = CGPoint(x: (p[i - 1].x + 2 * p[i].x + p[i + 1].x) / 4, y: (p[i - 1].y + 2 * p[i].y + p[i + 1].y) / 4)
            }
            p = next
        }
        return p
    }
}

/// The comments over the viewer, in its panel.
struct CommentsSurface: NSViewRepresentable {
    let editor: EditorModel

    func makeNSView(context: Context) -> CommentsNSView {
        let view = CommentsNSView(editor: editor)
        editor.commentsView = view
        return view
    }

    func updateNSView(_ view: CommentsNSView, context: Context) {}
}

/// The comments' pins and brush lines, over the viewer in view points, so
/// they keep their size whatever the viewer's.
nonisolated final class CommentMarks: CALayer {
    private let lines = CAShapeLayer()
    /// Every pin's shape again, behind them, casting the soft half of the
    /// tool bar's shadow; the pins themselves cast the near half (a layer
    /// casts one shadow).
    private let pinsFar = CAShapeLayer()
    private let pins = CAShapeLayer()
    private let dots = CAShapeLayer()

    nonisolated(unsafe) private static let none: [String: any CAAction] = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(),
                                                       "hidden": NSNull(), "frame": NSNull(), "fillColor": NSNull(),
                                                       "strokeColor": NSNull()]

    override init() {
        super.init()
        anchorPoint = .zero
        actions = Self.none
        for l in [lines, pinsFar, pins, dots] {
            l.anchorPoint = .zero
            l.actions = Self.none
            l.contentsScale = 2
            addSublayer(l)
        }
        lines.fillColor = nil
        lines.strokeColor = NSColor(Theme.comment).cgColor
        lines.lineWidth = Theme.commentBrush
        lines.lineCap = .round
        lines.lineJoin = .round
        pins.lineWidth = Theme.hairline
        // The tool bar's shadow, down the screen (the view runs downward).
        pins.shadowOpacity = 1
        pins.shadowRadius = Theme.shadowNearRadius
        pins.shadowOffset = CGSize(width: 0, height: Theme.shadowNearY)
        pinsFar.shadowOpacity = 1
        pinsFar.shadowRadius = Theme.shadowRadius
        pinsFar.shadowOffset = CGSize(width: 0, height: Theme.shadowY)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    /// The pin's box, its bottom-left corner at the tip.
    static func pinRect(tip: CGPoint) -> CGRect {
        CGRect(x: tip.x, y: tip.y - Theme.commentPinHeight, width: Theme.commentPinWidth, height: Theme.commentPinHeight)
    }

    /// The designer's bubble: round at the top-left and all down the right
    /// end, with a small corner at the bottom-left, at the spot.
    private static func pinPath(tip: CGPoint, into path: CGMutablePath) {
        let r = pinRect(tip: tip), round = r.height / 2, tipRadius = Theme.commentPinTipRadius
        path.move(to: CGPoint(x: r.minX, y: r.midY))
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.midX, y: r.minY), radius: round)
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.midY), radius: round)
        path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.midX, y: r.maxY), radius: round)
        path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.midY), radius: tipRadius)
        path.closeSubpath()
    }

    /// The three dots across a pin.
    private static func dotsPath(tip: CGPoint, into path: CGMutablePath) {
        let r = pinRect(tip: tip), side = Theme.commentPinDot
        for i in -1...1 {
            let x = r.midX + CGFloat(i) * Theme.commentPinDotStep
            path.addEllipse(in: CGRect(x: x - side / 2, y: r.midY - side / 2, width: side, height: side))
        }
    }

    /// Draws the comments showing, in the colours of `appearance` (the pins
    /// follow light and dark), but for the pin of the one grown into a card.
    func update(_ shown: [CommentsNSView.Shown], grown: UUID?, appearance: NSAppearance) {
        for l in [lines, pinsFar, pins, dots] { l.frame = bounds }
        appearance.performAsCurrentDrawingAppearance {
            let fill = NSColor(Theme.commentPinFill).cgColor
            pins.fillColor = fill
            pinsFar.fillColor = fill
            let shadow = NSColor(Theme.shadow).cgColor
            for l in [pinsFar, pins] { l.shadowColor = shadow }
            pins.strokeColor = NSColor(Theme.commentPinBorder).cgColor
            dots.fillColor = NSColor(Theme.commentPinDots).cgColor
        }
        let linePath = CGMutablePath(), pinPath = CGMutablePath(), dotPath = CGMutablePath()
        for comment in shown {
            if comment.line.count > 1 { linePath.addLines(between: comment.line) }
            if comment.id == grown { continue }
            Self.pinPath(tip: comment.tip, into: pinPath)
            Self.dotsPath(tip: comment.tip, into: dotPath)
        }
        lines.path = linePath
        pins.path = pinPath
        pinsFar.path = pinPath
        dots.path = dotPath
    }
}
