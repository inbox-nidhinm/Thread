import AppKit
import Observation
import ThreadEditing
import ThreadExport
import ThreadMedia
import ThreadModel
import ThreadTwine
import Theme

/// The tools in the tool bar.
enum Tool: String, CaseIterable {
    case select, trim, blade, text, comment

    var icon: Icon {
        switch self {
        case .select: .select
        case .trim: .trimTool
        case .blade: .blade
        case .text: .text
        case .comment: .comment
        }
    }

    var title: String {
        switch self {
        case .select: "Select"
        case .trim: "Trim"
        case .blade: "Blade"
        case .text: "Text"
        case .comment: "Comment"
        }
    }

    /// The key that picks it, as in Premiere Pro (V) and Final Cut Pro (B),
    /// and in Twine (C). Text is T, as in Twine, and Trim X.
    var key: String {
        switch self {
        case .select: "V"
        case .trim: "X"
        case .blade: "B"
        case .text: "T"
        case .comment: "C"
        }
    }
}

/// One project's editor: what it shows beyond the project itself, and every
/// change the panels, the timeline and the menus make, each through the
/// store as an undo step.
@MainActor
@Observable
final class EditorModel {
    let store: ProjectStore
    @ObservationIgnored weak var document: ProjectDocument?

    // MARK: Panels

    var showLibrary = true
    var showInspector = true
    var timelineHeight: CGFloat = UserDefaults.standard.object(forKey: "timelineHeight") as? CGFloat ?? 300
    static let timelineHeightRange: ClosedRange<CGFloat> = 180...640

    func saveTimelineHeight() { UserDefaults.standard.set(timelineHeight, forKey: "timelineHeight") }

    /// The media library shows tiles, or a list.
    var libraryShowsList = UserDefaults.standard.bool(forKey: "libraryShowsList") {
        didSet { UserDefaults.standard.set(libraryShowsList, forKey: "libraryShowsList") }
    }

    /// The library's two sections, and the ones that are folded: none to
    /// start with, and remembered (the user, 25 December 2026).
    enum LibraryFold: String { case media, transitions }
    var libraryFolds = Set((UserDefaults.standard.stringArray(forKey: "libraryFolds") ?? []).compactMap(LibraryFold.init)) {
        didSet { UserDefaults.standard.set(libraryFolds.map(\.rawValue), forKey: "libraryFolds") }
    }

    /// The inspector's sections that fold, and the ones that are open. All
    /// are closed as a project opens (the user, 23 December 2026).
    enum Fold {
        case crop, sound, speed

        var title: String {
            switch self {
            case .crop: "Crop"
            case .sound: "Sound"
            case .speed: "Speed"
            }
        }
    }
    var openFolds: Set<Fold> = []

    // MARK: State

    /// Which part of the editor Delete and Select All act on.
    enum Focus { case library, timeline }
    var focus: Focus = .timeline

    /// Pictures and waveforms of the media, read in the background.
    let previews = MediaPreviews()
    /// The timeline's view, for zooming from the menus.
    @ObservationIgnored weak var timelineView: TimelineNSView?
    /// The sequence's sound, made with the viewer.
    @ObservationIgnored var player: SoundPlayer?
    /// The viewer's picture, to stop its clock when the project closes.
    @ObservationIgnored weak var viewerView: ViewerNSView?
    /// The viewer's picture on the whole screen, while it is there.
    @ObservationIgnored var fullScreen: FullScreenPreview?
    /// K is down: J and L step a frame.
    @ObservationIgnored var holdingK = false
    /// The comments over it.
    @ObservationIgnored weak var commentsView: CommentsNSView?

    /// The text on the viewer, where it is typed into and moved.
    @ObservationIgnored weak var textView: TextNSView?
    /// The text clip being typed into.
    var editingText: UUID?
    /// That clip, when the Text tool has just made it: it goes, without a
    /// trace, if nothing is typed.
    @ObservationIgnored var newText: UUID?

    var tool: Tool = .select {
        didSet {
            // Picking the Comment tool brings hidden comments back.
            if tool == .comment, oldValue != .comment { showsComments = true }
        }
    }
    /// Comments show on the viewer and the ruler; Shift-C hides them, in this
    /// project, until it is pressed again or the Comment tool is picked. Not
    /// saved.
    var showsComments = true
    /// The comment whose card is open on the viewer.
    var openComment: UUID?
    /// The comment whose pin is under the pointer, shown in a card of its
    /// words while no card is open. Kept while the card shrinks back into
    /// the pin after the pointer leaves.
    var hoveredComment: UUID?
    /// Whether that card is grown (the pointer is on it) or shrinking back.
    var hoverGrown = false
    /// The open comment is shrinking back into its pin, after which it
    /// closes.
    var commentClosing = false
    /// A comment being written: placed with the Comment tool, with its card
    /// open, and added to the project once it has words.
    var commentDraft: Comment?
    /// Clips moved and trimmed land on clip edges and the playhead.
    var snapping = true
    /// The clips selected on the timeline.
    var selection = Set<UUID>() {
        didSet {
            guard !selection.isEmpty else { return }
            if selectedMarker != nil { selectedMarker = nil }
            if selectedTransition != nil { selectedTransition = nil }
        }
    }
    /// The marker selected on the ruler; selecting one leaves no clip
    /// selected.
    var selectedMarker: UUID? {
        didSet { if selectedMarker != nil, selectedTransition != nil { selectedTransition = nil } }
    }
    /// The transition selected on the timeline: alone, as a marker is.
    var selectedTransition: UUID? {
        didSet {
            guard selectedTransition != nil else { return }
            if !selection.isEmpty { selection = [] }
            if selectedMarker != nil { selectedMarker = nil }
        }
    }
    /// The files selected in the media library.
    var selectedMedia = Set<UUID>()
    /// A file the library is to scroll to, picked by name in the ⌘K card.
    var revealedMedia: UUID?
    /// What the ⌘K card offers while it is up.
    var search: SearchSource?
    /// Where the playhead is, in the sequence.
    var playhead: Rational = .zero {
        // The playhead moved (a key, a click on the ruler): the viewer goes
        // back to it until the pointer moves again.
        didSet { if skim != nil, playhead != oldValue { skim = nil } }
    }
    /// The moment under the Blade's line, which the viewer shows in place of
    /// the playhead's while the pointer is over the tracks.
    var skim: Rational?
    /// The sequence as a drag on the timeline would leave it, which the
    /// viewer shows until the drag ends.
    var draft: EditSequence?
    /// What the viewer shows.
    var viewedSequence: EditSequence { draft ?? sequence }
    var viewedTime: Rational { isPlaying ? playhead : skim ?? playhead }
    var isPlaying = false
    /// How fast and which way it plays: 1 forwards at speed, 2 and 4
    /// faster, negative backwards (J, K and L). Sound plays at 1 only.
    var playRate: Double = 1
    static let shuttleRates: [Double] = [1, 2, 4]
    /// How wide one second of the timeline is, in points.
    var pointsPerSecond: CGFloat = 60
    static let zoomRange: ClosedRange<CGFloat> = 2...1200

