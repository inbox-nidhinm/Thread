import AppKit
import SwiftUI
import Theme
import ThreadEditing
import ThreadModel

// Comments' cards and list are Twine's (`Twine/Editor/Comments.swift`, the
// user, 23 December 2026: "exactly as it exists and functions there").

// MARK: The editor's side

extension EditorModel {
    /// The frame comments show at and are left on: the one the viewer is on
    /// (under the Blade's line too), or at the very end, the last one.
    var commentMoment: Rational { max(min(viewedTime, sequenceEnd - rate.frameDuration), .zero).floored(to: rate) }

    private func changeComments(_ change: SequenceChange) { store.perform(.sequence(sequence.id, change)) }

    /// Shift-C: comments leave the viewer and the ruler, or come back. An
    /// open card closes as they go.
    func toggleComments() {
        showsComments.toggle()
        if !showsComments { commentsView?.closeCard() }
    }

    /// Goes to a comment: the playhead to its frame (playing stops), in
    /// sight on the timeline, and its card opened when its pin shows.
    func goToComment(_ id: UUID) {
        guard let comment = sequence.comments.first(where: { $0.id == id }) else { return }
        finishCommentDraft()
        goToComments(at: comment.time)
        openComment = comment.isResolved ? nil : id
    }

    /// The playhead to a moment that has comments, their pins showing and no
    /// card open.
    func goToComments(at time: Rational) {
        stopPlaying()
        setPlayhead(time)
        timelineView?.reveal(playhead)
        showsComments = true
        commentClosing = false
        openComment = nil
    }

    /// A new comment over a stretch of the timeline, dragged out along the
    /// ruler: its card opens for the words at the stretch's start, its pin in
    /// the picture's middle, or beside any already there on a frame it
    /// covers, so each can be clicked. A stretch of one frame is a comment
    /// on it.
    func beginComment(over stretch: Range<Rational>) {
        let length = stretch.upperBound - stretch.lowerBound
        let there = sequence.comments.filter {
            !$0.isResolved && $0.time < stretch.upperBound && max($0.end, $0.time + rate.frameDuration) > stretch.lowerBound
        }
        var point = Comment.Point(0.5, 0.5)
        while point.x + Theme.commentPinBeside < 1,
              there.contains(where: { abs($0.point.x - point.x) < Theme.commentPinBeside / 2 && abs($0.point.y - point.y) < Theme.commentPinBeside / 2 }) {
            point.x += Theme.commentPinBeside
        }
        setPlayhead(stretch.lowerBound)
        openComment = nil
        commentClosing = false
        commentDraft = Comment(text: "", time: stretch.lowerBound, duration: length > rate.frameDuration ? length : .zero,
                               point: point)
    }

    /// Adds the comment being written, if it has words, and lets it go.
    /// Says whether it was added.
    @discardableResult
    func finishCommentDraft() -> Bool {
        guard var draft = commentDraft else { return false }
        commentDraft = nil
        draft.text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.text.isEmpty else { return false }
        draft.created = Date()
        changeComments(.addComment(draft))
        return sequence.comments.contains { $0.id == draft.id }
    }

    /// A comment's words changed: the whole edit is one undo step.
    func setCommentText(_ id: UUID, _ text: String) {
        guard var comment = sequence.comments.first(where: { $0.id == id }) else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words != comment.text else { return }
        comment.text = words
        changeComments(.updateComments([comment]))
    }

    func setCommentResolved(_ id: UUID, _ resolved: Bool) {
        guard var comment = sequence.comments.first(where: { $0.id == id }), comment.isResolved != resolved else { return }
        comment.isResolved = resolved
        changeComments(.updateComments([comment]))
        if resolved, openComment == id { openComment = nil }
    }

    func deleteComment(_ id: UUID) {
        changeComments(.removeComments([id]))
        if openComment == id { openComment = nil }
    }
}

