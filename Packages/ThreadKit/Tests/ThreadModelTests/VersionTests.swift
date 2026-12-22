import Foundation
import Testing
@testable import ThreadModel

@Suite struct VersionTests {
    @Test func namesHoldEverything() throws {
        for kept in [true, false] {
            let version = ProjectVersion(date: Date(), isKept: kept)
            #expect(ProjectVersion(fileName: version.fileName) == version)
        }
        #expect(ProjectVersion(fileName: ".DS_Store") == nil)
        #expect(ProjectVersion(fileName: "12-what.json.lzfse") == nil)
    }

    @Test func packsAndUnpacks() throws {
        let data = try ProjectFormat.encode(Project())
        #expect(try ProjectVersion.unpack(ProjectVersion.pack(data)) == data)
        #expect(throws: ProjectFileError.unreadable) { try ProjectVersion.unpack(Data("no".utf8)) }
    }

    @Test func thinsOldOnesButNeverThoseAskedFor() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_798_027_200)
        func ago(_ hours: Double, kept: Bool = false) -> ProjectVersion { ProjectVersion(date: now - hours * 3600, isKept: kept) }
        let day = 24.0
        let noon = now.timeIntervalSince(calendar.startOfDay(for: now)) / 3600 - 12
        let today = [ago(1), ago(2), ago(3)]
        let third = [ago(3 * day + noon), ago(3 * day + noon + 1), ago(3 * day + noon + 2, kept: true)]
        let gone = ProjectVersion.thinned(today + third, now: now, calendar: calendar)
        #expect(gone == [third[1]])
        let months = (0..<70).map { ago(100 * day + Double($0) * day) }
        let left = months.count - ProjectVersion.thinned(months, now: now, calendar: calendar).count
        #expect((10...11).contains(left))
    }

    @Test func aVersionUsesFilesWhereTheyAreNow() {
        func asset(_ id: UUID, _ hash: String, _ path: String) -> MediaAsset {
            MediaAsset(id: id, kind: .video, name: "a", storage: .linked(LinkedFile(path: path)), originalPath: path,
                       fingerprint: MediaFingerprint(byteCount: 1, sampleHash: hash), info: MediaInfo())
        }
        let a = UUID(), b = UUID()
        let old = Project(media: [asset(a, "1", "/old/a"), asset(b, "2", "/old/b")])
        // One moved since, the other swapped for a different file.
        let now = Project(media: [asset(a, "1", "/new/a"), asset(b, "3", "/new/b")])
        #expect(now.bringing(old).media.map(\.originalPath) == ["/new/a", "/old/b"])
    }
}
