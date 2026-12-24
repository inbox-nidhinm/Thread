import Foundation
import ThreadEditing
import ThreadExport
import ThreadModel

/// The tools AI apps use, each working on one open project through the same
/// store the timeline does, so what an AI changes shows, saves and undoes as
/// the person's own changes do.
@MainActor
public final class ThreadAgent {
    let host: any AgentHost
    /// How long a call waits for an import or an export before it answers
    /// that it is still going.
    let patience: Duration

    public init(host: any AgentHost, patience: Duration = .seconds(25)) {
        self.host = host
        self.patience = patience
    }

    /// Runs a tool. A refusal comes back as words the AI can act on.
    public func call(_ name: String, _ arguments: JSONValue) async -> ToolOutput {
        do {
            return try await run(name, Arguments(arguments))
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// The project a call is about: the one named, or the one showing, or
    /// the only one open.
    public func editor(for arguments: JSONValue) -> (any AgentEditor)? { try? editor(Arguments(arguments)) }

    private func editor(_ a: Arguments) throws -> any AgentEditor {
        let open = host.open
        if let name = a.string("project") {
            if let found = open.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return found }
            throw AgentError("\(name) is not open. open_project opens it.")
        }
        if let showing = host.showing { return showing }
        if open.count == 1 { return open[0] }
        throw AgentError(open.isEmpty ? "No project is open. Use open_project or new_project."
                         : "Say which project: \(open.map(\.name).joined(separator: ", ")) are open.")
    }

    private func run(_ name: String, _ a: Arguments) async throws -> ToolOutput {
        switch name {
        case "get_status": return ToolOutput(status())
        case "list_projects": return ToolOutput(projects(a.string("search")))
        case "open_project":
            return ToolOutput(["project": .string(try await open(a.needed("name")).name)])
        case "new_project":
            let name = try a.needed("name").trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            guard !name.isEmpty, !name.hasPrefix("."), name.utf8.count <= 200 else { throw AgentError("name cannot be used for a file") }
            return ToolOutput(["project": .string(try await host.newProject(named: name).name)])
        default: break
        }

        let editor = try editor(a)
        switch name {
        case "get_project":
            let rate = editor.store.project.sequences[0].format.frameRate
            let tracks = Set(try a.strings("tracks").map { $0.uppercased() })
            return ToolOutput(try Outline(editor.store.project, missing: editor.missing)
                .whole(name: editor.name, from: a.time("from", rate), to: a.time("to", rate), tracks: tracks, media: a.bool("media") ?? true))
        case "render_frame": return try await render(a, editor)
        case "set_view": return ToolOutput(try await setView(a, editor))
        case "export": return ToolOutput(try await export(a, editor))
        case "import_media": return ToolOutput(try await importMedia(a, editor))
        case "stitch": return ToolOutput(try await stitch(a, editor))
        default: break
        }

        // What is left changes the project.
        try await editor.ready()
        if name == "undo" { return ToolOutput(try undo(a, editor)) }
        return ToolOutput(try edit(name, a, editor))
    }

    // MARK: Projects

    private func status() -> JSONValue {
        var members: [JSONValue.Member] = [.init("running", true)]
        let showing = host.showing
        members.append(.init("projects", .array(host.open.map { editor in
            var m: [JSONValue.Member] = [.init("name", .string(editor.name))]
            if editor === showing { m.append(.init("showing", true)) }
            let project = editor.store.project, ids = ShortIDs(project)
            m.append(.init("playhead", Outline.seconds(editor.playhead)))
            m.append(.init("duration", Outline.seconds(project.sequences[0].duration)))
            if !editor.selection.isEmpty { m.append(.init("selected", .array(editor.selection.prefix(100).map(ids.short)))) }
            if editor.isPlaying { m.append(.init("playing", true)) }
            if let work = editor.work { m.append(.init("working", .string(work))) }
            if let export = Self.exportState(editor) { m.append(.init("export", export)) }
            return .object(m)
        })))
        return .object(members)
    }

    private static func exportState(_ editor: any AgentEditor) -> JSONValue? {
        if let done = editor.exporting { return ["percent": .number((done * 100).rounded(.down))] }
        return switch editor.lastExport {
        case .success(let url): ["done": .string(url.path)]
        case .failure(let error): ["failed": .string(error.message)]
        case nil: nil
        }
    }

    private func projects(_ search: String?) -> JSONValue {
        let all = host.projects().filter { project in search.map { project.name.localizedCaseInsensitiveContains($0) } ?? true }
        var m: [JSONValue.Member] = [.init("projects", .array(all.prefix(100).map { project in
            project.folder.map { ["name": .string(project.name), "folder": .string($0)] } ?? ["name": .string(project.name)]
        }))]
        if all.count > 100 { m.append(.init("left_out", .number(Double(all.count - 100)))) }
        return .object(m)
    }

    private func open(_ name: String) async throws -> any AgentEditor {
        if name.contains("/") || name.hasPrefix("~") {
            let url = Self.url(name)
            guard url.pathExtension == ProjectFormat.fileExtension, FileManager.default.fileExists(atPath: url.path) else {
                throw AgentError("There is no project at \(url.path)")
            }
            return try await host.openProject(at: url)
        }
        let found = host.projects().filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        guard let first = found.first else { throw AgentError("There is no project called \(name). list_projects names them.") }
        guard found.count == 1 else { throw AgentError("\(found.count) projects are called \(name). Give a path: \(found.map(\.url.path).joined(separator: ", "))") }
        return try await host.openProject(at: first.url)
    }

    static func url(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL }

    // MARK: The view

    private func setView(_ a: Arguments, _ editor: any AgentEditor) async throws -> JSONValue {
        let sequence = editor.store.project.sequences[0]
        let time = try a.time("time", sequence.format.frameRate), selected = try Finder(editor).clips(a, "select"), play = try a.bool("play")
        if a.has("project"), let url = editor.url, host.showing !== editor { _ = try await host.openProject(at: url) }
        if let time { editor.playhead = min(max(time, .zero), sequence.duration) }
        if a.has("select") { editor.selection = sequence.withLinked(selected) }
        if let play { editor.isPlaying = play && !sequence.isEmpty }
        return ["playhead": Outline.seconds(editor.playhead)]
    }

    private func undo(_ a: Arguments, _ editor: any AgentEditor) throws -> JSONValue {
        let steps = try a.int("steps", 1...100) ?? 1, redo = try a.bool("redo") ?? false
        var names: [JSONValue] = []
        for _ in 0..<steps {
            guard let name = editor.undo(redo: redo) else { break }
            names.append(.string(name))
        }
        guard !names.isEmpty else { throw AgentError(redo ? "There is nothing to redo." : "There is nothing to undo.") }
        return [redo ? "redone" : "undone": .array(names)]
    }

    // MARK: Files

    private func importMedia(_ a: Arguments, _ editor: any AgentEditor) async throws -> JSONValue {
        let urls = try a.strings("paths").map(Self.url)
        guard !urls.isEmpty else { throw AgentError("paths is needed") }
        if let gone = urls.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) { throw AgentError("There is nothing at \(gone.path)") }
        try await editor.ready()
        let finished = Waiting<AgentImport>()
        try editor.importFiles(urls) { finished.end($0) }
        guard let made = await finished.value(within: patience) else {
            return ["importing": true, "note": "Still going. get_status shows working until it is done; get_project then lists the files."]
        }
        let media = editor.store.project.media
        var there = Set(made.added)
        for name in made.alreadyThere { if let asset = media.first(where: { $0.name == name }) { there.insert(asset.id) } }
        if there.isEmpty { throw AgentError(made.failed.first ?? "There was nothing to bring in there: videos, sounds and pictures can be.") }
        var m: [JSONValue.Member] = [.init("media", Outline(editor.store.project).mediaList(there))]
        if !made.failed.isEmpty { m.append(.init("failed", .array(made.failed.map(JSONValue.string)))) }
        return .object(m)
    }

