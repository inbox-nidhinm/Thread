import Foundation
import Testing
@testable import ThreadModel

@Suite struct RationalTests {
    @Test func keepsLowestTerms() {
        let r = Rational(2002, 48000)
        #expect(r.numerator == 1001)
        #expect(r.denominator == 24000)
        #expect(Rational(3, -6) == Rational(-1, 2))
    }

    @Test func addsFramesExactly() {
        // A thousand frames at 23.976 is exactly 1001000/24000 seconds.
        let frame = FrameRate.film.frameDuration
        var t = Rational.zero
        for _ in 0..<1000 { t = t + frame }
        #expect(t == Rational(1_001_000, 24000))
        #expect(t.seconds > 41.70 && t.seconds < 41.71)
    }

    @Test func orders() {
        #expect(Rational(1, 3) < Rational(1, 2))
        #expect(!(Rational(2, 4) < Rational(1, 2)))
    }

    @Test func namesRates() {
        #expect(FrameRate.film.description == "23.976")
        #expect(FrameRate.ntsc30.description == "29.97")
        #expect(FrameRate.fps25.description == "25")
    }
}

@Suite struct FileFormatTests {
    func sample() -> Project {
        let asset = MediaAsset(
            kind: .video, name: "Beach.mov",
            storage: .copied(relativePath: "Media/Video/Beach.mov"),
            originalPath: "/Volumes/Card/Beach.mov",
            fingerprint: MediaFingerprint(byteCount: 1234, sampleHash: "abc"),
            info: MediaInfo(duration: Rational(1001, 24), pixelWidth: 3840, pixelHeight: 2160, frameRate: .film, codec: "hvc1",
                            colour: ColourInfo(primaries: "ITU_R_2020", transfer: "ITU_R_2100_HLG", matrix: "ITU_R_2020", bitDepth: 10),
                            audioChannels: 2, sampleRate: 48000))
        var project = Project(settings: ProjectSettings(mediaFiles: .copyIntoProject), media: [asset])
        project.sequences[0].videoTracks[0].clips = [Clip(mediaID: asset.id, start: .zero, sourceStart: Rational(1, 2), duration: Rational(5))]
        return project
    }

    @Test func roundTrips() throws {
        let project = sample()
        let data = try ProjectFormat.encode(project)
        #expect(try ProjectFormat.decode(data) == project)
    }

    @Test func sameProjectSameBytes() throws {
        let project = sample()
        #expect(try ProjectFormat.encode(project) == ProjectFormat.encode(project))
    }

    @Test func writesTimesAsFractions() throws {
        let text = String(decoding: try ProjectFormat.encode(sample()), as: UTF8.self)
        #expect(text.contains("\"duration\":\"1001/24\""))
        #expect(text.contains("\"formatVersion\":1"))
    }

    @Test func refusesNewerFiles() {
        let data = Data(#"{"formatVersion":99,"project":{}}"#.utf8)
        #expect(throws: ProjectFileError.newerVersion(99)) { try ProjectFormat.decode(data) }
    }

    @Test func refusesNonsense() {
        #expect(throws: ProjectFileError.unreadable) { try ProjectFormat.decode(Data("hello".utf8)) }
        #expect(throws: ProjectFileError.unreadable) { try ProjectFormat.decode(Data(#"{"formatVersion":1,"project":{"media":"x"}}"#.utf8)) }
    }

    @Test func readsHDR() {
        #expect(ColourInfo(transfer: "ITU_R_2100_HLG").dynamicRange == .hlg)
        #expect(ColourInfo(transfer: "SMPTE_ST_2084_PQ").dynamicRange == .pq)
        #expect(ColourInfo(transfer: "ITU_R_709_2").dynamicRange == .sdr)
        #expect(ColourInfo().dynamicRange == .sdr)
    }
}

@Suite struct TimecodeTests {
    @Test func aClickMeansThePartItLandsIn() {
        let parts = (0...9).map { place in
            (("01:32:00" as NSString).substring(with: Timecode.part(of: "01:32:00", at: place)), place)
        }
        #expect(parts.map(\.0) == ["01", "01", "01", "32", "32", "32", "00", "00", "00", "00"])
        #expect(Timecode.part(of: "1::2", at: 2) == NSRange(location: 3, length: 1))
        #expect(Timecode.part(of: "", at: 3) == NSRange(location: 0, length: 0))
        #expect(Timecode.part(of: "Mixed", at: 2) == NSRange(location: 0, length: 5))
    }

    @Test func typed() {
        #expect(Timecode.time("00:00:01:12", rate: .fps25) == Rational(1) + Rational(12, 25))
        #expect(Timecode.time("1:12", rate: .fps25) == Rational(1) + Rational(12, 25))
        #expect(Timecode.time("112", rate: .fps25) == Rational(1) + Rational(12, 25))
        #expect(Timecode.time("200", rate: .fps25) == Rational(2))
        #expect(Timecode.time("12", rate: .fps25) == Rational(12, 25))
        #expect(Timecode.time("1:00:00:00", rate: .fps25) == Rational(3600))
        #expect(Timecode.time("abc", rate: .fps25) == nil)
        #expect(Timecode.time("", rate: .fps25) == nil)
    }

    @Test func countsFrames() {
        #expect(Timecode.string(.zero, rate: .fps25) == "00:00:00:00")
        #expect(Timecode.string(Rational(62) + Rational(12, 25), rate: .fps25) == "00:01:02:12")
        #expect(Timecode.string(Rational(3600), rate: .fps25) == "01:00:00:00")
        #expect(Timecode.string(Rational(62) + Rational(12, 25), rate: .fps25, hours: false) == "01:02:12")
        #expect(Timecode.string(Rational(3600), rate: .fps25, hours: false) == "01:00:00:00")
        // 24 frames at 23.976 is one second of timecode.
        #expect(Timecode.string(Rational(24 * 1001, 24000), rate: .film) == "00:00:01:00")
        #expect(Timecode.string(Rational(23 * 1001, 24000), rate: .film) == "00:00:00:23")
    }

    @Test func clock() {
        #expect(Timecode.clock(Rational(625, 10)) == "1:02.5")
        #expect(Timecode.clock(Rational(3725)) == "1:02:05.0")
    }

    @Test func brief() {
        #expect(Timecode.brief(0) == "0s")
        #expect(Timecode.brief(1.96) == "1s")
        #expect(Timecode.brief(59.99) == "59s")
        #expect(Timecode.brief(65) == "1:05")
        #expect(Timecode.brief(3600) == "1:00:00")
        #expect(Timecode.brief(3728.5) == "1:02:08")
        // 24 frames of 1/24, added up, fall just short of a second.
        #expect(Timecode.brief((0..<24).reduce(0) { sum, _ in sum + 1.0 / 24 }) == "1s")
    }
}
