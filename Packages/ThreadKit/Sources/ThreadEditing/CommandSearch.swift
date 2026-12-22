import Foundation

/// How well a search typed into the ⌘K card matches a name: the rules that
/// rank what the card lists, kept here so they can be tested.
public enum SearchMatch {
    /// A score for `title` (higher is better), or nil when `query` does not
    /// match it at all. Letter case and accents are ignored. The whole name,
    /// then its start, then the start of any word, then every typed word
    /// starting a word, then the initials (`bf` for Bring Forward), then
    /// anywhere inside, and last the letters in order with gaps. `keywords`
    /// are other words for the same thing ("render" for Export),
    /// counted a little below the name. Shorter names win ties.
    public static func score(_ query: String, in title: String, keywords: [String] = []) -> Double? {
        let q = normalised(query)
        guard !q.isEmpty else { return 0 }
        let own = score(q, title)
        let other = keywords.compactMap { score(q, $0).map { $0 * 0.8 } }.max()
        guard let best = [own, other].compactMap({ $0 }).max() else { return nil }
        return best - Double(title.count) * 0.01
    }

    /// Lower case, without accents, with runs of spaces made one.
    public static func normalised(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func score(_ q: String, _ name: String) -> Double? {
        let t = normalised(name)
        guard !t.isEmpty else { return nil }
        if t == q { return 100 }
        if t.hasPrefix(q) { return 90 }
        let words = t.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if words.contains(where: { $0.hasPrefix(q) }) { return 80 }
        let typed = q.split(separator: " ").map(String.init)
        if typed.count > 1, typed.allSatisfy({ w in words.contains { $0.hasPrefix(w) } }) { return 70 }
        if q.count >= 2, !q.contains(" "), String(words.compactMap(\.first)).hasPrefix(q) { return 65 }
        if t.contains(q) { return 60 }
        return q.count >= 2 ? inOrder(q, t) : nil
    }

    /// The letters of `q` found in order in `t`: worth more the closer
    /// together they are, nothing when they are not all there.
    private static func inOrder(_ q: String, _ t: String) -> Double? {
        var gaps = 0
        var rest = Substring(t)
        for c in q where c != " " {
            guard let i = rest.firstIndex(of: c) else { return nil }
            gaps += rest.distance(from: rest.startIndex, to: i)
            rest = rest[rest.index(after: i)...]
        }
        return max(10, 40 - Double(gaps) * 2)
    }
}

/// A value typed into the ⌘K card: a time to go to, or a number for one of
/// the selected clips' values (`opacity 50`, `speed 200`, `2.5s`, `f120`).
public enum TypedEntry: Equatable, Sendable {
    /// Go to this many seconds.
    case time(Double)
    /// Go to this frame, counted from 0.
    case frame(Int)
    /// Go to this timecode, written as the inspector's lengths are:
    /// hours, minutes, seconds and frames.
    case timecode(String)
    /// Set the selected clips' value to this, in the inspector's units:
    /// pixels, degrees, percent, or seconds for the duration.
    case property(TypedProperty, Double)

    /// What `text` asks for. A plain number goes to a time. Nothing when it
    /// is no number or no name Thread knows.
    public static func parse(_ text: String) -> [TypedEntry] {
        let t = SearchMatch.normalised(text)
        guard !t.isEmpty else { return [] }

        // A timecode with all its parts: `00:01:02:12`.
        if t.wholeMatch(of: /[0-9]{1,2}:[0-9]{1,2}:[0-9]{1,2}:[0-9]{1,3}/) != nil { return [.timecode(t)] }
        // A time: `2.5s`, `2.5 sec`, `1:05`, `1:05.5`, `1:02:08`.
        if let seconds = clock(t) { return [.time(seconds)] }
        // A frame: `f120`, `frame 120`, `120f`.
        for (prefix, suffix) in [("frame ", ""), ("frame", ""), ("f ", ""), ("f", ""), ("", " frames"), ("", " frame"), ("", "f")] {
            guard t.hasPrefix(prefix), t.hasSuffix(suffix), t.count > prefix.count + suffix.count else { continue }
            let core = t.dropFirst(prefix.count).dropLast(suffix.count)
            if let n = Int(core), (0...Int(limit)).contains(n) { return [.frame(n)] }
        }
        // A plain number.
        if let n = Double(t), (0...limit).contains(n) { return [.time(n)] }
        // A value and a number: `opacity 50`, `vol:80`, `rot = 45°`, `x -20px`.
        guard let match = t.wholeMatch(of: /([a-z][a-z ]*?) *[:=]? *(-?[0-9]*\.?[0-9]+) *(?:px|deg|%|°|s)?/),
              let value = Double(match.2), value.isFinite, abs(value) <= limit,
              let property = TypedProperty.named(String(match.1)) else { return [] }
        return [.property(property, value)]
    }

    /// Past any time or value a project holds, and safe as a fraction.
    private static let limit = 1e6

    /// Seconds from `2.5s`, `2.5 sec`, `2.5 seconds`, `1:05`, `1:05.5` or
    /// `1:02:08`, as the ruler and the playhead write them.
    private static func clock(_ t: String) -> Double? {
        for unit in [" seconds", " second", " secs", " sec", "seconds", "second", "secs", "sec", " s", "s"] where t.hasSuffix(unit) {
            if let n = Double(t.dropLast(unit.count)), (0...limit).contains(n) { return n }
        }
        let parts = t.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), let s = Double(parts[parts.count - 1]), s.isFinite, s >= 0, s < 60 else { return nil }
        let whole = parts.dropLast().map { Int($0) ?? -1 }
        guard whole.allSatisfy({ (0..<10_000).contains($0) }), parts.count == 2 || whole[1] < 60 else { return nil }
        return Double(whole.reduce(0) { $0 * 60 + $1 }) * 60 + s
    }
}

/// The values of a clip that can be typed in the ⌘K card.
public enum TypedProperty: String, CaseIterable, Sendable {
    case x, y, scale, rotation, opacity, volume, speed, duration

    /// What the card says it sets.
    public var title: String {
        switch self {
        case .x: "X"
        case .y: "Y"
        case .scale: "Scale"
        case .rotation: "Rotation"
        case .opacity: "Opacity"
        case .volume: "Volume"
        case .speed: "Speed"
        case .duration: "Duration"
        }
    }

    /// The names it answers to. One letter only as itself; longer names
    /// also by their first two letters or more (`op`, `rot`, `vol`).
    var names: [String] {
        switch self {
        case .x: ["x"]
        case .y: ["y"]
        case .scale: ["s", "scale", "zoom"]
        case .rotation: ["r", "rotation", "rotate", "angle", "turn"]
        case .opacity: ["o", "opacity", "alpha"]
        case .volume: ["v", "volume", "loudness", "sound"]
        case .speed: ["speed", "rate"]
        case .duration: ["d", "duration", "length"]
        }
    }

    /// The value `name` stands for, if any: an exact name first, then the
    /// first whose longer name starts with it.
    public static func named(_ name: String) -> TypedProperty? {
        let n = SearchMatch.normalised(name)
        guard !n.isEmpty else { return nil }
        if let exact = allCases.first(where: { $0.names.contains(n) }) { return exact }
        guard n.count >= 2 else { return nil }
        return allCases.first { $0.names.contains { $0.count > 1 && $0.hasPrefix(n) } }
    }
}
