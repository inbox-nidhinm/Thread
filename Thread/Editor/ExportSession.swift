import AppKit
import Observation
import ThreadAgent
import ThreadExport
import ThreadModel
import UniformTypeIdentifiers

/// One project's exports, as Twine's: the settings the export panel edits,
/// and the export in flight, if any. Frames are drawn on a background thread
/// from a copy of the sequence taken when the export starts, so editing
/// carries on while it runs and cannot change what is being written.
@MainActor
@Observable
final class ExportSession {
    /// Format, size and sound are saved whenever they change, so the next
    /// export starts from the last one's choices.
    var kind: ExportSettings.Kind = ExportSession.saved("ExportKind").flatMap(ExportSettings.Kind.init(rawValue:)) ?? .h264 {
        didSet { UserDefaults.standard.set(kind.rawValue, forKey: "ExportKind") }
    }
    var size: ExportSettings.Size = ExportSession.saved("ExportSize").flatMap(ExportSettings.Size.init(rawValue:)) ?? .full {
        didSet { UserDefaults.standard.set(size.rawValue, forKey: "ExportSize") }
    }
    var sound: Bool = UserDefaults.standard.object(forKey: "ExportSound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(sound, forKey: "ExportSound") }
    }

    /// The part of the sequence written; nil is all of it. Kept for this
    /// project only, as it belongs to this sequence.
    var range: Range<Rational>?

    /// `range` held inside a sequence `end` long: one reaching past the end
    /// stops at it, and one starting at or past it is dropped.
    static func fitted(_ range: Range<Rational>?, to end: Rational) -> Range<Rational>? {
        guard let range, range.lowerBound < end else { return nil }
        return max(range.lowerBound, .zero)..<min(range.upperBound, end)
    }

    /// From 0 to 1 while an export runs, nil otherwise.
    private(set) var progress: Double?
    /// The file just written, offered for a few seconds to show in Finder.
    private(set) var finished: URL?
    /// The last file the export panel wrote, kept while the panel is up for
    /// Export Again and Show in Finder.
    private(set) var completed: URL?
    /// The progress the last export reached, kept after it ends so the
    /// panel's counter leaves showing where it got to.
    private(set) var lastProgress: Double = 0
    /// How the last one ended, which an AI app asks: nil when it was stopped
    /// or there was none.
    @ObservationIgnored private(set) var last: Result<URL, AgentError>?

    var isExporting: Bool { progress != nil }

    @ObservationIgnored private var job: ExportJob?
    @ObservationIgnored private var finishedToken = 0

    func settings(end: Rational) -> ExportSettings {
        ExportSettings(kind: kind, size: size, range: Self.fitted(range, to: end) ?? .zero..<end, sound: sound)
    }

    /// Asks where to save, then exports `sequence`. A file the stretch needs
    /// that cannot be found stops it first, with the names.
    func begin(_ sequence: EditSequence, name: String, media: [UUID: ExportMedia], missing: [String], window: NSWindow?) {
        guard !isExporting, sequence.duration > .zero else { return }
        guard missing.isEmpty else {
            let names = missing.prefix(3).joined(separator: ", ") + (missing.count > 3 ? " and \(missing.count - 3) more" : "")
            Dialog.ask("Some files cannot be found", "\(names) cannot be found, so the export cannot include them.",
                       [.init(title: "OK", kind: .primary, isDefault: true, isCancel: true) {}])
            return
        }
        let settings = settings(end: sequence.duration)
        // Straight into the folder Settings names, under a free name, when it
        // is still there.
        if let folder = AppSettings.shared.exportFolder,
           (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            return run(sequence, media: media, settings: settings, to: Self.free(name, settings.kind.fileExtension, in: folder))
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [kind == .proRes ? .quickTimeMovie : .mpeg4Movie]
        panel.nameFieldStringValue = "\(name).\(kind.fileExtension)"
        panel.canCreateDirectories = true
        let start: (NSApplication.ModalResponse) -> Void = { [weak self, weak panel] response in
            guard response == .OK, var url = panel?.url else { return }
            // The file always ends in its type, whatever was typed.
            if url.pathExtension.lowercased() != settings.kind.fileExtension { url.appendPathExtension(settings.kind.fileExtension) }
            self?.run(sequence, media: media, settings: settings, to: url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: start) } else { start(panel.runModal()) }
    }

    /// `name` in `folder`, numbered (Name 2, Name 3) past any already there.
    static func free(_ name: String, _ type: String, in folder: URL) -> URL {
        var n = 1
        while true {
            let url = folder.appendingPathComponent(n == 1 ? name : "\(name) \(n)").appendingPathExtension(type)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }

    func cancel() { job?.cancel() }

    func dismissFinished() { finished = nil }

    /// The panel closing forgets its last file.
    func forgetCompleted() {
        completed = nil
        finished = nil
    }

    /// Exports straight to `url`, with no questions asked.
    func run(_ sequence: EditSequence, media: [UUID: ExportMedia], settings: ExportSettings, to url: URL) {
        let job = ExportJob()
        self.job = job
        finished = nil
        completed = nil
        progress = 0
        last = nil
        let shown = Shown()
        Task.detached(priority: .userInitiated) { [self] in
            let result = Result {
                try SequenceExporter.export(sequence, media: media, settings: settings, to: url, job: job) { value in
                    // Progress crosses to the main thread at most a hundred times.
                    guard shown.step(Int(value * 100)) else { return }
                    Task { @MainActor in
                        if self.job === job { self.progress = value }
                    }
                }
            }
            await MainActor.run { self.end(job, result: result, url: url) }
        }
    }

    private func end(_ ended: ExportJob, result: Result<Void, Error>, url: URL) {
        guard job === ended else { return }
        job = nil
        lastProgress = progress ?? 0
        progress = nil
        switch result {
        case .success:
            lastProgress = 1
            completed = url
            last = .success(url)
            if AppSettings.shared.revealsExports { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            ExportNotice.finished(url)
            finished = url
            finishedToken += 1
            let token = finishedToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                if self?.finishedToken == token { self?.finished = nil }
            }
        case .failure(ExportError.cancelled):
            break
        case .failure(let error):
            last = .failure(AgentError(error.localizedDescription))
            ExportNotice.failed(url)
            Dialog.ask("The export failed", error.localizedDescription,
                       [.init(title: "OK", kind: .primary, isDefault: true, isCancel: true) {}])
        }
    }

    private static func saved(_ key: String) -> String? { UserDefaults.standard.string(forKey: key) }
}

/// The last whole percent sent, so progress is not sent every frame.
nonisolated private final class Shown: @unchecked Sendable {
    private var last = -1
    private let lock = NSLock()

    func step(_ percent: Int) -> Bool {
        lock.withLock {
            guard percent > last else { return false }
            last = percent
            return true
        }
    }
}