    private func stitch(_ a: Arguments, _ editor: any AgentEditor) async throws -> JSONValue {
        try await editor.ready()
        let find = Finder(editor), clip = try find.clip(a.needed("clip_id"))
        guard find.sequence.place(of: clip.id)?.kind == .video, let asset = find.project.asset(clip.mediaID) else { throw AgentError("Only a video or picture clip can be stitched, not a sound or a text.") }
        guard asset.kind != .twine else { throw AgentError("That clip is a Twine project already. Open \(editor.file(of: asset)?.url.path ?? asset.name) in Twine to change it.") }
        guard editor.file(of: asset) != nil else { throw AgentError("\(asset.name) cannot be found. The person can point Thread at it with Locate.") }
        let finished = Waiting<Result<AgentStitch, AgentError>>()
        try editor.stitch(clip) { finished.end($0) }
        guard let made = try await finished.value(within: patience)?.get() else {
            return ["stitching": true, "note": "Still going. get_status shows working until it is done; get_project then lists the new clip."]
        }
        return ["clips": Outline(editor.store.project).clips([made.clip]), "twine_project": .string(made.package.path)]
    }

    private func export(_ a: Arguments, _ editor: any AgentEditor) async throws -> JSONValue {
        guard editor.exporting == nil else { throw AgentError("An export is already under way. get_status says how far it is.") }
        let project = editor.store.project, sequence = project.sequences[0], rate = sequence.format.frameRate
        guard sequence.duration > .zero else { throw AgentError("There is nothing on the timeline to export.") }
        let from = max(try a.time("from", rate) ?? .zero, .zero), to = min(try a.time("to", rate) ?? sequence.duration, sequence.duration)
        guard from < to else { throw AgentError("from must be before to, and both inside the sequence") }
        let kind = try a.choice("format", ExportSettings.Kind.self) ?? .h264
        let settings = ExportSettings(kind: kind, size: try a.choice("size", ExportSettings.Size.self) ?? .full, range: from..<to, sound: try a.bool("sound") ?? true)
        let needed = Set((sequence.videoTracks.filter { !$0.isHidden } + (settings.sound ? sequence.audioTracks : [])).flatMap(\.clips)
            .filter { $0.start < to && $0.end > from }.map(\.mediaID))
        let gone = project.media.filter { needed.contains($0.id) && editor.file(of: $0) == nil }
        guard gone.isEmpty else { throw AgentError("These files cannot be found: \(gone.map(\.name).joined(separator: ", ")). The person can point Thread at them with Locate.") }
        let url = try Self.destination(a.string("path").map(Self.url), folder: host.exportFolder, name: editor.name, ending: kind.fileExtension)
        try editor.export(settings, to: url)
        let clock = ContinuousClock(), until = clock.now + patience
        while editor.exporting != nil, clock.now < until { try? await Task.sleep(for: .milliseconds(100)) }
        if editor.exporting == nil, case .failure(let error)? = editor.lastExport { throw error }
        guard let state = Self.exportState(editor) else { throw AgentError("The export was stopped.") }
        return .object([.init("path", .string(url.path)), .init("export", state)])
    }

