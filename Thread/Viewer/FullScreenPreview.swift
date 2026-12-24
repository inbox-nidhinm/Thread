import AVFoundation
import AppKit
import SwiftUI
import Theme
import ThreadModel

/// The viewer's picture on the whole screen, with the playback bar over its
/// foot (F; the page "Video Playback Overlay" in the Thread DS - WIP file,
/// approved by the user on 23 December 2026).
///
/// It is a window of its own over the editor's, which stays as it was
/// underneath. The viewer's own view moves into it and back again, rather
/// than a second one being made: the frames and photos it has read come
/// with it, and so does the clock that moves the playhead, which stops in a
/// window nobody can see.
@MainActor
@Observable
final class FullScreenPreview {
    @ObservationIgnored let editor: EditorModel
    /// The bar is showing. It goes, and the pointer with it, after two
    /// seconds in which nothing happened.
    private(set) var showsBar = true
    /// The seek bar's knob is held.
    private(set) var isSeeking = false

    @ObservationIgnored private let window: FullScreenWindow
    @ObservationIgnored private let content: FullScreenView
    /// Where the viewer's picture goes back to.
    @ObservationIgnored private weak var home: PlayerHolder?
    @ObservationIgnored private var quiet: Timer?
    @ObservationIgnored private var playsOn = false
    /// Held while playing, so the screen does not dim during a long video.
    @ObservationIgnored private var awake: NSObjectProtocol?

    /// How long nothing happens before the bar goes.
    static let rest: TimeInterval = 2

    init?(editor: EditorModel, over main: NSWindow) {
        guard let viewer = editor.viewerView, let home = viewer.superview as? PlayerHolder,
              let screen = main.screen ?? NSScreen.main else { return nil }
        self.editor = editor
        self.home = home
        window = FullScreenWindow(frame: screen.frame)
        content = FullScreenView(viewer: viewer, format: editor.sequence.format)
        content.preview = self
        window.contentView = content
        content.host(PlaybackBar(preview: self))
        viewer.holdsLastFrame = true
        content.addViewer()
        window.initialFirstResponder = content
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(content)
        Cursors.arrow.set()
        playingChanged()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(leftFront), name: NSApplication.didResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(cameToFront), name: NSApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Back to the editor, the playhead where it is.
    func close() {
        guard editor.fullScreen === self else { return }
        editor.fullScreen = nil
        NotificationCenter.default.removeObserver(self)
        quiet?.invalidate()
        stayAwake(false)
        NSCursor.setHiddenUntilMouseMoves(false)
        let viewer = content.viewer
        viewer.holdsLastFrame = false
        home?.hold(viewer)
        window.orderOut(nil)
        window.contentView = nil
        MainWindow.window.makeKeyAndOrderFront(nil)
        MainWindow.window.makeFirstResponder(MainWindow.window.preferredResponder)
    }

    // MARK: The bar coming and going

    /// Something happened: the bar shows, and its two seconds start again.
    func stir() {
        if !showsBar { showsBar = true }
        quiet?.invalidate()
        let timer = Timer(timeInterval: Self.rest, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.settle() }
        }
        RunLoop.main.add(timer, forMode: .common)
        quiet = timer
    }

    /// Nothing happened for two seconds. The bar stays under the pointer,
    /// and while its knob is held.
    private func settle() {
        guard !isSeeking, !content.pointerIsOnBar else { return stir() }
        showsBar = false
        if window.isKeyWindow { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    func playingChanged() {
        stayAwake(editor.isPlaying)
        stir()
    }

    private func stayAwake(_ on: Bool) {
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Playing full screen")
        } else if !on, let held = awake {
            ProcessInfo.processInfo.endActivity(held)
            awake = nil
        }
    }

    // MARK: Seeking

    /// The knob is taken: the picture follows it, and playing waits.
    func seek(to share: Double) {
        if !isSeeking {
            isSeeking = true
            playsOn = editor.isPlaying
            editor.isPlaying = false
        }
        editor.setPlayhead(time(at: share))
        stir()
    }

    /// Let go: it plays on if it was playing, unless left at the end.
    func endSeek() {
        guard isSeeking else { return }
        isSeeking = false
        if playsOn, editor.playhead < editor.sequenceEnd { editor.isPlaying = true }
        playsOn = false
        stir()
    }

    func time(at share: Double) -> Rational {
        Rational(seconds: min(max(share, 0), 1) * editor.sequenceEnd.seconds, denominator: 60_000)
    }

    // MARK: Another app, another screen

    /// Over the menu bar and the Dock only while Thread is in front.
    @objc private func leftFront() { window.level = .normal }
    @objc private func cameToFront() { window.level = FullScreenWindow.over }

    /// A screen unplugged, or its size changed.
    @objc private func screensChanged() {
        guard let screen = window.screen ?? MainWindow.window.screen ?? NSScreen.main else { return close() }
        window.setFrame(screen.frame, display: true)
    }
}

extension EditorModel {
    /// Whether there is a picture to fill the screen with: something on the
    /// timeline, and the viewer in sight.
    var canFillScreen: Bool { !sequence.isEmpty && !showExport && viewerView != nil }

