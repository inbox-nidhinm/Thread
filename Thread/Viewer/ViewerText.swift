import AppKit
import QuartzCore
import SwiftUI
import Theme
import ThreadEditing
import ThreadModel
import ThreadTwine

/// Text on the viewer, as on Twine's canvas (the user, 23 December 2026): a
/// click with the Text tool adds one there and types into it, a click selects
/// one, a drag moves it, and a double-click types into it.
///
/// It covers the whole viewer panel, under the comments. The words are part
/// of the picture, drawn by the viewer; what is drawn here is only the line
/// round a text, the caret and the selected letters.
///
/// Typing goes through AppKit's text input, so accents, press and hold and
/// other languages' keyboards work as in any Mac text field. It ends with
/// Escape, a click elsewhere, or anything that takes the text out of sight.
final class TextNSView: NSView {
    private let editor: EditorModel
    private let marks = TextMarks()

    private struct Session {
        let id: UUID
        var typing: TextTyping
        /// Undo and redo inside the typing. Afterwards all of it undoes as
        /// one step.
        var history: [TextTyping] = []
        var future: [TextTyping] = []
        var lastChange = Date.distantPast
        var lastKind = ""
        /// A drag is selecting letters.
        var selecting = false
    }
    private var session: Session?
    private var blink: Timer?

    /// A press on a text: where it began, and each text's place then.
    private struct Press {
        let start: CGPoint
        let from: [UUID: ClipTransform]
        var isDrag = false
    }
    private var press: Press?
    private var hovered: UUID?
    /// How far a press may wander and still be a click, as for comments.
    private static let clickReach: CGFloat = 3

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
    override var acceptsFirstResponder: Bool { session != nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Following the editor

    private func follow() {
        withObservationTracking {
            // Not every frame played, when nothing here shows.
            if !editor.isPlaying { _ = editor.viewedTime }
            _ = editor.sequence
            _ = editor.selection
            _ = editor.tool
            _ = editor.version
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.catchUp()
                self.redraw()
                self.window?.invalidateCursorRects(for: self)
                self.follow()
            }
        }
    }

    /// The typing ends when its text goes out of sight or another is
    /// selected, and takes in what else changed it (its type, or an AI app).
    private func catchUp() {
        guard let session else { return }
        guard editor.version == nil, !editor.isPlaying, editor.tool == .select, editor.selection == [session.id],
              let clip = shown().first(where: { $0.id == session.id }), let text = clip.text else { return end() }
        guard text != session.typing.text else { return }
        self.session?.typing.text = text
        // The steps so far are the project's now.
        self.session?.history = []
        self.session?.future = []
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marks.frame = bounds
        CATransaction.commit()
        redraw()
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { end() }
    }

    // MARK: Places

    private var picture: CGRect { ViewerPanel.picture(of: editor.sequence.format, in: bounds.size) }
    /// How big one of the sequence's pixels is here.
    private var unit: CGFloat { picture.width / CGFloat(max(editor.sequence.format.width, 1)) }

    /// The texts showing that can be changed, the lowest first.
    private func shown() -> [Clip] {
        guard !editor.isPlaying, editor.version == nil else { return [] }
        let sequence = editor.sequence, time = editor.viewedTime
        return sequence.videoTracks.filter { !$0.isHidden && !$0.isLocked }.flatMap { track in
            track.clips.filter { $0.text != nil && $0.start <= time && time < $0.end }
        }
    }

