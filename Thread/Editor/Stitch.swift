import AppKit
import ThreadAgent
import ThreadEditing
import ThreadExport
import ThreadMedia
import ThreadModel
import ThreadTwine

/// Stitch in Twine and Open in Twine (`docs/decisions/twine.md`).
extension EditorModel {
    /// The one picture clip selected, its sound aside.
    private var selectedPicture: (clip: Clip, asset: MediaAsset)? {
        let clips = sequence.clips(selection, .video)
        guard clips.count == 1, let asset = asset(clips[0].mediaID), !missing.contains(asset.id) else { return nil }
        return (clips[0], asset)
    }

    /// The clip Stitch in Twine acts on: footage or a picture.
    var stitchTarget: Clip? {
        guard version == nil, work == nil, let (clip, asset) = selectedPicture, asset.kind != .twine else { return nil }
        return clip
    }

    /// The project Open in Twine opens: the selected Twine clip's.
    var twineTarget: UUID? {
        guard let (_, asset) = selectedPicture, asset.kind == .twine else { return nil }
        return asset.id
    }

    /// Stitches the selected clip and opens what was made in Twine.
    func stitch() {
        guard let target = stitchTarget else { return }
        isPlaying = false
        notice = nil
        do {
            try stitch(target) { [weak self] made in
                switch made {
                case .failure(let error): self?.notice = error.message
                case .success(let made):
                    self?.selection = [made.clip]
                    self?.openTwine(made.package)
                }
            }
        } catch {
            notice = error.localizedDescription
        }
    }

    /// Makes a Twine project the size, rate and length of a clip, with the
    /// clip's footage in it as a guide, and puts it on the timeline above the
    /// clip, which stays as it is. AI apps' stitch comes here too.
    func stitch(_ target: Clip, done: @escaping @MainActor (Result<AgentStitch, AgentError>) -> Void) throws {
        if let work { throw AgentError("Thread is busy: \(work). Try again when that is done.") }
        guard let asset = asset(target.mediaID), let file = url(of: asset) else { throw AgentError("The clip's file cannot be found.") }
        guard let placement, let folder = placement.copiesFolder?.appending(path: MediaKind.twine.folderName, directoryHint: .isDirectory) else {
            throw AgentError(MediaPlacementError.noFolder.localizedDescription)
        }
        let name = (asset.name as NSString).deletingPathExtension + " Graphics"
        let format = sequence.format, sequenceID = sequence.id
        let isHeard = target.linkID.map { link in sequence.audioTracks.contains { $0.clips.contains { $0.linkID == link } } } ?? false
        work = "Stitching"
        Task {
            let made = await Task.detached(priority: .userInitiated) { () -> Result<(URL, MediaAsset), Error> in
                Result {
                    let package = Self.free(name, in: folder)
                    try GraphicsProject.make(for: target, of: asset, file: file, isHeard: isHeard, in: format, to: package)
                    let storage = placement.relativePath(of: package).map { MediaStorage.copied(relativePath: $0) } ?? MediaPlacement.link(package)
                    return (package, MediaAsset(kind: .twine, name: package.lastPathComponent, storage: storage, originalPath: package.path,
                                                fingerprint: try Fingerprint.of(package), info: try TwineProject(package).info))
                }
            }.value
            work = nil
            switch made {
            case .failure(let error):
                done(.failure(AgentError("The clip could not be stitched: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")))
            case .success((let package, let graphics)):
                // Where the clip is by now, if it is still there at all.
                guard version == nil, let clip = sequence.clip(target.id), let place = sequence.place(of: clip.id) else {
                    try? FileManager.default.trashItem(at: package, resultingItemURL: nil)
                    done(.failure(AgentError("The clip could not be stitched: it was removed, or an earlier version was opened.")))
                    return
                }
                let track = sequence.graphicsTrack(above: place.track, from: clip.start, to: clip.end)
                let above = Clip(mediaID: graphics.id, start: clip.start, duration: clip.duration)
                store.perform([.addMedia([graphics]), .sequence(sequenceID, .place([PlacedClip(clip: above, kind: .video, track: track)]))],
                              named: "Stitch")
                done(.success(AgentStitch(clip: above.id, package: package)))
            }
        }
    }

    func openInTwine(_ media: UUID) {
        guard let asset = asset(media), asset.kind == .twine, let package = url(of: asset) else { return }
        openTwine(package)
    }

    /// In the Twine that is running, or else the one the Mac knows.
    private func openTwine(_ package: URL) {
        let id = "com.nidhin.twine"
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { $0.activationPolicy == .regular }?.bundleURL
        guard let app = running ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            notice = "Twine is not on this Mac."
            return
        }
        NSWorkspace.shared.open([package], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            guard let words = error?.localizedDescription else { return }
            Task { @MainActor in self?.notice = "Twine could not open the graphics: \(words)" }
        }
    }

    /// `name`, or the first of `name 2`, `name 3` not taken in `folder`.
    nonisolated private static func free(_ name: String, in folder: URL) -> URL {
        var number = 1
        while true {
            let url = folder.appending(path: (number == 1 ? name : "\(name) \(number)") + "." + TwineProject.fileExtension, directoryHint: .isDirectory)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }
}
