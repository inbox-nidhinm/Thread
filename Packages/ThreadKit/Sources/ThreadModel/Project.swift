import Foundation

/// A whole Thread project: its settings, the media it uses and its
/// sequences. Plain values, so undo can keep a copy of the whole thing.
public struct Project: Codable, Sendable, Equatable {
    public var settings: ProjectSettings
    public var media: [MediaAsset]
    public var sequences: [EditSequence]

    public init(settings: ProjectSettings = ProjectSettings(), media: [MediaAsset] = [], sequences: [EditSequence] = [EditSequence(name: "Sequence 1")]) {
        self.settings = settings
        self.media = media
        self.sequences = sequences
    }

    public func asset(_ id: UUID) -> MediaAsset? { media.first { $0.id == id } }

    /// The media already in the project with this fingerprint, if any: the
    /// same file imported again.
    public func asset(matching fingerprint: MediaFingerprint) -> MediaAsset? {
        media.first { $0.fingerprint == fingerprint }
    }
}

public struct ProjectSettings: Codable, Sendable, Equatable {
    public var mediaFiles: MediaFilesMode

    public init(mediaFiles: MediaFilesMode = .leaveInPlace) {
        self.mediaFiles = mediaFiles
    }
}

/// Whether imported files stay where they are or are copied into the
/// project folder, sorted by kind.
public enum MediaFilesMode: String, Codable, Sendable, CaseIterable {
    case leaveInPlace
    case copyIntoProject
}
