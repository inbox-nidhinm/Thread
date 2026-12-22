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

    // MARK: Windows

    /// The project window's smallest size, and its size when first opened.
    public static let projectWindowMin = CGSize(width: 860, height: 520)
    public static let projectWindowStart = CGSize(width: 1180, height: 720)
    /// The welcome window, shown when no project is open.
    public static let welcomeSize = CGSize(width: 440, height: 400)
    /// The welcome window's title, in AA Bridge Slab.
    public static let welcomeTitle: CGFloat = 40
    /// The project name in the project window's bar.
    public static let projectBar: CGFloat = 48
    /// The status line at the foot of the project window.
    public static let statusBar: CGFloat = 28
}
