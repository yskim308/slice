import Foundation

public struct BackupPayload: Codable, Sendable {
    public let version: Int
    public let exportedAt: Date
    public let categories: [CategorySnapshot]
    public let entries: [EntrySnapshot]

    public init(
        version: Int = 1,
        exportedAt: Date = Date(),
        categories: [CategorySnapshot],
        entries: [EntrySnapshot]
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.categories = categories
        self.entries = entries
    }
}

public struct ImportedEntryRow: Sendable, Equatable {
    public let dayKey: DayKey
    public let startMinute: Int
    public let durationMinutes: Int
    public let categoryName: String
    public let note: String

    public init(
        dayKey: DayKey,
        startMinute: Int,
        durationMinutes: Int,
        categoryName: String,
        note: String
    ) {
        self.dayKey = dayKey
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.categoryName = categoryName
        self.note = note
    }
}

public struct WeeklyImportResult: Sendable, Equatable {
    public let rows: [ImportedEntryRow]
    public let detectedIntervalMinutes: Int
    public let discoveredCategories: [String]
    public let dayKeys: [DayKey]
    public let warnings: [String]
}

public enum ImportExportEngine {
    // MARK: - JSON Backup

    public static func encodeBackup(
        categories: [CategorySnapshot],
        entries: [EntrySnapshot]
    ) throws -> Data {
        let payload = BackupPayload(categories: categories, entries: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(payload)
    }

    public static func decodeBackup(_ data: Data) throws -> BackupPayload {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupPayload.self, from: data)
    }

    // MARK: - Tidy CSV