/// How long ago, and when, a comment was written.
enum CommentDates {
    /// As the design writes it: "Just now" under a minute, then "1 min
    /// ago", "5 mins ago", "3 hours ago", "2 days ago", and past a week the
    /// day it was written.
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many) ago" }
        switch seconds {
        case ..<60: return "Just now"
        case ..<3600: return count(Int(seconds / 60), "min", "mins")
        case ..<86_400: return count(Int(seconds / 3600), "hour", "hours")
        case ..<(7 * 86_400): return count(Int(seconds / 86_400), "day", "days")
        default: return written(date, now: now)
        }
    }

    /// "12 Dec, 14:05" for the list, with the year when it is not this one.
    static func written(_ date: Date, now: Date = Date()) -> String {
        let thisYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        let day = thisYear ? date.formatted(.dateTime.day().month(.abbreviated))
            : date.formatted(.dateTime.day().month(.abbreviated).year())
        return day + ", " + date.formatted(.dateTime.hour().minute())
    }
}

// MARK: The card

/// A comment on the viewer grown from its pin (the designer's cards, 12
/// December 2026; one shape growing from stage to stage at the pin's spot,
/// 14 December 2026). Its bottom-left corner, the pin's small one, stays on
/// the spot while it widens and rises:
/// - under the pointer, into the comment's words and how long ago; a click
///   on it opens it;
/// - opened (a click on the pin or on that card), into a header with
///   Comment, Resolve, Delete and Close over a line, then the words,
///   editable where they are, and how long ago; it stays until closed,
///   when it shrinks back into the pin;
/// - being written, into the header with Post and Close and a box for the
///   words; Return posts, Close and Escape drop it.
struct CommentCard: View {
    @Bindable var editor: EditorModel
    /// Puts the open comment away, adding one being written if it has words.
    let close: () -> Void
    /// Opens a comment in place.
    let open: (UUID) -> Void
    /// The card changed size, so the viewer places it again.
    let resized: () -> Void

    /// Which comment shows, and how far it has grown.
    private var shown: (comment: Comment, stage: CommentStage)? {
        if let draft = editor.commentDraft { return (draft, .draft) }
        if let id = editor.openComment, let comment = editor.sequence.comments.first(where: { $0.id == id }) {
            return (comment, editor.commentClosing ? .pin : .open)
        }
        if let id = editor.hoveredComment, let comment = editor.sequence.comments.first(where: { $0.id == id }) {
            return (comment, editor.hoverGrown ? .preview : .pin)
        }
        return nil
    }

    var body: some View {
        Group {
            if let shown {
                CommentMorph(comment: shown.comment, stage: shown.stage, editor: editor,
                             close: close, open: { open(shown.comment.id) })
                    .id(shown.comment.id)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in
            DispatchQueue.main.async { resized() }
        }
    }
}

/// How far a comment has grown from its pin.
enum CommentStage: Equatable {
    case pin, preview, open, draft
}

/// One comment growing from stage to stage: the pin's bubble, filled, lined
/// and shadowed as the tool bar is, its dots fading as the stage's content
/// comes in, and its height following the content's.
private struct CommentMorph: View {
    let comment: Comment
    let stage: CommentStage
    @Bindable var editor: EditorModel
    let close: () -> Void
    let open: () -> Void

    /// The stage as drawn, which follows `stage` over `Theme.commentGrow`.
    @State private var drawn: CommentStage = .pin
    /// What shows inside: the last stage past the pin, kept while it
    /// shrinks back so its content fades rather than vanishing.
    @State private var content: CommentStage = .preview
    /// The content's height, measured, so the growth has somewhere to go.
    @State private var height: CGFloat = Theme.commentPinHeight

    private var isPin: Bool { drawn == .pin }

