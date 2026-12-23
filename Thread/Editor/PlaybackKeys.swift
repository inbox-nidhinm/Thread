import AppKit
import ThreadModel

/// The keys that play and move the playhead: the same on the timeline and in
/// the full-screen preview.
extension EditorModel {
    /// Whether the key was one of them.
    func playbackKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        switch (event.keyCode, flags) {
        case (49, []): togglePlay()
        case (123, []): step(-1)
        case (124, []): step(1)
        case (123, [.shift]): step(-10)
        case (124, [.shift]): step(10)
        case (126, []): jumpToEdit(forward: false)
        case (125, []): jumpToEdit(forward: true)
        case (115, []): goToStart()
        case (119, []): goToEnd()
        default:
            guard flags.isEmpty else { return false }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "k":
                holdingK = true
                stopPlaying()
            // With K held, J and L step a frame, as editors do.
            // A held key repeats; only a fresh press speeds up.
            case "j": if holdingK { step(-1) } else if !event.isARepeat { shuttle(forward: false) }
            case "l": if holdingK { step(1) } else if !event.isARepeat { shuttle(forward: true) }
            default: return false
            }
        }
        return true
    }

    func playbackKeyUp(_ event: NSEvent) {
        if event.charactersIgnoringModifiers?.lowercased() == "k" { holdingK = false }
    }

    /// Home, and the button.
    func goToStart() {
        isPlaying = false
        setPlayhead(.zero)
    }

    /// End, and the button.
    func goToEnd() {
        isPlaying = false
        setPlayhead(sequenceEnd)
    }
}
