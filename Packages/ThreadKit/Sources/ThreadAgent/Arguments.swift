import Foundation
import ThreadModel

/// A tool's arguments, read leniently (a number may come as a string, one
/// thing where a list goes) and refused plainly when something needed is
/// missing or wrong.
struct Arguments {
    let value: JSONValue

    init(_ value: JSONValue) { self.value = value }

    subscript(key: String) -> JSONValue? {
        guard let v = value[key], v != .null else { return nil }
        return v
    }

    func has(_ key: String) -> Bool { self[key] != nil }

    func string(_ key: String) -> String? {
        switch self[key] {
        case .string(let s)?: s
        case .number(let n)?: JSONValue.number(n).text
        default: nil
        }
    }

    func needed(_ key: String) throws -> String {
        guard let s = string(key), !s.isEmpty else { throw AgentError("\(key) is needed") }
        return s
    }

    /// Held to what the app can hold: a number past it would stop it.
    func number(_ key: String, _ range: ClosedRange<Double> = -1e6...1e6) throws -> Double? {
        let n: Double
        switch self[key] {
        case nil: return nil
        case .number(let v)?: n = v
        case .string(let s)?:
            guard let v = Double(s.trimmingCharacters(in: .whitespaces)) else { throw AgentError("\(key) must be a number, not \"\(s)\"") }
            n = v
        default: throw AgentError("\(key) must be a number")
        }
        guard n.isFinite, range.contains(n) else {
            throw AgentError("\(key) must be from \(JSONValue.number(range.lowerBound).text) to \(JSONValue.number(range.upperBound).text)")
        }
        return n
    }

    func int(_ key: String, _ range: ClosedRange<Double>) throws -> Int? {
        try number(key, range).map { Int($0.rounded()) }
    }

    func bool(_ key: String) throws -> Bool? {
        switch self[key] {
        case nil: return nil
        case .bool(let b)?: return b
        case .string(let s)? where ["true", "yes", "on"].contains(s.lowercased()): return true
        case .string(let s)? where ["false", "no", "off"].contains(s.lowercased()): return false
        default: throw AgentError("\(key) must be true or false")
        }
    }

    func strings(_ key: String) throws -> [String] {
        switch self[key] {
        case nil: return []
        case .string(let s)?: return [s]
        case .array(let a)?:
            return try a.map {
                guard let s = $0.string else { throw AgentError("\(key) must be a list of words") }
                return s
            }
        default: throw AgentError("\(key) must be a list of words")
        }
    }

    func objects(_ key: String) throws -> [Arguments] {
        let items: [JSONValue]
        switch self[key] {
        case nil: return []
        case .array(let a)?: items = a
        case let one?: items = [one]
        }
        return try items.map {
            guard $0.isObject else { throw AgentError("each of \(key) must be an object") }
            return Arguments($0)
        }
    }

    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
        guard let s = string(key) else { return nil }
        if let found = T.allCases.first(where: { $0.rawValue.lowercased() == s.lowercased() }) { return found }
        throw AgentError("\(key) must be one of \(T.allCases.map(\.rawValue).joined(separator: ", "))")
    }

    // MARK: Times

    /// The longest time taken, 24 hours either way.
    static let longest = 86_400.0

    /// Seconds, or a timecode (`00:01:02:12`), on the nearest frame, so a
    /// time read from the outline comes back as exactly the frame it was.
    func time(_ key: String, _ rate: FrameRate) throws -> Rational? {
        if case .string(let s)? = self[key], s.contains(":") {
            guard let time = Timecode.time(s, rate: rate), time.seconds <= Self.longest else { throw AgentError("\(key) is not a time: \(s)") }
            return time
        }
        return try number(key, -Self.longest...Self.longest).map { Self.frame($0, rate) }
    }

    func neededTime(_ key: String, _ rate: FrameRate) throws -> Rational {
        guard let time = try time(key, rate) else { throw AgentError("\(key) is needed, in seconds") }
        return time
    }

    static func frame(_ seconds: Double, _ rate: FrameRate) -> Rational {
        Rational(Int64((seconds * rate.perSecond.seconds).rounded())) * rate.frameDuration
    }

    // MARK: Tracks

    /// `V1` is the lowest video track, `A1` the first audio track.
    func track(_ key: String) throws -> (kind: TrackKind, index: Int)? {
        guard let s = string(key) else { return nil }
        guard let letter = s.uppercased().first, letter == "V" || letter == "A", let n = Int(s.dropFirst()), (1...99).contains(n) else {
            throw AgentError("\(key) must be a track such as V1 or A2, not \(s)")
        }
        return (letter == "V" ? .video : .audio, n - 1)
    }

    static func name(_ kind: TrackKind, _ index: Int) -> String { (kind == .video ? "V" : "A") + String(index + 1) }
}

/// Ids as the tools give and take them: the first eight letters, which are
/// an eighth of the words a whole one costs an AI. In the rare project where
/// two things share those, both are given whole.
struct ShortIDs {
    private var known: [UInt32: [UUID]] = [:]

    init(_ project: Project) {
        func add(_ id: UUID) { known[Self.key(id), default: []].append(id) }
        for asset in project.media { add(asset.id) }
        guard let sequence = project.sequences.first else { return }
        for marker in sequence.markers { add(marker.id) }
        for comment in sequence.comments { add(comment.id) }
        for tracks in [sequence.videoTracks, sequence.audioTracks] {
            for track in tracks {
                for clip in track.clips {
                    add(clip.id)
                    if let t = clip.transitionIn { add(t.id) }
                    if let t = clip.transitionOut { add(t.id) }
                }
            }
        }
    }

    private static func key(_ id: UUID) -> UInt32 {
        let b = id.uuid
        return UInt32(b.0) << 24 | UInt32(b.1) << 16 | UInt32(b.2) << 8 | UInt32(b.3)
    }

    func short(_ id: UUID) -> JSONValue {
        guard known[Self.key(id)]?.count ?? 1 < 2 else { return .string(id.uuidString) }
        let hex = String(Self.key(id), radix: 16)
        return .string(String(repeating: "0", count: 8 - hex.count) + hex)
    }

    /// The id meant by `text`, if the project has one like it.
    func find(_ text: String) -> UUID? {
        if let whole = UUID(uuidString: text) { return known[Self.key(whole)]?.contains(whole) == true ? whole : nil }
        guard text.count == 8, let key = UInt32(text, radix: 16), let found = known[key], found.count == 1 else { return nil }
        return found[0]
    }
}
