import AppKit
import SwiftUI
import Theme
import ThreadEditing
import ThreadModel

/// The timeline: track headers down the left, the ruler along the top, and
/// the clips, drawn in one AppKit view so a long sequence stays quick.
///
/// Video tracks are stacked above the line in the middle, V1 nearest it, and
/// audio tracks below, A1 nearest it, as in Premiere Pro. A video's picture
/// and its sound go in linked (`Clip.linkID`): they select, move, trim, cut
/// and delete together until Detach Audio parts them.
///
/// While a clip is dragged or trimmed, the change is worked out on a copy of
/// the sequence by the same rules the store uses (`SequenceEditing`) and
/// drawn from that, so what shows is what lands; it goes to the store as one
/// undo step on release.
@MainActor
final class TimelineNSView: NSView {
    let editor: EditorModel
    let menus: MenuHost

    /// The time at `timeLeft`, a little in from the clips' left edge, in
    /// seconds.
    private var leftTime: Double = 0
    /// How far the tracks are scrolled up, in points.
    private var scrollY: CGFloat = 0

    /// What a press and drag is doing.
    private enum Drag {
        /// `grip`: how far the playhead is from the pointer that took hold
        /// of its pill, so it does not jump.
        case scrub(grip: CGFloat)
        /// A stretch of the ruler being dragged out for a comment, from the
        /// time it was pressed at.
        case comment(start: NSPoint, from: Rational)
        case move(grabbed: UUID, kind: TrackKind, track: Int, ids: Set<UUID>, start: NSPoint, startTime: Rational)
        /// `alone`: with Option, the clip without its linked clips (J and
        /// L cuts).
        case trim(UUID, ClipEdge, start: NSPoint, alone: Bool)
        case ripple(UUID, ClipEdge, start: NSPoint, alone: Bool)
        case roll(UUID, start: NSPoint, alone: Bool)
        case slip(UUID, start: NSPoint)
        case slide(UUID, start: NSPoint)
        case marker(UUID, start: NSPoint, from: Rational)
        case marquee(start: NSPoint, adding: Bool, before: Set<UUID>)
        /// A transition's length, dragged by one end: `right` the later end.
        /// One centred on a cut grows on both sides at once.
        case transition(ThreadModel.Transition, right: Bool, centred: Bool, start: NSPoint)

        /// The clip a trim works on, and the edge the tag sits on.
        var trimmed: (UUID, ClipEdge?)? {
            switch self {
            case .trim(let id, let edge, _, _), .ripple(let id, let edge, _, _): (id, edge)
            case .roll(let id, _, _): (id, .end)
            case .slip(let id, _), .slide(let id, _): (id, nil)
            default: nil
            }
        }
    }

    /// What the Trim tool would do from a point: Final Cut Pro's rules.
    private enum TrimTarget: Equatable {
        case ripple(UUID, ClipEdge)
        /// The cut after the clip.
        case roll(UUID)
        case slip(UUID)
        case slide(UUID)
    }
    private var drag: Drag?
    /// The sequence as the drag would leave it; the viewer shows it too.
    private var preview: EditSequence? { didSet { showDraft() } }
    /// Copies of the clips being moved, made the first time Option is held in
    /// a drag, and where they would land: empty without Option.
    private var copies: [ClipCopy] = []
    private var landing: [ClipCopy] = [] { didSet { landingIDs = Set(landing.map(\.clip.id)) } }
    private var landingIDs = Set<UUID>()
    /// Where the pointer was last in a drag, for Option pressed or let go
    /// with the pointer still.
    private var dragPoint: NSPoint?
    /// Tracks a drag past the last one has added, how many of each kind.
    /// They show until the drag ends, wherever the clips go meanwhile, so
    /// the rows never jump under the pointer; one still empty then is not
    /// made.
    private var newTracks: [TrackKind: Int] = [:]
    /// The wait before a drag held past the last track adds one, so passing
    /// over makes none (the user, 23 December 2026).
    private var trackWait: (kind: TrackKind, timer: Timer)?
    private static let trackDelay: TimeInterval = 0.5
    /// The edge a drag snapped to, drawn as a line.
    private var snappedAt: Rational?
    private var marquee: NSRect?
    /// Where the pointer is, for the blade's line and what the viewer shows
    /// under it.
    private var hoverPoint: NSPoint?
    /// The tool last seen: picking another starts or ends the skim.
    private var lastTool: Tool = .select
    /// The clip under the pointer: it and the clips linked to it show
    /// their names as tags.
    private var hoveredClip: UUID?
    /// Option is down: trims take one clip alone, and the Trim tool slides.
    private var optionDown = false
    /// The marker under the pointer, showing its name.
    private var hoveredMarker: UUID?
    /// The frame whose comments' dot is under the pointer.
    private var hoveredDot: Rational?
    /// The stretch being dragged out for a comment, once past a click.
    private var commentStretch: Range<Rational>?
    /// How far a press on the ruler may wander and still be a click, as over
    /// the viewer.
    private static let clickReach: CGFloat = 3
    /// A marker being dragged, and where it would land.
    private var markerPreview: (UUID, Rational)?
    /// How far the trim being dragged has moved its edge, held as it lands.
    private var trimDelta: Rational?
    /// The transition's length while one is dragged, for its tag.
    private var transitionLength: Rational?
    /// The transition under the pointer, showing its name and handles.
    private var hoveredTransition: UUID?
    /// What a drop from the media library would place, drawn as clips.
    private var dropPreview: EditSequence? { didSet { showDraft() } }
    /// The transition being dragged in from the library: one for the whole
    /// drag, so its preview is the same wherever the pointer rests.
    private var incoming: ThreadModel.Transition?

    init(editor: EditorModel, menus: MenuHost) {
        self.editor = editor
        self.menus = menus
        super.init(frame: .zero)
        registerForDraggedTypes([.string, .fileURL])
        playheadView.timeline = self
        addSubview(playheadView)
        follow()
        followPlayhead()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// A press on the timeline of a window in the background acts at once.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        takesSpareKeys()
        if let window = window as? ChromelessWindow { window.makeFirstResponder(window.preferredResponder) }
        updateTrackingAreas()
    }

    /// The timeline has the keyboard when nothing else wants it, unless a
    /// card stands over it: leaving a field in the export panel must not
    /// have the next Delete take a clip behind it.
    func takesSpareKeys() {
        guard let window = window as? ChromelessWindow else { return }
        window.preferredResponder = editor.showExport || editor.showSettings || editor.showShortcuts ? nil
            : editor.editingText != nil ? editor.textView : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    // MARK: Following the editor

    /// Draws again whenever anything it shows changes, but for the playhead,
    /// which moves many times a second and has a view of its own.
    private func follow() {
        withObservationTracking {
            _ = editor.sequence
            _ = editor.selection
            _ = editor.pointsPerSecond
            _ = editor.tool
            _ = editor.showsComments
            _ = editor.commentDraft
            _ = editor.snapping
            _ = editor.previews.generation
            _ = editor.missing
            _ = editor.footage
            _ = editor.project.media
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.keepTracksInView()
                self.keepInReach()
                if self.lastTool != self.editor.tool {
                    self.lastTool = self.editor.tool
                    self.skim()
                }
                self.needsDisplay = true
                self.follow()
            }
        }
    }

