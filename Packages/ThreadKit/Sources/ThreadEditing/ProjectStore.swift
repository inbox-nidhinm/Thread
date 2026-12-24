import Foundation
import Observation
import ThreadModel

/// Every change the app may make to a project. The app never edits the
/// project directly, so every change can be undone.
public enum EditorCommand: Sendable {
    case addMedia([MediaAsset])
    case removeMedia([UUID])
    /// Replaces media in place by id, such as after copying files into the
    /// project folder changed where they are.
    case updateMedia([MediaAsset])
    /// Points media at files found again, or at others chosen for them.
    case relinkMedia([MediaAsset])
    case setMediaFiles(MediaFilesMode)
    /// A change to the project's settings, with its name in Edit > Undo.
    case changeSettings(String, @Sendable (inout ProjectSettings) -> Void)
    /// The moment the home screen's picture shows; nil for the first frame.
    case setThumbnailTime(Rational?)
    /// The whole project as it was in an earlier version.
    case restore(Project)
    /// A change to the sequence with this id.
    case sequence(UUID, SequenceChange)

    /// The name of the step in Edit > Undo.
    public var actionName: String {
        switch self {
        case .addMedia(let assets): assets.count == 1 ? "Import" : "Import \(assets.count) Files"
        case .removeMedia(let ids): ids.count == 1 ? "Remove Media" : "Remove \(ids.count) Media"
        case .updateMedia: "Copy Media into Project"
        case .relinkMedia(let assets): assets.count == 1 ? "Locate File" : "Locate \(assets.count) Files"
        case .setMediaFiles: "Change Media Files Setting"
        case .changeSettings(let name, _): name
        case .setThumbnailTime: "Thumbnail Frame"
        case .restore: "Restore Version"
        case .sequence(_, let change): change.actionName
        }
    }

    public func apply(to project: inout Project) {
        switch self {
        case .addMedia(let assets):
            let known = Set(project.media.map(\.id))
            project.media.append(contentsOf: assets.filter { !known.contains($0.id) })
        case .removeMedia(let ids):
            let gone = Set(ids)
            project.media.removeAll { gone.contains($0.id) }
            // Clips of removed media go with it, and tracks left empty.
            for s in project.sequences.indices {
                let used = project.sequences[s].tracksInUse
                defer { project.sequences[s].removeEmptyTracks(among: used) }
                for t in project.sequences[s].videoTracks.indices { project.sequences[s].videoTracks[t].clips.removeAll { gone.contains($0.mediaID) } }
                for t in project.sequences[s].audioTracks.indices { project.sequences[s].audioTracks[t].clips.removeAll { gone.contains($0.mediaID) } }
            }
        case .updateMedia(let assets), .relinkMedia(let assets):
            for asset in assets {
                if let i = project.media.firstIndex(where: { $0.id == asset.id }) { project.media[i] = asset }
            }
        case .setMediaFiles(let mode):
            project.settings.mediaFiles = mode
        case .changeSettings(_, let change):
            change(&project.settings)
        case .setThumbnailTime(let time):
            project.thumbnailTime = time.map { max($0, .zero) }
        case .restore(let version):
            project = version
        case .sequence(let id, let change):
            guard let i = project.sequences.firstIndex(where: { $0.id == id }) else { return }
            let media = project.media
            let used = project.sequences[i].tracksInUse
            change.apply(to: &project.sequences[i], media: media)
            // A track goes with the last clip on it.
            project.sequences[i].removeEmptyTracks(among: used)
        }
    }
}

/// Holds a project and applies commands to it, recording each as one undo
/// step: a copy of the project as it was before. Projects are plain values,
/// so a copy shares everything that did not change.
@MainActor
@Observable
public final class ProjectStore {
    public private(set) var project: Project
    /// An earlier version being looked at, shown in place of the project.
    /// Nothing changes the project meanwhile but undo, which ends it.
    public var preview: Project?
    /// What the app shows.
    public var shown: Project { preview ?? project }
    @ObservationIgnored public let undoManager: UndoManager
    /// Called after every change, undo and redo included, so the document
    /// can save.
    @ObservationIgnored public var didChange: (() -> Void)?

    public init(project: Project, undoManager: UndoManager = UndoManager()) {
        self.project = project
        self.undoManager = undoManager
    }

