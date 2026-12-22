import SwiftUI
import AppKit
import QuartzCore
import Theme

/// The round mark beside a project's name while an AI app is working on it,
/// Twine's (the user, 23 December 2026): Claude's animated logo on the soft
/// highlight, from a call until `AgentPresenceRest` after the last one, or
/// until the AI app goes. Claude is the only AI app in use, so the mark is
/// always Claude's.
struct AgentMark: View {
    let editor: EditorModel

    var body: some View {
        if AgentPresence.shared.isWorking(on: editor) {
            ClaudeSpark()
                .frame(width: Theme.agentMarkGlyph, height: Theme.agentMarkGlyph)
                .frame(width: Theme.agentMark, height: Theme.agentMark)
                .background(Circle().fill(Theme.fillHighlight))
                // Taller than the name's line by a little: it overhangs it
                // rather than moving the panel down when it comes.
                .padding(.vertical, -Theme.space2)
                .help("Claude is working on this project")
                .accessibilityElement()
                .accessibilityLabel("Claude is working on this project")
        }
    }
}

/// Claude's spark drawing itself in and holding, over and over: the
/// designer's `claude-spark.svg`, 28 drawings each shown from a moment of a
/// 2.5 second loop. Played by Core Animation as a discrete path animation,
/// so looping costs the app's own thread nothing. With Reduce Motion on, the
/// finished spark stands still.
private struct ClaudeSpark: NSViewRepresentable {
    func makeNSView(context: Context) -> SparkView { SparkView() }
    func updateNSView(_ view: SparkView, context: Context) {}
}

private final class SparkView: NSView {
    private let shape = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(shape)
        shape.fillColor = NSColor(Theme.claudeMark).cgColor
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        CATransaction.commit()
        play()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        play()
    }

    private var playedAt: CGFloat = 0

    /// Sets the drawings for the view's size and starts the loop, again
    /// only when the size changed or the loop was taken off.
    private func play() {
        let side = min(bounds.width, bounds.height)
        guard side > 0, let spark = SparkDrawings.shared else { return }
        if side == playedAt, shape.animation(forKey: "spark") != nil { return }
        playedAt = side
        let paths = spark.paths(fitting: side)
        shape.path = paths.last
        shape.removeAnimation(forKey: "spark")
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let loop = CAKeyframeAnimation(keyPath: "path")
        loop.values = paths
        loop.keyTimes = (spark.starts + [1]).map { NSNumber(value: $0) }
        loop.calculationMode = .discrete
        loop.duration = spark.duration
        loop.repeatCount = .infinity
        loop.isRemovedOnCompletion = false
        shape.add(loop, forKey: "spark")
    }
}

/// The spark's drawings and when each comes in, read once from the SVG: each
/// `<path id="dN">` and the moment its `@keyframes dN` turns it on.
private struct SparkDrawings {
    static let shared: SparkDrawings? = {
        guard let url = Bundle.main.url(forResource: "claude-spark", withExtension: "svg"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return SparkDrawings(svg: text)
    }()

    /// In the SVG's own space, y down.
    let drawings: [CGPath]
    /// Each drawing's start, as a fraction of the loop, from 0.
    let starts: [Double]
    let duration: Double
    /// All drawings together, so the spark is fitted once and never jumps.
    let bounds: CGRect

    init?(svg: String) {
        var paths: [Int: CGPath] = [:]
        for match in svg.matches(of: /<path id="d(\d+)" d="([^"]*)"/) {
            guard let n = Int(match.1) else { continue }
            paths[n] = PathReader.path(String(match.2))
        }
        var starts: [Int: Double] = [:]
        for chunk in svg.components(separatedBy: "@keyframes d").dropFirst() {
            guard let n = Int(chunk.prefix(while: \.isNumber)),
                  let on = chunk.firstMatch(of: /([\d.]+)%\{opacity:1\}/),
                  let percent = Double(on.1) else { continue }
            starts[n] = percent / 100
        }
        let order = paths.keys.sorted()
        guard !order.isEmpty, order.allSatisfy({ starts[$0] != nil }),
              let seconds = svg.firstMatch(of: /animation-duration:([\d.]+)s/).flatMap({ Double($0.1) }) else { return nil }
        drawings = order.map { paths[$0]! }
        self.starts = order.map { starts[$0]! }
        duration = seconds
        bounds = drawings.reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
    }

    /// The drawings fitted into a square of `side` in a layer's space (y up),
    /// centred.
    func paths(fitting side: CGFloat) -> [CGPath] {
        let scale = side / max(bounds.width, bounds.height)
        var fit = CGAffineTransform(translationX: side / 2, y: side / 2)
            .scaledBy(x: scale, y: -scale)
            .translatedBy(x: -bounds.midX, y: -bounds.midY)
        return drawings.compactMap { $0.copy(using: &fit) }
    }
}

/// SVG path data into a `CGPath`: moves, lines and cubic curves, absolute
/// and relative, which is all the spark uses.
private enum PathReader {
    static func path(_ d: String) -> CGPath {
        let path = CGMutablePath()
        let bytes = Array(d.utf8)
        var i = 0
        var command: UInt8 = 0
        var current = CGPoint.zero
        var start = CGPoint.zero

        func skip() {
            while i < bytes.count, bytes[i] == 0x20 || bytes[i] == 0x2C || bytes[i] == 0x0A || bytes[i] == 0x0D || bytes[i] == 0x09 { i += 1 }
        }
        func number() -> CGFloat? {
            skip()
            let from = i
            if i < bytes.count, bytes[i] == 0x2D || bytes[i] == 0x2B { i += 1 }
            var dot = false
            while i < bytes.count {
                let b = bytes[i]
                if b >= 0x30 && b <= 0x39 { i += 1 }
                else if b == 0x2E && !dot { dot = true; i += 1 }
                else if (b == 0x65 || b == 0x45) && i > from {
                    i += 1
                    if i < bytes.count, bytes[i] == 0x2D || bytes[i] == 0x2B { i += 1 }
                } else { break }
            }
            guard i > from, let value = Double(String(decoding: bytes[from..<i], as: UTF8.self)) else {
                i = from
                return nil
            }
            return CGFloat(value)
        }
        func point(relative: Bool) -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
        }

        while true {
            skip()
            guard i < bytes.count else { break }
            let b = bytes[i]
            if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) {
                command = b
                i += 1
            }
            let relative = command >= 0x61
            switch command | 0x20 {
            case 0x6D: // m
                guard let p = point(relative: relative) else { return path }
                path.move(to: p)
                current = p
                start = p
                command = relative ? 0x6C : 0x4C // pairs after a move are lines
            case 0x6C: // l
                guard let p = point(relative: relative) else { return path }
                path.addLine(to: p)
                current = p
            case 0x68: // h
                guard let x = number() else { return path }
                current.x = relative ? current.x + x : x
                path.addLine(to: current)
            case 0x76: // v
                guard let y = number() else { return path }
                current.y = relative ? current.y + y : y
                path.addLine(to: current)
            case 0x63: // c
                guard let c1 = point(relative: relative), let c2 = point(relative: relative),
                      let p = point(relative: relative) else { return path }
                path.addCurve(to: p, control1: c1, control2: c2)
                current = p
            case 0x7A: // z
                path.closeSubpath()
                current = start
                command = 0 // takes no numbers
            default:
                return path
            }
        }
        return path
    }
}
