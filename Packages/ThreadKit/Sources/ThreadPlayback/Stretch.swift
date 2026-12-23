import AudioToolbox
import AVFoundation

/// Sound played faster or slower with its pitch kept, through Apple's
/// time-stretch unit, which is handed footage only as it asks for it.
///
/// `AVAssetReader` can stretch by itself, but on a busy Mac it now and then
/// began late, by up to a fifth of a second, a different amount each time and
/// without saying so (23 December 2026). Asked step by step, the unit gives
/// the same sound every time, late by an amount it tells, which is dropped.
///
/// The unit rounds its speed to 1/512 without saying so, and drifts from the
/// picture at any other (a third of a second in five minutes). So it is only
/// ever given speeds it can hold, the one before or after the real one, a
/// step at a time, whichever keeps the footage nearest to where it belongs.
final class Stretch {
    /// Fills stereo frames of the footage, one channel at a time.
    typealias Footage = (_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ count: Int) -> Void

    /// The slowest and fastest one unit goes. Slower than that takes two.
    private static let slowest = 1.0 / 32
    private static let step = 1024
    private static let finest = 512.0

    private let unit: AUAudioUnit
    private let rate: AUParameter
    private let speed: Double
    /// Frames handed over, and frames of footage they should have used.
    private var given = 0.0
    private var used = 0.0
    private let render: AURenderBlock
    private let pull: AURenderPullInputBlock
    private let out: AVAudioPCMBuffer
    private var time = AudioTimeStamp()

    init?(speed: Double, footage: @escaping Footage) {
        var speed = speed, footage = footage
        if speed < Self.slowest {
            speed = speed.squareRoot()
            guard let first = Stretch(speed: speed, footage: footage) else { return nil }
            var waiting: [Float] = [], index = 0
            footage = { left, right, count in
                for f in 0..<count {
                    if index >= waiting.count {
                        waiting = first.next()
                        index = 0
                    }
                    guard index < waiting.count else {
                        left[f] = 0
                        right[f] = 0
                        continue
                    }
                    left[f] = waiting[index]
                    right[f] = waiting[index + 1]
                    index += 2
                }
            }
        }
        let kind = AudioComponentDescription(componentType: kAudioUnitType_FormatConverter, componentSubType: kAudioUnitSubType_NewTimePitch,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: MixReader.rate, channels: 2),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.step)),
              let unit = try? AUAudioUnit(componentDescription: kind), unit.inputBusses.count > 0, unit.outputBusses.count > 0,
              let rate = unit.parameterTree?.parameter(withAddress: AUParameterAddress(kNewTimePitchParam_Rate))
        else { return nil }
        do {
            try unit.inputBusses[0].setFormat(format)
            try unit.outputBusses[0].setFormat(format)
            unit.inputBusses[0].isEnabled = true
            unit.maximumFramesToRender = AUAudioFrameCount(Self.step)
            rate.value = AUValue(speed)
            try unit.allocateRenderResources()
        } catch { return nil }
        let give = footage
        pull = { _, _, count, _, list in
            let channels = UnsafeMutableAudioBufferListPointer(list)
            guard channels.count == 2, let left = channels[0].mData, let right = channels[1].mData else { return kAudioUnitErr_FormatNotSupported }
            give(left.assumingMemoryBound(to: Float.self), right.assumingMemoryBound(to: Float.self), Int(count))
            return noErr
        }
        self.unit = unit
        self.rate = rate
        self.speed = speed
        self.out = out
        render = unit.renderBlock
        time.mFlags = .sampleTimeValid
        // What the unit holds back, which depends on the speed.
        late = Int((unit.latency * MixReader.rate).rounded())
    }

    deinit { unit.deallocateRenderResources() }

    /// Frames still to drop before the first that counts.
    private var late: Int

    /// Drops the next `frames`.
    func skip(_ frames: Int) { late += frames }

    /// The next frames, interleaved; empty only when the unit fails.
    func next() -> [Float] {
        while true {
            out.frameLength = AVAudioFrameCount(Self.step)
            let step = Double(Self.step)
            let held = ((speed * (given + step) - used) / step * Self.finest).rounded() / Self.finest
            rate.value = AUValue(held)
            given += step
            used += held * step
            var flags = AudioUnitRenderActionFlags()
            guard render(&flags, &time, AUAudioFrameCount(Self.step), 0, out.mutableAudioBufferList, pull) == noErr,
                  let channels = out.floatChannelData else { return [] }
            time.mSampleTime += Double(Self.step)
            let dropped = min(late, Self.step)
            late -= dropped
            guard dropped < Self.step else { continue }
            var frames = [Float](repeating: 0, count: (Self.step - dropped) * 2)
            for f in dropped..<Self.step {
                frames[(f - dropped) * 2] = channels[0][f]
                frames[(f - dropped) * 2 + 1] = channels[1][f]
            }
            return frames
        }
    }
}
