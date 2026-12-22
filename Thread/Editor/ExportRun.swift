import AppKit
import Observation
import ThreadExport
import ThreadModel

/// An export under way in the background, and how the last one ended: what
/// the timeline's bar shows while the person keeps editing.
@MainActor
@Observable
final class ExportRun {
    enum State: Equatable {
        case running(Double)
        case done(URL)
        case failed(String)
    }

    private(set) var state: State?
    @ObservationIgnored private var job: ExportJob?
    @ObservationIgnored private var clearing: Task<Void, Never>?

    var isRunning: Bool { if case .running = state { true } else { false } }

    /// Writes `sequence` as `settings` say to `url`. The project as it is now
    /// is exported: later edits do not reach this export.
    func start(_ sequence: EditSequence, media: [UUID: ExportMedia], settings: ExportSettings, to url: URL) {
        guard !isRunning else { return }
        clearing?.cancel()
        let job = ExportJob()
        self.job = job
        state = .running(0)
        let shown = Shown()
        Task.detached(priority: .userInitiated) { [self] in
            let result: State
            do {
                try SequenceExporter.export(sequence, media: media, settings: settings, to: url, job: job) { fraction in
                    // A hundred steps at most reach the screen.
                    guard shown.step(Int(fraction * 100)) else { return }
                    Task { @MainActor in
                        if self.isRunning { self.state = .running(fraction) }
                    }
                }
                result = .done(url)
            } catch ExportError.cancelled {
                await MainActor.run { self.state = nil }
                return
            } catch {
                result = .failed(error.localizedDescription)
            }
            await MainActor.run { self.finished(result) }
        }
    }

    func cancel() {
        job?.cancel()
    }

    func dismiss() {
        clearing?.cancel()
        state = nil
    }

    func showInFinder() {
        if case .done(let url) = state { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    private func finished(_ result: State) {
        state = result
        job = nil
        // Exported stays 5 seconds; a failure stays until dismissed.
        if case .failed = result { return }
        clearing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.state = nil
        }
    }
}

/// The last whole percent sent, so progress is not sent every frame.
nonisolated private final class Shown: @unchecked Sendable {
    private var last = -1
    private let lock = NSLock()

    func step(_ percent: Int) -> Bool {
        lock.withLock {
            guard percent != last else { return false }
            last = percent
            return true
        }
    }
}
