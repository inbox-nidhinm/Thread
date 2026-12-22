import Foundation
import Testing
import ThreadModel
@testable import ThreadPlayback

@Suite struct SoftFadeTests {
    private func fades(_ clips: [Clip], soft: Rational = Rational(1, 50)) -> [[Double]] {
        var sequence = EditSequence(name: "S", audioTracks: [Track(name: "A1", clips: clips)])
        sequence.softFade = soft
        return sequence.soundSources { _ in URL(filePath: "/a.wav") }.map { [$0.fadeIn, $0.fadeOut] }
    }

    @Test func everyRealEdgeFades() {
        let a = Clip(mediaID: UUID(), start: .zero, duration: Rational(2)), b = Clip(mediaID: UUID(), start: Rational(2), duration: Rational(2))
        #expect(fades([a, b]) == [[0.02, 0.02], [0.02, 0.02]])
        #expect(fades([a, b], soft: .zero) == [[0, 0], [0, 0]])
    }

    @Test func aSplitDoesNotDip() {
        let whole = Clip(mediaID: UUID(), start: .zero, duration: Rational(4))
        var sequence = EditSequence(name: "S", audioTracks: [Track(name: "A1", clips: [whole])])
        sequence.split([whole.id], at: Rational(1))
        #expect(fades(sequence.audioTracks[0].clips) == [[0.02, 0], [0, 0.02]])
        // Trimmed apart, the cut is real.
        sequence.audioTracks[0].clips[1].sourceStart = Rational(2)
        #expect(fades(sequence.audioTracks[0].clips) == [[0.02, 0.02], [0.02, 0.02]])
    }

    @Test func aShortClipFadesOverHalfOfIt() {
        #expect(fades([Clip(mediaID: UUID(), start: .zero, duration: Rational(1, 10))], soft: Rational(1, 2)) == [[0.05, 0.05]])
    }
}