    private var shape: UnevenRoundedRectangle {
        let round = isPin ? Theme.commentPinHeight / 2 : Theme.radiusMenu
        return UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: Theme.commentPinTipRadius,
                                      bottomTrailingRadius: round, topTrailingRadius: round)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
            ZStack(alignment: .topLeading) {
                shape.fill(Theme.commentPinFill)
                inside
                    .frame(width: Theme.commentCardWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                        withAnimation(Theme.commentGrow) { height = new }
                    }
                    .opacity(isPin ? 0 : 1)
                    .allowsHitTesting(!isPin)
                HStack(spacing: Theme.commentPinDotStep - Theme.commentPinDot) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(Theme.commentPinDots).frame(width: Theme.commentPinDot, height: Theme.commentPinDot)
                    }
                }
                .frame(width: Theme.commentPinWidth, height: Theme.commentPinHeight)
                .opacity(isPin ? 1 : 0)
                .allowsHitTesting(false)
            }
            .frame(width: isPin ? Theme.commentPinWidth : Theme.commentCardWidth,
                   height: isPin ? Theme.commentPinHeight : height, alignment: .topLeading)
            .clipShape(shape)
            .contentShape(shape)
            // The app's arrow over the comment, not the Comment tool's.
            .background(CursorArea())
            .overlay(shape.strokeBorder(isPin ? Theme.commentPinBorder : Theme.borderHairline, lineWidth: Theme.hairline)
                .allowsHitTesting(false))
            // The tool bar's shadow, as pin and card both cast it.
            .shadow(color: Theme.shadow, radius: Theme.shadowNearRadius, y: Theme.shadowNearY)
            .shadow(color: Theme.shadow, radius: Theme.shadowRadius, y: Theme.shadowY)
        }
        .frame(width: Theme.commentCardWidth, height: max(height, Theme.commentPinHeight), alignment: .bottomLeading)
        .onAppear { follow(stage) }
        .onChange(of: stage) { _, now in follow(now) }
    }

    private func follow(_ stage: CommentStage) {
        if stage != .pin { content = stage }
        withAnimation(Theme.commentGrow) { drawn = stage }
    }

    @ViewBuilder private var inside: some View {
        switch content {
        case .preview, .pin:
            // A click on the grown pin opens it where it is.
            Button(action: open) {
                CommentBody(comment: comment) { Text(comment.text) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        case .open:
            OpenComment(comment: comment, editor: editor, close: close)
        case .draft:
            DraftComment(editor: editor, post: close, drop: {
                editor.commentDraft = nil
                close()
            })
        }
    }
}

/// The card's head: Comment, its buttons, and a line under it.
private struct CommentHeader<Buttons: View>: View {
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        HStack(spacing: Theme.space2) {
            Text("Comment")
                .font(ThemeFont.title)
                .foregroundStyle(Theme.inkPrimary)
            Spacer(minLength: Theme.space4)
            buttons()
        }
        .padding(.leading, Theme.panelPad)
        .padding(.trailing, Theme.popupCloseInset)
        .frame(height: Theme.cardHeader)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.borderHairline).frame(height: Theme.hairline) }
    }
}

/// The words, and under them how long ago they were written.
private struct CommentBody<Words: View>: View {
    let comment: Comment
    @ViewBuilder var words: () -> Words

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space6) {
            words()
                .font(ThemeFont.comment)
                .foregroundStyle(Theme.inkPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(CommentDates.ago(comment.created, now: context.date))
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkTertiary)
                    .tip(CommentDates.written(comment.created))
            }
        }
        .padding(Theme.panelPad)
    }
}

