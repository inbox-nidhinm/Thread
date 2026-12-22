import SwiftUI
import Theme
import ThreadModel

/// The project's earlier versions, in the inspector's place: a click shows
/// one in the viewer, the timeline and the library, and Restore makes it the
/// project. Current is the project as it is.
struct VersionsPanel: View {
    let editor: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.space6) {
                Text("Version History")
                    .font(ThemeFont.labelStrong)
                    .foregroundStyle(Theme.inkPrimary)
                Spacer(minLength: 0)
                IconButton(icon: .close, help: "Close (Escape)") { editor.closeVersions() }
            }
            .padding(.leading, Theme.panelPad)
            .padding(.trailing, Theme.space8)
            .frame(height: Theme.barRow)
            PanelDivider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    VersionRow(title: "Current", isOn: editor.version == nil) { editor.show(nil) }
                        .padding(.top, Theme.space4)
                    ForEach(days, id: \.day) { day in
                        SectionHeader(title: Self.name(day.day))
                        ForEach(day.versions) { version in
                            VersionRow(title: version.date.formatted(date: .omitted, time: .shortened),
                                       detail: version.isKept ? "Saved" : nil, isOn: editor.version == version) { editor.show(version) }
                        }
                    }
                }
                .padding(.bottom, Theme.space4)
            }
            PanelDivider()
            PanelButton(title: "Restore", disabled: editor.version == nil) { editor.restoreVersion() }
                .help("Makes this version the project. The project as it is now is kept as a version, and Undo brings it back.")
                .padding(Theme.panelPad)
        }
    }

    private var days: [(day: Date, versions: [ProjectVersion])] {
        Dictionary(grouping: editor.versions ?? []) { Calendar.current.startOfDay(for: $0.date) }
            .map { ($0.key, $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.day > $1.day }
    }

    /// Today, Yesterday, or the date.
    private static func name(_ day: Date) -> String {
        let format = DateFormatter()
        format.dateStyle = .medium
        format.doesRelativeDateFormatting = true
        return format.string(from: day)
    }
}

/// A version, as a row of the media list is drawn.
private struct VersionRow: View {
    let title: String
    var detail: String?
    let isOn: Bool
    let pick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: Theme.space6) {
                Text(title)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkPrimary)
                Spacer(minLength: 0)
                if let detail { Text(detail).foregroundStyle(Theme.inkSecondary) }
            }
            .font(ThemeFont.label)
            .padding(.horizontal, Theme.space8)
            .frame(height: Theme.panelRow)
            .background(RoundedRectangle(cornerRadius: Theme.radiusRow)
                .fill(isOn ? Theme.timelineRowSelected : hovering ? Theme.fillHighlight : .clear))
            .padding(.horizontal, Theme.space4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
