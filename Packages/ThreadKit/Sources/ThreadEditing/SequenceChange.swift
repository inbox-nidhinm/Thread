import Foundation
import ThreadModel

/// A change to one sequence, from the timeline, the inspector or a menu.
public enum SequenceChange: Sendable {
    /// Clips placed from the media library, overwriting what they land on.
    case place([PlacedClip])
    /// Clips placed as an insert: everything from their start on moves
    /// later to make room.
    case insert([PlacedClip])
    /// Deleting clips and closing the time they leave.
    case rippleDelete(Set<UUID>)
    case closeGap(at: Rational, TrackKind, track: Int)
    case move(Set<UUID>, by: Rational, videoTracks: Int, audioTracks: Int)
    /// A plain trim, held by the neighbours. `alone` leaves linked clips
    /// as they are (a J or L cut).
    case trim(UUID, ClipEdge, by: Rational, alone: Bool)
    case ripple(UUID, ClipEdge, by: Rational, alone: Bool)
    /// The cut after the clip moves.
    case roll(UUID, by: Rational, alone: Bool)
    case slip(UUID, by: Rational)
    case slide(UUID, by: Rational)
    case addMarker(Marker)
    case moveMarker(UUID, to: Rational)
    case renameMarker(UUID, String)
    case removeMarkers(Set<UUID>)
    case split(Set<UUID>, at: Rational)
    case remove(Set<UUID>)
    case detach(Set<UUID>)
    case link(Set<UUID>)
    case setFormat(SequenceFormat)
    /// The clips' volume (decibels) and pan, each left as it is when nil.
    case setSound(Set<UUID>, volume: Double?, pan: Double?)
    case setTrack(TrackKind, Int, TrackSwitch, Bool)
    case addTrack(TrackKind)

    public var actionName: String {
        switch self {
        case .place(let clips): clips.count > 1 && Set(clips.map(\.clip.mediaID)).count > 1 ? "Add Clips" : "Add Clip"
        case .insert(let clips): clips.count > 1 && Set(clips.map(\.clip.mediaID)).count > 1 ? "Insert Clips" : "Insert Clip"
        case .rippleDelete: "Ripple Delete"
        case .closeGap: "Close Gap"
        case .move: "Move"
        case .trim: "Trim"
        case .ripple: "Ripple Trim"
        case .roll: "Roll Edit"
        case .slip: "Slip"
        case .slide: "Slide"
        case .addMarker: "Add Marker"
        case .moveMarker: "Move Marker"
        case .renameMarker: "Rename Marker"
        case .removeMarkers(let ids): ids.count == 1 ? "Delete Marker" : "Delete Markers"
        case .split: "Split"
        case .setSound(_, let volume, _): volume != nil ? "Change Volume" : "Change Pan"
        case .remove(let ids): ids.count == 1 ? "Delete Clip" : "Delete Clips"
        case .detach: "Detach Audio"
        case .link: "Link"
        case .setFormat: "Sequence Settings"
        case .setTrack(_, _, let s, let on):
            switch s {
            case .muted: on ? "Mute Track" : "Unmute Track"
            case .locked: on ? "Lock Track" : "Unlock Track"
            case .hidden: on ? "Hide Track" : "Show Track"
            case .solo: on ? "Solo Track" : "Unsolo Track"
            case .collapsed: on ? "Collapse Track" : "Expand Track"
            }
        case .addTrack: "Add Track"
        }
    }