    /// Replaces the project without an undo step, as when a file is read.
    public func reset(to project: Project) {
        self.project = project
        undoManager.removeAllActions()
    }

    /// Applies commands as one undo step, named after the first unless given
    /// a name.
    public func perform(_ commands: [EditorCommand], named name: String? = nil) {
        guard preview == nil, let first = commands.first else { return }
        endOpenLive()
        var next = project
        for command in commands { command.apply(to: &next) }
        guard next != project else { return }
        replace(with: next, actionName: name ?? first.actionName)
    }

    public func perform(_ command: EditorCommand) { perform([command]) }

    /// Takes in facts about files that changed on disk (a Twine project made
    /// longer), which no one did here and Undo has no part in.
    public func refreshMedia(_ assets: [MediaAsset]) {
        guard preview == nil, !isLive else { return }
        endOpenLive()
        var next = project
        EditorCommand.updateMedia(assets).apply(to: &next)
        guard next != project else { return }
        project = next
        didChange?()
    }

    /// Several commands worked out one after another, each from what the one
    /// before made (an AI app's edit), as one undo step. They are applied
    /// here once: a split makes new ids every time it is applied, so ones
    /// read from a copy would not be the project's.
    public func perform<T>(named name: String, _ steps: (inout Steps) throws -> T) rethrows -> T {
        endOpenLive()
        var draft = Steps(project: project)
        let result = try steps(&draft)
        if preview == nil, draft.project != project { replace(with: draft.project, actionName: name) }
        return result
    }

    /// The project as the commands so far have left it.
    public struct Steps {
        public private(set) var project: Project
        public mutating func apply(_ command: EditorCommand) { command.apply(to: &project) }
    }

    /// A live change (a drag on a number) is under way, and nothing else
    /// can change until it ends. Typing has a name, and gives way.
    public var isLive: Bool { liveFrom != nil && liveName == nil }

    /// The project as a live change (a drag on a number) began.
    @ObservationIgnored private var liveFrom: Project?
    /// The step it becomes when something else changes the project before
    /// it ends. Typing stays live from the first letter to the last, long
    /// enough for that to happen.
    @ObservationIgnored private var liveName: String?

    public func endOpenLive() { if let liveName { endLive(actionName: liveName) } }

    /// Puts the project back as it was when the live change under way began.
    public func cancelLive() {
        liveName = nil
        guard let from = liveFrom else { return }
        liveFrom = nil
        guard project != from else { return }
        project = from
        didChange?()
    }

    /// Applies a step of a live change at once, with no undo step of its
    /// own: `endLive` makes the whole change one.
    public func performLive(_ commands: [EditorCommand], named name: String? = nil) {
        guard preview == nil else { return }
        if let name { liveName = name }
        if liveFrom == nil { liveFrom = project }
        var next = project
        for command in commands { command.apply(to: &next) }
        guard next != project else { return }
        project = next
        didChange?()
    }

    /// Ends a live change as one undo step named `actionName`.
    public func endLive(actionName: String) {
        liveName = nil
        guard let from = liveFrom else { return }
        liveFrom = nil
        let now = project
        guard now != from else { return }
        project = from
        replace(with: now, actionName: actionName)
    }

    private func replace(with next: Project, actionName: String) {
        let before = project
        preview = nil
        project = next
        // Inside an event (a click, a key) the undo manager has a group open
        // that closes as the event ends, and this joins it. Outside one (an
        // import finishing in the background) it would open a group that
        // stays open until the next event ends, joining whatever the person
        // does next; so the step gets a group of its own, closed at once.
        let ownStep = undoManager.groupingLevel == 0 && !undoManager.isUndoing && !undoManager.isRedoing
        let byEvent = undoManager.groupsByEvent
        if ownStep {
            undoManager.groupsByEvent = false
            undoManager.beginUndoGrouping()
        }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                // Undoing over an open change takes it along.
                (store.liveFrom, store.liveName) = (nil, nil)
                store.replace(with: before, actionName: actionName)
            }
        }
        undoManager.setActionName(actionName)
        if ownStep {
            undoManager.endUndoGrouping()
            undoManager.groupsByEvent = byEvent
        }
        didChange?()
    }
}