    /// Only the playhead's own view follows it, so a long timeline is not
    /// drawn again for every frame played: unless the view turned a page, or
    /// the Blade's line, which snaps to the playhead, is showing.
    private func followPlayhead() {
        withObservationTracking { _ = editor.playhead } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let left = self.leftTime
                self.keepPlayheadInView()
                if self.leftTime != left || self.bladeTime != nil { self.needsDisplay = true } else { self.placePlayhead() }
                self.followPlayhead()
            }
        }
    }

    private let playheadView = PlayheadView()

    /// Puts the playhead's view where it is now. Every draw of the timeline
    /// does too, as the time under a point may have changed.
    private func placePlayhead() {
        let px = x(editor.playhead)
        guard px >= clipsLeft - 1, px <= bounds.maxX + 1 else {
            playheadView.isHidden = true
            return
        }
        let line = NSRect(x: px - Theme.playheadLine / 2, y: 0, width: Theme.playheadLine, height: bounds.height)
        playheadView.frame = line.union(playheadPill() ?? line).insetBy(dx: -1, dy: 0).integral
        playheadView.isHidden = false
        playheadView.needsDisplay = true
    }

    /// The playhead follows whatever else moved.
    override func viewWillDraw() {
        super.viewWillDraw()
        placePlayhead()
    }

    /// Tracks that collapse, or a taller timeline, never leave it scrolled
    /// past the last one.
    private func keepTracksInView() {
        scrollY = min(scrollY, max(contentHeight - (bounds.height - Theme.ruler), 0))
    }

    /// While playing, the view turns a page when the playhead reaches its
    /// right edge, as both editors do.
    private func keepPlayheadInView() {
        guard editor.isPlaying, drag == nil else { return }
        let x = self.x(editor.playhead)
        if x > bounds.width - Theme.space8 || x < clipsLeft {
            leftTime = reachable(editor.playhead.seconds - 0.05 * Double(clipsWidth / pps))
        }
    }

    /// The viewer shows a drag as it would land, at the playhead: a clip
    /// moved over the playhead comes into the picture as it gets there.
    private func showDraft() {
        let draft = preview ?? dropPreview
        if editor.draft != draft { editor.draft = draft }
    }

    /// The time the Blade would cut at under the pointer: snapped to the
    /// playhead as the cut is. Nil with another tool, off the tracks, or
    /// during a drag.
    private var bladeTime: Rational? {
        guard editor.tool == .blade, drag == nil, let p = hoverPoint, p.x >= clipsLeft, p.y >= Theme.ruler else { return nil }
        return snapped(time(atX: p.x))
    }

    /// The viewer follows the Blade's line. Past the last clip there is
    /// nothing to show, and it goes back to the playhead.
    private func skim() {
        let time = bladeTime.flatMap { $0 < editor.sequenceEnd ? $0 : nil }
        if editor.skim != time { editor.skim = time }
    }

    // MARK: Geometry

    /// How many times the length of what is on the timeline it scrolls (the
    /// user, 22 December 2026; it had no end before).
    private static let scrollLengths = 3.0

    /// The furthest the timeline scrolls: the right edge at three times the
    /// clips' length, or not at all when that much is in view.
    private var furthestLeft: Double {
        max(0, editor.sequenceEnd.seconds * Self.scrollLengths - Double((bounds.width - timeLeft) / pps))
    }

    private func reachable(_ time: Double) -> Double { min(max(time, 0), furthestLeft) }

    /// Comes back in reach when clips go or the view grows. Not during a
    /// drag, which works from where the view was.
    private func keepInReach() {
        guard drag == nil, leftTime != reachable(leftTime) else { return }
        leftTime = reachable(leftTime)
        needsDisplay = true
    }

    private var sequence: EditSequence { preview ?? dropPreview ?? editor.sequence }
    private var pps: CGFloat { editor.pointsPerSecond }
    private var rate: FrameRate { editor.rate }
    private var clipsLeft: CGFloat { Theme.trackHeader }
    private var clipsWidth: CGFloat { max(bounds.width - clipsLeft, 1) }
    /// Where `leftTime` is.
    private var timeLeft: CGFloat { clipsLeft + Theme.timelineLead }

    func x(_ time: Rational) -> CGFloat { timeLeft + CGFloat(time.seconds - leftTime) * pps }

    /// The frame nearest to a point's x.
    private func time(atX x: CGFloat) -> Rational {
        let seconds = max(0, leftTime + Double((x - timeLeft) / pps))
        return frames(seconds)
    }

    /// A length of time in whole frames, rounded.
    private func frames(_ seconds: Double) -> Rational {
        let count = (seconds * rate.perSecond.seconds).rounded()
        return Rational(Int64(count)) * rate.frameDuration
    }

    struct Row {
        let kind: TrackKind
        let index: Int
        let rect: NSRect
    }

    /// Every track's row, top to bottom: video from the highest down to V1,
    /// then audio from A1 down.
    private func rows(for sequence: EditSequence? = nil) -> [Row] {
        let sequence = sequence ?? self.sequence
        var rows: [Row] = []
        var y = Theme.ruler - scrollY
        for i in sequence.videoTracks.indices.reversed() {
            let h = Self.height(sequence.videoTracks[i], .video)
            rows.append(Row(kind: .video, index: i, rect: NSRect(x: 0, y: y, width: bounds.width, height: h)))
            y += h
        }
        y += Theme.trackDivider
        for i in sequence.audioTracks.indices {
            let h = Self.height(sequence.audioTracks[i], .audio)
            rows.append(Row(kind: .audio, index: i, rect: NSRect(x: 0, y: y, width: bounds.width, height: h)))
            y += h
        }
        return rows
    }

    /// A track's height: a thin strip when collapsed.
    private static func height(_ track: Track, _ kind: TrackKind) -> CGFloat {
        track.isCollapsed ? Theme.collapsedTrack : kind == .video ? Theme.videoTrack : Theme.audioTrack
    }

    private var dividerY: CGFloat {
        Theme.ruler - scrollY + sequence.videoTracks.reduce(0) { $0 + Self.height($1, .video) }
    }

    private var contentHeight: CGFloat {
        sequence.videoTracks.reduce(0) { $0 + Self.height($1, .video) } + Theme.trackDivider
            + sequence.audioTracks.reduce(0) { $0 + Self.height($1, .audio) } + Theme.audioTrack
    }

    private func row(at point: NSPoint) -> Row? {
        rows().first { $0.rect.minY <= point.y && point.y < $0.rect.maxY }
    }

    /// The nearest track of `kind` to a point's height: above the video
    /// tracks is the highest, below V1 is V1, and the same for audio.
    /// Worked out on `based`, as copies being dragged can add a track for
    /// what is linked to them and move the rest.
    private func track(_ kind: TrackKind, nearestTo y: CGFloat) -> Int {
        let candidates = rows(for: based).filter { $0.kind == kind }
        guard let first = candidates.first else { return 0 }
        if let hit = candidates.first(where: { $0.rect.minY <= y && y < $0.rect.maxY }) { return hit.index }
        let top = candidates.map(\.rect.minY).min() ?? 0
        if y < top { return kind == .video ? candidates.map(\.index).max() ?? 0 : first.index }
        return kind == .video ? 0 : candidates.map(\.index).max() ?? 0
    }

    /// The sequence a drag works on: as it is, with the tracks the drag has
    /// added.
    private var based: EditSequence {
        var s = editor.sequence
        for (kind, count) in newTracks { s.ensureTracks(kind, count: s.tracks(kind).count + count) }
        return s
    }

    /// Whether a point's height is past the last track of `kind`: over the
    /// highest video track, or under the lowest audio track.
    private func isPast(_ kind: TrackKind, _ y: CGFloat) -> Bool {
        let rows = rows(for: based).filter { $0.kind == kind }.map(\.rect)
        return kind == .video ? y < (rows.map(\.minY).min() ?? 0) : y >= (rows.map(\.maxY).max() ?? .infinity)
    }

    /// Called for every step of a drag: once `count` new tracks have been
    /// wanted for half a second they are added, and `then` runs. Each kind
    /// is added to once a drag. Nil, or none wanted, ends the wait.
    private func want(_ count: Int, _ kind: TrackKind?, then: @escaping @MainActor @Sendable () -> Void = {}) {
        guard let kind, count > 0, newTracks[kind] == nil else {
            trackWait?.timer.invalidate()
            trackWait = nil
            return
        }
        guard trackWait?.kind != kind else { return }
        trackWait?.timer.invalidate()
        let timer = Timer(timeInterval: Self.trackDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.trackWait?.kind == kind else { return }
                self.trackWait = nil
                self.newTracks[kind] = count
                // A new audio track can be below what is in view.
                if kind == .audio, let last = self.rows(for: self.based).last {
                    self.scrollY += max(0, last.rect.maxY - self.bounds.height)
                }
                then()
                self.needsDisplay = true
            }
        }
        // Also while files are dragged in, which has a run loop mode of its own.
        RunLoop.main.add(timer, forMode: .common)
        trackWait = (kind, timer)
    }

    private func endNewTracks() {
        want(0, nil)
        newTracks = [:]
    }

    private func rect(of clip: Clip, in row: Row) -> NSRect {
        let left = x(clip.start), right = x(clip.end)
        if row.rect.height == Theme.collapsedTrack {
            return NSRect(x: left, y: row.rect.midY - Theme.collapsedClip / 2, width: max(right - left, 1),
                          height: Theme.collapsedClip)
        }
        return NSRect(x: left, y: row.rect.minY + Theme.space2, width: max(right - left, 1),
                      height: row.rect.height - Theme.space2 * 2)
    }

    private func clip(at point: NSPoint) -> (Clip, Row)? {
        guard point.x >= clipsLeft, let row = row(at: point) else { return nil }
        let track = sequence.tracks(row.kind)[row.index]
        let t = leftTime + Double((point.x - timeLeft) / pps)
        guard let clip = track.clips.first(where: { $0.start.seconds <= t && t < $0.end.seconds }) else { return nil }
        return (clip, row)
    }

    /// Where a transition is drawn in its row: across its time, at the clips'
    /// top and as high as a collapsed clip (Weave DS, transition chips
    /// 308:25967). The clips under it still show, and answer, below it.
    func rect(of placed: PlacedTransition, in row: Row) -> NSRect {
        let left = x(placed.range.lowerBound), right = x(placed.range.upperBound)
        let top = row.rect.height == Theme.collapsedTrack ? row.rect.midY - Theme.collapsedClip / 2 : row.rect.minY + Theme.space2
        return NSRect(x: left, y: top, width: max(right - left, 1), height: Theme.collapsedClip)
    }

    /// How far transitions lie over a clip: from its start to `start`, and
    /// from `end` to its end.
    private struct Covered {
        var start: Rational?
        var end: Rational?
    }

    private func covered(on track: Track) -> [UUID: Covered] {
        var found: [UUID: Covered] = [:]
        for placed in track.placedTransitions {
            if let clip = placed.outgoing { found[clip.id, default: Covered()].end = placed.range.lowerBound }
            if let clip = placed.incoming { found[clip.id, default: Covered()].start = placed.range.upperBound }
        }
        return found
    }

    /// The part of a clip's box no transition lies over, where its name and
    /// marks go.
    private func open(_ r: NSRect, _ covered: Covered?) -> NSRect {
        let left = covered?.start.map(x) ?? r.minX, right = covered?.end.map(x) ?? r.maxX
        return NSRect(x: left, y: r.minY, width: max(right - left, 0), height: r.height)
    }

    /// The transition under a point, on an unlocked picture track, and
    /// whether the point is on one of its ends (and which).
    private func transition(at point: NSPoint) -> (PlacedTransition, end: Bool?)? {
        guard point.x >= clipsLeft, let row = row(at: point), row.kind == .video else { return nil }
        let track = sequence.videoTracks[row.index]
        guard !track.isLocked else { return nil }
        for placed in track.placedTransitions {
            let r = rect(of: placed, in: row)
            let reach = min(Theme.trimReach, r.width / 3)
            guard r.insetBy(dx: -reach, dy: 0).contains(point) else { continue }
            if abs(point.x - r.minX) <= reach { return (placed, false) }
            if abs(point.x - r.maxX) <= reach { return (placed, true) }
            return (placed, nil)
        }
        return nil
    }

    /// The clip edge a press would trim, within `reach`: of the clip under
    /// the pointer first, so at a cut between touching clips the side the
    /// pointer is on wins.
    private func edge(at point: NSPoint, reach: CGFloat = Theme.trimReach) -> (Clip, ClipEdge)? {
        guard point.x >= clipsLeft, let row = row(at: point) else { return nil }
        let clips = sequence.tracks(row.kind)[row.index].clips
        func near(_ clip: Clip) -> ClipEdge? {
            let r = rect(of: clip, in: row)
            let reach = min(reach, r.width / 3)
            if abs(point.x - r.minX) <= reach { return .start }
            if abs(point.x - r.maxX) <= reach { return .end }
            return nil
        }
        if let (under, _) = clip(at: point) { return near(under).map { (under, $0) } }
        for clip in clips { if let e = near(clip) { return (clip, e) } }
        return nil
    }

    /// The Trim tool's target: on a cut between touching clips, a roll;
    /// near an edge, a ripple; inside a clip, a slip, or with Option a
    /// slide.
    private func trimTarget(at point: NSPoint) -> TrimTarget? {
        guard point.x >= clipsLeft, point.y >= Theme.ruler, let row = row(at: point) else { return nil }
        let track = sequence.tracks(row.kind)[row.index]
        guard !track.isLocked else { return nil }
        let clips = track.clips
        for i in clips.indices.dropLast() where clips[i + 1].start == clips[i].end {
            if abs(point.x - x(clips[i].end)) <= Theme.rollReach { return .roll(clips[i].id) }
        }
        if let (clip, edge) = edge(at: point, reach: Theme.rippleReach) { return .ripple(clip.id, edge) }
        if let (clip, _) = clip(at: point) { return optionDown ? .slide(clip.id) : .slip(clip.id) }
        return nil
    }

    /// The edges a trim moves, to light their handles: those of the clip
    /// and its linked clips (or the clip alone), and for a roll or slide the
    /// neighbours' that give way.
    private func litEdges(_ target: TrimTarget, alone: Bool, in sequence: EditSequence) -> [UUID: Set<ClipEdge>] {
        func group(_ id: UUID) -> Set<UUID> { alone ? [id] : sequence.withLinked([id]) }
        func touching(_ id: UUID, after: Bool) -> UUID? {
            guard let p = sequence.place(of: id) else { return nil }
            let clips = sequence.tracks(p.kind)[p.track].clips
            let i = p.index + (after ? 1 : -1)
            guard clips.indices.contains(i) else { return nil }
            let touches = after ? clips[i].start == clips[p.index].end : clips[i].end == clips[p.index].start
            return touches ? clips[i].id : nil
        }
        var lit: [UUID: Set<ClipEdge>] = [:]
        switch target {
        case .ripple(let id, let edge):
            for g in group(id) { lit[g, default: []].insert(edge) }
        case .roll(let id):
            for g in group(id) {
                lit[g, default: []].insert(.end)
                if let n = touching(g, after: true) {
                    // The clip after the cut, and its sound, start there.
                    for f in alone ? [n] : sequence.withLinked([n]) { lit[f, default: []].insert(.start) }
                }
            }
        case .slip(let id):
            for g in group(id) { lit[g] = [.start, .end] }
        case .slide(let id):
            let moving = sequence.withLinked([id])
            for g in moving {
                if let b = touching(g, after: false) {
                    for f in sequence.withLinked([b]).subtracting(moving) { lit[f, default: []].insert(.end) }
                }
                if let a = touching(g, after: true) {
                    for f in sequence.withLinked([a]).subtracting(moving) { lit[f, default: []].insert(.start) }
                }
            }
        }
        return lit
    }

    /// The handles lit now: while a trim drags, its edges; with the Trim
    /// tool, what a press would move.
    private func currentLitEdges(_ sequence: EditSequence) -> [UUID: Set<ClipEdge>] {
        if let drag {
            switch drag {
            case .ripple(let id, let e, _, let alone): return litEdges(.ripple(id, e), alone: alone, in: sequence)
            case .trim(let id, let e, _, let alone): return litEdges(.ripple(id, e), alone: alone, in: sequence)
            case .roll(let id, _, let alone): return litEdges(.roll(id), alone: alone, in: sequence)
            case .slip(let id, _): return litEdges(.slip(id), alone: false, in: sequence)
            case .slide(let id, _): return litEdges(.slide(id), alone: false, in: sequence)
            default: return [:]
            }
        }
        guard editor.tool == .trim, let hoverPoint, let target = trimTarget(at: hoverPoint) else { return [:] }
        return litEdges(target, alone: optionDown, in: sequence)
    }

    /// Where on the view a clip is, at `time` (its middle when nil), as a
    /// press would find it.
    func point(in clipID: UUID, at time: Rational? = nil) -> NSPoint? {
        guard let place = sequence.place(of: clipID), let row = rows().first(where: { $0.kind == place.kind && $0.index == place.track }),
              let clip = sequence.clip(clipID) else { return nil }
        let r = rect(of: clip, in: row)
        return NSPoint(x: time.map { x($0) } ?? r.midX, y: r.midY)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let sequence = self.sequence
        let rows = rows(for: sequence)

        // The lanes, on the panels' ground as Twine's tracks are, and past
        // the sequence's end shaded.
        color(Theme.surfaceSunken).setFill()
        NSRect(x: clipsLeft, y: Theme.ruler, width: clipsWidth, height: bounds.height).fill()
        let end = x(sequence.duration)
        if end < bounds.maxX {
            color(Theme.pastTheEnd).setFill()
            NSRect(x: max(end, clipsLeft), y: Theme.ruler, width: bounds.maxX - max(end, clipsLeft), height: bounds.height).fill()
        }
        for row in rows {
            color(Theme.borderHairline).setFill()
            NSRect(x: clipsLeft, y: row.rect.maxY - Theme.hairline, width: clipsWidth, height: Theme.hairline).fill()
        }
        drawDivider(from: clipsLeft, width: clipsWidth)

        // The clips.
        context.saveGState()
        context.clip(to: NSRect(x: clipsLeft, y: Theme.ruler, width: clipsWidth, height: bounds.height))
        let visibleStart = leftTime - Double(Theme.timelineLead / pps), visibleEnd = leftTime + Double(clipsWidth / pps)
        let lit = currentLitEdges(sequence)
        let look = Look(hovered: Set(hoveredClips(sequence)))
        let hidden = sequence.hiddenUnderGraphics(editor.footage)
        for row in rows where row.rect.maxY > Theme.ruler && row.rect.minY < bounds.maxY {
            let track = sequence.tracks(row.kind)[row.index]
            look.covered = row.kind == .video ? covered(on: track) : [:]
            for clip in track.clips where clip.end.seconds > visibleStart && clip.start.seconds < visibleEnd {
                func draw(hidden: Bool) {
                    drawClip(clip, in: row, track: track, hidden: hidden, lit: lit[clip.id] ?? [], look: look, context: context)
                }
                guard let under = hidden[clip.id] else {
                    draw(hidden: false)
                    continue
                }
                // Dimmed where graphics that show its footage lie over it.
                let r = rect(of: clip, in: row)
                let parts = under.map { NSRect(x: x($0.lowerBound), y: r.minY, width: x($0.upperBound) - x($0.lowerBound), height: r.height) }
                for hides in [false, true] {
                    context.saveGState()
                    let shape = NSBezierPath()
                    if !hides { shape.appendRect(r) }
                    for part in parts { shape.appendRect(part) }
                    shape.windingRule = .evenOdd
                    shape.addClip()
                    draw(hidden: hides)
                    context.restoreGState()
                }
            }
        }
        for row in rows where row.kind == .video && row.rect.maxY > Theme.ruler && row.rect.minY < bounds.maxY {
            let track = sequence.videoTracks[row.index]
            for placed in track.placedTransitions
            where placed.range.upperBound.seconds > visibleStart && placed.range.lowerBound.seconds < visibleEnd {
                drawTransition(placed, in: row, dimmed: track.isHidden, context: context)
            }
        }
        drawTags(rows: rows, sequence: sequence)
        drawTrimDelta(rows: rows, sequence: sequence)
        drawTransitionDelta(rows: rows, sequence: sequence)
        drawMarkerLines()
        if let marquee {
            // Twine's: the accent, a tenth of it inside.
            color(Theme.inkAccent).withAlphaComponent(0.1).setFill()
            marquee.fill()
            color(Theme.inkAccent).setStroke()
            let path = NSBezierPath(rect: marquee.insetBy(dx: Theme.hairline / 2, dy: Theme.hairline / 2))
            path.lineWidth = Theme.hairline
            path.stroke()
        }
        if let snappedAt {
            color(Theme.guide).setFill()
            NSRect(x: x(snappedAt) - Theme.hairline / 2, y: Theme.ruler, width: Theme.hairline, height: bounds.height).fill()
        }
        // The blade's line under the pointer.
        if let t = bladeTime {
            color(Theme.inkPrimary).setFill()
            NSRect(x: x(t) - Theme.hairline / 2, y: Theme.ruler, width: Theme.hairline, height: bounds.height).fill()
        }
        context.restoreGState()

        drawHeaders(rows: rows, sequence: sequence)
        drawRuler(context: context)
        drawMarkers()
        drawCommentDots(context: context)
    }

    // MARK: Trim tags and markers

    /// A tag in the pale purple of the handles, with dark words: the delta while
    /// trimming, a marker's name.
    private func drawTag(_ text: String, at origin: NSPoint, centred: Bool, fill: Color) {
        let attributes: [NSAttributedString.Key: Any] = [.font: TimelineType.clipName, .foregroundColor: color(Theme.inkOnHandle)]
        let words = text as NSString
        let size = words.size(withAttributes: attributes)
        let width = size.width + Theme.space6 * 2
        let tag = NSRect(x: centred ? origin.x - width / 2 : origin.x, y: origin.y, width: width, height: Theme.badgeHeight)
        color(fill).setFill()
        NSBezierPath(roundedRect: tag, xRadius: tag.height / 2, yRadius: tag.height / 2).fill()
        words.draw(at: NSPoint(x: tag.minX + Theme.space6, y: tag.midY - size.height / 2), withAttributes: attributes)
    }

    /// While trimming: how far the edge has moved, on the moving edge (the
    /// clip's middle for a slip or slide), 4 from the clip's top.
    private func drawTrimDelta(rows: [Row], sequence: EditSequence) {
        guard let (id, edge) = drag?.trimmed, let delta = trimDelta, let place = sequence.place(of: id),
              let clip = sequence.clip(id), let row = rows.first(where: { $0.kind == place.kind && $0.index == place.track }) else { return }
        let r = rect(of: clip, in: row)
        let at: CGFloat
        switch drag {
        case .ripple(_, .start, _, _), .trim(_, .start, _, _): at = r.minX
        default: at = edge == .end ? r.maxX : r.midX
        }
        let sign = delta < .zero ? "\u{2212}" : "+"
        let magnitude = delta < .zero ? Rational.zero - delta : delta
        drawTag(sign + editor.timecode(magnitude), at: NSPoint(x: at, y: r.minY + Theme.clipTagTop),
                centred: true, fill: Theme.fillClipHandle)
    }

    /// While a transition's length is dragged: how much it has grown or
    /// shrunk, on the dragged end.
    private func drawTransitionDelta(rows: [Row], sequence: EditSequence) {
        guard case .transition(let original, let right, _, _) = drag, let length = transitionLength,
              let placed = sequence.placedTransition(original.id),
              let row = rows.first(where: { $0.kind == .video && sequence.videoTracks[$0.index].clips.contains { $0.id == placed.owner } })
        else { return }
        let r = rect(of: placed, in: row)
        let before = editor.sequence.placedTransition(original.id).map { $0.range.upperBound - $0.range.lowerBound } ?? length
        let delta = length - before
        let sign = delta < .zero ? "\u{2212}" : "+"
        let magnitude = delta < .zero ? Rational.zero - delta : delta
        drawTag(sign + editor.timecode(magnitude), at: NSPoint(x: right ? r.maxX : r.minX, y: r.minY + Theme.clipTagTop),
                centred: true, fill: Theme.fillClipHandle)
    }

    /// The markers, with any being dragged where it would land.
    private var shownMarkers: [Marker] {
        var markers = sequence.markers
        if let (id, time) = markerPreview, let i = markers.firstIndex(where: { $0.id == id }) { markers[i].time = time }
        return markers
    }

    /// The pin: a rounded top, a point on the marker's time at the ruler's
    /// foot.
    private func markerPin(at px: CGFloat) -> NSBezierPath {
        let w = Theme.markerWidth, h = Theme.markerHeight, r = Theme.space2
        let top = Theme.ruler - h, shoulder = Theme.ruler - w / 2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: px, y: Theme.ruler))
        path.line(to: NSPoint(x: px - w / 2, y: shoulder))
        path.line(to: NSPoint(x: px - w / 2, y: top + r))
        path.curve(to: NSPoint(x: px - w / 2 + r, y: top), controlPoint1: NSPoint(x: px - w / 2, y: top), controlPoint2: NSPoint(x: px - w / 2, y: top))
        path.line(to: NSPoint(x: px + w / 2 - r, y: top))
        path.curve(to: NSPoint(x: px + w / 2, y: top + r), controlPoint1: NSPoint(x: px + w / 2, y: top), controlPoint2: NSPoint(x: px + w / 2, y: top))
        path.line(to: NSPoint(x: px + w / 2, y: shoulder))
        path.close()
        return path
    }

    private func drawMarkers() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.clip(to: NSRect(x: clipsLeft - Theme.markerWidth, y: 0, width: clipsWidth + Theme.markerWidth, height: Theme.ruler))
        for marker in shownMarkers {
            let px = x(marker.time)
            guard px >= clipsLeft - Theme.markerWidth, px <= bounds.maxX + Theme.markerWidth else { continue }
            let pin = markerPin(at: px)
            let selected = marker.id == editor.selectedMarker
            color(selected ? Theme.fillMarkerSelected : Theme.fillMarker).setFill()
            pin.fill()
            if selected {
                color(Theme.borderClipSelected).setStroke()
                pin.lineWidth = Theme.line
                pin.stroke()
            }
        }
        context.restoreGState()
    }

    /// Under the ruler, over the clips: the selected marker's line, and the
    /// hovered one's name.
    private func drawMarkerLines() {
        for marker in shownMarkers {
            let px = x(marker.time)
            if marker.id == editor.selectedMarker {
                color(Theme.fillMarker).setFill()
                NSRect(x: px - Theme.hairline, y: Theme.ruler, width: Theme.hairline * 2, height: bounds.height).fill()
            }
            if marker.id == hoveredMarker, drag == nil || markerPreview != nil {
                drawTag(marker.name.isEmpty ? "Marker" : marker.name, at: NSPoint(x: px, y: Theme.ruler + Theme.space4),
                        centred: false, fill: Theme.fillMarker)
            }
        }
    }

    /// The marker whose pin is under the point.
    private func marker(at p: NSPoint) -> Marker? {
        guard p.y < Theme.ruler, p.y >= Theme.ruler - Theme.markerHeight - Theme.space2, p.x >= clipsLeft - Theme.markerWidth / 2 else { return nil }
        return sequence.markers.min { abs(x($0.time) - p.x) < abs(x($1.time) - p.x) }
            .flatMap { abs(x($0.time) - p.x) <= Theme.markerWidth / 2 + 1 ? $0 : nil }
    }

    // MARK: Comments

    /// One dot per frame with comments not yet resolved, while comments
    /// show: its frame and its middle. It sits along the ruler's foot as in
    /// Twine, or at its head where a marker's pin has that spot.
    private func commentDots() -> [(time: Rational, centre: NSPoint)] {
        guard editor.showsComments else { return [] }
        let pins = shownMarkers.map { x($0.time) }
        let clear = (Theme.markerWidth + Theme.commentDotHover) / 2
        var seen = Set<Rational>()
        return sequence.comments.compactMap { comment in
            let time = comment.time.floored(to: rate)
            guard !comment.isResolved, seen.insert(time).inserted else { return nil }
            let px = x(time)
            guard px >= clipsLeft - Theme.commentDotHover, px <= bounds.maxX + Theme.commentDotHover else { return nil }
            let atHead = pins.contains { abs($0 - px) < clear }
            return (time, NSPoint(x: px, y: atHead ? Theme.commentDotRise : Theme.ruler - Theme.commentDotRise))
        }
    }

    /// The stretches comments cover: the open ones while comments show, and
    /// always the one being written or dragged out.
    private var commentStretches: [Range<Rational>] {
        var comments = editor.showsComments ? sequence.comments.filter { !$0.isResolved } : []
        if let draft = editor.commentDraft { comments.append(draft) }
        return comments.filter(\.hasLength).map { $0.time..<$0.end } + (commentStretch.map { [$0] } ?? [])
    }

    private func drawCommentStretches() {
        color(Theme.commentBandColor).setFill()
        let side = Theme.commentDot
        for stretch in commentStretches {
            // Its round start is behind its dot. Held near the view, as a
            // long one zoomed in can be very wide.
            let left = max(x(stretch.lowerBound) - side / 2, clipsLeft - side)
            let right = min(max(x(stretch.upperBound), left + side), bounds.maxX + side)
            guard right > left else { continue }
            NSBezierPath(roundedRect: NSRect(x: left, y: Theme.ruler - Theme.commentDotRise - side / 2, width: right - left, height: side),
                         xRadius: side / 2, yRadius: side / 2).fill()
        }
    }

    /// The stretch from a press to a point, its ends on clips' edges and
    /// markers when close, held inside the sequence.
    private func stretch(from: Rational, to p: NSPoint) -> Range<Rational> {
        func placed(_ time: Rational) -> Rational {
            let near = snap([time], excluding: [], toPlayhead: false)?.at ?? time
            return min(max(near, .zero), max(editor.sequenceEnd, .zero)).floored(to: rate)
        }
        let a = placed(from), b = placed(time(atX: p.x))
        return min(a, b)..<max(a, b)
    }

    private func drawCommentDots(context: CGContext) {
        context.saveGState()
        context.clip(to: NSRect(x: clipsLeft, y: 0, width: clipsWidth, height: Theme.ruler))
        drawCommentStretches()
        color(Theme.commentDotColor).setFill()
        for dot in commentDots() {
            let side = dot.time == hoveredDot ? Theme.commentDotHover : Theme.commentDot
            NSBezierPath(ovalIn: NSRect(x: dot.centre.x - side / 2, y: dot.centre.y - side / 2, width: side, height: side)).fill()
        }
        context.restoreGState()
    }

    /// The frame whose dot is under a point, if any.
    private func commentDot(at p: NSPoint) -> Rational? {
        guard p.x >= clipsLeft, p.y < Theme.ruler else { return nil }
        let reach = Theme.commentDotHover / 2 + Theme.space2
        return commentDots().filter { abs($0.centre.x - p.x) <= reach && abs($0.centre.y - p.y) <= Theme.commentDotHover }
            .min { abs($0.centre.x - p.x) < abs($1.centre.x - p.x) }?.time
    }

    /// Scrolls a moment into sight, near the left, when it is out of it.
    func reveal(_ time: Rational) {
        let px = x(time)
        guard px < clipsLeft || px > bounds.maxX - Theme.space8 else { return }
        leftTime = reachable(time.seconds - 0.05 * Double(clipsWidth / pps))
        needsDisplay = true
    }

    /// What the clips of one draw look up, found once and not by each of
    /// them: a thousand clips asked the disk a thousand times.
    private final class Look {
        /// Each file's asset and where it is.
        var files: [UUID: (asset: MediaAsset?, url: URL?)] = [:]
        /// The clips showing their trim handles.
        let hovered: Set<UUID>
        /// What transitions lie over, on this track.
        var covered: [UUID: Covered] = [:]

        init(hovered: Set<UUID>) { self.hovered = hovered }
    }

    private func drawClip(_ clip: Clip, in row: Row, track: Track, hidden: Bool, lit: Set<ClipEdge>, look: Look, context: CGContext) {
        let r = rect(of: clip, in: row)
        // Copies being dragged are lit in place of the clips they are of.
        let selected = (landingIDs.isEmpty ? editor.selection : landingIDs).contains(clip.id)
        let missing = editor.missing.contains(clip.mediaID)
        if look.files[clip.mediaID] == nil {
            let asset = editor.asset(clip.mediaID)
            look.files[clip.mediaID] = (asset, asset.flatMap(editor.url(of:)))
        }
        let (asset, url) = look.files[clip.mediaID]!
        let dimmed = track.isHidden || track.isMuted || hidden

        let shape = NSBezierPath(roundedRect: r, xRadius: Theme.radiusClip, yRadius: Theme.radiusClip)
        let fill: Color = missing ? Theme.fillDangerHighlight
            : row.kind == .video ? (selected ? Theme.fillClipVideoSelected : Theme.fillClipVideo)
            : (selected ? Theme.fillClipAudioSelected : Theme.fillClipAudio)
        // A hidden or muted track's clips are drawn as disabled.
        context.saveGState()
        if dimmed { context.setAlpha(Theme.disabledOpacity) }
        color(fill).setFill()
        shape.fill()

        context.saveGState()
        shape.addClip()
        if track.isCollapsed || missing || clip.text != nil {
            // A collapsed track's clips are strips carrying their names; a
            // missing file has nothing else to show, nor has a text.
            drawName(clip, asset: asset, in: open(r, look.covered[clip.id]), missing: missing)
        } else if let asset, let url {
            switch row.kind {
            case .video: drawFilmstrip(clip, url: url, kind: asset.kind, in: r, context: context)
            case .audio:
                if let wave = editor.previews.waveform(url) {
                    drawWaveform(wave, clip: clip, in: r)
                }
            }
        }
        context.restoreGState()

        // Under the pointer, and on the clips linked to it, the trim
        // handles at both ends.
        // With the Trim tool, or while trimming, the edges that would move.
        let edges: Set<ClipEdge> = look.hovered.contains(clip.id) ? [.start, .end] : lit
        if !edges.isEmpty, !missing {
            context.saveGState()
            shape.addClip()
            color(Theme.fillClipHandle).setFill()
            let w = min(Theme.clipHandle, r.width / 2)
            if edges.contains(.start) { NSRect(x: r.minX, y: r.minY, width: w, height: r.height).fill() }
            if edges.contains(.end) { NSRect(x: r.maxX - w, y: r.minY, width: w, height: r.height).fill() }
            context.restoreGState()
        }
        if !missing {
            drawMarks(clip, kind: row.kind, in: open(r, look.covered[clip.id]))
        }
        // Selected: a line drawn inside the clip; otherwise its edge.
        let width = selected ? Theme.line : Theme.hairline
        let outline = NSBezierPath(roundedRect: r.insetBy(dx: width / 2, dy: width / 2),
                                   xRadius: Theme.radiusClip, yRadius: Theme.radiusClip)
        color(selected ? Theme.borderClipSelected : Theme.borderClipEdge).setStroke()
        outline.lineWidth = width
        outline.stroke()
        context.restoreGState()
    }

    /// A transition (Weave DS, transition chips 308:25967): a blue pill as
    /// long as it plays, with its icon where there is room. Under the pointer,
    /// its name and pale purple handles on the ends that drag; selected, a
    /// purple line inside.
    private func drawTransition(_ placed: PlacedTransition, in row: Row, dimmed: Bool, context: CGContext) {
        let r = rect(of: placed, in: row)
        let id = placed.transition.id
        let selected = editor.selectedTransition == id
        let dragging: Bool = { if case .transition(let t, _, _, _) = drag { t.id == id } else { false } }()
        let hovered = (hoveredTransition == id || dragging) && drag.map { _ in dragging } ?? true
        let between = placed.outgoing != nil && placed.incoming != nil
        let fadeIn = !between && placed.incoming != nil
        let radius = min(r.width, r.height) / 2
        context.saveGState()
        if dimmed { context.setAlpha(Theme.disabledOpacity) }
        context.saveGState()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).addClip()
        color(Theme.fillTransition).setFill()
        r.fill()
        if hovered {
            // The ends that drag: both between clips, the inner one on a fade.
            color(Theme.fillClipHandle).setFill()
            let w = min(Theme.clipHandle, r.width / 2)
            if between || !fadeIn { NSRect(x: r.minX, y: r.minY, width: w, height: r.height).fill() }
            if between || fadeIn { NSRect(x: r.maxX - w, y: r.minY, width: w, height: r.height).fill() }
        }
        context.restoreGState()
        let line = selected ? Theme.line : Theme.transitionLine
        let outline = NSBezierPath(roundedRect: r.insetBy(dx: min(line, r.width) / 2, dy: line / 2),
                                   xRadius: max(radius - line / 2, 0), yRadius: max(radius - line / 2, 0))
        outline.lineWidth = line
        color(selected ? Theme.borderClipSelected : Theme.edge).setStroke()
        outline.stroke()
        // 9 from the start, or in the middle of a pill too short for that,
        // clear of its handles.
        let icon = Theme.transitionIcon, inset = Theme.transitionIconInset
        if r.width >= icon + Theme.clipHandle * 2 {
            drawIcon(.transition, in: NSRect(x: min(r.minX + inset, r.midX - icon / 2), y: r.midY - icon / 2, width: icon, height: icon),
                     color: Theme.inkOnClip)
        }
        // Its name, beside the icon where the pill is long enough and else
        // in a tag after it. Hidden while its length is dragged.
        if hovered && !dragging {
            let attributes: [NSAttributedString.Key: Any] = [.font: TimelineType.clipName, .foregroundColor: color(Theme.inkOnClip)]
            let name = placed.transition.kind.title as NSString
            let size = name.size(withAttributes: attributes)
            var left = r.minX + inset + icon + Theme.space4
            if left + size.width + inset > r.maxX {
                let tag = NSRect(x: r.maxX + Theme.space4, y: r.midY - Theme.badgeHeight / 2, width: size.width + Theme.space6 * 2,
                                 height: Theme.badgeHeight)
                color(Theme.fillTransition).setFill()
                NSBezierPath(roundedRect: tag, xRadius: tag.height / 2, yRadius: tag.height / 2).fill()
                left = tag.minX + Theme.space6
            }
            name.draw(at: NSPoint(x: left, y: r.midY - size.height / 2), withAttributes: attributes)
        }
        context.restoreGState()
    }

    /// What has been done to a clip's timing, at its top right (Weave DS,
    /// Weave / Clip marks 245:23): its speed when not 100%, a reverse mark,
    /// a freeze mark. Left out when the clip is too short to hold it beside
    /// its name.
    private func drawMarks(_ clip: Clip, kind: TrackKind, in r: NSRect) {
        let speed: String? = clip.isFreeze || clip.speed == Rational(1) ? nil : Self.percent(clip.speed)
        var icons: [Icon] = []
        if clip.isReversed && !clip.isFreeze { icons.append(.reverse) }
        if clip.isFreeze { icons.append(.freeze) }
        guard speed != nil || !icons.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [.font: TimelineType.clipName, .foregroundColor: color(Theme.inkOnClip)]
        let words = speed.map { ($0 as NSString, ($0 as NSString).size(withAttributes: attributes)) }
        var width = Theme.space6 * 2 + (words?.1.width ?? 0) + CGFloat(icons.count) * Theme.clipMarkIcon
        width += Theme.space3 * CGFloat(max(icons.count + (words == nil ? 0 : 1) - 1, 0))
        guard r.width >= width + Theme.clipTagInset * 2 + Theme.space20 else { return }
        let right = min(r.maxX, bounds.maxX) - Theme.clipTagInset
        guard right - width > max(r.minX, clipsLeft) else { return }
        let tag = NSRect(x: right - width, y: r.minY + Theme.clipTagTop, width: width, height: Theme.badgeHeight)
        color(kind == .video ? Theme.fillClipVideo : Theme.fillClipAudio).setFill()
        NSBezierPath(roundedRect: tag, xRadius: tag.height / 2, yRadius: tag.height / 2).fill()
        var x = tag.minX + Theme.space6
        if let (text, size) = words {
            text.draw(at: NSPoint(x: x, y: tag.midY - size.height / 2), withAttributes: attributes)
            x += size.width + Theme.space3
        }
        for icon in icons {
            drawIcon(icon, in: NSRect(x: x, y: tag.midY - Theme.clipMarkIcon / 2, width: Theme.clipMarkIcon, height: Theme.clipMarkIcon),
                     color: Theme.inkOnClip)
            x += Theme.clipMarkIcon + Theme.space3
        }
    }

    /// A speed as a percentage: whole when it is, else to a tenth.
    static func percent(_ speed: Rational) -> String {
        let value = (speed.seconds * 1000).rounded() / 10
        return (value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)) + "%"
    }

    /// A video clip as pictures of its footage side by side, edge to edge,
    /// each showing the moment at its left edge.
    private func drawFilmstrip(_ clip: Clip, url: URL, kind: MediaKind, in r: NSRect, context: CGContext) {
        let frame = editor.rate.frameDuration
        // Each picture the footage at its left edge, at the clip's speed and
        // either way round.
        func footage(_ x: CGFloat) -> Rational {
            max(clip.sourceTime(at: clip.start + Rational(seconds: Double((x - r.minX) / pps), denominator: 6000), frame: frame), .zero)
        }
        let first = editor.previews.picture(url, kind: kind, at: footage(r.minX))
        let aspect = first.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? Theme.mediaTileAspect
        let w = max(r.height * aspect, Theme.space8)
        var left = r.minX
        // Skip pictures left of the visible part, keeping their places.
        if left + w < clipsLeft { left += ((clipsLeft - left) / w).rounded(.down) * w }
        while left < min(r.maxX, bounds.maxX) {
            let at = footage(left)
            if let picture = editor.previews.picture(url, kind: kind, at: at) {
                let box = NSRect(x: left, y: r.minY, width: w, height: r.height)
                context.saveGState()
                // Flipped view: draw the picture the right way up.
                context.translateBy(x: 0, y: box.maxY + box.minY)
                context.scaleBy(x: 1, y: -1)
                context.draw(picture, in: box)
                context.restoreGState()
            }
            left += w
        }
    }

    /// A clip's name inside it, for a collapsed or missing clip.
    private func drawName(_ clip: Clip, asset: MediaAsset?, in r: NSRect, missing: Bool) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: TimelineType.clipName,
            .foregroundColor: color(missing ? Theme.inkDanger : Theme.inkOnClip),
        ]
        let left = r.minX + Theme.space10
        let name = (missing ? "\(asset?.name ?? "File") missing" : clip.text?.name ?? asset?.name ?? "") as NSString
        let size = name.size(withAttributes: attributes)
        let box = NSRect(x: left, y: r.midY - size.height / 2, width: max(r.maxX - left - Theme.space10, 0), height: size.height)
        if box.width > Theme.space8 {
            name.draw(with: box, options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: attributes)
        }
    }

    /// The clip under the pointer and the clips linked to it: they show
    /// their trim handles and name tags together.
    private func hoveredClips(_ sequence: EditSequence) -> [UUID] {
        guard drag == nil, [.select, .comment, .text].contains(editor.tool), let hoveredClip, let hovered = sequence.clip(hoveredClip) else { return [] }
        return hovered.linkID.map { link in sequence.allClips.filter { $0.linkID == link }.map(\.id) } ?? [hoveredClip]
    }

    /// The name tags over the clip under the pointer and the clips linked
    /// to it, drawn above every clip.
    private func drawTags(rows: [Row], sequence: EditSequence) {
        for id in hoveredClips(sequence) {
            guard let place = sequence.place(of: id),
                  !sequence.tracks(place.kind)[place.track].isCollapsed,
                  !editor.missing.contains(sequence.tracks(place.kind)[place.track].clips[place.index].mediaID),
                  let row = rows.first(where: { $0.kind == place.kind && $0.index == place.track }) else { continue }
            let clip = sequence.tracks(place.kind)[place.track].clips[place.index]
            // A text carries its name already.
            guard clip.text == nil else { continue }
            let r = open(rect(of: clip, in: row), place.kind == .video ? covered(on: sequence.videoTracks[place.track])[id] : nil)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: TimelineType.clipName,
                .foregroundColor: color(Theme.inkOnClip),
            ]
            let name = (editor.asset(clip.mediaID)?.name ?? "") as NSString
            let size = name.size(withAttributes: attributes)
            // 10 from the clip's start, clear of the trim handle, or from a
            // transition over it; cut off at the clip's end.
            let left = max(r.minX, clipsLeft) + Theme.clipTagInset
            let width = min(size.width + Theme.space6 * 2, max(r.maxX - left, 0))
            guard width > Theme.space20 else { continue }
            let tag = NSRect(x: left, y: r.minY + Theme.clipTagTop, width: width, height: Theme.badgeHeight)
            color(place.kind == .video ? Theme.fillClipVideo : Theme.fillClipAudio).setFill()
            NSBezierPath(roundedRect: tag, xRadius: tag.height / 2, yRadius: tag.height / 2).fill()
            let textLeft = tag.minX + Theme.space6
            name.draw(with: NSRect(x: textLeft, y: tag.midY - size.height / 2, width: max(tag.maxX - Theme.space6 - textLeft, 0), height: size.height),
                      options: [.truncatesLastVisibleLine, .usesLineFragmentOrigin], attributes: attributes)
        }
    }

    /// The sound's peaks, mirrored about the clip's middle, a bar every
    /// point and a half, filling the clip.
    private func drawWaveform(_ wave: MediaPreviews.Waveform, clip: Clip, in r: NSRect) {
        let top = r.minY + Theme.space2
        let mid = (top + r.maxY) / 2
        let half = (r.maxY - top) / 2 - Theme.space2
        guard half > 1 else { return }
        let perPoint = Double(MediaPreviews.Waveform.perSecond) / Double(pps)
        let from = max(r.minX, clipsLeft), to = min(r.maxX, bounds.maxX)
        guard to > from else { return }
        let path = CGMutablePath()
        var px = from
        while px < to {
            // The footage under this bar, at the clip's speed and either way
            // round.
            let into = Double(px - r.minX) / Double(pps)
            let a = (clip.sourceStart.seconds + (clip.isReversed ? clip.duration.seconds - into : into) * clip.speed.seconds)
            let b = a + (clip.isReversed ? -1 : 1) * perPoint / Double(MediaPreviews.Waveform.perSecond) * clip.speed.seconds
            let i0 = Int(min(a, b) * Double(MediaPreviews.Waveform.perSecond))
            let i1 = max(i0 + 1, Int((max(a, b) * Double(MediaPreviews.Waveform.perSecond)).rounded(.up)))
            var peak: Float = 0
            if i0 < wave.peaks.count {
                for i in max(i0, 0)..<min(i1, wave.peaks.count) { peak = max(peak, wave.peaks[i]) }
            }
            // On a decibel scale from -60 dB, as editors draw sound, so quiet
            // speech still shows its shape.
            let level = peak > 0 ? max(0, (20 * log10(Double(peak)) + 60) / 60) : 0
            let h = max(CGFloat(level) * half, Theme.hairline / 2)
            path.addRect(CGRect(x: px, y: mid - h, width: Theme.hairline * 2, height: h * 2))
            px += Theme.line + Theme.hairline
        }
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.addPath(path)
        context.setFillColor(color(Theme.inkWaveform).cgColor)
        context.fillPath()
    }

    private func drawHeaders(rows: [Row], sequence: EditSequence) {
        color(Theme.surfaceSunken).setFill()
        NSRect(x: 0, y: Theme.ruler, width: clipsLeft, height: bounds.height).fill()
        let nameAttributes: [NSAttributedString.Key: Any] = [.font: TimelineType.trackName, .foregroundColor: color(Theme.inkSecondaryStrong)]
        for row in rows where row.rect.maxY > Theme.ruler {
            let track = sequence.tracks(row.kind)[row.index]
            let name = track.name as NSString
            let size = name.size(withAttributes: nameAttributes)
            name.draw(at: NSPoint(x: Theme.space10, y: row.rect.midY - size.height / 2), withAttributes: nameAttributes)
            // Ghost buttons; one that is on takes the accent.
            for (icon, on, box) in switches(of: track, kind: row.kind, in: row.rect) {
                if on {
                    color(Theme.fillAccentHighlight).setFill()
                    NSBezierPath(roundedRect: box, xRadius: Theme.radiusTrackSwitch, yRadius: Theme.radiusTrackSwitch).fill()
                }
                let tint = on ? Theme.inkAccent : Theme.inkSecondary
                drawIcon(icon, in: box.insetBy(dx: (box.width - Theme.iconSmall) / 2, dy: (box.height - Theme.iconSmall) / 2), color: tint)
            }
            color(Theme.borderHairline).setFill()
            NSRect(x: 0, y: row.rect.maxY - Theme.hairline, width: clipsLeft, height: Theme.hairline).fill()
        }
        drawDivider(from: 0, width: clipsLeft)
        color(Theme.borderHairline).setFill()
        NSRect(x: clipsLeft - Theme.hairline, y: Theme.ruler, width: Theme.hairline, height: bounds.height).fill()
    }

    /// The double line between video and audio, over the lanes and, once
    /// their ground is down, the headers.
    private func drawDivider(from x: CGFloat, width: CGFloat) {
        let divider = NSRect(x: x, y: dividerY, width: width, height: Theme.trackDivider)
        color(Theme.surfaceSunken).setFill()
        divider.fill()
        color(Theme.borderControl).setFill()
        NSRect(x: x, y: divider.minY, width: width, height: Theme.hairline).fill()
        NSRect(x: x, y: divider.maxY - Theme.hairline, width: width, height: Theme.hairline).fill()
    }

    /// A track header's switches, right to left: lock, then hide for video
    /// or mute for audio. Solo and Collapse are in the header's menu.
    private func switches(of track: Track, kind: TrackKind, in rect: NSRect) -> [(Icon, Bool, NSRect)] {
        let side = Theme.trackSwitch
        var right = clipsLeft - Theme.space4 + Theme.space2
        func next() -> NSRect {
            right -= side + Theme.space2
            return NSRect(x: right, y: rect.midY - side / 2, width: side, height: side)
        }
        var items: [(Icon, Bool, NSRect)] = [(track.isLocked ? .lock : .unlock, track.isLocked, next())]
        switch kind {
        case .video:
            items.append((track.isHidden ? .eyeSlash : .eye, track.isHidden, next()))
        case .audio:
            items.append((track.isMuted ? .speakerOff : .speaker, track.isMuted, next()))
        }
        return items
    }

    private func drawIcon(_ icon: Icon, in rect: NSRect, color tint: Color) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let path = IconShape(icon: icon).path(in: rect).cgPath
        context.addPath(path)
        context.setFillColor(color(tint).cgColor)
        context.fillPath()
    }

    /// Twine's ruler: times in the middle of the strip, whole seconds apart,
    /// with dots between, and a line where the sequence ends.
    private func drawRuler(context: CGContext) {
        color(Theme.surfaceSunken).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: Theme.ruler).fill()

        context.saveGState()
        context.clip(to: NSRect(x: clipsLeft, y: 0, width: clipsWidth, height: Theme.ruler))
        let end = x(sequence.duration)
        if end < bounds.width {
            color(Theme.pastTheEnd).setFill()
            NSRect(x: max(end, clipsLeft), y: 0, width: bounds.width - max(end, clipsLeft), height: Theme.ruler).fill()
        }
        let steps: [Double] = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800, 3600]
        let step = steps.first { CGFloat($0) * pps >= Theme.rulerStep } ?? 7200
        let minor = step / 5
        let mid = Theme.ruler / 2
        let attributes: [NSAttributedString.Key: Any] = [.font: TimelineType.ruler, .foregroundColor: color(Theme.inkTertiary)]
        let dots = color(Theme.inkTertiary).withAlphaComponent(color(Theme.inkTertiary).alphaComponent * Theme.rulerDotOpacity)
        // By counting, not adding, so a long ruler does not drift. One step
        // to each side, for times half in view.
        let first = max(0, Int(((leftTime - Double(Theme.timelineLead / pps)) / minor).rounded(.down)) - 5)
        let last = Int(((leftTime + Double(clipsWidth / pps)) / minor).rounded(.up)) + 5
        for i in first...max(first, last) {
            let px = timeLeft + CGFloat(Double(i) * minor - leftTime) * pps
            if i.isMultiple(of: 5) {
                let label = Timecode.brief(Double(i / 5) * step) as NSString
                let size = label.size(withAttributes: attributes)
                label.draw(at: NSPoint(x: px - size.width / 2, y: mid - size.height / 2), withAttributes: attributes)
            } else {
                dots.setFill()
                let side = Theme.rulerDot
                NSBezierPath(ovalIn: NSRect(x: px - side / 2, y: mid - side / 2, width: side, height: side)).fill()
            }
        }
        if sequence.duration > .zero {
            color(Theme.inkTertiary).setFill()
            NSRect(x: end - Theme.playheadLine / 2, y: 0, width: Theme.playheadLine, height: Theme.ruler).fill()
        }
        context.restoreGState()

        color(Theme.borderHairline).setFill()
        NSRect(x: 0, y: Theme.ruler - Theme.hairline, width: bounds.width, height: Theme.hairline).fill()
        NSRect(x: clipsLeft - Theme.hairline, y: 0, width: Theme.hairline, height: Theme.ruler).fill()
    }

    /// The playhead's pill, whole while the playhead is in view: at either
    /// end it is pushed in, and the line still marks the time. Nil out of
    /// view.
    private func playheadPill() -> NSRect? {
        let px = x(editor.playhead)
        guard px >= clipsLeft - 1, px <= bounds.width else { return nil }
        let width = playheadTime.size(withAttributes: [.font: TimelineType.playhead]).width + Theme.playheadPillPad * 2
        return NSRect(x: min(max(px - width / 2, clipsLeft), bounds.width - width), y: (Theme.ruler - Theme.playheadPill) / 2,
                      width: width, height: Theme.playheadPill)
    }

    private var playheadTime: NSString { Timecode.brief(editor.playhead.seconds) as NSString }

    /// Twine's playhead: a line from the ruler down, and a pill on it with
    /// the time in whole seconds.
    fileprivate func drawPlayhead() {
        let px = x(editor.playhead)
        guard px >= clipsLeft - 1, px <= bounds.maxX + 1 else { return }
        color(Theme.inkAccent).setFill()
        let top = Theme.ruler / 2
        NSRect(x: px - Theme.playheadLine / 2, y: top, width: Theme.playheadLine, height: bounds.height - top).fill()
        guard let pill = playheadPill() else { return }
        color(Theme.fillPlayhead).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        let attributes: [NSAttributedString.Key: Any] = [.font: TimelineType.playhead, .foregroundColor: color(Theme.inkOnAccent)]
        let size = playheadTime.size(withAttributes: attributes)
        playheadTime.draw(at: NSPoint(x: pill.midX - size.width / 2, y: pill.midY - size.height / 2), withAttributes: attributes)
    }

    private func color(_ c: Color) -> NSColor { NSColor(c) }

    // MARK: Pointer

    override func cursorUpdate(with event: NSEvent) { setCursor(at: convert(event.locationInWindow, from: nil)) }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        optionDown = event.modifierFlags.contains(.option)
        setCursor(at: p)
        hoverPoint = p
        if editor.tool != .select { needsDisplay = true }
        skim()
        // Over a transition, the clips under it are not lit.
        let over = transition(at: p) == nil ? clip(at: p)?.0.id : nil
        if over != hoveredClip {
            hoveredClip = over
            needsDisplay = true
        }
        let overTransition = transition(at: p)?.0.transition.id
        if overTransition != hoveredTransition {
            hoveredTransition = overTransition
            needsDisplay = true
        }
        let overMarker = marker(at: p)?.id
        if overMarker != hoveredMarker {
            hoveredMarker = overMarker
            needsDisplay = true
        }
        let overDot = overMarker == nil ? commentDot(at: p) : nil
        if overDot != hoveredDot {
            hoveredDot = overDot
            needsDisplay = true
        }
    }

    /// Option changes what the Trim tool would do, and the pointer; while
    /// clips are dragged it makes copies of them.
    override func flagsChanged(with event: NSEvent) {
        let now = event.modifierFlags.contains(.option)
        if now != optionDown {
            optionDown = now
            if case .move = drag {
                if let dragPoint { dragClips(to: dragPoint, copying: now) }
            } else if let hoverPoint {
                setCursor(at: hoverPoint)
            }
            needsDisplay = true
        }
        super.flagsChanged(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        skim()
        if editor.tool != .select || hoveredClip != nil || hoveredMarker != nil || hoveredDot != nil { needsDisplay = true }
        hoveredClip = nil
        hoveredDot = nil
        hoveredMarker = nil
        if hoveredTransition != nil { needsDisplay = true }
        hoveredTransition = nil
    }

    private func setCursor(at p: NSPoint) {
        if p.x >= clipsLeft, p.y >= Theme.ruler {
            if editor.tool == .blade {
                Cursors.crosshair.set()
                return
            }
            if editor.tool == .trim {
                switch trimTarget(at: p) {
                case .ripple: Cursors.ripple.set()
                case .roll: Cursors.roll.set()
                case .slip: Cursors.slip.set()
                case .slide: Cursors.slide.set()
                case nil: Cursors.arrow.set()
                }
                return
            }
            if let (_, end) = transition(at: p) {
                (end == nil ? Cursors.arrow : Cursors.resizeHorizontal).set()
                return
            }
            if edge(at: p) != nil {
                Cursors.resizeHorizontal.set()
                return
            }
        }
        if p.y < Theme.ruler, p.x >= clipsLeft, marker(at: p) == nil, commentDot(at: p) == nil, let pill = playheadPill(), pill.contains(p) {
            Cursors.hand.set()
            return
        }
        (takesComment(at: p) ? Cursors.comment : Cursors.arrow).set()
    }

    /// The Comment tool on the ruler, off the pins and dots on it and the
    /// playhead's pill (which still scrubs): a drag leaves a comment over
    /// what it covers.
    private func takesComment(at p: NSPoint) -> Bool {
        editor.tool == .comment && editor.versions == nil && p.y < Theme.ruler && p.x >= clipsLeft
            && marker(at: p) == nil && commentDot(at: p) == nil && playheadPill()?.contains(p) != true
    }

    override func mouseDown(with event: NSEvent) {
        editor.endTyping()
        window?.makeFirstResponder(self)
        editor.focus = .timeline
        let p = convert(event.locationInWindow, from: nil)
        let adding = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command)

        if let marker = marker(at: p) {
            editor.selectMarker(marker.id)
            drag = .marker(marker.id, start: p, from: marker.time)
            needsDisplay = true
            return
        }
        // A comment's dot takes the playhead to its frame, where its pins
        // show, closed. Dragging on from it does not scrub.
        if let time = commentDot(at: p) {
            editor.selectMarker(nil)
            editor.finishCommentDraft()
            editor.goToComments(at: time)
            return
        }
        if p.y < Theme.ruler {
            // Under the play controls there is no ruler.
            guard p.x >= clipsLeft else { return }
            editor.selectMarker(nil)
            if editor.isPlaying { editor.isPlaying = false }
            if takesComment(at: p) {
                // One being written is kept if it has words.
                editor.finishCommentDraft()
                editor.openComment = nil
                editor.commentClosing = false
                editor.setPlayhead(time(atX: p.x))
                drag = .comment(start: p, from: time(atX: p.x))
                return
            }
            if let pill = playheadPill(), pill.contains(p) {
                drag = .scrub(grip: x(editor.playhead) - p.x)
            } else {
                drag = .scrub(grip: 0)
                editor.setPlayhead(time(atX: p.x))
            }
            Cursors.handGrabbed.set()
            return
        }
        if p.x < clipsLeft {
            pressHeader(at: p, clicks: event.clickCount)
            return
        }
        if editor.tool == .blade {
            if let (clip, _) = clip(at: p) {
                editor.split(at: snapped(time(atX: p.x)), clips: [clip.id])
            }
            return
        }
        let alone = event.modifierFlags.contains(.option)
        if editor.tool == .trim {
            optionDown = alone
            switch trimTarget(at: p) {
            case .ripple(let id, let edge):
                editor.select(id)
                drag = .ripple(id, edge, start: p, alone: alone)
            case .roll(let id):
                editor.select(id)
                drag = .roll(id, start: p, alone: alone)
            case .slip(let id):
                editor.select(id)
                drag = .slip(id, start: p)
            case .slide(let id):
                editor.select(id)
                drag = .slide(id, start: p)
            case nil:
                editor.select(nil)
            }
            trimDelta = drag == nil ? nil : .zero
            needsDisplay = true
            return
        }
        if let (placed, end) = transition(at: p) {
            editor.selectedTransition = placed.transition.id
            if let end {
                drag = .transition(placed.transition, right: end, centred: placed.outgoing != nil && placed.incoming != nil, start: p)
                transitionLength = placed.range.upperBound - placed.range.lowerBound
            }
            needsDisplay = true
            return
        }
        if let (clip, edge) = edge(at: p), !adding {
            editor.select(clip.id)
            drag = .trim(clip.id, edge, start: p, alone: alone)
            trimDelta = .zero
            return
        }
        if let (clip, row) = clip(at: p) {
            editor.select(clip.id, adding: adding)
            guard editor.selection.contains(clip.id) else { return }
            if event.clickCount == 2, clip.text != nil, !adding { return editor.editText(clip.id) }
            drag = .move(grabbed: clip.id, kind: row.kind, track: row.index, ids: editor.selection, start: p, startTime: clip.start)
            return
        }
        drag = .marquee(start: p, adding: adding, before: adding ? editor.selection : [])
        if !adding { editor.selection = [] }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let drag else { return }
        autoscroll(with: event)
        switch drag {
        case .scrub(let grip):
            editor.setPlayhead(time(atX: p.x + grip))
            Cursors.handGrabbed.set()
        case .comment(let start, let from):
            // The playhead goes along, so the viewer shows what is covered.
            guard commentStretch != nil || abs(p.x - start.x) > Self.clickReach else { return }
            let stretch = stretch(from: from, to: p)
            commentStretch = stretch
            editor.setPlayhead(p.x < start.x ? stretch.lowerBound : stretch.upperBound)
            Cursors.comment.set()
            needsDisplay = true
        case .move:
            dragClips(to: p, copying: event.modifierFlags.contains(.option))
        case .trim(let id, let edge, let start, let alone), .ripple(let id, let edge, let start, let alone):
            guard let clip = editor.sequence.clip(id) else { return }
            var offset = frames(Double((p.x - start.x) / pps))
            let moving = edge == .start ? clip.start : clip.end
            snappedAt = nil
            if let snap = snap([moving + offset], excluding: alone ? [id] : editor.sequence.withLinked([id])) {
                offset = offset + snap.shift
                snappedAt = snap.at
            }
            var s = editor.sequence
            if case .ripple = drag {
                s.ripple(id, edge, by: offset, least: rate.frameDuration, alone: alone, length: length)
            } else {
                s.trim(id, edge, by: offset, least: rate.frameDuration, alone: alone, length: length)
            }
            preview = s
            trimDelta = applied(drag, from: editor.sequence, to: s)
        case .roll(let id, let start, let alone):
            guard let clip = editor.sequence.clip(id) else { return }
            var offset = frames(Double((p.x - start.x) / pps))
            snappedAt = nil
            if let snap = snap([clip.end + offset], excluding: editor.sequence.withLinked([id])) {
                offset = offset + snap.shift
                snappedAt = snap.at
            }
            var s = editor.sequence
            s.roll(id, by: offset, least: rate.frameDuration, alone: alone, length: length)
            preview = s
            trimDelta = applied(drag, from: editor.sequence, to: s)
        case .slip(let id, let start):
            // Dragging right shows an earlier part, as in both editors: the
            // footage moves with the pointer.
            let offset = Rational.zero - frames(Double((p.x - start.x) / pps))
            var s = editor.sequence
            s.slip(id, by: offset, length: length)
            preview = s
            trimDelta = applied(drag, from: editor.sequence, to: s)
        case .slide(let id, let start):
            guard let clip = editor.sequence.clip(id) else { return }
            var offset = frames(Double((p.x - start.x) / pps))
            snappedAt = nil
            if let snap = snap([clip.start + offset, clip.end + offset], excluding: editor.sequence.withLinked([id])) {
                offset = offset + snap.shift
                snappedAt = snap.at
            }
            var s = editor.sequence
            s.slide(id, by: offset, least: rate.frameDuration, length: length)
            preview = s
            trimDelta = applied(drag, from: editor.sequence, to: s)
        case .marker(let id, let start, let from):
            var time = max(from + frames(Double((p.x - start.x) / pps)), .zero)
            snappedAt = nil
            if let snap = snap([time], excluding: [], markersExcept: id) {
                time = time + snap.shift
                snappedAt = snap.at
            }
            markerPreview = (id, time.floored(to: rate))
            hoveredMarker = id
        case .transition(let transition, let right, let centred, let start):
            let moved = frames(Double((p.x - start.x) / pps)) * Rational(centred ? 2 : 1)
            var changed = transition
            changed.duration = max(transition.duration + (right ? moved : Rational.zero - moved), rate.frameDuration)
            var s = editor.sequence
            s.updateTransition(changed)
            // As it is placed: held to the clips it lies over.
            if let placed = s.placedTransition(transition.id) {
                changed.duration = placed.range.upperBound - placed.range.lowerBound
                s = editor.sequence
                s.updateTransition(changed)
            }
            preview = s
            transitionLength = changed.duration
        case .marquee(let start, _, let before):
            let r = NSRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
            marquee = r
            var hit = Set<UUID>()
            for row in rows() {
                for clip in editor.sequence.tracks(row.kind)[row.index].clips where rect(of: clip, in: row).intersects(r) {
                    hit.insert(clip.id)
                }
            }
            editor.selection = before.union(editor.sequence.withLinked(hit))
        }
        needsDisplay = true
    }

    /// The clips being dragged with the pointer at `p`: moved, or with Option
    /// left where they are and copies of them dropped there (the user, 23
    /// December 2026). Option counts at any point in the drag.
    private func dragClips(to p: NSPoint, copying: Bool) {
        guard case .move(_, let kind, let track, let ids, let start, _) = drag else { return }
        dragPoint = p
        optionDown = copying
        var offset = frames(Double((p.x - start.x) / pps))
        // Snap the moving clips' edges to the others' and the playhead; a
        // copy's to its original's too.
        let moving = editor.sequence.withLinked(ids)
        let edges = editor.sequence.clips(moving).flatMap { [$0.start, $0.end] }
        snappedAt = nil
        if let snap = snap(edges.map { $0 + offset }, excluding: copying ? [] : moving) {
            offset = offset + snap.shift
            snappedAt = snap.at
        }
        // Past the last track, one more is added after a moment; or more,
        // with clips selected on tracks beyond the one grabbed. Not when it
        // would only leave the last one empty behind it, to go.
        let tracks = editor.sequence.tracks(kind)
        let highest = tracks.lastIndex { t in (copying || !t.isLocked) && t.clips.contains { moving.contains($0.id) } } ?? track
        let leavesLast = !copying && tracks.count > EditSequence.tracksKept && tracks[tracks.count - 1].clips.allSatisfy { moving.contains($0.id) }
        want(isPast(kind, p.y) && !leavesLast ? highest - track + 1 : 0, kind) { [weak self] in
            guard let self, let at = self.dragPoint else { return }
            self.dragClips(to: at, copying: self.optionDown)
        }
        let shift = self.track(kind, nearestTo: p.y) - track
        var s = based
        if copying {
            if copies.isEmpty { copies = s.copies(of: ids) }
            landing = s.dropped(copies, by: offset, kind, tracks: shift)
            s.add(landing)
        } else {
            landing = []
            s.move(ids, by: offset, videoTracks: kind == .video ? shift : 0, audioTracks: kind == .audio ? shift : 0)
        }
        preview = s
        (copying ? NSCursor.dragCopy : Cursors.arrow).set()
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            drag = nil
            copies = []
            landing = []
            dragPoint = nil
            endNewTracks()
            hoverPoint = convert(event.locationInWindow, from: nil)
            preview = nil
            snappedAt = nil
            marquee = nil
            markerPreview = nil
            trimDelta = nil
            transitionLength = nil
            commentStretch = nil
            needsDisplay = true
        }
        guard let drag else { return }
        switch drag {
        case .move(let grabbed, let kind, let track, let ids, _, _):
            if !landing.isEmpty {
                editor.duplicate(landing)
                Cursors.arrow.set()
                return
            }
            guard let preview, let before = editor.sequence.clip(grabbed), let after = preview.clip(grabbed),
                  let afterPlace = preview.place(of: grabbed) else { return }
            let shift = afterPlace.track - track
            editor.moveClips(ids, by: after.start - before.start,
                             videoTracks: kind == .video ? shift : 0, audioTracks: kind == .audio ? shift : 0)
        case .trim(let id, let edge, _, let alone):
            guard let preview, let offset = applied(drag, from: editor.sequence, to: preview) else { return }
            editor.trim(id, edge, by: offset, alone: alone)
        case .ripple(let id, let edge, _, let alone):
            guard let preview, let offset = applied(drag, from: editor.sequence, to: preview) else { return }
            editor.ripple(id, edge, by: offset, alone: alone)
        case .roll(let id, _, let alone):
            guard let preview, let offset = applied(drag, from: editor.sequence, to: preview) else { return }
            editor.roll(id, by: offset, alone: alone)
        case .slip(let id, _):
            guard let preview, let offset = applied(drag, from: editor.sequence, to: preview) else { return }
            editor.slip(id, by: offset)
        case .slide(let id, _):
            guard let preview, let offset = applied(drag, from: editor.sequence, to: preview) else { return }
            editor.slide(id, by: offset)
        case .marker(let id, _, _):
            if let (_, time) = markerPreview { editor.moveMarker(id, to: time) }
        case .transition(let transition, _, _, _):
            if let preview, let placed = preview.placedTransition(transition.id), placed.transition.duration != transition.duration {
                editor.updateTransition(placed.transition)
            }
        case .comment:
            guard let commentStretch, !commentStretch.isEmpty else { return }
            editor.beginComment(over: commentStretch)
        case .scrub, .marquee:
            break
        }
    }

    /// A file's length for the trims; pictures have none.
    private var length: (UUID) -> Rational? {
        { [editor] id in editor.asset(id).flatMap { $0.kind == .image ? nil : $0.info.duration } }
    }

    /// How far a trim moved its clip, as the rules held it: the offset to
    /// hand the store, which holds it the same way again.
    private func applied(_ drag: Drag, from before: EditSequence, to after: EditSequence) -> Rational? {
        guard let (id, _) = drag.trimmed, let b = before.clip(id), let a = after.clip(id) else { return nil }
        switch drag {
        case .trim(_, .start, _, _): return a.start - b.start
        case .trim(_, .end, _, _), .ripple(_, .end, _, _), .roll: return a.end - b.end
        // In the sequence's time: the head grown or shrunk, the footage
        // moved at the clip's speed.
        case .ripple(_, .start, _, _): return b.duration - a.duration
        case .slip:
            guard b.speed > .zero else { return .zero }
            let moved = (a.sourceStart - b.sourceStart) / b.speed
            return b.isReversed ? Rational.zero - moved : moved
        case .slide: return a.start - b.start
        default: return nil
        }
    }

    /// The nearest snap within reach for any of `times`: how far to shift
    /// them, and where the line goes.
    private func snap(_ times: [Rational], excluding: Set<UUID>, markersExcept: UUID? = nil, toPlayhead: Bool = true) -> (shift: Rational, at: Rational)? {
        guard editor.snapping else { return nil }
        var targets: [Rational] = toPlayhead ? [.zero, editor.playhead] : [.zero]
        targets += editor.sequence.markers.filter { $0.id != markersExcept }.map(\.time)
        for clip in editor.sequence.allClips where !excluding.contains(clip.id) {
            targets.append(clip.start)
            targets.append(clip.end)
        }
        let reach = Double(Theme.space8 / pps)
        var best: (shift: Rational, at: Rational, distance: Double)?
        for t in times {
            for target in targets {
                let d = abs((target - t).seconds)
                if d <= reach, d < (best?.distance ?? .infinity) { best = (target - t, target, d) }
            }
        }
        return best.map { ($0.shift, $0.at) }
    }

    /// A blade cut lands on the playhead when it is close.
    private func snapped(_ time: Rational) -> Rational {
        guard editor.snapping, abs((editor.playhead - time).seconds) <= Double(Theme.space8 / pps) else { return time }
        return editor.playhead
    }

    /// A click on a header's switch flips it; a double click anywhere else
    /// on the header collapses the track, or expands it.
    private func pressHeader(at p: NSPoint, clicks: Int) {
        guard let row = row(at: p) else { return }
        let track = editor.sequence.tracks(row.kind)[row.index]
        for (_, on, box) in switches(of: track, kind: row.kind, in: row.rect) where box.contains(p) {
            let all = switches(of: track, kind: row.kind, in: row.rect)
            guard let i = all.firstIndex(where: { $0.2 == box }) else { return }
            let what: TrackSwitch = i == 0 ? .locked : row.kind == .video ? .hidden : .muted
            editor.setTrack(row.kind, row.index, what, !on)
            return
        }
        if clicks == 2 { editor.setTrack(row.kind, row.index, .collapsed, !track.isCollapsed) }
    }

    // MARK: Menus

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        editor.focus = .timeline
        let p = convert(event.locationInWindow, from: nil)
        var entries: [MenuEntry] = []
        if p.x < clipsLeft, p.y >= Theme.ruler {
            if let row = row(at: p) {
                let track = editor.sequence.tracks(row.kind)[row.index]
                if row.kind == .audio {
                    entries.append(.item("Solo", checked: track.isSolo) { [editor] in
                        editor.setTrack(row.kind, row.index, .solo, !track.isSolo)
                    })
                }
                entries.append(.item(track.isCollapsed ? "Expand Track" : "Collapse Track") { [editor] in
                    editor.setTrack(row.kind, row.index, .collapsed, !track.isCollapsed)
                })
            }
            // Whichever would change something: both, with some collapsed.
            let tracks = editor.sequence.videoTracks + editor.sequence.audioTracks
            if tracks.contains(where: { !$0.isCollapsed }) {
                entries.append(.item("Collapse All Tracks") { [editor] in editor.setAllCollapsed(true) })
            }
            if tracks.contains(where: \.isCollapsed) {
                entries.append(.item("Expand All Tracks") { [editor] in editor.setAllCollapsed(false) })
            }
            entries += [
                .separator,
                .item("Add Video Track") { [editor] in editor.addTrack(.video) },
                .item("Add Audio Track") { [editor] in editor.addTrack(.audio) },
            ]
            if editor.sequence.hasEmptyTracks {
                entries.append(.item("Delete Empty Tracks") { [editor] in editor.removeEmptyTracks() })
            }
        } else if let (clip, _) = clip(at: p) {
            if !editor.selection.contains(clip.id) { editor.select(clip.id) }
            let selection = editor.selection
            let linked = editor.sequence.hasLinks(selection)
            let clips = editor.sequence.clips(selection)
            let both = !editor.sequence.clips(selection, .video).isEmpty && !editor.sequence.clips(selection, .audio).isEmpty
            entries = [
                .item("Split at Playhead", disabled: !clips.contains {
                    $0.start < editor.playhead && editor.playhead < $0.end
                }, shortcut: "⌘B") { [editor] in editor.split(at: editor.playhead, clips: selection) },
                .item("Duplicate", shortcut: "⌘D") { [editor] in editor.duplicateSelection() },
                .separator,
                editor.twineTarget.map { id in .item("Open in Twine") { [editor] in editor.openInTwine(id) } }
                    ?? .item("Stitch in Twine", disabled: editor.stitchTarget == nil) { [editor] in editor.stitch() },
                .separator,
                .item("Detach Audio", disabled: !linked, shortcut: "⌃⇧S") { [editor] in editor.detachAudio(selection) },
                .item("Link", disabled: linked || !both, shortcut: "⌘L") { [editor] in editor.link(selection) },
                .separator,
                .item("Show in Finder", disabled: clips.allSatisfy { $0.text != nil }) { [editor] in
                    editor.showInFinder(Set(clips.filter { $0.text == nil }.map(\.mediaID)))
                },
                .separator,
                .item("Delete", shortcut: "⌫") { [editor] in editor.deleteSelection() },
                .item("Ripple Delete", shortcut: "⇧⌫") { [editor] in editor.rippleDeleteSelection() },
            ]
        } else if p.y >= Theme.ruler, let row = row(at: p) {
            // On empty time in a track: close the gap there.
            let t = time(atX: p.x)
            guard editor.sequence.gap(at: t, row.kind, track: row.index) != nil else { return }
            entries = [.item("Close Gap") { [editor] in editor.closeGap(at: t, row.kind, track: row.index) }]
        } else if p.x >= clipsLeft, p.y < Theme.ruler {
            // The ruler, the playhead's pill included, as Twine's: which
            // frame is the project's picture on Home.
            guard editor.versions == nil else { return }
            editor.isPlaying = false
            let here = editor.playheadFrame
            entries = [.item("Use This Frame as Thumbnail", checked: editor.project.thumbnailMoment == here,
                             disabled: editor.project.firstPictureTime == nil) { [editor] in editor.setThumbnailFrame(here) }]
            if editor.project.thumbnailTime != nil {
                entries.append(.item("Use First Frame as Thumbnail") { [editor] in editor.setThumbnailFrame(nil) })
            }
        } else {
            return
        }
        guard let content = window?.contentView else { return }
        let q = content.convert(event.locationInWindow, from: nil)
        menus.show(entries, at: CGPoint(x: q.x, y: content.isFlipped ? q.y : content.bounds.height - q.y))
    }

    // MARK: Scrolling and zoom

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.command) {
            zoom(by: pow(1.01, event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8)), around: p.x)
            return
        }
        var dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        if !event.hasPreciseScrollingDeltas {
            dx *= 8
            dy *= 8
        }
        if event.modifierFlags.contains(.shift), dx == 0 { (dx, dy) = (dy, 0) }
        leftTime = reachable(leftTime - Double(dx / pps))
        let room = max(contentHeight - (bounds.height - Theme.ruler), 0)
        scrollY = min(max(scrollY - dy, 0), room)
        skim()
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil).x)
    }

    /// Zooms keeping the time under `x` where it is.
    func zoom(by factor: CGFloat, around px: CGFloat? = nil) {
        let anchorX = px.map { max($0, timeLeft) } ?? x(editor.playhead)
        let anchorTime = leftTime + Double((anchorX - timeLeft) / pps)
        let next = min(max(pps * factor, EditorModel.zoomRange.lowerBound), EditorModel.zoomRange.upperBound)
        editor.pointsPerSecond = next
        leftTime = reachable(anchorTime - Double((anchorX - timeLeft) / next))
        skim()
        needsDisplay = true
    }

    /// The whole sequence in view.
    func zoomToFit() {
        let length = max(editor.sequence.duration.seconds, 1)
        editor.pointsPerSecond = min(max((bounds.width - timeLeft - Theme.space44) / CGFloat(length), EditorModel.zoomRange.lowerBound),
                                     EditorModel.zoomRange.upperBound)
        leftTime = 0
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        // SwiftUI lays this view out as the playhead moves, at the size it has.
        let isNew = newSize != frame.size
        super.setFrameSize(newSize)
        guard isNew else { return }
        keepTracksInView()
        keepInReach()
        needsDisplay = true
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch (event.keyCode, flags) {
        case (53, []) where editor.openComment != nil || editor.commentDraft != nil: editor.commentsView?.closeCard()
        case (53, []) where editor.versions != nil: editor.closeVersions()
        case (53, []) where editor.tool == .comment || editor.tool == .text: editor.tool = .select
        case (36, []) where editor.textTarget != nil, (76, []) where editor.textTarget != nil: editor.editText(editor.textTarget!)
        case (51, []), (117, []): editor.deleteSelection()
        case (51, [.shift]), (117, [.shift]): editor.rippleDeleteSelection()
        case (8, [.shift]): editor.toggleComments()
        case (1, [.shift]): SoundPlayer.scrubs.toggle()
        case (6, [.shift]): zoomToFit()
        case (46, [.shift]): editor.jumpToMarker(forward: true)
        default:
            if editor.playbackKey(event) { return }
            guard flags.isEmpty else { return super.keyDown(with: event) }
            switch key {
            case "f": if !event.isARepeat { editor.toggleFullScreen() }
            case "v": editor.tool = .select
            case "x": editor.tool = .trim
            case "m": editor.addMarker()
            case "b": editor.tool = .blade
            case "t": editor.tool = .text
            case "c": editor.tool = .comment
            case "n": editor.snapping.toggle()
            case "e": editor.append(editor.project.media.map(\.id).filter(editor.selectedMedia.contains))
            case "w": editor.placeAtPlayhead(insert: true)
            case "d": editor.placeAtPlayhead(insert: false)
            case "=", "+": zoom(by: 2)
            case "-": zoom(by: 0.5)
            default: super.keyDown(with: event)
            }
        }
    }

    override func keyUp(with event: NSEvent) {
        editor.playbackKeyUp(event)
        super.keyUp(with: event)
    }

    // MARK: Drops

    /// Files from the media library (their ids, as text) or the Finder.
    private func droppedMedia(_ info: NSDraggingInfo) -> [UUID]? {
        guard let text = info.draggingPasteboard.string(forType: .string), text.hasPrefix(MediaDrag.prefix) else { return nil }
        return MediaDrag.ids(text)
    }

    private func droppedFiles(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// A transition from the library.
    private func droppedKind(_ info: NSDraggingInfo) -> ThreadModel.Transition.Kind? {
        info.draggingPasteboard.string(forType: .string).flatMap(TransitionDrag.kind)
    }

    /// The picture clip a dragged transition is over, what it would become
    /// there and at which edge.
    private func transitionTarget(_ info: NSDraggingInfo, _ kind: ThreadModel.Transition.Kind) -> (UUID, ThreadModel.Transition, ClipEdge)? {
        let p = convert(info.draggingLocation, from: nil)
        let new = incoming?.kind == kind ? incoming! : ThreadModel.Transition(kind: kind)
        incoming = new
        guard p.y >= Theme.ruler, let (clip, row) = clip(at: p), row.kind == .video,
              let (transition, edge) = editor.sequence.droppedTransition(new, on: clip.id, at: time(atX: p.x)) else { return nil }
        return (clip.id, transition, edge)
    }

    /// Where a drop would go: the time under the pointer and the tracks.
    /// Held past the last track of a kind it brings, it gets a new one.
    private func dropTarget(_ info: NSDraggingInfo, picture: Bool, sound: Bool) -> (Rational, Int, Int) {
        let p = convert(info.draggingLocation, from: nil)
        let at = snapped(time(atX: p.x))
        let past: TrackKind? = picture && isPast(.video, p.y) ? .video : sound && isPast(.audio, p.y) ? .audio : nil
        want(past == nil ? 0 : 1, past)
        var videoTrack = 0, audioTrack = 0
        let divider = rows(for: based).first { $0.kind == .audio }?.rect.minY ?? 0
        if p.y < divider { videoTrack = track(.video, nearestTo: p.y) } else { audioTrack = track(.audio, nearestTo: p.y) }
        return (at, videoTrack, audioTrack)
    }

    /// Whether files bring picture and sound.
    private func brings(_ ids: [UUID]) -> (picture: Bool, sound: Bool) {
        let assets = ids.compactMap(editor.asset)
        return (assets.contains { $0.kind != .audio }, assets.contains { $0.kind == .audio || $0.info.hasSound })
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if let kind = droppedKind(sender) {
            defer { needsDisplay = true }
            guard let (clip, transition, edge) = transitionTarget(sender, kind) else {
                dropPreview = nil
                return []
            }
            var s = editor.sequence
            s.addTransition(transition, at: clip, edge)
            dropPreview = s
            return .copy
        }
        if let ids = droppedMedia(sender) {
            let has = brings(ids)
            let (at, v, a) = dropTarget(sender, picture: has.picture, sound: has.sound)
            var s = based
            var start = at
            var placed: [(Clip, TrackKind, Int)] = []
            for id in ids {
                guard let asset = editor.asset(id) else { continue }
                let clips = Placement.clips(for: asset, at: start, videoTrack: v, audioTrack: a, rate: rate)
                placed += clips.map { ($0.clip, $0.kind, $0.track) }
                start = clips.map(\.clip.end).max() ?? start
            }
            // Command inserts, as in Premiere Pro: the preview shows the
            // rest pushed along.
            if Self.inserting {
                s.insert(placed)
            } else {
                for (clip, kind, track) in placed {
                    s.ensureTracks(kind, count: track + 1)
                    s.put(clip, kind, track: track)
                }
            }
            dropPreview = s
            needsDisplay = true
            return .copy
        }
        guard !droppedFiles(sender).isEmpty else { return [] }
        // What is in them is not known yet: only a new track shows.
        _ = dropTarget(sender, picture: true, sound: true)
        dropPreview = newTracks.isEmpty ? nil : based
        needsDisplay = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropPreview = nil
        incoming = nil
        endNewTracks()
        needsDisplay = true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer {
            dropPreview = nil
            incoming = nil
            endNewTracks()
            needsDisplay = true
        }
        if let kind = droppedKind(sender) {
            guard let (clip, transition, edge) = transitionTarget(sender, kind) else { return false }
            editor.drop(transition, on: clip, edge)
            window?.makeFirstResponder(self)
            return true
        }
        let has = droppedMedia(sender).map(brings) ?? (true, true)
        let (at, v, a) = dropTarget(sender, picture: has.0, sound: has.1)
        let insert = Self.inserting
        if let ids = droppedMedia(sender) {
            editor.place(ids, at: at, videoTrack: v, audioTrack: a, insert: insert)
            window?.makeFirstResponder(self)
            return true
        }
        let urls = droppedFiles(sender)
        guard !urls.isEmpty else { return false }
        editor.importFiles(urls) { [editor] added in
            editor.place(added, at: at, videoTrack: v, audioTrack: a, insert: insert)
        }
        return true
    }

    /// Command held during a drop: an insert rather than an overwrite.
    private static var inserting: Bool { NSEvent.modifierFlags.contains(.command) }
}

