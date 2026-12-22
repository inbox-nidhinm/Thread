import Foundation

/// Tracks come as they are needed and go when they are not (the user, 23
/// December 2026): a sequence always has its first two of each kind, and one
/// above those goes with the last clip on it. One added from the menu waits,
/// empty, for its first clip.
extension EditSequence {
    /// How many tracks of a kind stay, clips or none.
    public static let tracksKept = 2

    /// The tracks with clips on them.
    public var tracksInUse: Set<UUID> { Set((videoTracks + audioTracks).lazy.filter { !$0.clips.isEmpty }.map(\.id)) }

    /// Whether there is an empty track that can go.
    public var hasEmptyTracks: Bool {
        [videoTracks, audioTracks].contains { $0.dropFirst(Self.tracksKept).contains { $0.clips.isEmpty && !$0.isLocked } }
    }

    /// Takes away the empty tracks above the first two, or only those of
    /// them in `among`, and numbers the rest anew. Locked ones stay.
    public mutating func removeEmptyTracks(among ids: Set<UUID>? = nil) {
        for kind in [TrackKind.video, .audio] {
            withTracks(kind) { tracks in
                let kept = tracks.enumerated().filter { i, track in
                    i < Self.tracksKept || !track.clips.isEmpty || track.isLocked || !(ids?.contains(track.id) ?? true)
                }.map(\.element)
                guard kept.count < tracks.count else { return }
                tracks = kept
                for i in tracks.indices { tracks[i].name = Self.trackName(kind, i) }
            }
        }
    }

    static func trackName(_ kind: TrackKind, _ index: Int) -> String { "\(kind == .video ? "V" : "A")\(index + 1)" }
}
