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

    // MARK: The full-screen preview

    // From the page "Video Playback Overlay" in the Weave DS - WIP file,
    // approved by the user on 23 December 2026.

    /// Weave / Playback bar: its width at most, its height, and how far it
    /// stands from the screen's foot and sides.
    public static let playbackBar: CGFloat = 880
    public static let playbackBarHeight: CGFloat = 48
    public static let playbackBarInset: CGFloat = 24
    /// duration/quick and duration/slow.
    public static let playbackBarIn = Animation.easeOut(duration: 0.12)
    public static let playbackBarOut = Animation.easeOut(duration: 0.4)
    /// Weave / Seek bar: the height that takes a press, the track and the
    /// knob at rest and under the pointer, and the pointer's mark.
    public static let seekBar: CGFloat = 24
    public static let seekTrack: CGFloat = 4
    public static let seekTrackHover: CGFloat = 6
    public static let seekKnob: CGFloat = 12
    public static let seekKnobHover: CGFloat = 14
    public static let seekMark: CGFloat = 2
    public static let seekMarkHeight: CGFloat = 10
    /// The ring round the knob when the keyboard has it.
    public static let seekFocusGap: CGFloat = 3
    public static let seekFocusLine: CGFloat = 1
    /// The time tag's height, and how far its top is over the seek bar's.
    public static let seekTag: CGFloat = 24
    public static let seekTagLift: CGFloat = 40

    // MARK: Clips, tracks and tiles

    // From the page "Video editing, proposed" in the Weave DS - WIP file,
    // approved by the user on 22 December 2026: each named as its variable
    // there (fill/clip-video is `fillClipVideo`).

    public static let fillClipVideo = pair("#2F6790", "#22557A")
    public static let fillClipVideoSelected = pair("#4B7FA7", "#2F6790")
    public static let fillClipAudio = pair("#2D7468", "#245A51")
    public static let fillClipAudioSelected = pair("#3E8C7E", "#2D7468")
    /// A clip's trim handles, shown at both ends under the pointer: a pale
    /// purple (lime while the accent was olive), as clear of the blue and
    /// teal clips as the lime was.
    public static let fillClipHandle = pair("#decbfe", "#decbfe")
    public static let inkOnClip = pair("#FCFCF8", "#FCFCF8")
    public static let inkWaveform = pair("#A9DCCD", "#8CC4B4")
    public static let borderClipEdge = pair("#00000040", "#00000073")
    /// A selected clip's line: deep in light, where the handles' pale purple
    /// was lost against the lane, and pale in dark.
    public static let borderClipSelected = pair("#8d53d3", "#decbfe")
    /// A transition's pill and its name tag, from the user's drawing
    /// (Weave DS, transition chips 308:25967, 25 December 2026): fill/info,
    /// `edge` for its line, as high as a collapsed clip. Its icon is Weave
    /// DS's XS, 9 from the pill's start.
    public static let fillTransition = pair("#3F86BD", "#2F6790")
    public static let transitionLine: CGFloat = 1
    public static let transitionIcon: CGFloat = 12
    public static let transitionIconInset: CGFloat = 9
    /// A clip mark's icon (reverse, freeze).
    public static let clipMarkIcon: CGFloat = 10
    /// The opacity beside a colour's hex, as wide as in Twine.
    public static let colourOpacity: CGFloat = 58
    /// How far above its field the colour picker's card opens, so the
    /// picker's square sits level with the field, as in Twine.
    public static let pickerLift: CGFloat = 40
    /// A wipe's four direction buttons, stacked under their label.
    public static let directionSegments: CGFloat = 154
    /// The font list: twelve rows showing, each name in its own font at this
    /// size, as in Twine.
    public static let fontList: CGFloat = control * 12
    public static let fontSample: CGFloat = 13
    /// A selected tile, and a track switch that is on.
    public static let fillAccentHighlight = pair("#eee7fd", "#cbabfe26")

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
    /// The track headers' column, left of the clips: wide enough for the
    /// play controls over it, and as wide as the media library, so the two
    /// line up (the user, 22 December 2026; width/track-header, 120, before).
    public static let trackHeader: CGFloat = panelWidth
    /// size/button-xs and radius/button-xs: a track header's switches.
    public static let trackSwitch: CGFloat = 24
    public static let radiusTrackSwitch: CGFloat = 6
    /// The library is as wide as the inspector (the user, 22 December 2026),
    /// its tiles two to a row, 8 apart: width/media-tile, 168 before.
    public static let libraryWidth: CGFloat = panelWidth
    public static let mediaTileAspect: CGFloat = 16 / 9
    /// A tile's ground, and its picture 4 inside it, so the two corners
    /// follow each other.
    public static let radiusTile: CGFloat = 8
    public static let radiusTilePicture: CGFloat = 4

    /// Weave DS's S button (size/button-s): 28 high, its icon 14, standing
    /// 7 in and 5 from the words, which stand 12 in from an end.
    public static let buttonSmall: CGFloat = 28
    public static let buttonSmallIcon: CGFloat = 14

    // MARK: AI apps, from Twine

    /// The round mark beside a project's name while an AI app is working on
    /// it, the animated logo inside it, and the logo's own orange, the same
    /// in light and dark.
    public static let agentMark: CGFloat = 22
    public static let agentMarkGlyph: CGFloat = 14
    public static let claudeMark = pair("#D97757", "#D97757")

    // MARK: Trims and markers, approved in Weave DS (22 December 2026)

    /// Words on the pale purple of a trim handle: the delta tag, and a marker's
    /// name tag (Weave DS's control/text-on-fill, the same in both modes).
    public static let inkOnHandle = pair("#525252", "#525252")
    /// Weave DS's fill/marker (amber/40, amber/30) and fill/marker-selected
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

    // MARK: Comments, Twine's (23 December 2026)

    /// The brush lines on the picture, in an accent of their own, apart from
    /// the purple selection. Over footage, so one colour in both appearances.
    public static let comment = Color(red: 0xEE / 255, green: 0x84 / 255, blue: 0x2B / 255)
    /// A comment's pin: a bubble round at its top-left and its right end,
    /// with a small corner at its bottom-left, which points at the spot, and
    /// three equal dots across it. It casts the tool bar's shadow.
    public static let commentPinWidth: CGFloat = 33.75
    public static let commentPinHeight: CGFloat = 25
    public static let commentPinTipRadius: CGFloat = 3.125
    public static let commentPinFill = surfaceElevated
    public static let commentPinBorder = pair("#d4d3ca", "#4a4a4a")
    public static let commentPinDots = pair("#acada8", "#555555")
    public static let commentPinDot: CGFloat = 5.5
    /// From one dot's middle to the next.
    public static let commentPinDotStep: CGFloat = 7.8125
    /// How far past a pin's box a press still opens it.
    public static let commentPinReach: CGFloat = 2
    /// How far beside another a pin put down for you goes, as a share of the
    /// picture's width.
    public static let commentPinBeside: Double = 0.06
    /// A comment's brush line, in screen points at any size of the viewer.
    public static let commentBrush: CGFloat = 4
    /// The card a pin opens.
    public static let commentCardWidth: CGFloat = 258
    /// A comment's dot on the ruler, and its size under the pointer, in a
    /// shade of the accent. Its middle sits `commentDotRise` above the
    /// ruler's foot, or as far below its head where a marker's pin stands.
    public static let commentDot: CGFloat = 7
    public static let commentDotHover: CGFloat = 10
    public static let commentDotColor = pair("#915ad8", "#b482f8")
    public static let commentDotRise: CGFloat = 9
    /// The stretch of a comment dragged out along the ruler: a band as tall
    /// as its dot, which sits at its start, the dot's colour let through.
    public static let commentBandColor = commentDotColor.opacity(0.4)
    /// A comment's pin growing into its card, and back.
    public static let commentGrowLength: Double = 0.3
    public static let commentGrow = Animation.timingCurve(0.5, 0, 0, 1, duration: commentGrowLength)

    // MARK: Project Settings

    /// Its card is Keyboard Shortcuts' made smaller (the user, 22 December
    /// 2026): the sections down the left, the chosen one's options beside
    /// them, each option's name in a column of its own.
    public static let projectSettingsSidebar: CGFloat = 150
    public static let projectSettingsColumn: CGFloat = 410
    public static let projectSettingsHeight: CGFloat = 300
    public static let projectSettingsLabel: CGFloat = 112

    // MARK: Export, Twine's export panel and card (22 December 2026)

    /// The export card's percent, wide enough for 100%, and its file name.
    public static let exportPercentWidth: CGFloat = 30
    public static let exportNameWidth: CGFloat = 200

    /// The logo beside the name on Home, and a point before a line in
    /// Version History.
    public static let homeLogo: CGFloat = 20
    public static let readingBullet: CGFloat = 3

    // MARK: Timeline, not in Weave DS yet

    /// The strip above the tracks, as Twine's: play controls and the ruler.
    public static let ruler: CGFloat = 44
    /// From the track headers to time zero, so 0s and the playhead's pill
    /// have room there.
    public static let timelineLead: CGFloat = 24
    /// The ruler's dots between its times, and the playhead's pill: its
    /// height and the room either side of the time.
    public static let rulerDot: CGFloat = 2.5
    public static let rulerDotOpacity: CGFloat = 0.7
    public static let playheadPill: CGFloat = 22
    /// The pill's own purple, deeper than `fillAccent`, so the small white
    /// time on it is easy to read (the user, 23 December 2026): 4.7 to 1,
    /// where the accent gives 3.3.
    public static let fillPlayhead = pair("#8d53d3", "#8d53d3")
    public static let playheadPillPad: CGFloat = 11
    /// The least room between two times on the ruler.
    public static let rulerStep: CGFloat = 64
    /// The line between video and audio tracks.
    public static let trackDivider: CGFloat = 6
    /// How near a clip's edge the pointer must be to trim it.
    public static let trimReach: CGFloat = 6
    /// The playhead's line.
    public static let playheadLine: CGFloat = 1
}

extension ThemeFont {
    /// A comment's words on its card.
    public static let comment = Font.system(size: 13)
}

/// The type the timeline draws itself with (an AppKit view, which takes
/// fonts, not SwiftUI's styles), as Weave DS names it.
@MainActor
public enum TimelineType {
    /// Weave/Label/S Medium: a clip's name, in its tag or its strip.
    public static let clipName = NSFont.systemFont(ofSize: 10, weight: .medium)
    /// Weave/Label/M Medium.
    public static let trackName = NSFont.systemFont(ofSize: 11, weight: .medium)
    public static let ruler = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    /// The time in the playhead's pill.
    public static let playhead = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
}
