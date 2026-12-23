import AppKit
import Observation
import Theme
import ThreadModel

/// What the user has chosen on the Settings page, kept in defaults for every
/// project and every launch, as Twine's. What belongs to one project is in
/// Project Settings instead and is saved with it. The projects folder is
/// `Creations`'s own, and Originals or Proxies is `ProxyLibrary`'s.
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()

    /// The size, frame rate and colour a new project starts with and keeps;
    /// nil takes them from the first clip placed.
    var newFormat: SequenceFormat? {
        didSet { defaults.set(newFormat.flatMap { try? JSONEncoder().encode($0) }, forKey: Keys.newFormat) }
    }
    /// Whether a new project leaves its files where they are or copies them.
    var newMediaFiles: MediaFilesMode {
        didSet { defaults.set(newMediaFiles == .copyIntoProject, forKey: Keys.copiesMedia) }
    }
    /// Whether moving the playhead plays a snippet (Shift-S does it too).
    var scrubsSound: Bool { didSet { defaults.set(scrubsSound, forKey: Keys.scrubsSound) } }
    /// Where exports go without asking; nil asks each time.
    var exportFolder: URL? {
        didSet { defaults.set(exportFolder?.standardizedFileURL.path, forKey: Keys.exportFolder) }
    }
    /// Whether a finished export is shown in the Finder.
    var revealsExports: Bool { didSet { defaults.set(revealsExports, forKey: Keys.revealsExports) } }
    /// Whether an export that finishes or fails sends a macOS notification
    /// (`ExportNotice`).
    var notifiesExports: Bool { didSet { defaults.set(notifiesExports, forKey: Keys.notifiesExports) } }
    /// How many days a project stays in Thread's Trash before it is deleted
    /// for good; 0 keeps it until the Trash is emptied (`Library.purgeTrash`).
    var trashDays: Int { didSet { defaults.set(trashDays, forKey: Keys.trashDays) } }
    /// Whether Claude and other AI apps may work in Thread's projects,
    /// through `AgentService`'s private socket.
    var allowsAgents: Bool {
        didSet {
            defaults.set(allowsAgents, forKey: Keys.allowsAgents)
            AgentService.shared.update()
        }
    }
    /// Light or dark, or whichever the Mac is in, for the whole app at once.
    var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            applyAppearance()
        }
    }

    enum Appearance: String, CaseIterable {
        case system, light, dark

        var title: String {
            switch self {
            case .system: "Match the Mac"
            case .light: "Light"
            case .dark: "Dark"
            }
        }

        /// Nil follows the Mac, and changes with it.
        var nsAppearance: NSAppearance? {
            switch self {
            case .system: nil
            case .light: NSAppearance(named: .aqua)
            case .dark: NSAppearance(named: .darkAqua)
            }
        }
    }

    func applyAppearance() { NSApp.appearance = appearance.nsAppearance }

    /// Light if the app looks dark now, dark if it looks light: from Match
    /// the Mac, to the one the Mac is not in.
    func toggleAppearance() {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        appearance = isDark ? .light : .dark
    }

    /// Whether panels take the grain or are flat. Kept by the theme, which
    /// draws it.
    var showsGrain: Bool {
        get { GrainSetting.shared.isOn }
        set { GrainSetting.shared.isOn = newValue }
    }

    /// The choices Settings offers, 0 being Forever.
    static let trashDayChoices = [7, 14, 30, 60, 90, 0]

    /// An empty project as Settings has new ones start.
    var newProject: Project {
        var project = Project(settings: ProjectSettings(mediaFiles: newMediaFiles))
        if let newFormat {
            for i in project.sequences.indices {
                project.sequences[i].format = newFormat
                project.sequences[i].keepsFormat = true
            }
        }
        return project
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let newFormat = "newFormat"
        static let copiesMedia = "copiesMedia"
        static let scrubsSound = "ScrubSound"
        static let exportFolder = "exportFolder"
        static let revealsExports = "revealsExports"
        static let notifiesExports = "notifiesExports"
        static let trashDays = "trashDays"
        static let allowsAgents = "allowsAgents"
        static let appearance = "appearance"
    }

    private init() {
        let d = UserDefaults.standard
        newFormat = d.data(forKey: Keys.newFormat).flatMap { try? JSONDecoder().decode(SequenceFormat.self, from: $0) }
        newMediaFiles = d.bool(forKey: Keys.copiesMedia) ? .copyIntoProject : .leaveInPlace
        scrubsSound = d.object(forKey: Keys.scrubsSound) as? Bool ?? true
        exportFolder = d.string(forKey: Keys.exportFolder).map { URL(fileURLWithPath: $0, isDirectory: true) }
        revealsExports = d.bool(forKey: Keys.revealsExports)
        notifiesExports = d.bool(forKey: Keys.notifiesExports)
        trashDays = d.object(forKey: Keys.trashDays) as? Int ?? 30
        allowsAgents = d.object(forKey: Keys.allowsAgents) as? Bool ?? true
        appearance = d.string(forKey: Keys.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
    }
}
