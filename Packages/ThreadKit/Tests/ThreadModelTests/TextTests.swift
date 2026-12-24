import Foundation
import Testing
@testable import ThreadModel

/// Text clips in the project: kept in the file, cut, trimmed and placed.
@Suite struct TextTests {
    static func text(_ words: String = "Hello", _ start: Int64 = 0, _ length: Int64 = 5) -> Clip {
        Clip(text: ClipText(words: words, fontSize: 72), start: Rational(start), duration: Rational(length))
    }

    static func sequence(_ tracks: [[Clip]]) -> EditSequence {
        EditSequence(name: "S", format: SequenceFormat(width: 1920, height: 1080),
                     videoTracks: tracks.enumerated().map { Track(name: "V\($0 + 1)", clips: $1) })
    }

    @Test func aTextIsKeptInTheFileWhichOlderThreadsRefuse() throws {
        var clip = Self.text("Two\nlines")
        clip.text?.alignment = .right
        clip.text?.colour = "#FF000080"
        let project = Project(sequences: [Self.sequence([[], [clip]])])
        let data = try ProjectFormat.encode(project)
        #expect(try ProjectFormat.decode(data) == project)
        #expect(ProjectFormat.version(of: project) == 4)
        #expect(ProjectFormat.version(of: Project(sequences: [Self.sequence([[], []])])) == 1)
    }

    @Test func aCutLeavesTheSameTextOnBothSides() {
        var s = Self.sequence([[], [Self.text()]])
        s.split([s.videoTracks[1].clips[0].id], at: Rational(2))
        let clips = s.videoTracks[1].clips
        #expect(clips.map(\.text?.words) == ["Hello", "Hello"])
        #expect(clips.map(\.duration) == [Rational(2), Rational(3)])
        #expect(clips.map(\.sourceStart) == [.zero, .zero])
    }

    @Test func aTextTrimsEitherWayWithoutEnd() {
        var s = Self.sequence([[], [Self.text("Hello", 10)]])
        let id = s.videoTracks[1].clips[0].id
        s.trim(id, .start, by: Rational(-8), least: Rational(1, 24), alone: false) { _ in nil }
        s.trim(id, .end, by: Rational(100), least: Rational(1, 24), alone: false) { _ in nil }
        #expect(s.clip(id).map { [$0.start, $0.end] } == [Rational(2), Rational(115)])
    }

    @Test func aTextHasNoSpeed() {
        var s = Self.sequence([[], [Self.text()]])
        let id = s.videoTracks[1].clips[0].id, before = s
        s.setSpeed([id], Rational(2), rate: s.format.frameRate)
        s.setReversed([id], true)
        #expect(s == before)
    }

    @Test func aNewTextGoesOverWhatIsThere() {
        let clip = Clip(mediaID: UUID(), start: .zero, duration: Rational(10))
        #expect(Self.sequence([[]]).textTrack(from: .zero, to: Rational(5)) == 1)
        #expect(Self.sequence([[clip], []]).textTrack(from: .zero, to: Rational(5)) == 1)
        #expect(Self.sequence([[clip], [Self.text()]]).textTrack(from: .zero, to: Rational(5)) == 2)
        #expect(Self.sequence([[clip], [Self.text()]]).textTrack(from: Rational(5), to: Rational(9)) == 1)
    }

    @Test func theNameIsTheFirstLineWithWords() {
        #expect(ClipText(words: "\n  Hello there \nmore", fontSize: 10).name == "Hello there")
        #expect(ClipText(words: " \n", fontSize: 10).name == "Text")
    }

    @Test func aLongerLineHoldsTheSideItReadsFrom() {
        var from = ClipTransform(x: 100, y: 50)
        from.scale = 2
        var turned = ClipTransform()
        turned.rotation = 90
        func held(_ side: ClipText.Alignment, _ from: ClipTransform) -> [Double] {
            let t = from.holding(side, from: (100, 40), to: (160, 80))
            return [t.x.rounded(), t.y.rounded()]
        }
        #expect(held(.left, from) == [160, 90])
        #expect(held(.center, from) == [100, 90])
        #expect(held(.right, from) == [40, 90])
        // Turned a quarter, across is down and down is to the left.
        #expect(held(.left, turned) == [-20, 30])
    }

    @Test func theFirstVideosFormatKeepsTextAsLargeToTheEye() {
        var s = Self.sequence([[], [Self.text()]])
        s.videoTracks[1].clips[0].transform.x = 100
        s.refitTexts(to: SequenceFormat(width: 3840, height: 2160))
        #expect(s.videoTracks[1].clips[0].text?.fontSize == 144)
        #expect(s.videoTracks[1].clips[0].transform.x == 200)
        #expect(s.awaitsFootage)
    }

    @Test func coloursReadWithAndWithoutOpacity() {
        #expect(ClipText(words: "", fontSize: 1, colour: "#FF0000").rgba == (1, 0, 0, 1))
        #expect(ClipText(words: "", fontSize: 1, colour: "#0000FF00").rgba == (0, 0, 1, 0))
        #expect(ClipText(words: "", fontSize: 1, colour: "pink").rgba == (1, 1, 1, 1))
    }
}