    /// From a text's box, down from its top left, to the view and back:
    /// mirrored, sized and turned about its middle, and moved, as the
    /// picture is made (`Compositor`).
    private func transform(of clip: Clip) -> CGAffineTransform {
        guard let text = clip.text else { return .identity }
        let size = TextPainter.size(of: text), t = clip.transform.held
        return CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2)
            .concatenating(CGAffineTransform(scaleX: t.scale * (t.isFlippedHorizontally ? -1 : 1), y: t.scale * (t.isFlippedVertically ? -1 : 1)))
            .concatenating(CGAffineTransform(rotationAngle: t.rotation * .pi / 180))
            .concatenating(CGAffineTransform(translationX: t.x, y: t.y))
            .concatenating(CGAffineTransform(scaleX: unit, y: unit))
            .concatenating(CGAffineTransform(translationX: picture.midX, y: picture.midY))
    }

    private func inText(_ p: CGPoint, _ clip: Clip) -> CGPoint { p.applying(transform(of: clip).inverted()) }

    /// Whether a point is on a text, with a few points to spare.
    private func isOn(_ clip: Clip, _ p: CGPoint) -> Bool {
        guard let text = clip.text else { return false }
        let spare = Theme.space6 / max(unit * clip.transform.held.scale, 0.001)
        return CGRect(origin: .zero, size: TextPainter.size(of: text)).insetBy(dx: -spare, dy: -spare).contains(inText(p, clip))
    }

    /// The text under a point, the topmost first.
    private func text(at p: CGPoint) -> Clip? {
        guard picture.contains(p) else { return nil }
        return shown().last { isOn($0, p) }
    }

    private var edited: Clip? { session.flatMap { editor.sequence.clip($0.id) } }

    // MARK: Pressing

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if session != nil {
            if let edited, isOn(edited, p) { return pressLetters(event, at: inText(p, edited)) }
            end()
        }
        guard editor.version == nil, !editor.isPlaying else { return super.mouseDown(with: event) }
        editor.focus = .timeline
        window?.makeFirstResponder(editor.timelineView)
        let there = text(at: p)
        switch editor.tool {
        case .text:
            if let there {
                editor.editText(there.id)
                if let edited { place(at: inText(p, edited)) }
            } else if picture.contains(p) {
                editor.addText(x: (p.x - picture.midX) / unit, y: (p.y - picture.midY) / unit)
            }
        case .select:
            guard let there else {
                if !editor.textClips(editor.selection).isEmpty { editor.selection = [] }
                return
            }
            if event.clickCount == 2 { return editor.editText(there.id) }
            editor.select(there.id, adding: event.modifierFlags.contains(.shift))
            let moving = shown().filter { editor.selection.contains($0.id) }
            press = Press(start: p, from: Dictionary(uniqueKeysWithValues: moving.map { ($0.id, $0.transform) }))
        default: super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if session?.selecting == true, let edited { return place(at: inText(p, edited), extending: true) }
        guard var press else { return }
        var dx = p.x - press.start.x, dy = p.y - press.start.y
        if !press.isDrag {
            guard hypot(dx, dy) > Self.clickReach else { return }
            press.isDrag = true
            self.press = press
            editor.beginLive()
        }
        // With Shift, straight across or straight up and down.
        if event.modifierFlags.contains(.shift) { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
        for (id, from) in press.from {
            editor.setTransform([id], "Move") {
                $0.x = (from.x + dx / unit).rounded()
                $0.y = (from.y + dy / unit).rounded()
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        session?.selecting = false
        if press?.isDrag == true { editor.endLive() }
        press = nil
    }

    // MARK: The pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        // Not under the tool bar, a card or a comment.
        guard (window as? ChromelessWindow)?.viewUnder(event.locationInWindow) === self else { return hover(nil) }
        let p = convert(event.locationInWindow, from: nil)
        if let edited, isOn(edited, p) {
            hover(nil)
            return Cursors.text.set()
        }
        hover(editor.tool == .select || editor.tool == .text ? text(at: p)?.id : nil)
        (editor.tool == .text && picture.contains(p) && !editor.isPlaying && editor.version == nil ? Cursors.text : Cursors.arrow).set()
    }

    override func mouseExited(with event: NSEvent) { hover(nil) }

    private func hover(_ id: UUID?) {
        guard hovered != id else { return }
        hovered = id
        redraw()
    }

    override func resetCursorRects() {
        discardCursorRects()
        // The Comment tool's pointer is the comments' own.
        guard editor.tool != .comment else { return }
        if editor.tool == .text, !editor.isPlaying, editor.version == nil {
            addCursorRect(picture, cursor: Cursors.text)
        } else {
            addCursorRect(bounds, cursor: Cursors.arrow)
        }
    }

    // MARK: Beginning and ending

    /// Starts typing into a text, at its end or with all of it selected.
    func begin(_ id: UUID, selectAll: Bool = false) {
        end()
        guard let text = editor.sequence.clip(id)?.text else { return }
        session = Session(id: id, typing: TextTyping(text, selectAll: selectAll))
        hovered = nil
        editor.editingText = id
        takeKeys()
        restartCaret()
        redraw()
        window?.invalidateCursorRects(for: self)
    }

    /// The keyboard comes here, and comes back here after a field or a card.
    func takeKeys() {
        guard session != nil else { return }
        editor.timelineView?.takesSpareKeys()
        window?.makeFirstResponder(self)
    }

    func end() {
        guard let session else { return }
        inputContext?.discardMarkedText()
        self.session = nil
        blink?.invalidate()
        blink = nil
        let hadKeys = window?.firstResponder === self
        editor.typingEnded(session.id)
        editor.timelineView?.takesSpareKeys()
        if hadKeys { window?.makeFirstResponder(editor.timelineView) }
        redraw()
        window?.invalidateCursorRects(for: self)
    }

    // MARK: Drawing

    func redraw() {
        var outlines: [[CGPoint]] = []
        let clips = shown()
        func corners(_ clip: Clip, _ box: CGRect) -> [CGPoint] {
            let t = transform(of: clip)
            return [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY),
                    CGPoint(x: box.minX, y: box.maxY)].map { $0.applying(t) }
        }
        for clip in clips where clip.id != session?.id && (editor.selection.contains(clip.id) || clip.id == hovered) {
            guard let text = clip.text else { continue }
            outlines.append(corners(clip, CGRect(origin: .zero, size: TextPainter.size(of: text))))
        }
        var letters: [[CGPoint]] = [], marked: [[CGPoint]] = [], caret: [CGPoint]?
        if let session, let clip = clips.first(where: { $0.id == session.id }) {
            letters = session.typing.selectionBoxes.map { corners(clip, $0) }
            marked = session.typing.markedBoxes.map { r in
                Array(corners(clip, CGRect(x: r.minX, y: r.maxY - r.height * 0.12, width: r.width, height: 0)).prefix(2))
            }
            if session.typing.selection.length == 0 {
                let r = corners(clip, session.typing.caret)
                caret = [r[0], r[3]]
            }
        }
        marks.update(outlines: outlines, letters: letters, marked: marked, caret: caret)
    }

    /// The caret at once, then blinking, as after every key in a Mac field.
    private func restartCaret() {
        blink?.invalidate()
        marks.showCaret(true)
        var visible = true
        let timer = Timer(timeInterval: 0.53, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                visible.toggle()
                self?.marks.showCaret(visible && self?.window?.firstResponder === self)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        blink = timer
    }

    // MARK: Changing the words

    /// Makes a change, keeping one to undo inside the typing whenever the
    /// kind of change differs from the last, a second has passed or a word
    /// has ended, then writes the words to the clip.
    private func change(_ kind: String, _ edit: (inout TextTyping) -> Void) {
        catchUp()
        guard var session else { return }
        let before = session.typing
        edit(&session.typing)
        if session.typing.text.words != before.text.words {
            let now = Date()
            let wordEnded = session.typing.text.words.last?.isWhitespace == true
            if kind != session.lastKind || now.timeIntervalSince(session.lastChange) > 1 || wordEnded {
                session.history.append(before)
                if session.history.count > 200 { session.history.removeFirst() }
            }
            session.future = []
            session.lastKind = kind
            session.lastChange = now
        }
        self.session = session
        write()
    }

    private func write() {
        guard let session else { return }
        editor.type(session.id, session.typing.text.words)
        inputContext?.invalidateCharacterCoordinates()
        restartCaret()
        redraw()
    }

    /// The caret or the selection, the words staying as they are.
    private func adjust(_ edit: (inout TextTyping) -> Void) {
        catchUp()
        guard session != nil else { return }
        edit(&session!.typing)
        session?.lastKind = "move"
        restartCaret()
        redraw()
    }

    private func place(at point: CGPoint, extending: Bool = false) { adjust { $0.place(at: point, extending: extending) } }

    private func pressLetters(_ event: NSEvent, at point: CGPoint) {
        takeKeys()
        adjust { typing in
            typing.unmark()
            switch event.clickCount {
            case 2: typing.selectWord(at: point)
            case 3...: typing.selectAll()
            default: typing.place(at: point, extending: event.modifierFlags.contains(.shift))
            }
        }
        session?.selecting = event.clickCount == 1
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        guard session != nil else { return super.keyDown(with: event) }
        if event.keyCode == 53, !hasMarkedText() { return end() }
        interpretKeyEvents([event])
    }

    override func doCommand(by selector: Selector) {
        switch selector {
        case #selector(deleteBackward(_:)): change("delete") { $0.delete(.backward) }
        case #selector(deleteForward(_:)): change("delete") { $0.delete(.forward) }
        case #selector(deleteWordBackward(_:)): change("delete") { $0.delete(.wordBackward) }
        case #selector(deleteToBeginningOfLine(_:)): change("delete") { $0.delete(.lineBackward) }
        case #selector(insertNewline(_:)), #selector(insertLineBreak(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
            change("type") { $0.insert("\n") }
        case #selector(moveLeft(_:)): adjust { $0.move(.left) }
        case #selector(moveRight(_:)): adjust { $0.move(.right) }
        case #selector(moveUp(_:)): adjust { $0.move(.up) }
        case #selector(moveDown(_:)): adjust { $0.move(.down) }
        case #selector(moveLeftAndModifySelection(_:)): adjust { $0.move(.left, extending: true) }
        case #selector(moveRightAndModifySelection(_:)): adjust { $0.move(.right, extending: true) }
        case #selector(moveUpAndModifySelection(_:)): adjust { $0.move(.up, extending: true) }
        case #selector(moveDownAndModifySelection(_:)): adjust { $0.move(.down, extending: true) }
        case #selector(moveWordLeft(_:)): adjust { $0.move(.wordLeft) }
        case #selector(moveWordRight(_:)): adjust { $0.move(.wordRight) }
        case #selector(moveWordLeftAndModifySelection(_:)): adjust { $0.move(.wordLeft, extending: true) }
        case #selector(moveWordRightAndModifySelection(_:)): adjust { $0.move(.wordRight, extending: true) }
        case #selector(moveToBeginningOfLine(_:)), #selector(moveToLeftEndOfLine(_:)): adjust { $0.move(.lineStart) }
        case #selector(moveToEndOfLine(_:)), #selector(moveToRightEndOfLine(_:)): adjust { $0.move(.lineEnd) }
        case #selector(moveToBeginningOfLineAndModifySelection(_:)), #selector(moveToLeftEndOfLineAndModifySelection(_:)):
            adjust { $0.move(.lineStart, extending: true) }
        case #selector(moveToEndOfLineAndModifySelection(_:)), #selector(moveToRightEndOfLineAndModifySelection(_:)):
            adjust { $0.move(.lineEnd, extending: true) }
        case #selector(moveToBeginningOfDocument(_:)): adjust { $0.move(.textStart) }
        case #selector(moveToEndOfDocument(_:)): adjust { $0.move(.textEnd) }
        case #selector(moveToBeginningOfDocumentAndModifySelection(_:)): adjust { $0.move(.textStart, extending: true) }
        case #selector(moveToEndOfDocumentAndModifySelection(_:)): adjust { $0.move(.textEnd, extending: true) }
        case #selector(cancelOperation(_:)): end()
        default: break
        }
    }

    // MARK: Menu commands while typing

    @objc func copy(_ sender: Any?) {
        guard let words = session?.typing.selectedText, !words.isEmpty else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(words, forType: .string)
    }

    @objc func cut(_ sender: Any?) {
        guard session?.typing.selectedText.isEmpty == false else { return NSSound.beep() }
        copy(sender)
        change("cut") { $0.delete(.backward) }
    }

    @objc func paste(_ sender: Any?) {
        guard let words = NSPasteboard.general.string(forType: .string) else { return NSSound.beep() }
        change("paste") { $0.insert(words.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")) }
    }

    @objc func delete(_ sender: Any?) { change("delete") { $0.delete(.backward) } }

    override func selectAll(_ sender: Any?) { adjust { $0.selectAll() } }

    @objc func undo(_ sender: Any?) { step(sender, back: true) }
    @objc func redo(_ sender: Any?) { step(sender, back: false) }

    /// Back or on through the typing. With nothing left of it, the typing
    /// ends and the project's own steps are next.
    private func step(_ sender: Any?, back: Bool) {
        catchUp()
        guard var session else { return }
        guard let next = back ? session.history.popLast() : session.future.popLast() else {
            end()
            let undo = editor.store.undoManager
            if back, undo.canUndo { undo.undo() } else if !back, undo.canRedo { undo.redo() } else { NSSound.beep() }
            return
        }
        if back { session.future.append(session.typing) } else { session.history.append(session.typing) }
        session.typing = next
        session.lastKind = "undo"
        self.session = session
        write()
    }
}

extension TextNSView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let session else { return false }
        let undo = editor.store.undoManager
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)): return !session.typing.selectedText.isEmpty
        case #selector(paste(_:)): return NSPasteboard.general.string(forType: .string) != nil
        case #selector(self.undo(_:)):
            item.title = session.history.isEmpty ? undo.undoMenuItemTitle : "Undo Typing"
            return !session.history.isEmpty || undo.canUndo
        case #selector(self.redo(_:)):
            item.title = session.future.isEmpty ? undo.redoMenuItemTitle : "Redo Typing"
            return !session.future.isEmpty || undo.canRedo
        default: return true
        }
    }
}

