import Foundation

/// Times written as editors read them.
public enum Timecode {
    /// Hours, minutes, seconds and frames (`00:01:02:12`), counting whole
    /// frames at the rate's nearest whole number, as non-drop-frame
    /// timecode does.
    public static func string(_ time: Rational, rate: FrameRate) -> String {
        let fps = max(1, Int64(rate.perSecond.seconds.rounded()))
        // Frames elapsed, at the true rate, rounded down.
        let frames = (time / rate.frameDuration)
        let total = frames.numerator / frames.denominator
        let f = total % fps
        let seconds = total / fps
        return String(format: "%02lld:%02lld:%02lld:%02lld", seconds / 3600, (seconds / 60) % 60, seconds % 60, f)
    }

    /// Minutes and seconds with tenths (`1:02.5`), for sound and anything
    /// without a frame rate.
    public static func clock(_ time: Rational) -> String {
        let tenths = Int64((time.seconds * 10).rounded(.down))
        let seconds = tenths / 10
        let minutes = seconds / 60
        if minutes >= 60 {
            return String(format: "%lld:%02lld:%02lld.%lld", minutes / 60, minutes % 60, seconds % 60, tenths % 10)
        }
        return String(format: "%lld:%02lld.%lld", minutes, seconds % 60, tenths % 10)
    }
}
