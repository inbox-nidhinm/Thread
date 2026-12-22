import AppKit
import ThreadPlayback
import ThreadTwine

/// Gives the viewer's decoded frames back when they are not needed. They
/// take up to 2 GB, charged to Apple's decoder rather than to Thread, and
/// used to stay until Thread quit (22 December 2026).
///
/// - A project's go as its tab closes, and half a minute after another tab
///   or Home is shown in its place, so a quick look elsewhere costs nothing.
/// - All of them go once another app has been in front for a minute with
///   nothing playing. The picture stays on screen, and the second at the
///   playhead is read again as Thread comes back.
/// - When the Mac runs short of memory, most go at once.
@MainActor
final class FrameMemory {
    static let shared = FrameMemory()

    private static let outOfSight: TimeInterval = 30
    private static let inBackground: TimeInterval = 60

    private var hidden: Timer?
    private var away: Timer?
    private var gaveBackAway = false
    private var pressure: (any DispatchSourceMemoryPressure)?

    private init() {}

    func start() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(leftFront), name: NSApplication.didResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(cameToFront), name: NSApplication.didBecomeActiveNotification, object: nil)
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak source] in
            let isCritical = source?.data.contains(.critical) ?? false
            FrameCache.shared.trim(to: isCritical ? 0 : FrameCache.shared.budget / 4)
            TwineFrames.shared.keep(only: [])
            for project in OpenProjects.shared.tabs { project.editor.viewerView?.forgetStills() }
        }
        source.activate()
        pressure = source
    }

    // MARK: Tabs

    func tabChanged() {
        hidden?.invalidate()
        hidden = after(Self.outOfSight) { $0.keepShowing() }
    }

    /// The closed project is no longer among the tabs.
    func closed() {
        keep(files(of: OpenProjects.shared.tabs))
    }

    /// Only the showing project's frames stay; none on Home.
    private func keepShowing() {
        let active = OpenProjects.shared.active
        keep(files(of: active.map { [$0] } ?? []))
        for project in OpenProjects.shared.tabs where project !== active { project.editor.viewerView?.forgetStills() }
    }

    private func keep(_ files: Set<URL>) {
        FrameCache.shared.keep(only: files)
        TwineFrames.shared.keep(only: files)
    }

    private func files(of projects: [ProjectDocument]) -> Set<URL> {
        Set(projects.flatMap { project in project.editor.project.media.compactMap(project.editor.viewerURL(of:)) })
    }

    // MARK: Another app in front

    @objc private func leftFront() {
        away?.invalidate()
        away = after(Self.inBackground) { $0.giveBackAway() }
    }

    private func giveBackAway() {
        // Still playing beside another app: looked at again later.
        guard OpenProjects.shared.active?.editor.isPlaying != true else { return leftFront() }
        keep([])
        for project in OpenProjects.shared.tabs { project.editor.viewerView?.forgetStills() }
        gaveBackAway = true
    }

    @objc private func cameToFront() {
        away?.invalidate()
        away = nil
        guard gaveBackAway else { return }
        gaveBackAway = false
        OpenProjects.shared.active?.editor.viewerView?.readAgain()
    }

    private func after(_ delay: TimeInterval, _ then: @escaping @MainActor (FrameMemory) -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in MainActor.assumeIsolated { then(.shared) } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}