    /// The file an export goes to. A folder takes it inside, numbered past
    /// what is there; a file name gets the format's ending. It never
    /// replaces anything: a file already there has a number put after it.
    static func destination(_ asked: URL?, folder: URL, name: String, ending: String) throws -> URL {
        let files = FileManager.default
        func free(_ base: String, in folder: URL) -> URL {
            var n = 1
            while true {
                let url = folder.appending(path: n == 1 ? base : "\(base) \(n)").appendingPathExtension(ending)
                if !files.fileExists(atPath: url.path) { return url }
                n += 1
            }
        }
        guard let asked else { return free(name, in: folder) }
        var isFolder: ObjCBool = false
        if files.fileExists(atPath: asked.path, isDirectory: &isFolder), isFolder.boolValue {
            let isPackage = (try? asked.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            if isPackage || [ProjectFormat.fileExtension, "app"].contains(asked.pathExtension) {
                throw AgentError("\(asked.lastPathComponent) is not a folder to export into.")
            }
            return free(name, in: asked)
        }
        let parent = asked.deletingLastPathComponent()
        guard files.fileExists(atPath: parent.path, isDirectory: &isFolder), isFolder.boolValue else { throw AgentError("There is no folder at \(parent.path)") }
        let base = asked.pathExtension.lowercased() == ending ? asked.deletingPathExtension().lastPathComponent : asked.lastPathComponent
        return free(base, in: parent)
    }
}

/// Finds what the ids in a call mean, in one project.
@MainActor
struct Finder {
    let project: Project
    let ids: ShortIDs

    init(_ editor: any AgentEditor) { self.init(editor.store.project) }

    init(_ project: Project) {
        self.project = project
        ids = ShortIDs(project)
    }

    var sequence: EditSequence { project.sequences[0] }

    func clip(_ text: String) throws -> Clip {
        guard let id = ids.find(text), let clip = sequence.clip(id) else { throw AgentError("There is no clip \(text). get_project lists them.") }
        return clip
    }

    /// The clip, which must be on a track that can be changed.
    func freeClip(_ text: String) throws -> (Clip, ClipPlace) {
        let clip = try clip(text), place = sequence.place(of: clip.id)!
        try free(place.kind, place.track)
        return (clip, place)
    }

    func free(_ kind: TrackKind, _ index: Int) throws {
        let tracks = sequence.tracks(kind)
        if tracks.indices.contains(index), tracks[index].isLocked { throw AgentError("Track \(Arguments.name(kind, index)) is locked. set_tracks unlocks it.") }
    }

    func clips(_ a: Arguments, _ key: String) throws -> Set<UUID> {
        let asked = try a.strings(key)
        guard !asked.isEmpty else { return [] }
        let all = Set(sequence.allClips.map(\.id))
        return Set(try asked.map {
            guard let id = ids.find($0), all.contains(id) else { throw AgentError("There is no clip \($0). get_project lists them.") }
            return id
        })
    }

    func asset(_ text: String) throws -> MediaAsset {
        guard let id = ids.find(text), let asset = project.asset(id) else { throw AgentError("There is no media \(text). get_project lists it.") }
        return asset
    }
}

/// Something that ends once, waited for no longer than asked.
@MainActor
final class Waiting<Value: Sendable> {
    private var ended: Value?
    private var waiter: CheckedContinuation<Void, Never>?

    func end(_ value: Value) {
        ended = value
        wake()
    }

    private func wake() {
        waiter?.resume()
        waiter = nil
    }

    func value(within patience: Duration) async -> Value? {
        if ended == nil {
            let alarm = Task { [weak self] in
                try? await Task.sleep(for: patience)
                self?.wake()
            }
            await withCheckedContinuation { waiter = $0 }
            alarm.cancel()
        }
        return ended
    }
}
