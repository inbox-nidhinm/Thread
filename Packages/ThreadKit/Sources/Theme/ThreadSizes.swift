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

    // MARK: Clips, tracks and tiles

    // From the page "Video editing, proposed" in the Thread DS - WIP file,
    // approved by the user on 22 December 2026: each named as its variable
    // there (fill/clip-video is `fillClipVideo`).

    public static let fillClipVideo = pair("#2F6790", "#22557A")
    public static let fillClipVideoSelected = pair("#4B7FA7", "#2F6790")
    public static let fillClipAudio = pair("#2D7468", "#245A51")
    public static let fillClipAudioSelected = pair("#3E8C7E", "#2D7468")
    /// A clip's trim handles, shown at both ends under the pointer.
    public static let fillClipHandle = pair("#D8E66C", "#D8E66C")
    public static let inkOnClip = pair("#FCFCF8", "#FCFCF8")
    public static let inkWaveform = pair("#A9DCCD", "#8CC4B4")
    public static let borderClipEdge = pair("#00000040", "#00000073")
    public static let borderClipSelected = pair("#D8E66C", "#D8E66C")
    /// A selected tile, and a track switch that is on.
    public static let fillAccentHighlight = pair("#E9EDD3", "#B2C24826")

    /// size/track-video, size/track-audio.
    public static let videoTrack: CGFloat = 48
    public static let audioTrack: CGFloat = 40
    /// size/track-collapsed and size/clip-collapsed: as tall as an action
    /// bar in Twine's timeline (the user, 22 December 2026).
    public static let collapsedTrack: CGFloat = 28
    public static let collapsedClip: CGFloat = 24
    /// radius/clip.
    public static let radiusClip: CGFloat = 4
    /// size/clip-handle: a trim handle's width.
    public static let clipHandle: CGFloat = 6
    /// size/badge: the name tag on a clip under the pointer, and the HDR
    /// badge; and how far the tag stands from the clip's start (clear of
    /// the trim handle) and top.
    public static let badgeHeight: CGFloat = 16
    public static let clipTagInset: CGFloat = 10
    public static let clipTagTop: CGFloat = 4
    /// The opacity of a hidden or muted track's clips (opacity/disabled).
    public static let disabledOpacity: CGFloat = 0.4
    /// width/track-header: the track headers' column, left of the clips.
    public static let trackHeader: CGFloat = 120
    /// size/button-xs and radius/button-xs: a track header's switches.
    public static let trackSwitch: CGFloat = 24
    public static let radiusTrackSwitch: CGFloat = 6
    /// width/media-tile, and the library wide enough for two side by side,
    /// 8 apart.
    public static let mediaTile: CGFloat = 168
    public static let mediaTileAspect: CGFloat = 16 / 9
    public static let libraryWidth: CGFloat = mediaTile * 2 + space8 + panelPad * 2

    // MARK: Trims and markers, approved in Thread DS (22 December 2026)

    /// Words on the lime of a trim handle: the delta tag, and a marker's
    /// name tag (Thread DS's control/text-on-fill, the same in both modes).
    public static let inkOnHandle = pair("#525252", "#525252")
    /// Thread DS's fill/marker (amber/40, amber/30) and fill/marker-selected
    /// (amber/50, amber/20), approved on page 218:2.
    public static let fillMarker = pair("#BF9150", "#D4A96F")
    public static let fillMarkerSelected = pair("#A97930", "#E8C290")
    /// A marker's pin on the ruler.
    public static let markerWidth: CGFloat = 10
    public static let markerHeight: CGFloat = 12
    /// The Trim tool's reach: a roll within 3 of a cut, a ripple within 10
    /// of an edge.
    public static let rollReach: CGFloat = 3
    public static let rippleReach: CGFloat = 10

    // MARK: Sound, proposed in Thread DS (page 232:2, 22 December 2026)

    /// The meter's levels: up to -12 dB, -12 to -3, and above -3 with a lit
    /// clip light (fill/meter-low, -mid, -high: olive, amber and red steps).
    public static let fillMeterLow = pair("#728630", "#8A9E50")
    public static let fillMeterMid = pair("#BF9150", "#D4A96F")
    public static let fillMeterHigh = pair("#D1644B", "#E57E66")
    /// The stereo meter beside the tracks: 28 across, two bars of 4 with 2
    /// between, then the scale's column of 13.
    public static let meterWidth: CGFloat = 28
    public static let meterBar: CGFloat = 4
    public static let meterBarGap: CGFloat = 2
    public static let meterLead: CGFloat = 2
    public static let meterScale: CGFloat = 13
    /// The bars start this far below the track area's top (the clip lights
    /// sit above them) and end this far above its bottom.
    public static let meterTop: CGFloat = 10
    public static let meterBottom: CGFloat = 4
    public static let meterClipLight: CGFloat = 4
    public static let meterClipRadius: CGFloat = 1
    public static let meterPeakLine: CGFloat = 1

    // MARK: Timeline, not in Thread DS yet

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
    /// The big timecode in the timeline's bar.
    public static let timecode = Font.system(size: 15, weight: .medium).monospacedDigit()
}

/// The type the timeline draws itself with (an AppKit view, which takes
/// fonts, not SwiftUI's styles), as Thread DS names it.
@MainActor
public enum TimelineType {
    /// Thread/Label/S Medium: a clip's name, in its tag or its strip.
    public static let clipName = NSFont.systemFont(ofSize: 10, weight: .medium)
    /// Thread/Label/M Medium.
    public static let trackName = NSFont.systemFont(ofSize: 11, weight: .medium)
    public static let ruler = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
}
