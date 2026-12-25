import Foundation

extension Project {
    /// The colours the project uses, most used first, for the colour
    /// picker's row of project colours, as Twine's document colours are:
    /// every text's colour, and the colour each dip goes through. Written
    /// `#RRGGBB`, or `#RRGGBBAA` for a see-through one; at most `limit`.
    public func colours(limit: Int = 16) -> [String] {
        var counts: [String: (count: Int, first: Int)] = [:]
        func add(_ colour: String) {
            guard let key = Self.canonical(colour) else { return }
            let found = counts[key] ?? (0, counts.count)
            counts[key] = (found.count + 1, found.first)
        }
        for clip in sequences.flatMap(\.videoTracks).flatMap(\.clips) {
            if let text = clip.text { add(text.colour) }
            for transition in [clip.transitionIn, clip.transitionOut] {
                if let transition, transition.kind == .dipToColour { add(transition.colour) }
            }
        }
        return counts.sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.value.first < $1.value.first }
            .prefix(limit)
            .map(\.key)
    }

    /// One way of writing each colour, so the same one counts once: capitals,
    /// with a hash, and no opacity on one that is solid.
    private static func canonical(_ colour: String) -> String? {
        var hex = (colour.hasPrefix("#") ? String(colour.dropFirst()) : colour).uppercased()
        guard hex.count == 6 || hex.count == 8, hex.allSatisfy(\.isHexDigit) else { return nil }
        if hex.count == 8, hex.hasSuffix("FF") { hex.removeLast(2) }
        return "#" + hex
    }
}