extension TextNSView: NSTextInputClient {
    private func string(of value: Any) -> String { (value as? NSAttributedString)?.string ?? (value as? String) ?? "" }

    func insertText(_ string: Any, replacementRange: NSRange) {
        let s = self.string(of: string)
        change(s == " " ? "space" : "type") { typing in
            if replacementRange.location != NSNotFound { typing.select(replacementRange) }
            typing.insert(s)
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let s = self.string(of: string)
        change("compose") { typing in
            if replacementRange.location != NSNotFound, typing.marked == nil { typing.select(replacementRange) }
            typing.setMarked(s, selected: selectedRange)
        }
    }

    func unmarkText() { adjust { $0.unmark() } }
    func selectedRange() -> NSRange { session?.typing.selection ?? NSRange(location: NSNotFound, length: 0) }
    func markedRange() -> NSRange { session?.typing.marked ?? NSRange(location: NSNotFound, length: 0) }
    func hasMarkedText() -> Bool { session?.typing.marked != nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard let words = session?.typing.text.words as NSString? else { return nil }
        let from = min(max(range.location, 0), words.length)
        let held = NSRange(location: from, length: min(range.length, words.length - from))
        actualRange?.pointee = held
        return NSAttributedString(string: words.substring(with: held))
    }

    /// Where a letter is on screen, for an input method's list beside it.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let session, let edited, let window else { return .zero }
        let caret = session.typing.caret(at: range.location)
        return window.convertToScreen(convert(caret.applying(transform(of: edited)), to: nil))
    }

