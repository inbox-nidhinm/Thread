import AVFoundation
import Foundation

/// The short pieces of sound heard as the playhead is moved by hand, as
/// Final Cut Pro's audio skimming plays them.
///
/// Asking for one never waits: it only notes where the playhead is. The
/// pieces are read and played on a queue of their own, one after another,
/// each from wherever the playhead has got to by then, so a fast scrub
/// skips the places between instead of falling behind.
///
/// They are played by an engine that keeps running while the scrub goes on.
/// Playing them through the player's synchronizer stopped and started the
/// Mac's sound queue for every piece, and waited for it on the main thread:
/// up to 0.36 seconds a move (22 December 2026).
public final class ScrubSound: @unchecked Sendable {
    /// How long a piece is, in seconds.
    public static let length = 0.08
    /// How long before a piece ends the next is read, so they meet.
    private static let ahead = 0.02
    /// How long after the last piece the engine rests.
    private static let rest = 2.0

    private let lock = NSLock()
    /// Where the playhead is and what is heard there, not yet played.
    private var waiting: (sources: [SoundSource], time: Double)?
    private var isGoing = false
    /// Raised by every ask and stop, so a rest or a piece from before one
    /// knows it is out of date.
    private var asks = 0

    private let queue = DispatchQueue(label: "Thread.scrub", qos: .userInteractive)
    private let play: @Sendable (AVAudioPCMBuffer) -> Void
    private let halt: @Sendable () -> Void
    private let sleep: @Sendable () -> Void

    public convenience init() {
        let output = ScrubOutput()
        self.init(play: { output.play($0) }, halt: { output.halt() }, sleep: { output.sleep() })
    }

    /// With somewhere else for the pieces to go, for tests.
    init(play: @escaping @Sendable (AVAudioPCMBuffer) -> Void, halt: @escaping @Sendable () -> Void = {},
         sleep: @escaping @Sendable () -> Void = {}) {
        self.play = play
        self.halt = halt
        self.sleep = sleep
    }

    /// The playhead is at `time`: a piece from there is played next.
    public func move(to time: Double, in sources: [SoundSource]) {
        lock.lock()
        defer { lock.unlock() }
        waiting = (sources, time)
        asks += 1
        guard !isGoing else { return }
        isGoing = true
        queue.async { self.step() }
    }

    /// Silent at once: the sequence is played, or closed.
    public func stop() {
        lock.lock()
        waiting = nil
        asks += 1
        lock.unlock()
        queue.async { self.halt() }
    }

    private func step() {
        lock.lock()
        let next = waiting, ask = asks
        waiting = nil
        if next == nil { isGoing = false }
        lock.unlock()
        guard let next else {
            queue.asyncAfter(deadline: .now() + Self.rest) {
                if self.isCurrent(ask) { self.sleep() }
            }
            return
        }
        let piece = Self.piece(next.sources, at: next.time)
        // Stopped while it was read: not played.
        if let piece, !wasStopped(since: ask) { play(piece) }
        queue.asyncAfter(deadline: .now() + (piece == nil ? 0 : Self.length - Self.ahead)) { self.step() }
    }

    private func isCurrent(_ ask: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return asks == ask
    }

    /// Asked again since is fine, and leaves something waiting; a stop does
    /// not.
    private func wasStopped(since ask: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return asks != ask && waiting == nil
    }

    static let format = AVAudioFormat(standardFormatWithSampleRate: MixReader.rate, channels: 2)!

    /// The mix from `time`, faded at both ends. Nil where nothing is heard.
    static func piece(_ sources: [SoundSource], at time: Double) -> AVAudioPCMBuffer? {
        let end = time + length
        // Only what sounds there, so silence costs nothing.
        let near = sources.filter { $0.start < end && time < $0.start + $0.duration }
        guard !near.isEmpty, let reader = MixReader(near, from: time, length: length) else { return nil }
        defer { reader.cancel() }
        var samples: [Float] = []
        while let next = reader.next() { samples += MixReader.floats(in: next.buffer) }
        let frames = samples.count / 2
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let sides = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        for f in 0..<frames {
            sides[0][f] = samples[f * 2]
            sides[1][f] = samples[f * 2 + 1]
        }
        return buffer
    }
}

/// The engine the pieces are played by; touched only on `ScrubSound`'s
/// queue, and made with the first piece.
private final class ScrubOutput: @unchecked Sendable {
    private var made: (engine: AVAudioEngine, player: AVAudioPlayerNode)?

    func play(_ buffer: AVAudioPCMBuffer) {
        let (engine, player) = made ?? make()
        made = (engine, player)
        // Also after a rest, or when the Mac's output changed under it.
        if !engine.isRunning {
            player.stop()
            guard (try? engine.start()) != nil else { return }
        }
        player.scheduleBuffer(buffer)
        if !player.isPlaying { player.play() }
    }

    func halt() { made?.player.stop() }

    func sleep() {
        made?.player.stop()
        made?.engine.pause()
    }

    private func make() -> (AVAudioEngine, AVAudioPlayerNode) {
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: ScrubSound.format)
        return (engine, player)
    }
}
