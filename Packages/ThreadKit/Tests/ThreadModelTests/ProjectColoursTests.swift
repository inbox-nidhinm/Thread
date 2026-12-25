import Foundation
import Testing
@testable import ThreadModel

/// The colours the picker offers: the project's own, most used first.
@Suite struct ProjectColoursTests {
    static func project(_ clips: [Clip]) -> Project {
        Project(sequences: [TextTests.sequence([[], clips])])
    }

    static func text(_ colour: String, _ start: Int64) -> Clip {
        var clip = TextTests.text("Hello", start, 1)
        clip.text?.colour = colour
        return clip
    }

    @Test func theMostUsedComeFirstAndEachOnce() {
        let clips = ["#00FF00", "#ff0000", "#FF0000FF", "#0000FF80", "#0000FF"].enumerated().map { Self.text($1, Int64($0)) }
        #expect(Self.project(clips).colours() == ["#FF0000", "#00FF00", "#0000FF80", "#0000FF"])
    }

    @Test func aDipsColourCountsAndOtherTransitionsDoNot() {
        var clip = Self.text("#FFFFFF", 0)
        clip.transitionIn = Transition(kind: .dipToColour, colour: "#123456")
        clip.transitionOut = Transition(kind: .wipe, colour: "#654321")
        #expect(Self.project([clip]).colours() == ["#FFFFFF", "#123456"])
    }

    @Test func atMostAsManyAsAskedFor() {
        let clips = (0..<20).map { Self.text(String(format: "#0000%02X", $0), Int64($0)) }
        #expect(Self.project(clips).colours().count == 16)
        #expect(Self.project([]).colours().isEmpty)
    }
}
