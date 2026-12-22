import CoreGraphics
import Foundation
import Testing
import ThreadModel
@testable import ThreadMedia

/// Where a project keeps its copied media, proxies and cache.
@Suite struct PlacesTests {
    @Test func copiesGoToAChosenFolderAndBack() async throws {
        let source = try Samples.folder(), project = try Samples.folder(), chosen = try Samples.folder()
        try Samples.picture(at: source.appending(path: "Sky.png"))
        try Samples.sound(at: source.appending(path: "Waves.wav"))
        let file = project.appending(path: "Trip.thread")
        let own = MediaPlacement(projectFile: file)
        let away = MediaPlacement(projectFile: file, copies: ProjectFolders.choose(chosen))

        let first = await MediaImporter.prepare([source], existing: [], mode: .copyIntoProject, placement: own).added
        let moved = await MediaImporter.collect(first, placement: away)
        #expect(moved.failed.isEmpty)
        #expect(moved.updated.count == 2)
        for asset in moved.updated {
            #expect(!asset.storage.isCopied)
            #expect(away.isCollected(asset.storage))
            let url = try #require(away.url(for: asset.storage))
            #expect(try Fingerprint.of(url) == asset.fingerprint)
        }
        #expect(FileManager.default.fileExists(atPath: chosen.appending(path: "Images/Sky.png").path))
        #expect(FileManager.default.fileExists(atPath: chosen.appending(path: "Audio/Waves.wav").path))
        // The first copies stay, for undo.
        #expect(first.allSatisfy { own.url(for: $0.storage) != nil })
        // Nothing to do a second time, and back again uses what is there.
        #expect(await MediaImporter.collect(moved.updated, placement: away).updated.isEmpty)
        let back = await MediaImporter.collect(moved.updated, placement: own).updated
        #expect(Set(back.map(\.storage)) == Set(first.map(\.storage)))
    }

    @Test func aFileOfTheProjectsOwnStaysPut() async throws {
        let project = try Samples.folder(), chosen = try Samples.folder()
        let inside = project.appending(path: "Footage/Sky.png")
        try FileManager.default.createDirectory(at: inside.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Samples.picture(at: inside)
        let away = MediaPlacement(projectFolder: project, copies: ProjectFolders.choose(chosen))
        let added = await MediaImporter.prepare([inside], existing: [], mode: .copyIntoProject, placement: away).added
        #expect(added.first?.storage == .copied(relativePath: "Footage/Sky.png"))
    }

    @Test func aChosenFolderThatIsGoneIsSaid() async throws {
        let source = try Samples.folder(), project = try Samples.folder()
        try Samples.picture(at: source.appending(path: "Sky.png"))
        let gone = FileLocation.folder(LinkedFile(path: "/Volumes/No such disk/Media"))
        let placement = MediaPlacement(projectFolder: project, copies: gone)
        let result = await MediaImporter.prepare([source], existing: [], mode: .copyIntoProject, placement: placement)
        #expect(result.added.isEmpty)
        #expect(result.failed.count == 1)
        #expect(ProjectFolders.folder(gone, "Proxies", project: project, standard: project) == nil)
    }

    @Test func foldersAreNeverMadeWhereAProjectWas() throws {
        let root = try Samples.folder()
        let project = root.appending(path: "Trip")
        #expect(throws: (any Error).self) { try ProjectFolders.make(project.appending(path: "Cache")) }
        PreviewStore.keep([0.5], as: "a.wave", in: project.appending(path: "Cache"))
        #expect(!FileManager.default.fileExists(atPath: project.path))
    }

    @Test func aChosenFolderIsFoundAfterItMoves() throws {
        let root = try Samples.folder()
        let before = root.appending(path: "Before"), after = root.appending(path: "After")
        try FileManager.default.createDirectory(at: before, withIntermediateDirectories: false)
        let location = ProjectFolders.choose(before)
        try FileManager.default.moveItem(at: before, to: after)
        let found = try #require(ProjectFolders.folder(location, "Cache", project: nil, standard: root))
        #expect(found.lastPathComponent == "Thread Cache")
        #expect(found.deletingLastPathComponent().resolvingSymlinksInPath().path == after.resolvingSymlinksInPath().path)
    }

    @Test func aProxyIsBroughtWhole() throws {
        let a = try Samples.folder(), b = try Samples.folder()
        let old = a.appending(path: "p.mov"), new = b.appending(path: "Proxies/p.mov")
        try Data("proxy".utf8).write(to: old)
        try ProjectFolders.bring(old, to: new, keeping: true)
        #expect(FileManager.default.fileExists(atPath: old.path))
        try FileManager.default.removeItem(at: new)
        try ProjectFolders.bring(old, to: new, keeping: false)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: new.deletingLastPathComponent().path) == ["p.mov"])
    }

    @Test func proxySizes() {
        let print = MediaFingerprint(byteCount: 5, sampleHash: String(repeating: "ab", count: 32))
        let names = Set(ProxySize.allCases.map { Proxy.fileName(for: print, size: $0) })
        #expect(names.count == 3)
        // Those made before there was a choice still count.
        #expect(Proxy.fileName(for: print, size: .p720) == "\(String(repeating: "ab", count: 16))-5-v1.mov")
        let uhd = CGSize(width: 3840, height: 2160)
        #expect(Proxy.size(of: uhd, .p540) == (960, 540))
        #expect(Proxy.size(of: uhd, .p1080) == (1920, 1080))
    }

    @Test func previewsAreKept() throws {
        let folder = try Samples.folder()
        let file = folder.appending(path: "Sky.png")
        try Samples.picture(at: file)
        let key = try #require(PreviewStore.key(for: file))
        let cache = folder.appending(path: "Cache")
        PreviewStore.keep([0, 0.5, 1], as: PreviewStore.waveName(key), in: cache)
        let wave = try #require(PreviewStore.wave(PreviewStore.waveName(key), in: cache))
        #expect(wave.count == 3 && wave[0] == 0 && wave[2] == 1 && abs(wave[1] - 0.5) < 0.01)

        let context = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let name = PreviewStore.pictureName(key, second: 3)
        PreviewStore.keep(try #require(context.makeImage()), as: name, in: cache)
        let read = try #require(PreviewStore.picture(name, in: cache))
        #expect(read.width == 320 && read.height == 180)
        #expect(![.none, .noneSkipFirst, .noneSkipLast].contains(read.alphaInfo))

        // It moves with the file, and a changed file gets its own.
        let moved = folder.appending(path: "Elsewhere/Sky.png")
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: false)
        try FileManager.default.moveItem(at: file, to: moved)
        #expect(PreviewStore.key(for: moved) == key)
        try Samples.picture(at: moved, width: 80)
        #expect(PreviewStore.key(for: moved) != key)

        let other = folder.appending(path: "Other")
        PreviewStore.carry([name], from: cache, to: other)
        #expect(PreviewStore.picture(name, in: other) != nil)
    }
}
