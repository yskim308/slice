import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers
import SliceCore

struct ImportExportView: View {
    @Environment(SliceStore.self) private var store
    @Environment(SettingsStore.self) private var settings

    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var statusMessage: String?
    @State private var statusIsError = false

    // Weekly sheet preview state
    @State private var weeklyCSVContent: String?
    @State private var weeklyFilename: String = ""
    @State private var weeklyStartDay: DayKey = DayKey.today().weekStart(weekStartsOnMonday: false)
    @State private var replaceOnJSONImport = false

    private var weeklyPreview: WeeklyImportResult? {
        guard let content = weeklyCSVContent else { return nil }
        return ImportExportEngine.parseWeeklySheetCSV(
            content,
            weekStartDay: weeklyStartDay,
            defaultIntervalMinutes: settings.intervalMinutes
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Import / Export")
                        .font(.largeTitle.bold())
                    Text("Bring over your existing Google Sheets weekly tabs, or back up your Slice database to JSON or CSV.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if let statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(statusIsError ? Color.red : Color.green)
                        Text(statusMessage)
                            .font(.subheadline)
                        Spacer()
                        Button {
                            self.statusMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill((statusIsError ? Color.red : Color.green).opacity(0.1))
                    )
                }

                // Weekly Google Sheets Importer
                sectionCard(
                    title: "Import Weekly Spreadsheet CSV",
                    subtitle: "Compatible with your Google Sheets template (Sun–Sat columns with Category & Note pairs). Export a weekly tab via File → Download → Comma Separated Values (.csv).",
                    icon: "tablecells"
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Button {
                                chooseWeeklyCSV()
                            } label: {
                                Label(weeklyFilename.isEmpty ? "Choose Sheet CSV..." : "Change File...", systemImage: "doc.badge.plus")
                            }
                            .buttonStyle(.borderedProminent)

                            if !weeklyFilename.isEmpty {
                                Text(weeklyFilename)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            DatePicker(
                                "Week start (Sun)",
                                selection: Binding(
                                    get: { weeklyStartDay.toDate() },
                                    set: { weeklyStartDay = DayKey(date: $0).weekStart(weekStartsOnMonday: false) }
                                ),
                                displayedComponents: .date
                            )
                            .fixedSize()
                        }

                        if let preview = weeklyPreview {
                            VStack(alignment: .leading, spacing: 8) {
                                Divider()
                                HStack(spacing: 16) {
                                    Label("\(preview.rows.count) entries found", systemImage: "checkmark.circle")
                                    Label("\(preview.dayKeys.count) day(s)", systemImage: "calendar")
                                    Label("\(preview.detectedIntervalMinutes) min interval", systemImage: "clock")
                                }
                                .font(.caption.weight(.medium))

                                if !preview.discoveredCategories.isEmpty {
                                    HStack(spacing: 6) {
                                        Text("Categories:")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        ForEach(preview.discoveredCategories, id: \.self) { name in
                                            Text(name)
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                        }
                                    }
                                }

                                ForEach(preview.warnings, id: \.self) { warning in
                                    Text("Note: \(warning)")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }

                                HStack {
                                    Spacer()
                                    Button("Import \(preview.rows.count) Entries") {
                                        let result = store.importRows(preview.rows)
                                        weeklyCSVContent = nil
                                        weeklyFilename = ""
                                        showStatus("Imported \(result.importedEntries) entries (created \(result.createdCategories) new categories).")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(preview.rows.isEmpty)
                                }
                            }
                        }
                    }
                }

                // Export Section
                sectionCard(
                    title: "Export Data",
                    subtitle: "Currently storing \(categories.count) categories and \(entries.count) time entries.",
                    icon: "square.and.arrow.up"
                ) {
                    HStack(spacing: 12) {
                        Button {
                            exportJSONBackup()
                        } label: {
                            Label("Export JSON Backup", systemImage: "curlybraces")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            exportTidyCSV()
                        } label: {
                            Label("Export Tidy CSV", systemImage: "tablecells.badge.ellipsis")
                        }
                        .buttonStyle(.bordered)
                    }
                }

                // Import JSON / Tidy CSV
                sectionCard(
                    title: "Restore Backup or Import Tidy CSV",
                    subtitle: "Import a Slice JSON backup or a normalized CSV exported from Slice.",
                    icon: "square.and.arrow.down"
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Replace existing data on JSON restore", isOn: $replaceOnJSONImport)
                            .font(.subheadline)

                        HStack(spacing: 12) {
                            Button {
                                importJSONBackup()
                            } label: {
                                Label("Import JSON Backup...", systemImage: "curlybraces")
                            }
                            .buttonStyle(.bordered)

                            Button {
                                importTidyCSV()
                            } label: {
                                Label("Import Tidy CSV...", systemImage: "doc.text")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .padding(24)
        }
    }

    private func sectionCard<Content: View>(
        title: String,
        subtitle: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.headline)
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - File Panels

    private func chooseWeeklyCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            weeklyCSVContent = content
            weeklyFilename = url.lastPathComponent
            if let inferred = ImportExportEngine.inferWeekStartDay(from: url.lastPathComponent) {
                weeklyStartDay = inferred
            }
        } catch {
            showStatus("Could not read CSV file: \(error.localizedDescription)", isError: true)
        }
    }

    private func exportJSONBackup() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "slice-backup-\(DayKey.today().rawValue).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let snaps = SliceStore.snapshots(categories: categories, entries: entries)
            let data = try ImportExportEngine.encodeBackup(categories: snaps.categories, entries: snaps.entries)
            try data.write(to: url, options: .atomic)
            showStatus("Exported JSON backup to \(url.lastPathComponent).")
        } catch {
            showStatus("Export failed: \(error.localizedDescription)", isError: true)
        }
    }

    private func exportTidyCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "slice-entries-\(DayKey.today().rawValue).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let snaps = SliceStore.snapshots(categories: categories, entries: entries)
            let csv = ImportExportEngine.exportTidyCSV(entries: snaps.entries, categories: snaps.categories)
            try csv.write(to: url, atomically: true, encoding: .utf8)
            showStatus("Exported \(snaps.entries.count) entries to \(url.lastPathComponent).")
        } catch {
            showStatus("CSV export failed: \(error.localizedDescription)", isError: true)
        }
    }

    private func importJSONBackup() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let payload = try ImportExportEngine.decodeBackup(data)
            let res = store.importBackup(payload, replaceExisting: replaceOnJSONImport)
            showStatus("Imported \(res.entries) entries and \(res.categories) new categories from JSON.")
        } catch {
            showStatus("JSON import failed: \(error.localizedDescription)", isError: true)
        }
    }

    private func importTidyCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let csv = try String(contentsOf: url, encoding: .utf8)
            let rows = ImportExportEngine.parseTidyCSV(csv)
            guard !rows.isEmpty else {
                showStatus("No valid entries found in CSV.", isError: true)
                return
            }
            let res = store.importRows(rows)
            showStatus("Imported \(res.importedEntries) entries (created \(res.createdCategories) new categories).")
        } catch {
            showStatus("CSV import failed: \(error.localizedDescription)", isError: true)
        }
    }

    private func showStatus(_ message: String, isError: Bool = false) {
        statusMessage = message
        statusIsError = isError
    }
}