/// A comment being written: its box takes the keyboard as it appears.
private struct DraftComment: View {
    @Bindable var editor: EditorModel
    let post: () -> Void
    let drop: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            CommentHeader {
                IconButton(icon: .arrowUp, help: "Post (Return)", action: post)
                    .disabled((editor.commentDraft?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                IconButton(icon: .close, help: "Close (Esc)", action: drop)
            }
            TextField("Add a comment", text: Binding(get: { editor.commentDraft?.text ?? "" },
                                                     set: { editor.commentDraft?.text = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .font(ThemeFont.comment)
                .foregroundStyle(Theme.inkPrimary)
                .lineLimit(1...8)
                .focused($focused)
                .onSubmit(post)
                .onExitCommand(perform: drop)
                .padding(Theme.panelPad)
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

/// A comment open on the viewer. While an earlier version of the project is
/// looked at, it can be read but not changed.
private struct OpenComment: View {
    let comment: Comment
    let editor: EditorModel
    let close: () -> Void

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            CommentHeader {
                IconButton(icon: .check, help: "Resolve") { editor.setCommentResolved(comment.id, true) }
                    .disabled(editor.version != nil)
                IconButton(icon: .trash, help: "Delete") { editor.deleteComment(comment.id) }
                    .disabled(editor.version != nil)
                IconButton(icon: .close, help: "Close (Esc)", action: close)
            }
            CommentBody(comment: comment) {
                TextField("", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...12)
                    .disabled(editor.version != nil)
                    .focused($focused)
                    .onAppear { draft = comment.text }
                    .onChange(of: comment.text) { was, now in if !focused || draft == was { draft = now } }
                    .onSubmit(UnitField.returned)
                    .onChange(of: focused) { _, now in if !now { editor.setCommentText(comment.id, draft) } }
                    .onExitCommand(perform: close)
            }
        }
        .onDisappear { editor.setCommentText(comment.id, draft) }
    }
}

// MARK: The list

/// The right panel while the Comment tool is in hand: every comment, newest
/// first, each with its moment on the timeline, its words and how long ago
/// they were written. A click goes to it. Resolved ones are greyed.
struct CommentsPanel: View {
    @Bindable var editor: EditorModel

    var body: some View {
        let comments = editor.sequence.commentsNewestFirst
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.space6) {
                Text("Comments")
                    .font(ThemeFont.labelStrong)
                    .foregroundStyle(Theme.inkPrimary)
                Spacer(minLength: 0)
                Text("\(comments.filter { !$0.isResolved }.count)")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkTertiary)
                    .tip("Open comments")
            }
            .padding(.horizontal, Theme.panelPad)
            .frame(height: Theme.cardHeader)
            PanelDivider()
            if comments.isEmpty {
                Text("No comments")
                    .font(ThemeFont.label)
                    .foregroundStyle(Theme.inkTertiary)
                    .padding(Theme.panelPad)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(comments) { comment in
                        CommentRow(comment: comment, editor: editor,
                                   isOpen: editor.openComment == comment.id)
                    }
                }
            }
        }
    }
}

private struct CommentRow: View {
    let comment: Comment
    let editor: EditorModel
    let isOpen: Bool

    @State private var hovering = false

    var body: some View {
        Button {
            editor.goToComment(comment.id)
        } label: {
            // Its moment first, then its words, then how long ago (the
            // user's order, 12 December 2026), with its states beside that.
            VStack(alignment: .leading, spacing: Theme.space3) {
                Text(editor.timecode(comment.time) + (comment.hasLength ? " to " + editor.timecode(comment.end) : ""))
                    .monospacedDigit()
                    .font(ThemeFont.caption)
                    .foregroundStyle(Theme.inkTertiary)
                    .lineLimit(1)
                Text(comment.text)
                    .font(ThemeFont.label)
                    .foregroundStyle(comment.isResolved ? Theme.inkTertiary : Theme.inkPrimary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(CommentDates.ago(comment.created, now: context.date) + (comment.isResolved ? ", Resolved" : ""))
                        .font(ThemeFont.caption)
                        .foregroundStyle(Theme.inkTertiary)
                        .lineLimit(1)
                        .tip(CommentDates.written(comment.created))
                }
            }
            .padding(.horizontal, Theme.panelPad)
            .padding(.vertical, Theme.space8)
            .background(isOpen || hovering ? Theme.fillHighlight : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hovering {
                // On the lit row itself, each lit a step further under the
                // pointer (the user's request: never darker than the row).
                HStack(spacing: 0) {
                    IconButton(icon: comment.isResolved ? .eye : .check, help: comment.isResolved ? "Reopen" : "Resolve",
                               hoverFill: Theme.fillHighlightStrong) {
                        editor.setCommentResolved(comment.id, !comment.isResolved)
                    }
                    IconButton(icon: .trash, help: "Delete", hoverFill: Theme.fillHighlightStrong) {
                        editor.deleteComment(comment.id)
                    }
                }
                .padding(.trailing, Theme.space6)
                .padding(.top, Theme.space4)
            }
        }
        // Over the row and its buttons together: on the row alone, the
        // buttons lying over it took the pointer away from it, so they went
        // the moment the pointer reached them (the user's report, 14
        // December 2026).
        .onHover { hovering = $0 }
    }
}
