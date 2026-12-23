import CoreGraphics
import Foundation
import ImageIO
import ThreadEditing
import ThreadExport
import ThreadModel
@testable import ThreadAgent

@MainActor
final class TestEditor: AgentEditor {
    let name: String
    var url: URL?
    let store: ProjectStore
    var playhead = Rational.zero
    var selection = Set<UUID>()
    var isPlaying = false
    var missing = Set<UUID>()
    var work: String?
    var exporting: Double?
    var lastExport: Result<URL, AgentError>?
    var busy: AgentError?
    var files: [UUID: URL] = [:]

    init(_ name: String, _ project: Project) {
        self.name = name
        store = ProjectStore(project: project)
    }

    var sequence: EditSequence { store.project.sequences[0] }

    func ready() async throws { if let busy { throw busy } }
    func undo(redo: Bool) -> String? {
        let undo = store.undoManager
        guard redo ? undo.canRedo : undo.canUndo else { return nil }
        let name = redo ? undo.redoActionName : undo.undoActionName
        redo ? undo.redo() : undo.undo()
        return name
    }
    func file(of asset: MediaAsset) -> ExportMedia? {
        missing.contains(asset.id) ? nil : ExportMedia(url: files[asset.id] ?? URL(fileURLWithPath: "/none"), kind: asset.kind, name: asset.name)
    }
    func importFiles(_ urls: [URL], done: @escaping @MainActor (AgentImport) -> Void) throws {}
    /// As the app does it, with a Twine project that is not there; nil never ends.
    var stitched: Result<URL, AgentError>? = .success(URL(fileURLWithPath: "/Graphics.twine"))
    func stitch(_ clip: Clip, done: @escaping @MainActor (Result<AgentStitch, AgentError>) -> Void) throws {
        switch stitched {
        case nil: work = "Stitching"
        case .failure(let error): done(.failure(error))
        case .success(let url):
            let graphics = asset(.twine, url.lastPathComponent), above = Clip(mediaID: graphics.id, start: clip.start, duration: clip.duration)
            let track = sequence.graphicsTrack(above: sequence.place(of: clip.id)!.track, from: clip.start, to: clip.end)
            store.perform([.addMedia([graphics]), .sequence(sequence.id, .place([PlacedClip(clip: above, kind: .video, track: track)]))], named: "Stitch")
            done(.success(AgentStitch(clip: above.id, package: url)))
        }
    }
    func export(_ settings: ExportSettings, to url: URL) throws { exporting = 0.5 }
}

@MainActor
final class TestHost: AgentHost {
    var open: [any AgentEditor] = []
    var showing: (any AgentEditor)?
    var exportFolder = FileManager.default.temporaryDirectory
    func projects() -> [AgentProject] { [] }
    func openProject(at url: URL) async throws -> any AgentEditor { throw AgentError("no") }
    func newProject(named name: String) async throws -> any AgentEditor { throw AgentError("no") }
}

func asset(_ kind: MediaKind, _ name: String, _ seconds: Int64? = 20, sound: Bool = true) -> MediaAsset {
    let info = kind == .audio ? MediaInfo(duration: seconds.map { Rational($0) }, audioChannels: 2)
        : MediaInfo(duration: kind == .image ? nil : seconds.map { Rational($0) }, pixelWidth: 1920, pixelHeight: 1080,
                    frameRate: kind == .image ? nil : .film, audioChannels: kind == .video && sound ? 2 : nil)
    return MediaAsset(kind: kind, name: name, storage: .copied(relativePath: name), originalPath: name,
                      fingerprint: MediaFingerprint(byteCount: 1, sampleHash: name), info: info)
}

/// One open project with a video, a sound and a picture in it, and its tools.
@MainActor
struct Bench {
    let host = TestHost()
    let editor: TestEditor
    let agent: ThreadAgent
    let video = asset(.video, "beach.mov"), sound = asset(.audio, "song.wav", 60), picture = asset(.image, "logo.png")

    init() {
        editor = TestEditor("Trip", Project(media: [video, sound, picture]))
        host.open = [editor]
        host.showing = editor
        agent = ThreadAgent(host: host, patience: .milliseconds(200))
    }

    func id(_ id: UUID) -> String { ShortIDs(editor.store.project).short(id).string! }

    @discardableResult
    func call(_ name: String, _ arguments: JSONValue = [:]) async throws -> JSONValue {
        let output = await agent.call(name, arguments)
        if output.isError { throw AgentError(output.json.string!) }
        return output.json
    }

    func refusal(_ name: String, _ arguments: JSONValue = [:]) async -> String? {
        let output = await agent.call(name, arguments)
        return output.isError ? output.json.string : nil
    }

    /// The video whole at the start, picture and sound: 20 seconds.
    func placed() async throws -> (video: Clip, audio: Clip) {
        try await call("add_clips", ["clips": [["media_id": .string(id(video.id))]]])
        return (editor.sequence.videoTracks[0].clips[0], editor.sequence.audioTracks[0].clips[0])
    }
}
