import CoreGraphics
import Foundation
import ThreadModel
internal import MotionEditing
internal import MotionEvaluation

/// A text clip being typed into: its words, the caret or selection, and what
/// a keyboard is still composing. Twine's own rules (`EditableText`), so
/// typing feels the same in both apps. Places are UTF-16 offsets, as AppKit
/// counts them; boxes are in the sequence's pixels, down from the top left
/// of the words' box.
public struct TextTyping {
    /// The text as it now is. Its type can change while it is typed into.
    public var text: ClipText {
        didSet { if text.words != oldValue.words, text.words != editable.text { editable = EditableText(text: text.words) } }
    }
    private var editable: EditableText
    /// The column a run of up and down moves keeps to.
    private var column: Double?

    public init(_ text: ClipText, selectAll: Bool = false) {
        self.text = text
        editable = EditableText(text: text.words, selectAll: selectAll)
    }

    public var length: Int { editable.length }
    public var selection: NSRange { editable.selection }
    public var marked: NSRange? { editable.marked }
    public var selectedText: String { editable.selectedText }

    // MARK: Changing

    public enum Delete { case backward, forward, wordBackward, lineBackward }

    public mutating func insert(_ string: String) { edit { $0.insert(string) } }
    public mutating func setMarked(_ string: String, selected: NSRange) { edit { $0.setMarked(string, selected: selected) } }
    public mutating func unmark() { edit { $0.unmark() } }

    public mutating func delete(_ what: Delete) {
        if what == .lineBackward, selection.length == 0 { move(.lineStart, extending: true) }
        edit {
            switch what {
            case .backward, .lineBackward: $0.deleteBackward()
            case .forward: $0.deleteForward()
            case .wordBackward: $0.deleteWordBackward()
            }
        }
    }

    private mutating func edit(_ change: (inout EditableText) -> Void) {
        change(&editable)
        column = nil
        text.words = editable.text
    }

    // MARK: Moving

    public enum Move: Sendable { case left, right, wordLeft, wordRight, up, down, lineStart, lineEnd, textStart, textEnd }

    public mutating func move(_ move: Move, extending: Bool = false) {
        let step: EditableText.Move = switch move {
        case .left: .left
        case .right: .right
        case .wordLeft: .wordLeft
        case .wordRight: .wordRight
        case .up: .up
        case .down: .down
        case .lineStart: .lineStart
        case .lineEnd: .lineEnd
        case .textStart: .textStart
        case .textEnd: .textEnd
        }
        editable.move(step, extending: extending, in: geometry, goalX: &column)
    }

    public mutating func select(_ range: NSRange) { editable.select(range) }
    public mutating func selectAll() { editable.selectAll() }

    public mutating func place(at point: CGPoint, extending: Bool = false) {
        column = nil
        editable.place(geometry.position(at: point), extending: extending)
    }

    public mutating func selectWord(at point: CGPoint) { editable.selectWord(at: geometry.position(at: point)) }

    // MARK: Where things are

    private var geometry: TextGeometry { TextGeometry(text: text.words, style: text.style, width: nil) }

    public var size: CGSize { TextPainter.size(of: text) }
    /// Where the caret stands, or the selection's far end; no width.
    public var caret: CGRect { geometry.caret(at: editable.head) }
    public func caret(at position: Int) -> CGRect { geometry.caret(at: position) }
    public func position(at point: CGPoint) -> Int { geometry.position(at: point) }
    public var selectionBoxes: [CGRect] { geometry.selectionRects(selection) }
    public var markedBoxes: [CGRect] { marked.map { geometry.selectionRects($0) } ?? [] }
}
