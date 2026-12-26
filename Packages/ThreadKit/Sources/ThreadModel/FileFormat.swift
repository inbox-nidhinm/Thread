import Foundation

/// How a project is written to disk. A `.thread` file is a folder the Finder
/// shows as one file (a package):
///
///     Name.thread/
///         project.json    the project, with its formatVersion
///         thumbnail.png   its picture for the home screen
///
/// Copied media is not inside it: it sits beside it, in the `Media` folder
/// of the folder the `.thread` file is saved in (see `MediaKind.folderName`).
public enum ProjectFormat {
    /// Raised whenever the file's shape changes. Every version this app has
    /// written must stay readable.
    ///
    /// 2 added Twine projects as media (December 2026), which an older
    /// Thread cannot read. 3 added comments (December 2026), which an older
    /// Thread would drop without a word on its next save, so it refuses the
    /// file instead (the user's choice in Twine). 4 added text clips (December
    /// 2026), for the same reason, and 5 comments over a stretch of time,
    /// whose length would be dropped. A project with none of them is still
    /// written as 1, so an older Thread opens it.
    public static let currentVersion = 5
    public static let projectFileName = "project.json"
    /// A picture of the project for the home screen, written beside it.
    public static let thumbnailFileName = "thumbnail.png"
    public static let fileExtension = "thread"
    public static let typeIdentifier = "com.nidhin.thread.project"

    private struct Envelope: Codable {
        var formatVersion: Int
        var project: Project
    }

    private struct VersionOnly: Decodable {
        var formatVersion: Int
    }

    /// The same project is always the same bytes: keys sorted, on one line.
    public static func encode(_ project: Project) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(Envelope(formatVersion: version(of: project), project: project))
    }

    /// The oldest version that holds everything in the project.
    static func version(of project: Project) -> Int {
        if project.sequences.contains(where: { $0.comments.contains(where: \.hasLength) }) { return 5 }
        if project.sequences.contains(where: { $0.videoTracks.contains { $0.clips.contains { $0.text != nil } } }) { return 4 }
        if project.sequences.contains(where: { !$0.comments.isEmpty }) { return 3 }
        return project.media.contains { $0.kind == .twine } ? 2 : 1
    }

    public static func decode(_ data: Data) throws -> Project {
        let decoder = JSONDecoder()
        let version: Int
        do {
            version = try decoder.decode(VersionOnly.self, from: data).formatVersion
        } catch {
            throw ProjectFileError.unreadable
        }
        guard version <= currentVersion else { throw ProjectFileError.newerVersion(version) }
        guard version >= 1 else { throw ProjectFileError.unreadable }
        do {
            return try decoder.decode(Envelope.self, from: data).project
        } catch {
            throw ProjectFileError.unreadable
        }
    }
}

public enum ProjectFileError: LocalizedError, Equatable {
    case unreadable
    case newerVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .unreadable: "This project could not be read."
        case .newerVersion: "This project was made by a newer Thread."
        }
    }

    public var failureReason: String? {
        switch self {
        case .unreadable: "Its project file is damaged or is not a Thread project."
        case .newerVersion(let v): "It uses file format \(v), and this Thread reads up to \(ProjectFormat.currentVersion). Update Thread to open it."
        }
    }
}
