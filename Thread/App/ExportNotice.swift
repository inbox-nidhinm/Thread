import AppKit
import UserNotifications

/// The macOS notification an export sends as it ends, while Settings has
/// Notify when done on (`AppSettings.notifiesExports`): one for a finished
/// file, one for a failure. A cancelled export sends none. It shows with
/// Thread in front too, since an export carries on while another tab or
/// Home is showing. A click on a finished one shows the file in the Finder;
/// a click on a failed one only brings Thread forward, where the error is.
enum ExportNotice {
    private nonisolated static let pathKey = "path"

    /// Called once at launch: macOS hands clicks to the delegate, which
    /// has to be there before the app has finished starting.
    static func start() {
        UNUserNotificationCenter.current().delegate = Responder.shared
    }

    /// Asks macOS whether Thread may notify. The first time, macOS asks the
    /// user; after that it answers by itself with what they chose.
    static func allow() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Whether the user has turned Thread's notifications off in System
    /// Settings, or refused them when asked.
    static func isRefused() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    static func isAllowed() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
    }

    /// Opens System Settings at Notifications, on Thread's own page, where
    /// Allow notifications is the first switch.
    static func openSystemSettings() {
        let page = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "\(page)?id=\(id)") { NSWorkspace.shared.open(url) }
    }

    static func finished(_ url: URL) {
        send("Export finished", url)
    }

    static func failed(_ url: URL) {
        send("Export failed", url, opens: false)
    }

    private static func send(_ title: String, _ url: URL, opens: Bool = true) {
        guard AppSettings.shared.notifiesExports else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = url.lastPathComponent
        content.sound = .default
        if opens { content.userInfo = [pathKey: url.path] }
        // Refused or switched off in System Settings, it is simply not shown.
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Called by macOS off the main thread.
    private nonisolated final class Responder: NSObject, UNUserNotificationCenterDelegate, Sendable {
        static let shared = Responder()

        /// Shown as a banner even while Thread is in front.
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            completionHandler([.banner, .list, .sound])
        }

        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                    withCompletionHandler completionHandler: @escaping () -> Void) {
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
               let path = response.notification.request.content.userInfo[ExportNotice.pathKey] as? String {
                Task { @MainActor in
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
            }
            completionHandler()
        }
    }
}
