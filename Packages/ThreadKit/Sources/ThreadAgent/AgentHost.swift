import Foundation
import ThreadEditing
import ThreadExport
import ThreadModel

/// What the tools need from the app: its projects, and opening them. The
/// tests stand in one of their own.
@MainActor
public protocol AgentHost: AnyObject {
    /// The projects open, in the tab bar's order.
    var open: [any AgentEditor] { get }
    /// The one the person is looking at; nil on Home.
    var showing: (any AgentEditor)? { get }
    /// Every project Home lists, last edited first.
    func projects() -> [AgentProject]
    /// Opens a project in a tab, or shows the tab it has.
    func openProject(at url: URL) async throws -> any AgentEditor
    func newProject(named name: String) async throws -> any AgentEditor
    /// The folder an export goes in when none is asked for.
    var exportFolder: URL { get }
}

/// One open project, and the editor round it.
@MainActor
public protocol AgentEditor: AnyObject {
    var name: String { get }
    var url: URL? { get }
    var store: ProjectStore { get }
    var playhead: Rational { get set }
    var selection: Set<UUID> { get set }
    var isPlaying: Bool { get set }
    /// Files that cannot be found.
    var missing: Set<UUID> { get }
    /// What is being done in the background, such as "Importing".
    var work: String? { get }
    /// An export: how far it is, from 0 to 1, or how the last one ended.
    var exporting: Double? { get }
    var lastExport: Result<URL, AgentError>? { get }

    /// Waits for the person's drag to end, and refuses while an earlier
    /// version is looked at: a change must not land in the middle of either.
    func ready() async throws
    /// Undoes (or redoes) a step and gives its name; nil when there is none.
    func undo(redo: Bool) -> String?
    /// The file of a library item; nil when it cannot be found.
    func file(of asset: MediaAsset) -> ExportMedia?
    /// Starts bringing files in, and calls `done` with what came of it.
    func importFiles(_ urls: [URL], done: @escaping @MainActor (AgentImport) -> Void) throws
    /// Starts Stitch in Twine on a clip, without opening Twine, and calls
    /// `done` with what came of it.
    func stitch(_ clip: Clip, done: @escaping @MainActor (Result<AgentStitch, AgentError>) -> Void) throws
    /// Starts an export, which goes on by itself.
    func export(_ settings: ExportSettings, to url: URL) throws
}

public struct AgentProject: Sendable, Equatable {
    public var name: String
    public var url: URL
    public var folder: String?

    public init(name: String, url: URL, folder: String?) {
        self.name = name
        self.url = url
        self.folder = folder
    }
}

/// What Stitch in Twine made: the clip over the footage, and its project.
public struct AgentStitch: Sendable {
    public var clip: UUID
    public var package: URL

    public init(clip: UUID, package: URL) {
        self.clip = clip
        self.package = package
    }
}

public struct AgentImport: Sendable {
    public var added: [UUID]
    /// Names of files the project had already.
    public var alreadyThere: [String]
    /// What could not be read, with why.
    public var failed: [String]

    public init(added: [UUID], alreadyThere: [String] = [], failed: [String] = []) {
        self.added = added
        self.alreadyThere = alreadyThere
        self.failed = failed
    }
}
