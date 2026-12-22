import Foundation

/// The largest a typed or dragged number may be (Twine's limit), so whole
/// numbers always fit an `Int`.
enum FileSafety {
    static let limit = 1e9
}

extension Int {
    /// The whole number nearest `value`, held to what an `Int` can hold
    /// (zero for not-a-number), where `Int(value)` would stop the app.
    init(saturating value: Double) {
        guard !value.isNaN else { self = 0; return }
        let edge = 9.0e18
        self = Int(Swift.min(Swift.max(value, -edge), edge))
    }
}