    public static func exportTidyCSV(
        entries: [EntrySnapshot],
        categories: [CategorySnapshot]
    ) -> String {
        let catMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        var lines: [String] = ["date,start_time,start_minute,duration_minutes,category,note"]
        let sorted = entries.sorted {
            if $0.dayKey != $1.dayKey { return $0.dayKey < $1.dayKey }
            return $0.startMinute < $1.startMinute
        }
        for e in sorted {
            let startTime = TimeSlotMath.formatCompact(e.startMinute)
            let catName = e.categoryID.flatMap { catMap[$0] } ?? ""
            lines.append([
                csvEscape(e.dayKey.rawValue),
                csvEscape(startTime),
                String(e.startMinute),
                String(e.durationMinutes),
                csvEscape(catName),
                csvEscape(e.note)
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func parseTidyCSV(_ csv: String) -> [ImportedEntryRow] {
        let table = parseCSVRows(csv)
        guard table.count >= 2 else { return [] }
        let header = table[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        func index(of names: [String]) -> Int? {
            header.firstIndex(where: { names.contains($0) })
        }

        let dateIdx = index(of: ["date", "day", "day_key"]) ?? 0
        let startMinIdx = index(of: ["start_minute", "minute"])
        let startTimeIdx = index(of: ["start_time", "time"])
        let durIdx = index(of: ["duration_minutes", "duration"])
        let catIdx = index(of: ["category", "cat"])
        let noteIdx = index(of: ["note", "activity", "description"])

        var rows: [ImportedEntryRow] = []
        for rawRow in table.dropFirst() {
            guard dateIdx < rawRow.count,
                  let dayKey = DayKey(rawValue: rawRow[dateIdx]) else {
                continue
            }
            var startMinute: Int?
            if let sIdx = startMinIdx, sIdx < rawRow.count,
               let parsed = Int(rawRow[sIdx].trimmingCharacters(in: .whitespaces)) {
                startMinute = parsed
            } else if let tIdx = startTimeIdx, tIdx < rawRow.count {
                let rawTime = rawRow[tIdx].trimmingCharacters(in: .whitespaces)
                let isNext = rawTime.contains("+1")
                let stripped = rawTime.replacingOccurrences(of: "+1", with: "").trimmingCharacters(in: .whitespaces)
                if let parsed = TimeSlotMath.parseTimeHHMM(stripped) {
                    startMinute = isNext ? parsed + 1440 : parsed
                }
            }
            guard let start = startMinute else { continue }
            let duration: Int
            if let dIdx = durIdx, dIdx < rawRow.count,
               let parsed = Int(rawRow[dIdx].trimmingCharacters(in: .whitespaces)), parsed > 0 {
                duration = parsed
            } else {
                duration = 20
            }
            let catName = catIdx.flatMap { $0 < rawRow.count ? rawRow[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil } ?? ""
            let note = noteIdx.flatMap { $0 < rawRow.count ? rawRow[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil } ?? ""
            guard !catName.isEmpty || !note.isEmpty else { continue }

            rows.append(ImportedEntryRow(
                dayKey: dayKey,
                startMinute: start,
                durationMinutes: duration,
                categoryName: catName,
                note: note
            ))
        }
        return rows
    }

    // MARK: - Weekly Google Sheets Template CSV Importer

    /// Attempts to infer a Sunday start `DayKey` from filenames like `261227-270102.csv`.
    public static func inferWeekStartDay(from filename: String) -> DayKey? {
        let pattern = #"(?<!\d)(\d{2})(\d{2})(\d{2})(?!\d)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: filename, range: NSRange(filename.startIndex..., in: filename)),
              let yRange = Range(match.range(at: 1), in: filename),
              let mRange = Range(match.range(at: 2), in: filename),
              let dRange = Range(match.range(at: 3), in: filename),
              let yy = Int(filename[yRange]),
              let mm = Int(filename[mRange]),
              let dd = Int(filename[dRange]) else {
            return nil
        }
        let candidate = DayKey(year: 2000 + yy, month: mm, day: dd)
        guard DayKey(rawValue: candidate.rawValue) != nil else { return nil }
        return candidate.weekStart(weekStartsOnMonday: false)
    }

    /// Parses the user's weekly spreadsheet layout:
    /// Row 1: Time | Sun | Sun Note | Mon | Mon Note | ... | Sat | Sat Note | ... | Interval (min) | 20
    /// Optional Rows: Start Time / End Time
    /// Data Rows: HH:MM | category | note | ...
    public static func parseWeeklySheetCSV(
        _ csv: String,
        weekStartDay: DayKey,
        defaultIntervalMinutes: Int = 20
    ) -> WeeklyImportResult {
        let table = parseCSVRows(csv)
        var warnings: [String] = []
        guard !table.isEmpty else {
            return WeeklyImportResult(rows: [], detectedIntervalMinutes: defaultIntervalMinutes, discoveredCategories: [], dayKeys: [], warnings: ["File is empty."])
        }

        let header = table[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        // Detect interval from header ("Interval (min)" followed by number).
        var interval = defaultIntervalMinutes
        if let idx = header.firstIndex(where: { $0.lowercased().contains("interval") }),
           idx + 1 < header.count,
           let parsed = Int(header[idx + 1]), parsed >= 5 && parsed <= 120 {
            interval = parsed
        }

        // Map day columns (Sun=0..Sat=6).
        let dayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        struct DayColumn {
            let offset: Int
            let catIndex: Int
            let noteIndex: Int?
        }
        var dayColumns: [DayColumn] = []
        for (offset, name) in dayNames.enumerated() {
            if let catIdx = header.firstIndex(where: { $0.lowercased() == name }) {
                let noteIdx: Int?
                if catIdx + 1 < header.count && header[catIdx + 1].lowercased().contains("note") {
                    noteIdx = catIdx + 1
                } else {
                    noteIdx = header.firstIndex(where: { $0.lowercased().hasPrefix(name) && $0.lowercased().contains("note") })
                }
                dayColumns.append(DayColumn(offset: offset, catIndex: catIdx, noteIndex: noteIdx))
            }
        }
        // Fallback: standard B/C, D/E, ..., N/O pairs.
        if dayColumns.isEmpty && header.count >= 15 {
            for offset in 0..<7 {
                dayColumns.append(DayColumn(offset: offset, catIndex: 1 + offset * 2, noteIndex: 2 + offset * 2))
            }
            warnings.append("Day headers not recognized; used standard Sun–Sat columns.")
        }

        let sundayStart = weekStartDay.weekStart(weekStartsOnMonday: false)
        var parsedRows: [ImportedEntryRow] = []
        var seenCategories: [String] = []
        var seenCategoryKeys = Set<String>()
        var seenDays = Set<DayKey>()
        var lastMinute: Int? = nil

        for rawRow in table.dropFirst() {
            guard !rawRow.isEmpty else { continue }
            let timeStr = rawRow[0].trimmingCharacters(in: .whitespacesAndNewlines)
            if timeStr.isEmpty { continue }
            let lowerTime = timeStr.lowercased()
            if lowerTime.hasPrefix("start") || lowerTime.hasPrefix("end") || lowerTime == "time" {
                continue
            }
            guard var minute = TimeSlotMath.parseTimeHHMM(timeStr) else {
                continue
            }
            // Handle past-midnight rollover if times wrap below previous row's time.
            if let prev = lastMinute, minute < prev && minute < 360 {
                minute += 1440
            }
            lastMinute = minute

            for col in dayColumns {
                guard col.catIndex < rawRow.count else { continue }
                let catName = rawRow[col.catIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                let note: String
                if let nIdx = col.noteIndex, nIdx < rawRow.count {
                    note = rawRow[nIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    note = ""
                }
                guard !catName.isEmpty || !note.isEmpty else { continue }

                let day = sundayStart.addingDays(col.offset)
                seenDays.insert(day)
                if !catName.isEmpty {
                    let key = catName.lowercased()
                    if !seenCategoryKeys.contains(key) {
                        seenCategoryKeys.insert(key)
                        seenCategories.append(catName)
                    }
                }
                parsedRows.append(ImportedEntryRow(
                    dayKey: day,
                    startMinute: minute,
                    durationMinutes: interval,
                    categoryName: catName,
                    note: note
                ))
            }
        }

        return WeeklyImportResult(
            rows: parsedRows,
            detectedIntervalMinutes: interval,
            discoveredCategories: seenCategories,
            dayKeys: seenDays.sorted(),
            warnings: warnings
        )
    }

    // MARK: - RFC 4180 CSV Parsing Helpers

    public static func parseCSVRows(_ content: String) -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false

        let chars = Array(content)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if c == "\r" {
                    if i + 1 < chars.count && chars[i + 1] == "\n" {
                        i += 1
                    }
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                } else if c == "\n" {
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                } else {
                    currentField.append(c)
                }
            }
            i += 1
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }
        return rows
    }

    private static func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }
}