/// Files dragged out of the media library carry their ids as text.
enum MediaDrag {
    static let prefix = "thread-media:"

    static func text(_ ids: [UUID]) -> String { prefix + ids.map(\.uuidString).joined(separator: ",") }

    static func ids(_ text: String) -> [UUID] {
        text.dropFirst(prefix.count).split(separator: ",").compactMap { UUID(uuidString: String($0)) }
    }
}

/// The timeline view in SwiftUI.
struct TimelineCanvas: NSViewRepresentable {
    let editor: EditorModel
    @Environment(MenuHost.self) private var menus

    func makeNSView(context: Context) -> TimelineNSView {
        let view = TimelineNSView(editor: editor, menus: menus)
        editor.timelineView = view
        return view
    }

    func updateNSView(_ view: TimelineNSView, context: Context) {}
}

/// The playhead, over the timeline and no wider than its pill: it moves for
/// every frame played while what is under it stays drawn. The pointer goes
/// through to the timeline.
private final class PlayheadView: NSView {
    weak var timeline: TimelineNSView?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let timeline, let context = NSGraphicsContext.current?.cgContext else { return }
        // Drawn where it is in the timeline.
        context.translateBy(x: -frame.minX, y: -frame.minY)
        timeline.drawPlayhead()
    }
}
