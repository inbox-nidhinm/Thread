import Foundation
import Testing
import ThreadModel
@testable import ThreadMedia

@Suite struct FinderTests {
    /// Two pictures and a sound in `Day 1` and `Day 1/Sound`, imported,
    /// then copied elsewhere and the first copies deleted, so that no
    /// bookmark can find them.
    private func moved() async throws -> (media: [MediaAsset], old: URL, new: URL, placement: MediaPlacement) {
        let root = try Samples.folder(), project = try Samples.folder(), files = FileManager.default
        let old = root.appending(path: "Old/Day 1"), new = root.appending(path: "New/Day 1")
        try files.createDirectory(at: old.appending(path: "Sound"), withIntermediateDirectories: true)
        try files.createDirectory(at: root.appending(path: "New"), withIntermediateDirectories: true)
        try Samples.picture(at: old.appending(path: "Sky.png"), width: 64)
        try Samples.picture(at: old.appending(path: "Sea.png"), width: 80)
        try Samples.sound(at: old.appending(path: "Sound/Waves.wav"))
        let placement = MediaPlacement(projectFile: project.appending(path: "Trip.thread"))
        let result = await MediaImporter.prepare([old], existing: [], mode: .leaveInPlace, placement: placement)
        try files.copyItem(at: old, to: new)
        try files.removeItem(at: old)
        #expect(result.added.count == 3)
        #expect(result.added.allSatisfy { placement.url(for: $0.storage) == nil })
        return (result.added, old, new, placement)
    }

    @Test func findsFilesInAFolderEvenRenamed() async throws {
        let (media, _, new, placement) = try await moved()
        try FileManager.default.moveItem(at: new.appending(path: "Sky.png"), to: new.appending(path: "Clouds.png"))
        // Another file under the old name is not taken for it.
        try Samples.picture(at: new.appending(path: "Sky.png"), width: 96)
        let found = MediaFinder.find(media, in: new.deletingLastPathComponent(), mode: .leaveInPlace, placement: placement)
        #expect(Set(found.updated.map(\.id)) == Set(media.map(\.id)))
        let sky = try #require(found.updated.first { $0.name == "Sky.png" })
        #expect(placement.url(for: sky.storage)?.lastPathComponent == "Clouds.png")
    }

    @Test func oneFileLeadsToTheRest() async throws {
        let (media, _, new, placement) = try await moved()
        let sky = try #require(media.first { $0.name == "Sky.png" })
        let found = MediaFinder.findMoved(with: sky, to: new.appending(path: "Sky.png"), missing: media, mode: .leaveInPlace, placement: placement)
        #expect(Set(found.updated.map(\.name)) == ["Sea.png", "Waves.wav"])
        #expect(found.updated.allSatisfy { placement.url(for: $0.storage) != nil })
    }

    @Test func anotherFileBringsItsOwnFacts() async throws {
        let (media, _, new, placement) = try await moved()
        let sky = try #require(media.first { $0.name == "Sky.png" })
        let other = try await MediaFinder.replace(sky, with: new.appending(path: "Sea.png"), mode: .leaveInPlace, placement: placement)
        #expect(other.id == sky.id)
        #expect(other.name == "Sea.png")
        #expect(other.info.pixelWidth == 80)
        await #expect(throws: MediaFinderError.self) {
            _ = try await MediaFinder.replace(sky, with: new.appending(path: "Sound/Waves.wav"), mode: .leaveInPlace, placement: placement)
        }
    }

    @Test func foundFilesAreCopiedInWhenTheProjectCopies() async throws {
        let (media, _, new, placement) = try await moved()
        let found = MediaFinder.find(media, in: new, mode: .copyIntoProject, placement: placement)
        #expect(Set(found.updated.map(\.storage)) == [.copied(relativePath: "Media/Images/Sky.png"),
            .copied(relativePath: "Media/Images/Sea.png"), .copied(relativePath: "Media/Audio/Waves.wav")])
    }
}
