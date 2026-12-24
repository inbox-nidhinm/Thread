import AppKit
import ThreadEditing
import ThreadModel
import ThreadTwine

/// Text on the timeline (`docs/decisions/text.md`): adding one with the Text
/// tool, typing into it, and changing its type.
extension EditorModel {
    /// The text clips among `ids`, in time order.
    func textClips(_ ids: Set<UUID>) -> [Clip] { pictureClips(ids).filter { $0.text != nil } }

    /// The one text selected, which Return types into.
    var textTarget: UUID? {
        let clips = textClips(selection)
        return version == nil && selection.count == 1 && clips.count == 1 && !isOnLockedTrack(clips[0].id) ? clips[0].id : nil
    }

    func isOnLockedTrack(_ id: UUID) -> Bool {
        sequence.place(of: id).map { sequence.tracks($0.kind)[$0.track].isLocked } ?? false
    }

    /// Changes the type of the texts among `ids`, each from its own, their
    /// words staying where they read from. Dragging a field is one undo step.
    func setText(_ ids: Set<UUID>, _ name: String, _ change: (inout ClipText) -> Void) {
        var changed: [UUID: PlacedText] = [:]
        for clip in textClips(ids) {
            guard let old = clip.text else { continue }
            var text = old
            change(&text)
            if text != old { changed[clip.id] = Self.placed(text, over: old, clip.transform) }
        }
        guard !changed.isEmpty else { return }
        let step = SequenceChange.setTexts(changed, name: name)
        // Set before a word is typed, it is part of adding the text.
        if joinsNewText {
            store.performLive([.sequence(sequence.id, step)], named: "Add Text")
        } else {
            changeOrDrag(step)
        }
    }

    private static func placed(_ text: ClipText, over old: ClipText, _ transform: ClipTransform) -> PlacedText {
        let from = TextPainter.size(of: old), to = TextPainter.size(of: text)
        return PlacedText(text, transform.holding(text.alignment, from: (from.width, from.height), to: (to.width, to.height)))
    }

    // MARK: Typing

    /// A text just made, with nothing typed yet: what is done to it is part
    /// of adding it.
    var joinsNewText: Bool {
        guard let newText else { return false }
        return sequence.clip(newText)?.text?.words.isEmpty == true
    }

    /// The Text tool's click: a text at the playhead, its first letter to go
    /// at a point counted from the picture's middle, in the sequence's
    /// pixels. It is typed into at once.
    func addText(x: Double, y: Double) {
        guard version == nil else { return }
        endTyping()
        store.endOpenLive()
        isPlaying = false
        let start = playhead.floored(to: rate)
        let clip = Clip(text: ClipText(words: "", fontSize: ClipText.newSize(in: sequence.format)), start: start,
                        duration: Placement.stillLength.floored(to: rate), transform: ClipTransform(x: x.rounded(), y: y.rounded()))
        let track = sequence.textTrack(from: clip.start, to: clip.end)
        newText = clip.id
        store.performLive([.sequence(sequence.id, .place([PlacedClip(clip: clip, kind: .video, track: track)]))], named: "Add Text")
        tool = .select
        focus = .timeline
        selection = [clip.id]
        textView?.begin(clip.id)
    }

    /// Types into a text already there, all of it selected. The playhead
    /// goes to it first when it is somewhere else.
    func editText(_ id: UUID) {
        guard version == nil, let clip = sequence.clip(id), clip.text != nil, !isOnLockedTrack(id) else { return }
        isPlaying = false
        if playhead < clip.start || playhead >= clip.end { setPlayhead(clip.start) }
        tool = .select
        focus = .timeline
        selection = [id]
        textView?.begin(id, selectAll: true)
    }

    /// The words as typed so far. From the first letter to the end of the
    /// typing they are one undo step, unless something else happens between.
    func type(_ id: UUID, _ words: String) {
        guard let clip = sequence.clip(id), let old = clip.text, old.words != words else { return }
        var text = old
        text.words = words
        let step = SequenceChange.setTexts([id: Self.placed(text, over: old, clip.transform)], name: "Type")
        store.performLive([.sequence(sequence.id, step)], named: newText == id ? "Add Text" : "Type")
    }

    func endTyping() { textView?.end() }

    /// The typing is over: it becomes an undo step, and a text with nothing
    /// in it goes. One that never had anything leaves no step at all.
    func typingEnded(_ id: UUID) {
        let isNew = newText == id
        newText = nil
        editingText = nil
        func isBlank() -> Bool {
            sequence.clip(id)?.text.map { $0.words.allSatisfy(\.isWhitespace) } ?? false
        }
        if isNew, isBlank() { store.cancelLive() }
        // Emptied, it goes in the same step as its last letters did.
        if isBlank() { store.performLive([.sequence(sequence.id, .remove([id]))], named: "Delete Clip") }
        store.endOpenLive()
        if sequence.clip(id) == nil { selection.remove(id) }
    }
}
