import AppKit
import SwiftUI
import Theme
import ThreadExport
import ThreadModel
import UniformTypeIdentifiers

/// What the export dialog's rows hold while it is up. The kind, size and
/// sound are remembered for the next export.
@MainActor
@Observable
final class ExportForm {
    enum Stretch: Hashable { case whole, selected }

    var kind: ExportSettings.Kind {
        didSet { UserDefaults.standard.set(kind.rawValue, forKey: "ExportKind") }
    }
    var size: ExportSettings.Size {
        didSet { UserDefaults.standard.set(size.rawValue, forKey: "ExportSize") }
    }
    var stretch: Stretch = .whole
    var sound: Bool {
        didSet { UserDefaults.standard.set(sound, forKey: "ExportSound") }
    }

    init(selectionExists: Bool) {
        let defaults = UserDefaults.standard
        kind = defaults.string(forKey: "ExportKind").flatMap(ExportSettings.Kind.init(rawValue:)) ?? .share
        size = defaults.string(forKey: "ExportSize").flatMap(ExportSettings.Size.init(rawValue:)) ?? .full
        sound = defaults.object(forKey: "ExportSound") as? Bool ?? true
        stretch = selectionExists ? .selected : .whole
    }

    func settings(_ editor: EditorModel) -> ExportSettings {
        let range = stretch == .selected ? editor.selectedRange ?? .zero..<editor.sequenceEnd : .zero..<editor.sequenceEnd
        return ExportSettings(kind: kind, size: size, range: range, sound: sound)
    }

    /// "3840 × 2160 · 25 fps · HDR HLG · MP4 · 00:01:12:04"
    func summary(_ editor: EditorModel) -> String {
        let s = settings(editor)
        let format = editor.sequence.format
        let pixels = s.pixels(for: format)
        return "\(pixels.width) × \(pixels.height) · \(format.frameRate) fps · \(s.dynamicRange(for: format).label) · "
            + "\(kind.fileExtension.uppercased()) · \(Timecode.string(s.range.upperBound - s.range.lowerBound, rate: format.frameRate))"
    }
}

/// The export dialog's rows (Thread DS page 240:2): Kind, Size, Range, the
/// sound, and a line saying what will be made.
struct ExportFormView: View {
    let editor: EditorModel
    @Bindable var form: ExportForm

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.formRowGap) {
            row("Kind") {
                SegmentRow(selection: form.kind, options: ExportSettings.Kind.allCases, title: \.title) { form.kind = $0 }
                    .help(Self.kindHelp(form.kind))
            }
            row("Size") {
                SegmentRow(selection: form.size, options: ExportSettings.Size.allCases, title: \.title) { form.size = $0 }
                    .help("Full is the sequence's own size. 1080p and 720p make it smaller, never bigger")
            }
            row("Range") {
                SegmentRow(selection: form.stretch, options: editor.selectedRange == nil ? [.whole] : [.whole, .selected],
                           title: { $0 == .whole ? "Whole sequence" : "Selected clips" }) { form.stretch = $0 }
                    .help("Selected clips runs from the start of the first selected clip to the end of the last")
            }
            row("") {
                CheckRow(label: "Include sound", isOn: form.sound) { form.sound.toggle() }
            }
            row("") {
                Text(form.summary(editor))
                    .font(ThemeFont.label)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
                    .help("What the export will make: size, frame rate, SDR or HDR, file type and length")
            }
        }
    }

    private func row(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: Theme.space8) {
            Text(label)
                .font(ThemeFont.label)
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: Theme.labelWidth, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: Theme.control)
    }

    static func kindHelp(_ kind: ExportSettings.Kind) -> String {
        switch kind {
        case .share: "Share: H.264 in an MP4, small and plays anywhere. Always SDR: an HDR sequence is brought down to SDR"
        case .best: "Best: HEVC in an MP4, smaller for its quality than Share, and keeps HDR"
        case .edit: "Edit: ProRes 422 HQ in a MOV, large, for opening in other editing apps. Keeps HDR"
        }
    }
}

extension EditorModel {
    /// File > Export: the dialog, then where to save, then the export in
    /// the background.
    func askToExport(in window: NSWindow?) {
        guard !export.isRunning, sequenceEnd > .zero else { return }
        let form = ExportForm(selectionExists: selectedRange != nil)
        Dialog.form("Export", width: Theme.dialogFormWidth, [
            .init(title: "Cancel", isCancel: true) {},
            .init(title: "Export\u{2026}", kind: .primary, isDefault: true) { [weak self] in
                guard let self else { return }
                chooseWhere(form.settings(self), in: window)
            },
        ]) {
            ExportFormView(editor: self, form: form)
        }
    }

    private func chooseWhere(_ settings: ExportSettings, in window: NSWindow?) {
        let missingFiles = missingNames(in: settings.range, sound: settings.sound)
        guard missingFiles.isEmpty else {
            let names = missingFiles.prefix(3).joined(separator: ", ") + (missingFiles.count > 3 ? " and \(missingFiles.count - 3) more" : "")
            Dialog.ask("Some files cannot be found", "\(names) cannot be found, so the export cannot include them. Find them again, then export.",
                       [.init(title: "OK", kind: .primary, isDefault: true, isCancel: true) {}])
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name.isEmpty ? sequence.name : name).\(settings.kind.fileExtension)"
        panel.allowedContentTypes = [settings.kind == .edit ? .quickTimeMovie : .mpeg4Movie]
        panel.canCreateDirectories = true
        if UserDefaults.standard.string(forKey: "NSNavLastRootDirectory") == nil {
            panel.directoryURL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
        }
        let save: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, var url = panel.url else { return }
            // The file always ends in its type, whatever was typed.
            if url.pathExtension.lowercased() != settings.kind.fileExtension { url.appendPathExtension(settings.kind.fileExtension) }
            self?.startExport(settings, to: url)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: save) } else { save(panel.runModal()) }
    }
}

/// Thread / Export status (Thread DS page 240:2), in the timeline's bar:
/// the export under way with its share done and a stop button, then
/// Exported with Show in Finder, or Export failed with the reason in its
/// tooltip.
struct ExportStatus: View {
    let run: ExportRun

    var body: some View {
        if let state = run.state {
            HStack(spacing: Theme.space8) {
                switch state {
                case .running(let fraction):
                    Text("Exporting \(Int(fraction * 100))%")
                        .font(ThemeFont.labelMedium)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkPrimary)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.borderControl)
                        Capsule().fill(Theme.fillAccent)
                            .frame(width: Theme.exportTrackWidth * fraction)
                    }
                    .frame(width: Theme.exportTrackWidth, height: Theme.exportTrackHeight)
                    IconButton(icon: .close, help: "Stop Exporting") { run.cancel() }
                case .done:
                    Text("Exported")
                        .font(ThemeFont.labelMedium)
                        .foregroundStyle(Theme.inkPrimary)
                    PillButton(title: "Show in Finder", kind: .ghost, height: Theme.exportStatus) { run.showInFinder() }
                        .padding(.trailing, Theme.space4)
                case .failed(let why):
                    Text("Export failed")
                        .font(ThemeFont.labelMedium)
                        .foregroundStyle(Theme.inkDanger)
                        .help(why)
                    IconButton(icon: .close, help: "Dismiss") { run.dismiss() }
                }
            }
            .padding(.leading, Theme.space10)
            .frame(height: Theme.exportStatus)
            .background(Capsule().fill(Theme.fillHighlight))
            .transition(.opacity)
        }
    }
}
