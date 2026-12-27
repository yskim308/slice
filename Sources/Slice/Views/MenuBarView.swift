import SwiftUI
import SwiftData
import AppKit
import SliceCore

struct MenuBarLabelView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(SliceStore.self) private var store
    @State private var now: Date = Date()

    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var currentSlot: SlotAddress {
        settings.currentLogicalSlot(now: now)
    }

    private var isCurrentSlotLogged: Bool {
        _ = store.revision
        return store.hasEntry(overlapping: currentSlot, durationMinutes: settings.intervalMinutes)
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isCurrentSlotLogged ? "chart.pie.fill" : "clock")
            if settings.showMenuBarSlotLabel {
                Text(TimeSlotMath.formatMinute(currentSlot.startMinute).time)
                    .font(.system(size: 11, design: .monospaced))
            }
            if settings.showUnloggedDot && !isCurrentSlotLogged {
                Text("•")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.orange)
            }
        }
        .onReceive(timer) { date in
            now = date
        }
    }
}

struct MenuBarPopoverView: View {
    @Environment(SliceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var activeSlot: SlotAddress?
    @State private var noteText: String = ""
    @State private var savedFlash: Bool = false
    @FocusState private var isNoteFocused: Bool

    private var activeCategories: [SliceCategory] {
        categories.filter { !$0.isArchived }
    }

    private var categoriesByID: [UUID: CategorySnapshot] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.snapshot) })
    }

    private var allEntrySnapshots: [EntrySnapshot] {
        entries.compactMap(\.snapshot)
    }

    private var targetSlot: SlotAddress {
        activeSlot ?? settings.currentLogicalSlot()
    }

    private var previousSlot: SlotAddress {
        LogicalClock.stepSlot(
            targetSlot,
            by: -1,
            dayStartMinute: settings.dayStartMinute,
            dayEndMinute: settings.dayEndMinute,
            intervalMinutes: settings.intervalMinutes
        )
    }

    private var currentEntry: TimeEntry? {
        dominantEntry(at: targetSlot)
    }

    private var previousEntry: TimeEntry? {
        dominantEntry(at: previousSlot)
    }

    private func dominantEntry(at slot: SlotAddress) -> TimeEntry? {
        let dk = slot.dayKey.rawValue
        let rangeEnd = slot.startMinute + settings.intervalMinutes
        var best: TimeEntry?
        var bestOverlap = 0
        for entry in entries where entry.dayKey == dk {
            let ov = TimeSlotMath.overlapMinutes(
                entryStart: entry.startMinute,
                entryDuration: entry.durationMinutes,
                rangeStart: slot.startMinute,
                rangeEnd: rangeEnd
            )
            if ov > bestOverlap {
                bestOverlap = ov
                best = entry
            }
        }
        return best
    }

    private var todayEntries: [TimeEntry] {
        let key = targetSlot.dayKey.rawValue
        return entries.filter { $0.dayKey == key }
    }

    private var todayTotalMinutes: Int {
        todayEntries.reduce(0) { $0 + $1.durationMinutes }
    }

    private var todaySegments: [(id: UUID, hex: String, minutes: Int)] {
        var map: [UUID: Int] = [:]
        for e in todayEntries {
            if let cid = e.category?.id {
                map[cid, default: 0] += e.durationMinutes
            }
        }
        return categories.compactMap { cat in
            guard let m = map[cat.id], m > 0 else { return nil }
            return (cat.id, cat.colorHex, m)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header with slot stepper
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(targetSlot.dayKey.formattedShort)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(TimeSlotMath.formatRange(startMinute: targetSlot.startMinute, durationMinutes: settings.intervalMinutes))
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                }

                Spacer()

                HStack(spacing: 3) {
                    Button {
                        step(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Now") {
                        activeSlot = settings.currentLogicalSlot()
                        syncNote()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        step(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            // One-click category pills
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ForEach(activeCategories) { cat in
                    CategoryPill(
                        name: cat.name,
                        colorHex: cat.colorHex,
                        shortcutKey: cat.shortcutKey,
                        isSelected: currentEntry?.category?.id == cat.id,
                        isCompact: true
                    ) {
                        store.upsertSlots(
                            [targetSlot],
                            category: cat,
                            note: nil,
                            updateCategory: true,
                            updateNote: false,
                            durationMinutes: settings.intervalMinutes
                        )
                        flashSaved()
                    }
                }
            }

            // Quick note autocomplete
            NoteAutocompleteField(
                text: $noteText,
                placeholder: "What are you doing?",
                preferredCategoryID: currentEntry?.category?.id,
                entries: allEntrySnapshots,
                categoriesByID: categoriesByID,
                isFocused: $isNoteFocused,
                onSelectSuggestion: { suggestion in
                    applyNote(suggestion.text, suggestedCategoryID: suggestion.primaryCategoryID)
                },
                onSubmit: {
                    applyNote(noteText, suggestedCategoryID: nil)
                }
            )

            // Same as previous + Clear + Save feedback
            HStack(spacing: 8) {
                if let prev = previousEntry {
                    Button {
                        store.upsertSlots(
                            [targetSlot],
                            category: prev.category,
                            note: prev.note,
                            updateCategory: true,
                            updateNote: true,
                            durationMinutes: settings.intervalMinutes
                        )
                        noteText = prev.note
                        flashSaved()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.left")
                            Text(prev.note.isEmpty ? (prev.category?.name ?? "Previous") : prev.note)
                                .lineLimit(1)
                        }
                        .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Copy previous slot's category and note")
                }

                Spacer()

                if savedFlash {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                if currentEntry != nil {
                    Button(role: .destructive) {
                        store.clearSlots([targetSlot], durationMinutes: settings.intervalMinutes)
                        noteText = ""
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Clear this slot")
                }

                Button("Save") {
                    applyNote(noteText, suggestedCategoryID: nil)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Divider()

            // Today progress bar
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("\(targetSlot.dayKey.formattedShort) Total")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(TimeSlotMath.formatDuration(minutes: todayTotalMinutes))
                        .font(.caption2.monospacedDigit().weight(.medium))
                }

                GeometryReader { geo in
                    let total = max(1, todayTotalMinutes)
                    HStack(spacing: 1) {
                        if todaySegments.isEmpty {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.primary.opacity(0.08))
                        } else {
                            ForEach(todaySegments, id: \.id) { seg in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color(hex: seg.hex))
                                    .frame(width: max(3, geo.size.width * CGFloat(seg.minutes) / CGFloat(total)))
                            }
                        }
                    }
                }
                .frame(height: 8)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            Divider()

            // Footer
            HStack {
                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Label("Open Slice", systemImage: "macwindow")
                }
                .buttonStyle(.borderless)

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding(14)
        .frame(width: 340)
        .onAppear {
            activeSlot = settings.currentLogicalSlot()
            syncNote()
        }
    }

    private func step(by delta: Int) {
        activeSlot = LogicalClock.stepSlot(
            targetSlot,
            by: delta,
            dayStartMinute: settings.dayStartMinute,
            dayEndMinute: settings.dayEndMinute,
            intervalMinutes: settings.intervalMinutes
        )
        syncNote()
    }

    private func syncNote() {
        noteText = currentEntry?.note ?? ""
    }

    private func applyNote(_ text: String, suggestedCategoryID: UUID?) {
        if currentEntry?.category == nil,
           let cid = suggestedCategoryID,
           let cat = categories.first(where: { $0.id == cid }) {
            store.upsertSlots(
                [targetSlot],
                category: cat,
                note: text,
                updateCategory: true,
                updateNote: true,
                durationMinutes: settings.intervalMinutes
            )
        } else {
            store.upsertSlots(
                [targetSlot],
                category: nil,
                note: text,
                updateCategory: false,
                updateNote: true,
                durationMinutes: settings.intervalMinutes
            )
        }
        flashSaved()
    }

    private func flashSaved() {
        withAnimation { savedFlash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            withAnimation { savedFlash = false }
        }
    }
}
