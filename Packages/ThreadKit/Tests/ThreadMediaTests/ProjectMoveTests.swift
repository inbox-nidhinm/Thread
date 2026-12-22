import Foundation
import Testing
import ThreadModel
@testable import ThreadMedia

@Suite struct ProjectMoveTests {
    @Test func stagesTheWholeFolderAndLeavesTheOriginal() throws {
        let files = FileManager.default
        let old = try Samples.folder().appending(path: "Trip"), other = try Samples.folder()
        try files.createDirectory(at: old.appending(path: "Media/Images"), withIntermediateDirectories: true)
        try Samples.picture(at: old.appending(path: "Media/Images/Sky.png"), width: 64)
        // One left by a quit halfway is replaced.
        try files.createDirectory(at: other.appending(path: ".Trip.moving/Left"), withIntermediateDirectories: true)
        let copy = try ProjectMove.stage(old, in: other)
        #expect(copy.lastPathComponent == ".Trip.moving")
        #expect(ProjectMove.size(of: copy) == ProjectMove.size(of: old))
        #expect(ProjectMove.size(of: old) > 0)
        #expect(!files.fileExists(atPath: copy.appending(path: "Left").path))
    }

    @Test func aFailedCopyLeavesNothing() throws {
        let other = try Samples.folder()
        #expect(throws: (any Error).self) { try ProjectMove.stage(other.appending(path: "Gone"), in: other) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty)
    }

    @Test func linkedFilesInsideTheFolderFollow() async throws {
        let files = FileManager.default
        let old = try Samples.folder().appending(path: "Trip"), new = try Samples.folder().appending(path: "Trip")
        try files.createDirectory(at: old.appending(path: "Footage"), withIntermediateDirectories: true)
        let outside = try Samples.folder().appending(path: "Sea.png")
        try Samples.picture(at: old.appending(path: "Footage/Sky.png"), width: 64)
        try Samples.picture(at: outside, width: 80)
        let media = await MediaImporter.prepare([old.appending(path: "Footage/Sky.png"), outside], existing: [], mode: .leaveInPlace,
                                                placement: MediaPlacement(projectFolder: try Samples.folder())).added
        try files.copyItem(at: old, to: new)
        let moved = ProjectMove.relinked(media, from: old, to: new)
        #expect(moved.map(\.name) == ["Sky.png"])
        #expect(moved.first.flatMap { MediaPlacement(projectFolder: new).url(for: $0.storage) }?.resolvingSymlinksInPath().path
                == new.appending(path: "Footage/Sky.png").resolvingSymlinksInPath().path)
    }
}
