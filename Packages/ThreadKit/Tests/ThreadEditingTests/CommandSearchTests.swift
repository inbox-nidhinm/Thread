import Foundation
import Testing
@testable import ThreadEditing

@Suite struct CommandSearchTests {
    private func rank(_ query: String, _ titles: [String]) -> [String] {
        titles.compactMap { t in SearchMatch.score(query, in: t).map { (t, $0) } }
            .sorted { $0.1 > $1.1 }.map(\.0)
    }

    @Test func theWholeNameAndItsStartComeFirst() {
        #expect(rank("fade", ["Blur & Fade", "Fade Out", "Fade In", "Fade"]) == ["Fade", "Fade In", "Fade Out", "Blur & Fade"])
        #expect(rank("out", ["Fade Out", "Zoom Out", "Layout"]).prefix(2).sorted() == ["Fade Out", "Zoom Out"])
    }

    @Test func initialsWordsAndLettersInOrderMatch() {
        #expect(SearchMatch.score("bf", in: "Bring Forward") != nil)
        #expect(SearchMatch.score("forw bring", in: "Bring Forward") != nil)
        #expect(SearchMatch.score("brfw", in: "Bring Forward") != nil)
        #expect(SearchMatch.score("xyz", in: "Bring Forward") == nil)
        // One letter only matches a word's start, not anything containing it.
        #expect(SearchMatch.score("q", in: "Bring Forward") == nil)
        #expect(SearchMatch.score("BÉZIER", in: "bezier path") != nil)
    }

    @Test func keywordsMatchBelowTheName() throws {
        let byKeyword = try #require(SearchMatch.score("resolution", in: "Project Settings", keywords: ["resolution"]))
        let byName = try #require(SearchMatch.score("project settings", in: "Project Settings"))
        #expect(byKeyword < byName)
    }

    @Test func timesAndFrames() {
        #expect(TypedEntry.parse("2.5s") == [.time(2.5)])
        #expect(TypedEntry.parse("2.5 sec") == [.time(2.5)])
        #expect(TypedEntry.parse("1:05.5") == [.time(65.5)])
        #expect(TypedEntry.parse("1:02:08") == [.time(3728)])
        #expect(TypedEntry.parse("00:01:02:12") == [.timecode("00:01:02:12")])
        #expect(TypedEntry.parse("f120") == [.frame(120)])
        #expect(TypedEntry.parse("frame 12") == [.frame(12)])
        #expect(TypedEntry.parse("30f") == [.frame(30)])
        #expect(TypedEntry.parse("3") == [.time(3)])
        #expect(TypedEntry.parse("blade").isEmpty)
        #expect(TypedEntry.parse("1:75").isEmpty)
        #expect(TypedEntry.parse("1:75:00").isEmpty)
        #expect(TypedEntry.parse("1:").isEmpty)
        #expect(TypedEntry.parse("99999999999").isEmpty)
        #expect(TypedEntry.parse("inf").isEmpty)
    }

    @Test func valuesByTheirNamesAndShortNames() {
        #expect(TypedEntry.parse("opacity 50") == [.property(.opacity, 50)])
        #expect(TypedEntry.parse("op 50%") == [.property(.opacity, 50)])
        #expect(TypedEntry.parse("vol 80") == [.property(.volume, 80)])
        #expect(TypedEntry.parse("Speed:200%") == [.property(.speed, 200)])
        #expect(TypedEntry.parse("rot = 45°") == [.property(.rotation, 45)])
        #expect(TypedEntry.parse("x -20px") == [.property(.x, -20)])
        #expect(TypedEntry.parse("length 6s") == [.property(.duration, 6)])
        #expect(TypedEntry.parse("s 150") == [.property(.scale, 150)])
        // Unknown names, single letters that are no name, and huge numbers are nothing.
        #expect(TypedEntry.parse("q 5").isEmpty)
        #expect(TypedEntry.parse("blorp 5").isEmpty)
        #expect(TypedEntry.parse("x 1e99").isEmpty)
        #expect(TypedEntry.parse("x 99999999999").isEmpty)
    }
}