    func characterIndex(for point: NSPoint) -> Int {
        guard let session, let edited, let window else { return NSNotFound }
        return session.typing.position(at: inText(convert(window.convertPoint(fromScreen: point), from: nil), edited))
    }
}

/// The text's view over the viewer, in its panel.
struct TextSurface: NSViewRepresentable {
    let editor: EditorModel

    func makeNSView(context: Context) -> TextNSView {
        let view = TextNSView(editor: editor)
        editor.textView = view
        return view
    }

    func updateNSView(_ view: TextNSView, context: Context) {}
}

/// The line round a text, the letters selected and the caret, in view points
/// and in the colour of what is selected over a picture.
nonisolated final class TextMarks: CALayer {
    private let letters = CAShapeLayer(), outlines = CAShapeLayer(), marked = CAShapeLayer(), caret = CAShapeLayer()

    override init() {
        super.init()
        anchorPoint = .zero
        let accent = NSColor(Theme.canvasAccent)
        for l in [letters, outlines, marked, caret] {
            l.anchorPoint = .zero
            l.contentsScale = 2
            l.fillColor = nil
            l.strokeColor = accent.cgColor
            l.lineWidth = Theme.line
            addSublayer(l)
        }
        letters.strokeColor = nil
        letters.fillColor = accent.withAlphaComponent(0.3).cgColor
    }

    override init(layer: Any) { super.init(layer: layer) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    func update(outlines boxes: [[CGPoint]], letters selected: [[CGPoint]], marked under: [[CGPoint]], caret line: [CGPoint]?) {
        func path(_ shapes: [[CGPoint]], closed: Bool) -> CGPath {
            let path = CGMutablePath()
            for shape in shapes {
                path.addLines(between: shape)
                if closed { path.closeSubpath() }
            }
            return path
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [letters, outlines, marked, caret] { l.frame = bounds }
        outlines.path = path(boxes, closed: true)
        letters.path = path(selected, closed: true)
        marked.path = path(under, closed: false)
        caret.path = line.map { path([$0], closed: false) }
        CATransaction.commit()
    }

    func showCaret(_ visible: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caret.isHidden = !visible
        CATransaction.commit()
    }
}