    /// What is being done in the background, such as "Importing", or nil.
    var work: String?
    /// The last thing worth telling: what was skipped or failed.
    var notice: String?
    /// Media whose file cannot be found, worked out after each change.
    private(set) var missing = Set<UUID>()

    /// This open project, to the proxies being made for it.
    @ObservationIgnored let proxyKey = UUID()

    init(store: ProjectStore) {
        self.store = store
    }

    /// Keeps the proxies being made in step with the project's files and
    /// with playback, from the moment the project opens until it closes.
    func followProxies() {
        guard !isClosed else { return }
        // Only the project is watched: the library is told outside, or two
        // open projects would set each other off for ever.
        let (files, playing) = withObservationTracking {
            _ = store.project.settings
            return (project.media.filter { $0.kind == .video && !missing.contains($0.id) }, isPlaying)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followProxies() }
        }
        want(files)
        ProxyLibrary.shared.hold(playing, for: proxyKey)
    }

    private func want(_ files: [MediaAsset]) {
        // The settings in force, not those of an earlier version looked at.
        let settings = store.project.settings, folder = placement?.projectFolder
        let place = ProjectFolders.folder(settings.proxyLocation, ProxyLibrary.folderName, project: folder, standard: ProjectFolders.standard)
            .map { ProxyPlace(folder: $0, size: settings.proxySize) }
        if place != proxyPlace { proxyPlace = place }
        let cache = ProjectFolders.folder(settings.cacheLocation, "Cache", project: folder, standard: ProjectFolders.standard)
        if cache != previews.folder { previews.folder = cache }
        ProxyLibrary.shared.want(files.compactMap { asset in url(of: asset).map { (asset, $0) } }, in: place, for: proxyKey)
    }

    /// Where the project's proxies are; nil while that folder is not there.
    private(set) var proxyPlace: ProxyPlace?

    /// The project's folder, or a disk something is kept on, is somewhere
    /// else or back again.
    func placesChanged() {
        guard !isClosed else { return }
        wantProxies()
    }

    private func wantProxies() { want(project.media.filter { $0.kind == .video && !missing.contains($0.id) }) }

    @ObservationIgnored private var isClosed = false

    func closeProxies() {
        isClosed = true
        twineWatcher.stop()
        ProxyLibrary.shared.want([], in: nil, for: proxyKey)
    }

    /// The project, or the earlier version being looked at.
    var project: Project { store.shown }
    var sequence: EditSequence { project.sequences[0] }
    var rate: FrameRate { sequence.format.frameRate }

    /// Whether the project's times show hours: only once its timeline is an
    /// hour long, so a short video reads `01:32:12` (the user, 23 December
    /// 2026).
    var showsHours: Bool { sequenceEnd >= Rational(3600) }

    /// A moment or length in the project, as it is written everywhere.
    func timecode(_ time: Rational) -> String { Timecode.string(time, rate: rate, hours: showsHours) }

    var placement: MediaPlacement? { placement(copies: store.project.settings.mediaLocation) }

    private func placement(copies: FileLocation) -> MediaPlacement? {
        document?.fileURL.map { MediaPlacement(projectFile: $0, copies: copies) }
    }

    /// How often the viewer shows a new picture while playing, when that is
    /// less often than the sequence has frames.
    var playbackRate: FrameRate? {
        project.settings.playbackRate.flatMap { $0.perSecond < rate.perSecond ? $0 : nil }
    }

    var name: String { document?.fileURL?.deletingPathExtension().lastPathComponent ?? document?.displayName ?? "" }

    func asset(_ id: UUID) -> MediaAsset? { project.asset(id) }

    func url(of asset: MediaAsset) -> URL? { placement?.url(for: asset.storage) }

    /// The file the viewer reads: the proxy when there is one and proxies
    /// are on, else the original. Exports, sound and the timeline's pictures
    /// always read the original, through `url(of:)`.
    func viewerURL(of asset: MediaAsset) -> URL? { ProxyLibrary.shared.url(for: asset, in: proxyPlace) ?? url(of: asset) }

    func refreshMissing() {
        guard let placement else { return }
        let media = project.media, known = twines
        Task.detached {
            let gone = Set(media.filter { placement.url(for: $0.storage) == nil }.map(\.id))
            let places = Dictionary(media.filter { $0.kind == .twine }.compactMap { asset in placement.url(for: asset.storage).map { (asset.id, $0) } },
                                    uniquingKeysWith: { first, _ in first })
            // Read again when saved since. While one is being saved there
            // can be nothing to read: the next look finds it.
            var read: [URL: TwineSeen] = [:]
            var tooNew = false
            for url in Set(places.values) {
                guard let date = Self.saved(url), known[url]?.date != date else { continue }
                do { read[url] = TwineSeen(date: date, twine: try TwineProject(url)) } catch { tooNew = tooNew || error as? TwineProjectError == .newer }
            }
            await MainActor.run { [weak self, read, tooNew] in
                guard let self, !self.isClosed else { return }
                if self.missing != gone { self.missing = gone }
                self.twinesSeen(read, at: places)
                if tooNew { self.notice = TwineProjectError.newer.errorDescription }
            }
        }
    }

    /// A Twine project as last read: when it had been saved, and what it is.
    private struct TwineSeen: Sendable {
        var date: Date
        var twine: TwineProject
    }
    @ObservationIgnored private var twines: [URL: TwineSeen] = [:]
    /// Raised when one has been saved again since, so the viewer draws again.
    private(set) var twineVersion = 0
    /// The media each Twine project shows as part of itself, by the Twine
    /// media's id: clips of it below are hidden (`Graphics.swift` in
    /// ThreadModel).
    private(set) var footage: [UUID: Set<UUID>] = [:]
    /// Hears of every save in Twine as it happens.
    @ObservationIgnored private lazy var twineWatcher = FolderWatcher { [weak self] in self?.refreshMissing() }

    nonisolated private static func saved(_ twine: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: TwineProject.document(in: twine).path)[.modificationDate] as? Date
    }

    private func twinesSeen(_ read: [URL: TwineSeen], at places: [UUID: URL]) {
        twineWatcher.watch(Set(places.values.map(\.path)))
        // Two looks can end out of turn: only what is newer counts.
        let newer = read.filter { url, seen in twines[url].map { $0.date < seen.date } ?? true }
        let again = newer.filter { twines[$0.key] != nil }
        twines.merge(newer) { _, new in new }
        for (url, seen) in newer { TwineFrames.shared.replace(url, with: seen.twine) }
        previews.forget(Set(again.keys))
        let shown = places.compactMapValues { twines[$0]?.twine.footage }
        if footage != shown { footage = shown }
        if !again.isEmpty { twineVersion += 1 }
        // Made longer or larger in Twine: a clip can then be trimmed out to
        // the new end.
        let changed = store.project.media.compactMap { asset -> MediaAsset? in
            guard let url = places[asset.id], let info = twines[url]?.twine.info, info != asset.info else { return nil }
            var asset = asset
            asset.info = info
            return asset
        }
        if !changed.isEmpty { store.refreshMedia(changed) }
    }

    /// Looks again for missing files whenever the project's files change
    /// (undoing a Locate loses them again).
    func followMissing() {
        withObservationTracking { _ = project.media } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isClosed else { return }
                self.refreshMissing()
                self.followMissing()
            }
        }
        refreshMissing()
    }

    // MARK: Versions

    /// The versions kept, newest first, while they are being looked through;
    /// nil the rest of the time.
    private(set) var versions: [ProjectVersion]?
    private var picked: ProjectVersion?
    /// The one showing; nil shows the project as it is now (an undo goes
    /// back to it too).
    var version: ProjectVersion? { store.preview == nil ? nil : picked }

    /// The history opens in the inspector's place.
    func openVersions() {
        guard work == nil, !showExport, let document else { return }
        closeCards()
        // Nothing can be added while a version shows.
        finishCommentDraft()
        endTyping()
        isPlaying = false
        showInspector = true
        versions = document.versions()
        timelineView.map { _ = $0.window?.makeFirstResponder($0) }
    }

    func closeVersions() {
        show(nil)
        versions = nil
    }

    func versionsChanged() {
        if versions != nil { versions = document?.versions() }
    }

    /// Shows a version in the viewer, the timeline and the library, where
    /// nothing can be changed; nil goes back to the project as it is.
    func show(_ version: ProjectVersion?) {
        isPlaying = false
        do {
            let old = try version.map { try document?.read($0) } ?? nil
            store.preview = old.map(store.project.bringing)
            picked = version
        } catch {
            store.preview = nil
            notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        selection = []
        selectedMarker = nil
        selectedTransition = nil
        selectedMedia = []
        openComment = nil
        setPlayhead(playhead)
    }

    /// The version showing becomes the project, as one undo step. The
    /// project as it was is kept as a version first.
    func restoreVersion() {
        guard let restored = store.preview else { return }
        closeVersions()
        document?.keepVersion(asked: false)
        store.perform(.restore(restored))
    }

    // MARK: Project settings

    /// The Project Settings card is up, over the window.
    private(set) var showSettings = false
    /// The Keyboard Shortcuts card is.
    private(set) var showShortcuts = false
    /// What had the keyboard before either, given back after.
    @ObservationIgnored private weak var beforeCard: NSResponder?

    func openSettings() {
        guard !showSettings, versions == nil, !showExport else { return }
        closeShortcuts()
        isPlaying = false
        notice = nil
        HomeWindowController.shared.library.refresh()
        takeKeysForCard()
        showSettings = true
    }

    func closeSettings() {
        guard showSettings else { return }
        showSettings = false
        giveKeysBack()
    }

    func openShortcuts() {
        guard !showShortcuts, !showExport else { return }
        closeSettings()
        takeKeysForCard()
        showShortcuts = true
    }

    func closeShortcuts() {
        guard showShortcuts else { return }
        showShortcuts = false
        giveKeysBack()
    }

    /// Whichever card is up goes.
    func closeCards() {
        closeSettings()
        closeShortcuts()
    }

    /// Nothing behind a card takes keys while it is up.
    private func takeKeysForCard() {
        endTyping()
        let window = MainWindow.window
        beforeCard = window.firstResponder is NSText ? timelineView : window.firstResponder
        window.preferredResponder = nil
        window.makeFirstResponder(nil)
    }

    private func giveKeysBack() {
        timelineView?.takesSpareKeys()
        if let beforeCard { MainWindow.window.makeFirstResponder(beforeCard) }
    }

    // Each option is one undo step.

    func setPlaybackRate(_ rate: FrameRate?) { changeSettings("Change Playback Frame Rate") { $0.playbackRate = rate } }
    func setProxySize(_ size: ProxySize) { changeSettings("Change Proxy Resolution") { $0.proxySize = size } }
    func setSoftFade(_ length: Rational) { change(.setSoftFade(length)) }

    private func changeSettings(_ name: String, _ edit: @escaping @Sendable (inout ProjectSettings) -> Void) {
        store.perform(.changeSettings(name, edit))
    }

    /// What Project Settings can send to a folder of its own.
    enum Kept: String {
        case media, proxies, cache

        var setting: WritableKeyPath<ProjectSettings, FileLocation> & Sendable {
            switch self {
            case .media: \.mediaLocation
            case .proxies: \.proxyLocation
            case .cache: \.cacheLocation
            }
        }
    }

    /// The folder it is in now; nil while a chosen one is not there.
    func folder(of kept: Kept) -> URL? {
        switch kept {
        case .media: placement?.copiesFolder
        case .proxies: proxyPlace?.folder
        case .cache: previews.folder
        }
    }

    func setLocation(_ kept: Kept, _ location: FileLocation) {
        let setting = kept.setting
        guard store.project.settings[keyPath: setting] != location else { return }
        switch kept {
        case .media: collectMedia("Change Media Location", copies: location) { $0.mediaLocation = location }
        case .proxies: changeSettings("Change Proxy Location") { $0[keyPath: setting] = location }
        case .cache: changeSettings("Change Cache Location") { $0[keyPath: setting] = location }
        }
    }

    /// Asks for a folder to keep something in.
    func chooseLocation(_ kept: Kept) {
        guard work == nil, let folder = placement?.projectFolder else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Choose where this project\u{2019}s \(kept == .cache ? "cache files" : kept.rawValue) should be kept."
        panel.prompt = "Choose"
        panel.directoryURL = self.folder(of: kept)?.deletingLastPathComponent()
        panel.beginSheetModal(for: MainWindow.window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setLocation(kept, to: url, project: folder)
        }
    }

    /// The project's own folder is recorded as that, so it holds when the
    /// project moves.
    func setLocation(_ kept: Kept, to url: URL, project: URL) {
        let path = url.standardizedFileURL.path
        let own = [project.path, project.appending(path: MediaPlacement.mediaFolderName).path]
        setLocation(kept, own.contains(path) ? .project : ProjectFolders.choose(url))
    }

    /// The project's folder is on its way to another place.
    private(set) var isMoving = false

    /// Asks for a folder anywhere on the Mac, and moves the project into it.
    func chooseWhereToMove() {
        guard work == nil, !exports.isExporting, let file = document?.fileURL else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = "Choose where \u{201C}\(name)\u{201D} and its folder should live."
        panel.prompt = "Move"
        panel.directoryURL = Creations.container(of: file).deletingLastPathComponent()
        panel.beginSheetModal(for: MainWindow.window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.move(to: url) }
        }
    }

    /// Moves the project, with its folder and copied media, into `directory`.
    /// It stays open and can be worked on meanwhile.
    func move(to directory: URL) {
        guard work == nil, !exports.isExporting, let file = document?.fileURL else { return }
        isMoving = true
        notice = nil
        work = "Moving the project"
        let hear: (Double) -> Void = { [weak self] done in
            if let self, self.isMoving { self.work = "Moving the project, \(Int(done * 100))%" }
        }
        Task {
            do {
                try await HomeWindowController.shared.library.relocate(file, to: directory, progress: hear)
            } catch {
                notice = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            work = nil
            isMoving = false
            guard !isClosed else { return }
            refreshMissing()
            wantProxies()
        }
    }

    // MARK: Missing files

    /// The missing file Locate asks for: the first picked in the library,
    /// or else the project's first.
    func firstMissing(of ids: Set<UUID>? = nil) -> UUID? {
        project.media.first { missing.contains($0.id) && ids?.contains($0.id) != false }?.id
    }

    /// Asks where a missing file is: the file itself (or another to stand in
    /// for it), or a folder to look in. Others missing are found with it.
    func locate(_ id: UUID?) {
        guard work == nil, versions == nil, let placement, let id, let asset = asset(id) else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = "Choose \u{201C}\(asset.name)\u{201D}, or a folder to look for it in."
        panel.prompt = "Locate"
        // The nearest folder to where it was that is still there.
        var near = MediaFinder.path(of: asset, placement).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: near.path), near.pathComponents.count > 1 { near.deleteLastPathComponent() }
        panel.directoryURL = near
        panel.beginSheetModal(for: MainWindow.window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.locate(asset, at: url) }
        }
    }

    /// Points a missing file at `url`, or looks for it in that folder.
    func locate(_ asset: MediaAsset, at url: URL) {
        guard let placement, work == nil else { return }
        let gone = project.media.filter { missing.contains($0.id) }, mode = project.settings.mediaFiles
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        notice = nil
        work = isFolder.boolValue ? "Looking for missing files" : "Reading the file"
        guard !isFolder.boolValue else {
            Task {
                let found = await Task.detached { MediaFinder.find(gone, in: url, mode: mode, placement: placement) }.value
                work = nil
                relink(found.updated, failed: found.failed, of: gone.count)
            }
            return
        }
        Task {
            let result = await Task.detached { () -> (Result<MediaAsset, Error>, MediaFinder.Found) in
                do {
                    let new = try await MediaFinder.replace(asset, with: url, mode: mode, placement: placement)
                    // Only the file itself says where the others went.
                    guard new.fingerprint == asset.fingerprint else { return (.success(new), .init()) }
                    return (.success(new), MediaFinder.findMoved(with: asset, to: url, missing: gone, mode: mode, placement: placement))
                } catch {
                    return (.failure(error), .init())
                }
            }.value
            work = nil
            switch result.0 {
            case .failure(let error):
                notice = "\(url.lastPathComponent): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            case .success(let new) where new.fingerprint != asset.fingerprint:
                askToUse(new, for: asset)
            case .success(let new):
                relink([new] + result.1.updated, failed: result.1.failed, of: gone.count)
            }
        }
    }

    /// Another file than the one that went missing: used only on a yes.
    private func askToUse(_ new: MediaAsset, for asset: MediaAsset) {
        let used = sequence.allClips.filter { $0.mediaID == asset.id }.map(\.sourceEnd).max() ?? .zero
        let short = new.info.duration.map { $0 < used } ?? false
        Dialog.ask("Use a different file?", "\u{201C}\(new.name)\u{201D} is not the file that went missing. Its clips keep their places and show the new file."
                   + (short ? " It is shorter than what they use, so its last frame holds at the end." : ""), [
            .init(title: "Cancel", isCancel: true) {},
            .init(title: "Use File", kind: .primary, isDefault: true) { [weak self] in self?.relink([new], failed: [], of: nil) },
        ])
    }

    /// `of` is how many were looked for, to say how many are still missing.
    private func relink(_ media: [MediaAsset], failed: [(name: String, reason: String)], of count: Int?) {
        if !media.isEmpty { store.perform(.relinkMedia(media)) }
        if !failed.isEmpty {
            notice = Self.describe(alreadyThere: [], failed: failed.map { "\($0.name): \($0.reason)" })
        } else if let count, media.isEmpty {
            notice = count == 1 ? "The file is not in that folder." : "None of the \(count) missing files are in that folder."
        }
    }

    // MARK: The picture on Home

    /// Makes the playhead's frame the project's picture on the home screen,
    /// or the first frame again. It is drawn by the next save, a moment on.
    func setThumbnailFrame(_ time: Rational?) {
        guard time != project.thumbnailTime else { return }
        store.perform(.setThumbnailTime(time))
        let said = time == nil ? "The first frame is the thumbnail" : "This frame is the thumbnail"
        notice = said
        Task {
            try? await Task.sleep(for: .seconds(4))
            if notice == said { notice = nil }
        }
    }

    /// The frame the playhead is on: at the very end, the last one.
    var playheadFrame: Rational { max(min(playhead, sequenceEnd - rate.frameDuration), .zero).floored(to: rate) }

    // MARK: Importing

    /// Files and folders, as many as wanted.
    static func importPanel() -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.prompt = "Import"
        return panel
    }

    func chooseFilesToImport() {
        let panel = Self.importPanel()
        panel.beginSheetModal(for: MainWindow.window) { [weak self] response in
            if response == .OK { self?.importFiles(panel.urls) }
        }
    }

    /// Brings files in, then hands the ids of those added to `then`, and all
    /// that came of it to `told`.
    func importFiles(_ urls: [URL], then: @escaping ([UUID]) -> Void = { _ in }, told: @escaping (ImportResult) -> Void = { _ in }) {
        guard let placement, work == nil, versions == nil, !urls.isEmpty else { return }
        let mode = project.settings.mediaFiles
        let existing = project.media
        work = mode == .copyIntoProject ? "Copying media" : "Importing"
        notice = nil
        Task {
            let result = await Task.detached { await MediaImporter.prepare(urls, existing: existing, mode: mode, placement: placement) }.value
            work = nil
            if !result.added.isEmpty {
                store.perform(.addMedia(result.added))
                selectedMedia = Set(result.added.map(\.id))
            }
            then(result.added.map(\.id))
            told(result)
            notice = Self.describe(alreadyThere: result.alreadyThere, failed: result.failed.map { "\($0.name): \($0.reason)" })
        }
    }

    /// Turning copying on copies every file already in the project, then
    /// records both as one undo step. Turning it off changes nothing on disk.
    func setMediaFiles(_ mode: MediaFilesMode) {
        guard mode != project.settings.mediaFiles, work == nil, versions == nil else { return }
        guard mode == .copyIntoProject else {
            store.perform(.setMediaFiles(mode))
            return
        }
        collectMedia("Change Media Files Setting", copies: store.project.settings.mediaLocation) { $0.mediaFiles = .copyIntoProject }
    }

    /// Changes a setting the project's copied media follow: they are copied
    /// to `copies` first, then the setting and where they are now are one
    /// undo step. Copies already made stay where they were, for undo and for
    /// earlier versions.
    private func collectMedia(_ name: String, copies: FileLocation, _ edit: @escaping @Sendable (inout ProjectSettings) -> Void) {
        guard work == nil, versions == nil else { return }
        var after = store.project.settings
        edit(&after)
        guard after.mediaFiles == .copyIntoProject, let placement = placement(copies: copies) else {
            store.perform(.changeSettings(name, edit))
            return
        }
        let media = store.project.media
        work = "Copying media"
        notice = nil
        Task {
            let result = await Task.detached { await MediaImporter.collect(media, placement: placement) }.value
            work = nil
            store.perform([.changeSettings(name, edit), .updateMedia(result.updated)])
            notice = Self.describe(alreadyThere: [], failed: result.failed.map { "\($0.name): \($0.reason)" })
        }
    }

    func removeMedia(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        store.perform(.removeMedia(Array(ids)))
        selectedMedia.subtract(ids)
        selection = Set(sequence.clips(selection).map(\.id))
    }

    func showInFinder(_ ids: Set<UUID>) {
        let urls = project.media.filter { ids.contains($0.id) }.compactMap(url(of:))
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    static func describe(alreadyThere: [String], failed: [String]) -> String? {
        var parts: [String] = []
        if alreadyThere.count == 1 { parts.append("\(alreadyThere[0]) is already in the project.") }
        if alreadyThere.count > 1 { parts.append("\(alreadyThere.count) files are already in the project.") }
        if failed.count == 1 { parts.append(failed[0]) }
        if failed.count > 1 { parts.append("\(failed.count) files could not be imported: \(failed.prefix(3).joined(separator: "; "))\(failed.count > 3 ? "; and more" : "").") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: The timeline

    func change(_ change: SequenceChange) {
        store.perform(.sequence(sequence.id, change))
    }

    // MARK: Export

    /// The export settings and the export under way or just ended.
    let exports = ExportSession()
    /// The export panel is up, over the project.
    var showExport = false
    /// What had the keyboard before the export panel, given back after.
    @ObservationIgnored private weak var beforeExport: NSResponder?

    /// The stretch from the first selected clip's start to the last one's
    /// end. Nil with no clip selected.
    var selectedRange: Range<Rational>? {
        let clips = sequence.clips(selection)
        guard let start = clips.map(\.start).min(), let end = clips.map(\.end).max(), start < end else { return nil }
        return start..<end
    }

    /// Whether any clip makes a sound.
    var hasSound: Bool { sequence.audioTracks.contains { !$0.clips.isEmpty } }

    /// File > Export: the panel over the project, with playback stopped and
    /// nothing behind it taking keys.
    func openExport() {
        guard !showExport, !isMoving, versions == nil, sequenceEnd > .zero else { return }
        closeCards()
        endTyping()
        isPlaying = false
        let window = MainWindow.window
        beforeExport = window.firstResponder
        // Nor after typing in one of its fields.
        window.preferredResponder = nil
        window.makeFirstResponder(nil)
        showExport = true
    }

    /// Puts the panel away. An export still running carries on, shown by
    /// the small card over the viewer, which has its own stop.
    func closeExport() {
        isPlaying = false
        exports.forgetCompleted()
        showExport = false
        timelineView?.takesSpareKeys()
        if let beforeExport { MainWindow.window.makeFirstResponder(beforeExport) }
    }

    /// Asks where to save, then exports the sequence as it is now.
    func export(in window: NSWindow?) {
        isPlaying = false
        let settings = exports.settings(end: sequenceEnd)
        var media: [UUID: ExportMedia] = [:]
        for asset in project.media where !missing.contains(asset.id) {
            if let file = url(of: asset) { media[asset.id] = ExportMedia(url: file, kind: asset.kind, name: asset.name) }
        }
        exports.begin(sequence, name: name.isEmpty ? sequence.name : name, media: media,
                      missing: missingNames(in: settings.range, sound: settings.sound), window: window)
    }

    /// The names of files the stretch needs that cannot be found.
    func missingNames(in range: Range<Rational>, sound: Bool) -> [String] {
        let tracks = sequence.videoTracks.filter { !$0.isHidden } + (sound ? sequence.audioTracks : [])
        let ids = Set(tracks.flatMap(\.clips).filter { $0.start < range.upperBound && $0.end > range.lowerBound }.map(\.mediaID))
        return ids.filter { missing.contains($0) || asset($0).flatMap(url(of:)) == nil }.compactMap { asset($0)?.name }.sorted()
    }

    // MARK: Sound

    /// The sound clips a selection reaches: sound clips selected, and the
    /// sound linked to selected pictures.
    func soundClips(_ ids: Set<UUID>) -> [Clip] {
        let links = Set(sequence.clips(ids).compactMap(\.linkID))
        return sequence.audioTracks.flatMap(\.clips).filter { ids.contains($0.id) || $0.linkID.map(links.contains) == true }
    }

    /// The name of the live change under way (a drag on a number), which
    /// undoes as one step when it ends.
    @ObservationIgnored private var liveName: String?
    @ObservationIgnored private var isLive = false

    func beginLive() {
        if !joinsNewText { store.endOpenLive() }
        isLive = true
    }

    /// One change, or a step of the drag under way.
    func changeOrDrag(_ change: SequenceChange) {
        if isLive {
            liveName = change.actionName
            store.performLive([.sequence(sequence.id, change)])
        } else {
            self.change(change)
        }
    }

    func endLive() {
        if let liveName { store.endLive(actionName: liveName) }
        isLive = false
        liveName = nil
    }

    /// The clips' volume, 1 being 100%.
    func setVolume(_ ids: Set<UUID>, _ volume: Double) {
        let change = SequenceChange.setVolume(ids, volume)
        if isLive {
            liveName = change.actionName
            store.performLive([.sequence(sequence.id, change)])
        } else {
            self.change(change)
        }
    }

    /// Changes how the picture clips among `ids` sit in the frame, each from
    /// its own. Dragging a field in the inspector is one undo step.
    func setTransform(_ ids: Set<UUID>, _ name: String, _ change: (inout ClipTransform) -> Void) {
        var changed: [UUID: ClipTransform] = [:]
        for clip in pictureClips(ids) {
            var transform = clip.transform
            change(&transform)
            if transform.held != clip.transform { changed[clip.id] = transform.held }
        }
        guard !changed.isEmpty else { return }
        let step = SequenceChange.setTransforms(changed, name: name)
        if isLive {
            liveName = step.actionName
            store.performLive([.sequence(sequence.id, step)])
        } else {
            self.change(step)
        }
    }

    /// The clips on picture tracks among `ids`, in time order.
    func pictureClips(_ ids: Set<UUID>) -> [Clip] {
        sequence.videoTracks.flatMap(\.clips).filter { ids.contains($0.id) }.sorted { $0.start < $1.start }
    }

    /// Places files from the library at `time` on the given tracks: a video
    /// with sound as a linked picture and sound, a picture as a still. The
    /// first video placed into an empty sequence sets its size, rate and SDR
    /// or HDR, in the same undo step. An overwrite replaces what is there;
    /// an insert (`insert`) moves everything from `time` on later to make
    /// room.
    func place(_ ids: [UUID], at time: Rational, videoTrack: Int = 0, audioTrack: Int = 0, insert: Bool = false) {
        var at = max(time, .zero)
        var format = sequence.format
        var placed: [PlacedClip] = []
        let awaitsFootage = sequence.awaitsFootage
        var skipped: [String] = []
        for id in ids {
            guard let asset = asset(id) else { continue }
            if awaitsFootage, placed.isEmpty, asset.kind == .video { format = Placement.format(from: asset, keeping: format) }
            let clips = Placement.clips(for: asset, at: at, videoTrack: videoTrack, audioTrack: audioTrack, rate: format.frameRate)
            if clips.isEmpty {
                skipped.append(asset.name)
                continue
            }
            placed += clips
            at = clips.map(\.clip.end).max() ?? at
        }
        if !skipped.isEmpty {
            notice = skipped.count == 1 ? "\(skipped[0]) has no length to place." : "\(skipped.count) files have no length to place."
        }
        guard !placed.isEmpty else { return }
        var commands: [EditorCommand] = []
        if format != sequence.format { commands.append(.sequence(sequence.id, .setFormat(format))) }
        commands.append(.sequence(sequence.id, insert ? .insert(placed) : .place(placed)))
        store.perform(commands)
        selection = Set(placed.map(\.clip.id))
    }

    /// Adds the files to the end of the sequence (E, as in Final Cut Pro).
    func append(_ ids: [UUID]) {
        place(ids, at: sequence.duration)
    }

    /// W and D, as in Final Cut Pro: the library's selection at the
    /// playhead on V1 and A1, inserted or overwriting; the playhead then
    /// moves to the end of what went in.
    func placeAtPlayhead(insert: Bool) {
        let ids = project.media.map(\.id).filter(selectedMedia.contains)
        guard !ids.isEmpty else { return }
        isPlaying = false
        place(ids, at: playhead, insert: insert)
        if let end = sequence.clips(selection).map(\.end).max() { playhead = end }
    }

    /// Command-D: copies of the selected clips right after them, on the next
    /// track with room where theirs has none.
    func duplicateSelection() {
        guard !selection.isEmpty else { return }
        duplicate(sequence.besideOriginals(sequence.copies(of: selection)))
    }

    /// Adds copies where they have been placed, and selects them.
    func duplicate(_ copies: [ClipCopy]) {
        guard version == nil, !copies.isEmpty else { return }
        change(.duplicate(copies))
        selection = Set(copies.map(\.clip.id))
    }

    /// Shift-Delete: the selected clips go and the time they leave closes.
    func rippleDeleteSelection() {
        guard !selection.isEmpty else { return }
        change(.rippleDelete(selection))
        selection = []
    }

    /// The empty time around `time` on a track, closed.
    func closeGap(at time: Rational, _ kind: TrackKind, track: Int) {
        guard sequence.gap(at: time, kind, track: track) != nil else { return }
        change(.closeGap(at: time, kind, track: track))
    }

    func moveClips(_ ids: Set<UUID>, by offset: Rational, videoTracks: Int, audioTracks: Int) {
        guard offset != .zero || videoTracks != 0 || audioTracks != 0 else { return }
        change(.move(ids, by: offset, videoTracks: videoTracks, audioTracks: audioTracks, addingTracks: true))
    }

    /// `alone`: the clip without the clips linked to it, for J and L cuts.
    func trim(_ id: UUID, _ edge: ClipEdge, by offset: Rational, alone: Bool = false) {
        guard offset != .zero else { return }
        change(.trim(id, edge, by: offset, alone: alone))
    }

    func ripple(_ id: UUID, _ edge: ClipEdge, by offset: Rational, alone: Bool = false) {
        guard offset != .zero else { return }
        change(.ripple(id, edge, by: offset, alone: alone))
    }

    /// Moves the cut after the clip.
    func roll(_ id: UUID, by offset: Rational, alone: Bool = false) {
        guard offset != .zero else { return }
        change(.roll(id, by: offset, alone: alone))
    }

    func slip(_ id: UUID, by offset: Rational) {
        guard offset != .zero else { return }
        change(.slip(id, by: offset))
    }

    func slide(_ id: UUID, by offset: Rational) {
        guard offset != .zero else { return }
        change(.slide(id, by: offset))
    }

    // MARK: Markers

    /// M: a marker at the playhead, selected; on an existing one, that one
    /// selected.
    func addMarker() {
        if let there = sequence.markers.first(where: { $0.time == playhead }) {
            selectMarker(there.id)
            return
        }
        let marker = Marker(time: playhead)
        change(.addMarker(marker))
        selectMarker(marker.id)
    }

    func selectMarker(_ id: UUID?) {
        if id != nil { selection = [] }
        selectedMarker = id
    }

    func moveMarker(_ id: UUID, to time: Rational) {
        guard let marker = sequence.markers.first(where: { $0.id == id }), marker.time != time else { return }
        change(.moveMarker(id, to: time.floored(to: rate)))
    }

    func renameMarker(_ id: UUID, to name: String) {
        guard let marker = sequence.markers.first(where: { $0.id == id }), marker.name != name else { return }
        change(.renameMarker(id, name))
    }

    /// Shift M and Command Shift M: the playhead to the next or previous
    /// marker.
    func jumpToMarker(forward: Bool) {
        isPlaying = false
        let times = sequence.markers.map(\.time)
        if forward {
            if let next = times.first(where: { $0 > playhead }) { playhead = next }
        } else if let previous = times.last(where: { $0 < playhead }) {
            playhead = previous
        }
    }

    /// The blade, or Split at Playhead: the selected clips, or with none
    /// selected every clip under the playhead.
    func split(at time: Rational, clips ids: Set<UUID>? = nil) {
        let targets = ids ?? (selection.isEmpty ? sequence.clips(at: time) : selection)
        guard !targets.isEmpty else { return }
        change(.split(targets, at: time.rounded(to: rate)))
    }

    func deleteSelection() {
        if let transition = selectedTransition {
            change(.removeTransitions([transition]))
            selectedTransition = nil
            return
        }
        if let marker = selectedMarker {
            change(.removeMarkers([marker]))
            selectedMarker = nil
            return
        }
        guard !selection.isEmpty else { return }
        change(.remove(selection))
        selection = []
    }

    // MARK: Speed and transitions

    /// The selected clips' speed, 1 being as shot. Dragging the inspector's
    /// field is one undo step.
    func setSpeed(_ ids: Set<UUID>, _ speed: Rational) {
        guard !ids.isEmpty else { return }
        let change = SequenceChange.setSpeed(ids, speed)
        if isLive {
            liveName = change.actionName
            store.performLive([.sequence(sequence.id, change)])
        } else {
            self.change(change)
        }
    }

    /// How long the clips last, which sets their speed.
    func setDuration(_ ids: Set<UUID>, _ length: Rational) {
        guard !ids.isEmpty else { return }
        change(.setDuration(ids, length))
    }

    func setReversed(_ ids: Set<UUID>, _ on: Bool) {
        guard !ids.isEmpty else { return }
        change(.setReversed(ids, on))
    }

    /// The picture clip Freeze Frame acts on: a selected one under the
    /// playhead, or else the top one there.
    var freezeTarget: UUID? {
        let under = sequence.videoTracks.reversed().filter { !$0.isLocked }.compactMap { track in
            track.clips.first { $0.start <= playhead && playhead < $0.end && !$0.isFreeze && [.video, .twine].contains(asset($0.mediaID)?.kind) }
        }
        return (under.first { selection.contains($0.id) } ?? under.first)?.id
    }

    /// Option-F: a 2 second hold of the frame at the playhead, inserted,
    /// and selected.
    func freezeFrame() {
        guard let target = freezeTarget, let track = sequence.place(of: target)?.track else { return }
        isPlaying = false
        let time = playhead.floored(to: rate)
        change(.freezeFrame(target, at: time))
        if let made = sequence.videoTracks[track].clips.first(where: { $0.start == time && $0.isFreeze }) { selection = [made.id] }
    }

    /// Command-T: a cross dissolve at both ends of each selected picture
    /// clip that has none there, or with nothing selected, at the cut
    /// nearest the playhead. The new one is selected when there is one.
    func addTransitions() {
        var added: [TransitionPlacement] = []
        let pictures = sequence.clips(selection, .video).map(\.id)
        if !pictures.isEmpty {
            for id in pictures {
                guard let clip = sequence.clip(id), let p = sequence.place(of: id) else { continue }
                let clips = sequence.videoTracks[p.track].clips
                let before = p.index > 0 && clips[p.index - 1].end == clip.start ? clips[p.index - 1] : nil
                let after = p.index + 1 < clips.count && clips[p.index + 1].start == clip.end ? clips[p.index + 1] : nil
                if clip.transitionIn == nil && before?.transitionOut == nil {
                    added.append(TransitionPlacement(Transition(), clip: id, edge: .start))
                }
                if clip.transitionOut == nil && after?.transitionIn == nil, !(after.map { pictures.contains($0.id) } ?? false) {
                    added.append(TransitionPlacement(Transition(), clip: id, edge: .end))
                }
            }
        } else if let edge = nearestEdge() {
            added.append(TransitionPlacement(Transition(), clip: edge.0, edge: edge.1))
        }
        guard !added.isEmpty else { return }
        change(.addTransitions(added))
        if added.count == 1 { selectedTransition = added[0].transition.id }
    }

    /// A transition from the library dropped on a clip, worked out by
    /// `EditSequence.droppedTransition`, and selected.
    func drop(_ transition: Transition, on clip: UUID, _ edge: ClipEdge) {
        if sequence.placedTransition(transition.id) != nil {
            change(.updateTransition(transition))
        } else {
            change(.addTransitions([TransitionPlacement(transition, clip: clip, edge: edge)]))
        }
        if sequence.placedTransition(transition.id) != nil { selectedTransition = transition.id }
        focus = .timeline
    }

    /// The picture clip edge nearest the playhead on an unlocked track, a
    /// cut counted once (as the start of the clip after it).
    private func nearestEdge() -> (UUID, ClipEdge)? {
        var best: (UUID, ClipEdge, Rational)?
        for track in sequence.videoTracks where !track.isLocked {
            for (i, clip) in track.clips.enumerated() {
                let touchesAfter = i + 1 < track.clips.count && track.clips[i + 1].start == clip.end
                var edges: [(ClipEdge, Rational)] = [(.start, clip.start)]
                if !touchesAfter { edges.append((.end, clip.end)) }
                for (edge, time) in edges {
                    let distance = time > playhead ? time - playhead : playhead - time
                    if best.map({ distance < $0.2 }) ?? true { best = (clip.id, edge, distance) }
                }
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// Changes a transition; dragging a field in the inspector is one undo
    /// step.
    func updateTransition(_ transition: Transition) {
        let change = SequenceChange.updateTransition(transition)
        if isLive {
            liveName = change.actionName
            store.performLive([.sequence(sequence.id, change)])
        } else {
            self.change(change)
        }
    }

    func detachAudio(_ ids: Set<UUID>) {
        guard sequence.hasLinks(ids) else { return }
        change(.detach(ids))
    }

    func link(_ ids: Set<UUID>) {
        guard ids.count > 1 else { return }
        change(.link(ids))
    }

    func setTrack(_ kind: TrackKind, _ index: Int, _ what: TrackSwitch, _ on: Bool) {
        change(.setTrack(kind, index, what, on))
    }

    func setAllCollapsed(_ on: Bool) { change(.setAllCollapsed(on)) }

    func addTrack(_ kind: TrackKind) { change(.addTrack(kind)) }

    func removeEmptyTracks() { change(.removeEmptyTracks) }

    func setFormat(_ format: SequenceFormat) {
        guard format != sequence.format else { return }
        let change = SequenceChange.chooseFormat(format)
        if isLive {
            liveName = change.actionName
            store.performLive([.sequence(sequence.id, change)])
        } else {
            self.change(change)
        }
    }

    /// Selecting a clip selects those linked to it, as both editors do.
    func select(_ id: UUID?, adding: Bool = false) {
        guard let id else {
            if !adding { selection = [] }
            return
        }
        let group = sequence.withLinked([id])
        if adding {
            if selection.contains(id) { selection.subtract(group) } else { selection.formUnion(group) }
        } else if !selection.contains(id) {
            selection = group
        }
    }

    // MARK: The playhead

    var sequenceEnd: Rational { sequence.duration }

    func setPlayhead(_ time: Rational) {
        playhead = min(max(time, .zero), max(sequenceEnd, .zero)).floored(to: rate)
    }

    func step(_ frames: Int64) {
        isPlaying = false
        // Full screen shows the last frame at the end, so back from there is
        // the frame before it.
        if fullScreen != nil, frames < 0, playhead >= sequenceEnd { setPlayhead(playheadFrame) }
        setPlayhead(playhead + Rational(frames) * rate.frameDuration)
    }

    func togglePlay() {
        guard !sequence.isEmpty else { return }
        playRate = 1
        isPlaying.toggle()
    }

    /// L plays forwards, J backwards; pressed again while already going
    /// that way, faster (2 then 4 times); pressed the other way, at speed
    /// the other way.
    func shuttle(forward: Bool) {
        guard !sequence.isEmpty else { return }
        let sign: Double = forward ? 1 : -1
        if isPlaying, playRate * sign > 0 {
            let speed = abs(playRate)
            playRate = sign * (Self.shuttleRates.first { $0 > speed } ?? Self.shuttleRates.last!)
        } else {
            playRate = sign
            isPlaying = true
        }
    }

    /// K.
    func stopPlaying() {
        isPlaying = false
        playRate = 1
    }

    /// The playhead to the next or previous clip edge on any track.
    func jumpToEdit(forward: Bool) {
        isPlaying = false
        let edges = Set(sequence.allClips.flatMap { [$0.start, $0.end] }).sorted()
        if forward {
            if let next = edges.first(where: { $0 > playhead }) { setPlayhead(next) }
        } else if let previous = edges.last(where: { $0 < playhead }) {
            setPlayhead(previous)
        }
    }

    /// Delete from the Edit menu or the key: clips on the timeline, or
    /// files in the library (and their clips, after asking).
    func deleteFocused() {
        switch focus {
        case .timeline: deleteSelection()
        case .library: removeMediaAsking(selectedMedia)
        }
    }

    func removeMediaAsking(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let used = sequence.allClips.filter { ids.contains($0.mediaID) }.count
        guard used > 0 else { return removeMedia(ids) }
        let what = ids.count == 1 ? "This file is" : "These files are"
        Dialog.ask("Remove from the project?", "\(what) used in \(used) clip\(used == 1 ? "" : "s") on the timeline, which will go too. The files stay where they are on disk.", [
            .init(title: "Cancel", isCancel: true) {},
            .init(title: "Remove", kind: .danger, isDefault: true) { [weak self] in self?.removeMedia(ids) },
        ])
    }
}
