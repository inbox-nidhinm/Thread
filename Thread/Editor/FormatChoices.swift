import ThreadModel

/// The sizes and frame rates offered by name, in Project Settings and for
/// new projects in Settings.
enum FormatChoices {
    static let sizes: [(name: String, width: Int, height: Int)] = [
        ("4K UHD", 3840, 2160), ("4K DCI", 4096, 2160), ("QHD 1440", 2560, 1440), ("HD 1080", 1920, 1080), ("HD 720", 1280, 720),
        ("Vertical 4K", 2160, 3840), ("Vertical 1080", 1080, 1920), ("Portrait 4:5", 1080, 1350), ("Square 1080", 1080, 1080),
    ]
    static let rates: [FrameRate] = [.film, .fps24, .fps25, .ntsc30, .fps30, .fps50, .ntsc60, .fps60]
    static let ranges: [DynamicRange] = [.sdr, .hlg, .pq]

    static func name(of format: SequenceFormat) -> String {
        sizes.first { $0.width == format.width && $0.height == format.height }?.name ?? "Custom"
    }
}