    /// F.
    func toggleFullScreen() {
        if let fullScreen { return fullScreen.close() }
        guard canFillScreen else { return }
        // The playhead's moment, not the Blade's.
        skim = nil
        endTyping()
        fullScreen = FullScreenPreview(editor: self, over: MainWindow.window)
    }
}

/// Holds the viewer's picture in the editor. It lies empty while the picture
/// is on the whole screen.
final class PlayerHolder: NSView {
    private weak var viewer: ViewerNSView?

    func hold(_ view: ViewerNSView) {
        viewer = view
        view.frame = bounds
        addSubview(view)
        view.needsLayout = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let viewer, viewer.superview === self { viewer.frame = bounds }
    }
}

/// The whole screen, over the menu bar and the Dock, and always dark: it is
/// a picture on black whatever Thread's own appearance.
private final class FullScreenWindow: NSWindow {
    static let over = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(frame, display: false)
        level = NSApp.isActive ? Self.over : .normal
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = .black
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        // Beside the editor when that has a full screen of its own.
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { true }

    /// macOS would keep it under the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// The menus' commands act on an editor nobody can see, so only quitting
    /// and hiding Thread get through.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard !flags.isEmpty else { return super.performKeyEquivalent(with: event) }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        return !(flags.contains(.command) && (key == "q" || key == "h"))
    }
}

/// The picture, as large as it goes, on black, and the bar over it. A click
/// anywhere but the bar plays or pauses.
private final class FullScreenView: NSView {
    let viewer: ViewerNSView
    private let format: SequenceFormat
    weak var preview: FullScreenPreview?
    private var bar: BarHost?
    private var lastPointer = NSPoint.zero

    init(viewer: ViewerNSView, format: SequenceFormat) {
        self.viewer = viewer
        self.format = format
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not built from a nib") }

    func host(_ view: PlaybackBar) {
        let host = BarHost(rootView: AnyView(view))
        host.sizesNothing()
        host.barFrame = { [weak self] in self?.barFrame ?? .zero }
        host.isShown = { [weak self] in self?.preview?.showsBar ?? false }
        addSubview(host)
        bar = host
    }

    func addViewer() {
        addSubview(viewer, positioned: .below, relativeTo: bar)
        lastPointer = NSEvent.mouseLocation
        needsLayout = true
    }

    override func layout() {
        super.layout()
        bar?.frame = bounds
        guard viewer.superview === self else { return }
        let shape = CGSize(width: max(format.width, 1), height: max(format.height, 1))
        viewer.frame = backingAlignedRect(AVMakeRect(aspectRatio: shape, insideRect: bounds), options: .alignAllEdgesNearest)
        viewer.needsLayout = true
    }

    // MARK: The pointer

    private var barFrame: NSRect { PlaybackBar.frame(in: bounds.size) }

    var pointerIsOnBar: Bool {
        guard let window, window.isKeyWindow else { return false }
        return barFrame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: Cursors.arrow) }

    override func mouseMoved(with event: NSEvent) {
        // macOS sends one as the window comes up under a still pointer.
        let now = NSEvent.mouseLocation
        guard now != lastPointer || event.deltaX != 0 || event.deltaY != 0 else { return }
        lastPointer = now
        preview?.stir()
    }

    override func mouseDown(with event: NSEvent) {
        preview?.editor.togglePlay()
        preview?.stir()
    }

    // MARK: Keys

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard let preview else { return }
        // Tab goes to the bar's buttons, for whoever works by keyboard.
        if event.keyCode == 48 {
            preview.stir()
            return super.keyDown(with: event)
        }
        let isF = event.charactersIgnoringModifiers?.lowercased() == "f"
        if event.keyCode == 53 || isF {
            if !event.isARepeat { preview.close() }
        } else if preview.editor.playbackKey(event) {
            preview.stir()
        }
    }

    override func keyUp(with event: NSEvent) { preview?.editor.playbackKeyUp(event) }
}

/// The bar's SwiftUI, over the whole screen for its shadow and time tag to
/// have room, but taking clicks only on the bar itself, while it shows.
private final class BarHost: NSHostingView<AnyView> {
    var barFrame: () -> NSRect = { .zero }
    var isShown: () -> Bool = { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The same size as its superview, and in the same place.
        isShown() && barFrame().contains(point) ? super.hitTest(point) : nil
    }
}
