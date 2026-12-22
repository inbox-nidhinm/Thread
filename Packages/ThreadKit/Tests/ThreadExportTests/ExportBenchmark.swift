import Foundation
import Synchronization
import Testing
import ThreadModel
@testable import ThreadExport

/// Times a real project's export, a second of the sequence at a time, to
/// show where it slows down. Run by hand:
///
///     THREAD_BENCH_PROJECT=folder swift test -c release --filter ExportBenchmark
///
/// where the folder holds a project that keeps its own copies of its media.
/// THREAD_BENCH_MOVIE=path keeps the movie, as ProRes.
@Suite struct ExportBenchmark {
    static let env = ProcessInfo.processInfo.environment

    @Test(.enabled(if: env["THREAD_BENCH_PROJECT"] != nil)) func seconds() throws {
        let folder = URL(fileURLWithPath: Self.env["THREAD_BENCH_PROJECT"]!, isDirectory: true)
        let package = try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "thread" })
        struct Kept: Decodable { var project: Project }
        let project = try JSONDecoder().decode(Kept.self, from: Data(contentsOf: package.appending(path: "project.json"))).project
        let files = try #require(FileManager.default.enumerator(at: folder.appending(path: "Media"), includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }
        var media: [UUID: ExportMedia] = [:]
        for item in project.media {
            let file = try #require(files.first { $0.lastPathComponent == item.name }, "\(item.name) is not in the project")
            media[item.id] = ExportMedia(url: file, kind: item.kind, name: item.name)
        }
        let sequence = try #require(project.sequences.first)
        let keep = Self.env["THREAD_BENCH_MOVIE"].map { URL(fileURLWithPath: $0) }
        let out = keep ?? FileManager.default.temporaryDirectory.appending(path: "bench-\(UUID().uuidString).mp4")
        defer { if keep == nil { try? FileManager.default.removeItem(at: out) } }

        let length = sequence.duration.seconds
        let began = ContinuousClock.now
        let marks = Mutex<[Double]>([])
        try SequenceExporter.export(sequence, media: media,
                                    settings: ExportSettings(kind: keep == nil ? .h264 : .proRes, range: .zero..<sequence.duration, sound: false),
                                    to: out, job: ExportJob()) { value in
            let took = (ContinuousClock.now - began) / .seconds(1)
            marks.withLock { while Double($0.count + 1) <= value * length + 1e-6 { $0.append(took) } }
        }
        let total = (ContinuousClock.now - began) / .seconds(1)
        var before = 0.0
        for (i, mark) in marks.withLock({ $0 }).enumerated() {
            print(String(format: "BENCH second %2d: %.2f s", i + 1, mark - before))
            before = mark
        }
        print(String(format: "BENCH %.1f s of sequence in %.1f s", length, total))
    }
}