    func apply(to sequence: inout EditSequence, media: [MediaAsset]) {
        let rate = sequence.format.frameRate
        // A video or sound file's length; pictures have none.
        let length: (UUID) -> Rational? = { id in
            media.first { $0.id == id }.flatMap { $0.kind == .image ? nil : $0.info.duration }
        }
        switch self {
        case .place(let placed):
            for p in placed {
                sequence.ensureTracks(p.kind, count: p.track + 1)
                sequence.put(p.clip, p.kind, track: p.track)
            }
        case .insert(let placed):
            sequence.insert(placed.map { ($0.clip, $0.kind, $0.track) })
        case .rippleDelete(let ids):
            sequence.rippleDelete(ids)
        case .closeGap(let time, let kind, let track):
            sequence.closeGap(at: time, kind, track: track)
        case .move(let ids, let offset, let v, let a):
            sequence.move(ids, by: offset, videoTracks: v, audioTracks: a)
        case .trim(let id, let edge, let offset, let alone):
            sequence.trim(id, edge, by: offset, least: rate.frameDuration, alone: alone, length: length)
        case .ripple(let id, let edge, let offset, let alone):
            sequence.ripple(id, edge, by: offset, least: rate.frameDuration, alone: alone, length: length)
        case .roll(let id, let offset, let alone):
            sequence.roll(id, by: offset, least: rate.frameDuration, alone: alone, length: length)
        case .slip(let id, let offset):
            sequence.slip(id, by: offset, length: length)
        case .slide(let id, let offset):
            sequence.slide(id, by: offset, least: rate.frameDuration, length: length)
        case .addMarker(let marker):
            sequence.addMarker(marker)
        case .moveMarker(let id, let time):
            sequence.moveMarker(id, to: time)
        case .renameMarker(let id, let name):
            sequence.renameMarker(id, to: name)
        case .removeMarkers(let ids):
            sequence.removeMarkers(ids)
        case .split(let ids, let time):
            sequence.split(ids, at: time)
        case .remove(let ids):
            sequence.remove(ids)
        case .detach(let ids):
            sequence.detach(ids)
        case .link(let ids):
            sequence.link(ids)
        case .setFormat(let format):
            sequence.format = format
        case .setSound(let ids, let volume, let pan):
            sequence.updateClips(ids) { clip in
                if let volume { clip.volume = min(max(volume, Clip.silent), Clip.loudest) }
                if let pan { clip.pan = min(max(pan, -1), 1) }
            }
        case .setTrack(let kind, let index, let what, let on):
            sequence.withTracks(kind) { tracks in
                guard tracks.indices.contains(index) else { return }
                switch what {
                case .muted: tracks[index].isMuted = on
                case .locked: tracks[index].isLocked = on
                case .hidden: tracks[index].isHidden = on
                case .solo: tracks[index].isSolo = on
                case .collapsed: tracks[index].isCollapsed = on
                }
            }
        case .addTrack(let kind):
            sequence.ensureTracks(kind, count: sequence.tracks(kind).count + 1)
        }
    }
}

/// A track's switches in its header.
public enum TrackSwitch: String, Sendable {
    case muted, locked, hidden, solo, collapsed
}

/// A clip on its way onto a track.
public struct PlacedClip: Sendable {
    public var clip: Clip
    public var kind: TrackKind
    public var track: Int

    public init(clip: Clip, kind: TrackKind, track: Int) {
        self.clip = clip
        self.kind = kind
        self.track = track
    }
}

/// How a file from the media library becomes clips.
public enum Placement {
    /// A video with sound becomes a picture clip on `videoTrack` and a sound
    /// clip on `audioTrack`, linked; a video without sound, its picture
    /// alone; a sound, a sound clip; a picture, a still on the video track,
    /// `stillLength` long. The length is the file's, cut to whole frames of
    /// the sequence.
    public static func clips(for asset: MediaAsset, at start: Rational, videoTrack: Int, audioTrack: Int,
                             rate: FrameRate) -> [PlacedClip] {
        if asset.kind == .image {
            return [PlacedClip(clip: Clip(mediaID: asset.id, start: start.rounded(to: rate), duration: stillLength.floored(to: rate)),
                               kind: .video, track: videoTrack)]
        }
        guard let length = asset.info.duration else { return [] }
        let duration = length.floored(to: rate)
        guard duration > .zero else { return [] }
        let start = start.rounded(to: rate)
        switch asset.kind {
        case .video:
            let sound = asset.info.hasSound
            let link: UUID? = sound ? UUID() : nil
            var placed = [PlacedClip(clip: Clip(mediaID: asset.id, start: start, duration: duration, linkID: link),
                                     kind: .video, track: videoTrack)]
            if sound {
                placed.append(PlacedClip(clip: Clip(mediaID: asset.id, start: start, duration: duration, linkID: link),
                                         kind: .audio, track: audioTrack))
            }
            return placed
        case .audio:
            return [PlacedClip(clip: Clip(mediaID: asset.id, start: start, duration: duration), kind: .audio, track: audioTrack)]
        case .image:
            return []  // placed above
        }
    }

    /// How long a picture stays on screen when placed, as Premiere Pro's
    /// default still length.
    public static let stillLength = Rational(5)

    /// The sequence's format taken from a video, as the first clip placed
    /// into an empty sequence sets it: its size, its rate and SDR or HDR.
    public static func format(from asset: MediaAsset, keeping current: SequenceFormat) -> SequenceFormat {
        guard asset.kind == .video else { return current }
        var format = current
        if let w = asset.info.pixelWidth, let h = asset.info.pixelHeight, w > 0, h > 0 {
            format.width = w
            format.height = h
        }
        if let rate = asset.info.frameRate { format.frameRate = rate }
        format.dynamicRange = asset.info.colour?.dynamicRange ?? .sdr
        return format
    }
}
