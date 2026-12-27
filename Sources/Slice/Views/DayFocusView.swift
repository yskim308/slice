import SwiftUI
import SwiftData
import Charts
import SliceCore

struct DayFocusView: View {
    @Binding var selectedDay: DayKey

    @Environment(SliceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var selectedSlots: Set<SlotAddress> = []
    @State private var anchorSlot: SlotAddress?
    @State private var noteText: String = ""
    @State private var showDatePicker = false

    @FocusState private var isNoteFieldFocused: Bool
    @FocusState private var isListFocused: Bool

    private var activeCategories: [SliceCategory] {
        categories.filter { !$0.isArchived }
    }

    private var categoriesByID: [UUID: CategorySnapshot] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.snapshot) })
    }

    private var allEntrySnapshots: [EntrySnapshot] {
        entries.compactMap(\.snapshot)
    }

    private var slots: [Int] {
        settings.slotsForDay
    }

    private var currentLogicalSlot: SlotAddress {
        settings.currentLogicalSlot()
    }

    private var dayEntryLookup: [Int: TimeEntry] {
        let key = selectedDay.rawValue
        var map: [Int: TimeEntry] = [:]
        for entry in entries where entry.dayKey == key {
            map[entry.startMinute] = entry
        }
        return map
    }

    private var dailyReport: AnalyticsReport {
        let filter = AnalyticsFilter(
            startDay: selectedDay,
            endDay: selectedDay,
            timeStartMinute: settings.dayStartMinute,
            timeEndMinute: settings.dayEndMinute
        )
        return AnalyticsEngine.compute(
            entries: allEntrySnapshots,
            categories: categories.map(\.snapshot),
            filter: filter,
            weekStartsOnMonday: settings.weekStartsOnMonday
        )
    }

    private var selectedCategoryIDForBar: UUID? {
        guard let first = selectedSlots.sorted().first else { return nil }
        return dayEntryLookup[first.startMinute]?.category?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            HStack(spacing: 0) {
                // Left: Expanded discrete timeline
                VStack(spacing: 0) {
                    timelineList
                        .focusable()
                        .focused($isListFocused)
                        .focusEffectDisabled()
                        .onKeyPress { handleKeyPress($0) }

                    if !selectedSlots.isEmpty {
                        SlotEditorBar(
                            selectedSlots: selectedSlots.sorted(),
                            activeCategories: activeCategories,
                            allEntriesSnapshots: allEntrySnapshots,
                            categoriesByID: categoriesByID,
                            intervalMinutes: settings.intervalMinutes,
                            currentCategoryID: selectedCategoryIDForBar,
                            noteText: $noteText,
                            isNoteFocused: $isNoteFieldFocused,
                            onAssignCategory: { cat in
                                store.upsertSlots(
                                    Array(selectedSlots),
                                    category: cat,
                                    note: nil,
                                    updateCategory: true,
                                    updateNote: false,
                                    durationMinutes: settings.intervalMinutes,
                                    actionName: "Assign Category"
                                )
                            },
                            onApplyNote: { text, suggestedCatID in
                                applyNote(text, suggestedCategoryID: suggestedCatID)
                            },
                            onFillDown: fillDown,
                            onClear: {
                                store.clearSlots(Array(selectedSlots))
                                noteText = ""
                            },
                            onDismiss: {
                                selectedSlots.removeAll()
                                anchorSlot = nil
                                isNoteFieldFocused = false
                            }
                        )
                    }
                }
                .frame(maxWidth: .infinity)

                Divider()

                // Right: Daily diagnostic summary
                diagnosticSidebar
                    .frame(width: 310)
            }
        }
        .onAppear {
            isListFocused = true
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Button {
                    selectedDay = selectedDay.addingDays(-1)
                    selectedSlots.removeAll()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Today") {
                    selectedDay = currentLogicalSlot.dayKey
                    selectedSlots.removeAll()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    selectedDay = selectedDay.addingDays(1)
                    selectedSlots.removeAll()
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button {
                showDatePicker.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(selectedDay.formattedLong)
                        .font(.title3.weight(.semibold))
                    Image(systemName: "calendar")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showDatePicker) {
                DatePicker(
                    "Jump to date",
                    selection: Binding(
                        get: { selectedDay.toDate() },
                        set: { newDate in
                            selectedDay = DayKey(date: newDate)
                            showDatePicker = false
                            selectedSlots.removeAll()
                        }
                    ),
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                .padding(12)
            }

            Spacer()

            HStack(spacing: 3) {
                Button {
                    store.undo()
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.canUndo)
                .help(store.undoActionName.map { "Undo \($0) (⌘Z)" } ?? "Undo (⌘Z)")

                Button {
                    store.redo()
                } label: {
                    Image(systemName: "arrow.uturn.forward")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.canRedo)
                .help(store.redoActionName.map { "Redo \($0) (⇧⌘Z)" } ?? "Redo (⇧⌘Z)")
            }

            Text("\(TimeSlotMath.formatDuration(minutes: dailyReport.totalMinutes)) logged")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var timelineList: some View {
        let lookup = dayEntryLookup
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(slots.enumerated()), id: \.element) { idx, minute in
                        let address = SlotAddress(dayKey: selectedDay, startMinute: minute)
                        let entry = lookup[minute]
                        let isSelected = selectedSlots.contains(address)
                        let isCurrent = address == currentLogicalSlot
                        let isMidnight = minute == 1440
                        let formatted = TimeSlotMath.formatMinute(minute)

                        VStack(spacing: 0) {
                            if isMidnight {
                                HStack(spacing: 8) {
                                    Rectangle().fill(Color.orange.opacity(0.6)).frame(height: 1.5)
                                    Text("NEXT DAY · 00:00")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color.orange)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                                    Rectangle().fill(Color.orange.opacity(0.6)).frame(height: 1.5)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 24)
                                .background(Color.orange.opacity(0.05))
                            }

                            HStack(spacing: 12) {
                                // Time column
                                HStack(spacing: 4) {
                                    Text(formatted.time)
                                        .font(.system(size: 12, weight: minute % 60 == 0 ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(isMidnight ? Color.orange : (minute % 60 == 0 ? Color.primary : Color.secondary))
                                    if formatted.isNextDay {
                                        Text("+1")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(Color.orange)
                                    }
                                }
                                .frame(width: 72, alignment: .leading)

                                // Category menu pill
                                Menu {
                                    ForEach(activeCategories) { cat in
                                        Button {
                                            store.upsertSlots(
                                                [address],
                                                category: cat,
                                                note: nil,
                                                updateCategory: true,
                                                updateNote: false,
                                                durationMinutes: settings.intervalMinutes,
                                                actionName: "Assign Category"
                                            )
                                        } label: {
                                            Text(cat.shortcutKey.map { "\($0) · \(cat.name)" } ?? cat.name)
                                        }
                                    }
                                    if entry != nil {
                                        Divider()
                                        Button("Clear", role: .destructive) {
                                            store.clearSlots([address])
                                        }
                                    }
                                } label: {
                                    if let cat = entry?.category {
                                        CategoryPill(name: cat.name, colorHex: cat.colorHex, isCompact: true)
                                    } else {
                                        Text("—")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                            .frame(width: 70, alignment: .leading)
                                    }
                                }
                                .menuStyle(.borderlessButton)
                                .frame(width: 112, alignment: .leading)

                                // Note
                                Text(entry?.note.isEmpty == false ? (entry?.note ?? "") : (entry?.category == nil ? "" : "No note"))
                                    .font(.system(size: 13))
                                    .foregroundStyle(entry?.note.isEmpty == false ? Color.primary : Color.secondary.opacity(0.45))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                if isCurrent {
                                    Text("NOW")
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color.orange)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.orange.opacity(0.15)))
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 30)
                            .background(rowBackground(entry: entry, isSelected: isSelected))
                            .overlay(alignment: .leading) {
                                if let hex = entry?.category?.colorHex {
                                    Rectangle()
                                        .fill(Color.sliceAccent(hex: hex, colorScheme: colorScheme))
                                        .frame(width: 3.5)
                                }
                            }
                            .overlay {
                                if isSelected {
                                    Rectangle().strokeBorder(Color.accentColor, lineWidth: 1.8)
                                } else if isCurrent {
                                    Rectangle().strokeBorder(Color.orange.opacity(0.75), lineWidth: 1.2)
                                }
                            }
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(minute % 60 == 0 ? Color.primary.opacity(0.14) : Color.primary.opacity(0.05))
                                    .frame(height: minute % 60 == 0 ? 1 : 0.5)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                handleTap(address: address, rowIdx: idx)
                            }
                        }
                        .id(minute)
                    }
                }
            }
            .onAppear {
                if slots.contains(currentLogicalSlot.startMinute) && selectedDay == currentLogicalSlot.dayKey {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        proxy.scrollTo(currentLogicalSlot.startMinute, anchor: .center)
                    }
                }
            }
        }
    }

    private func rowBackground(entry: TimeEntry?, isSelected: Bool) -> Color {
        if isSelected {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.1)
        }
        if let hex = entry?.category?.colorHex {
            return Color.sliceFill(hex: hex, colorScheme: colorScheme).opacity(colorScheme == .dark ? 0.65 : 0.55)
        }
        return Color.clear
    }

    private var diagnosticSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Daily Diagnostic")
                        .font(.headline)
                    Text("\(dailyReport.totalMinutes) min logged · \(Int((dailyReport.coveragePercent * 100).rounded()))% of day window")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if dailyReport.categoryTotals.isEmpty {
                    ContentUnavailableView(
                        "Empty Day",
                        systemImage: "sun.max",
                        description: Text("Click a row and press 1–9 to assign a category.")
                    )
                    .padding(.vertical, 24)
                } else {
                    ZStack {
                        Chart(dailyReport.categoryTotals) { item in
                            SectorMark(
                                angle: .value("Minutes", item.minutes),
                                innerRadius: .ratio(0.62),
                                angularInset: 1.5
                            )
                            .cornerRadius(4)
                            .foregroundStyle(Color(hex: item.colorHex))
                        }
                        .frame(height: 190)

                        VStack(spacing: 2) {
                            Text(TimeSlotMath.formatHours(minutes: dailyReport.totalMinutes))
                                .font(.title2.bold().monospacedDigit())
                            Text("logged")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Categories")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(dailyReport.categoryTotals) { item in
                            HStack(spacing: 8) {
                                CategorySwatchDot(colorHex: item.colorHex, size: 10)
                                Text(item.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                Spacer()
                                Text(TimeSlotMath.formatDuration(minutes: item.minutes))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text("\(Int((item.percentage * 100).rounded()))%")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .frame(width: 34, alignment: .trailing)
                            }
                        }
                    }

                    if dailyReport.longestStreakMinutes > 0, let streakName = dailyReport.longestStreakCategoryName {
                        HStack {
                            Label("Best \(streakName) streak", systemImage: "flame.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(TimeSlotMath.formatDuration(minutes: dailyReport.longestStreakMinutes))
                                .font(.caption.weight(.semibold).monospacedDigit())
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Activities")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if dailyReport.topNotes.isEmpty {
                            Text("No notes logged today.")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        } else {
                            ForEach(dailyReport.topNotes) { note in
                                HStack(spacing: 8) {
                                    CategorySwatchDot(colorHex: note.primaryColorHex, size: 8)
                                    Text(note.displayName)
                                        .font(.system(size: 12.5))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(TimeSlotMath.formatDuration(minutes: note.minutes))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Selection & Shortcuts

    private func handleTap(address: SlotAddress, rowIdx: Int) {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift), let anchor = anchorSlot,
           let aIdx = slots.firstIndex(of: anchor.startMinute) {
            let low = min(aIdx, rowIdx)
            let high = max(aIdx, rowIdx)
            selectedSlots = Set((low...high).map { SlotAddress(dayKey: selectedDay, startMinute: slots[$0]) })
        } else if modifiers.contains(.command) {
            if selectedSlots.contains(address) {
                selectedSlots.remove(address)
            } else {
                selectedSlots.insert(address)
                anchorSlot = address
            }
        } else {
            selectedSlots = [address]
            anchorSlot = address
        }
        if let first = selectedSlots.sorted().first {
            noteText = dayEntryLookup[first.startMinute]?.note ?? ""
        }
        isListFocused = true
    }

    private func applyNote(_ text: String, suggestedCategoryID: UUID?) {
        let targets = Array(selectedSlots)
        let matchedCat = suggestedCategoryID.flatMap { catID in
            categories.first(where: { $0.id == catID })
        }
        store.upsertSlots(
            targets,
            category: matchedCat,
            note: text,
            updateCategory: matchedCat != nil,
            updateNote: true,
            durationMinutes: settings.intervalMinutes,
            onlyAssignCategoryIfMissing: matchedCat != nil,
            actionName: "Edit Note"
        )
        isNoteFieldFocused = false
        isListFocused = true
    }

    private func fillDown() {
        let sorted = selectedSlots.sorted()
        guard let first = sorted.first, sorted.count > 1 else { return }
        let src = dayEntryLookup[first.startMinute]
        store.upsertSlots(Array(sorted.dropFirst()), category: src?.category, note: src?.note ?? "", updateCategory: true, updateNote: true, durationMinutes: settings.intervalMinutes, actionName: "Fill Down")
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        if isNoteFieldFocused { return .ignored }
        if press.modifiers.isEmpty || press.modifiers == .numericPad,
           press.characters.count == 1,
           let ch = press.characters.first,
           ("1"..."9").contains(ch),
           let cat = activeCategories.first(where: { $0.shortcutKey == String(ch) }),
           !selectedSlots.isEmpty {
            store.upsertSlots(Array(selectedSlots), category: cat, note: nil, updateCategory: true, updateNote: false, durationMinutes: settings.intervalMinutes, actionName: "Assign Category")
            return .handled
        }
        switch press.key {
        case .upArrow:
            move(delta: -1, extend: press.modifiers.contains(.shift))
            return .handled
        case .downArrow:
            move(delta: 1, extend: press.modifiers.contains(.shift))
            return .handled
        case .return:
            if !selectedSlots.isEmpty {
                isNoteFieldFocused = true
                return .handled
            }
        case .delete, .deleteForward:
            if !selectedSlots.isEmpty {
                store.clearSlots(Array(selectedSlots))
                noteText = ""
                return .handled
            }
        case .escape:
            selectedSlots.removeAll()
            anchorSlot = nil
            return .handled
        default:
            break
        }
        return .ignored
    }

    private func move(delta: Int, extend: Bool) {
        guard let current = (extend ? selectedSlots.max() : nil) ?? anchorSlot ?? selectedSlots.first,
              let idx = slots.firstIndex(of: current.startMinute) else {
            let initial = SlotAddress(dayKey: selectedDay, startMinute: slots.first ?? settings.dayStartMinute)
            selectedSlots = [initial]
            anchorSlot = initial
            noteText = dayEntryLookup[initial.startMinute]?.note ?? ""
            return
        }
        let nextIdx = max(0, min(slots.count - 1, idx + delta))
        let next = SlotAddress(dayKey: selectedDay, startMinute: slots[nextIdx])
        if extend, let anchor = anchorSlot, let aIdx = slots.firstIndex(of: anchor.startMinute) {
            let low = min(aIdx, nextIdx)
            let high = max(aIdx, nextIdx)
            selectedSlots = Set((low...high).map { SlotAddress(dayKey: selectedDay, startMinute: slots[$0]) })
        } else {
            selectedSlots = [next]
            anchorSlot = next
        }
        noteText = dayEntryLookup[next.startMinute]?.note ?? ""
    }
}
