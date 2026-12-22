import AppKit
import SwiftUI

/// Sizes Thread's own views need that Twine's set did not have.
extension Theme {
    // MARK: Media list

    /// The Name column: where it starts and how wide it may grow.
    public static let mediaNameColumn: CGFloat = 200
    public static let mediaNameColumnMax: CGFloat = 480
    /// Kind, length, rate, colour and the rest.
    public static let mediaColumn: CGFloat = 88
    /// Picture size, sound and where the file is.
    public static let mediaWideColumn: CGFloat = 116

    // MARK: Stand-ins

    // Thread DS has no clip, track header or media tile yet. These hold
    // the timeline and the media library together until the proposals in
    // the Thread DS - WIP file (22 December 2026) are approved; then they
    // become that file's tokens.

    /// A video track's height, and an audio track's (taller, for its
    /// waveform).
    public static let videoTrack: CGFloat = 48
    public static let audioTrack: CGFloat = 56
    /// A collapsed track, and the strip its clips become: as tall as an
    /// action bar in Twine's timeline (the user, 22 December 2026).
    public static let collapsedTrack: CGFloat = 28
    public static let collapsedClip: CGFloat = 24
    /// The name tag shown on a clip under the pointer.
    public static let clipTagHeight: CGFloat = 18
    /// The track headers' column, left of the clips.
    public static let trackHeader: CGFloat = 132
    /// The ruler above the tracks.
    public static let ruler: CGFloat = 24
    /// The line between video and audio tracks.
    public static let trackDivider: CGFloat = 6
    /// The timeline's bar above the ruler: timecode, transport, zoom.
    public static let timelineHead: CGFloat = 40
    /// How near a clip's edge the pointer must be to trim it.
    public static let trimReach: CGFloat = 6
    /// The playhead's line and its head on the ruler.
    public static let playheadLine: CGFloat = 1
    public static let playheadHead: CGFloat = 10
    /// A tile in the media library and its picture's shape.
    public static let mediaTile: CGFloat = 104
    public static let mediaTileAspect: CGFloat = 16 / 9
    /// The media library's width.
    public static let libraryWidth: CGFloat = 264
    /// The big timecode in the timeline's bar.
    public static let timecode = Font.system(size: 15, weight: .medium).monospacedDigit()
}

/// The type the timeline draws itself with (an AppKit view, which takes
/// fonts, not SwiftUI's styles): `ThemeFont.label` and friends at the
/// same sizes.
@MainActor
public enum TimelineType {
    public static let clipName = NSFont.systemFont(ofSize: 11, weight: .medium)
    public static let trackName = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    public static let ruler = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
}
