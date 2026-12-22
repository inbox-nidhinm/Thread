import Foundation

/// An earlier state of a project, kept inside its `.thread` package.
public struct ProjectVersion: Sendable, Hashable, Identifiable {
    /// When the project was as it is in this version.
    public let date: Date
    /// Asked for with Save Version, so never thinned out.
    public let isKept: Bool

    public init(date: Date, isKept: Bool) {
        // To the thousandth of a second, as its file's name holds.
        self.date = Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
        self.isKept = isKept
    }

    public var id: String { fileName }

    /// Milliseconds since 1970, then whether it was asked for, such as
    /// `1798000000000-kept.json.lzfse`: the names alone list the versions.
    public var fileName: String {
        "\(Int64((date.timeIntervalSince1970 * 1000).rounded()))-\(isKept ? "kept" : "auto").\(Self.fileExtension)"
    }

    private static let fileExtension = "json.lzfse"
    /// The folder in the package they are in.
    public static let folderName = "Versions"

    public init?(fileName: String) {
        guard fileName.hasSuffix(".\(Self.fileExtension)") else { return nil }
        let parts = fileName.dropLast(Self.fileExtension.count + 1).split(separator: "-")
        guard parts.count == 2, let time = Int64(parts[0]), parts[1] == "kept" || parts[1] == "auto" else { return nil }
        self.init(date: Date(timeIntervalSince1970: Double(time) / 1000), isKept: parts[1] == "kept")
    }

    // MARK: Reading and writing

    /// A version's file is a project file, compressed (about a tenth of the
    /// size).
    public static func pack(_ projectFile: Data) throws -> Data {
        try (projectFile as NSData).compressed(using: .lzfse) as Data
    }

    public static func unpack(_ data: Data) throws -> Data {
        do { return try (data as NSData).decompressed(using: .lzfse) as Data } catch { throw ProjectFileError.unreadable }
    }

    // MARK: Which are kept

    /// How often, at most, one is kept without being asked for.
    public static let interval: TimeInterval = 10 * 60

    /// The versions to let go at `now`: of those not asked for, all of the
    /// last day stay, the newest of each day for a month, and the newest of
    /// each week before that.
    public static func thinned(_ versions: [ProjectVersion], now: Date, calendar: Calendar = .current) -> Set<ProjectVersion> {
        var seen = Set<DateComponents>()
        var gone = Set<ProjectVersion>()
        for version in versions.filter({ !$0.isKept }).sorted(by: { $0.date > $1.date }) {
            let age = now.timeIntervalSince(version.date)
            if age < 24 * 3600 { continue }
            let slot = age < 31 * 24 * 3600
                ? calendar.dateComponents([.year, .month, .day], from: version.date)
                : calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: version.date)
            if !seen.insert(slot).inserted { gone.insert(version) }
        }
        return gone
    }
}

extension Project {
    /// `version` as it can be used now: a file both have is where this
    /// project says it is, since it may have moved, or been copied in or
    /// located, after the version was kept.
    public func bringing(_ version: Project) -> Project {
        var result = version
        for i in result.media.indices {
            if let now = asset(result.media[i].id), now.fingerprint == result.media[i].fingerprint {
                result.media[i].storage = now.storage
                result.media[i].originalPath = now.originalPath
            }
        }
        return result
    }

    /// Nothing in it worth going back to.
    public var isBlank: Bool { media.isEmpty && sequences.allSatisfy { $0.allClips.isEmpty && $0.comments.isEmpty } }
}
