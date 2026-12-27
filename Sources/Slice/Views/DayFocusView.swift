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
    @State private var cursorSlot: SlotAddress?
    @State private var dragStartRow: Int?
    @State private var dragEndRow: Int?
    @State private var noteText: String = ""
    @State private var showDatePicker = false

    @FocusState private var isNoteFieldFocused: Bool
    @FocusState private var isListFocused: Bool

    private let timeRailWidth: CGFloat = 76
    private let midnightBannerHeight: CGFloat = 24

    private var pixelsPerHour: CGFloat {
        settings.intervalMinutes <= 10 ? 120 : 96
    }

    private var pixelsPerMinute: CGFloat {
        pixelsPerHour / 60.0
    }

    private var rowHeight: CGFloat {
        CGFloat(settings.intervalMinutes) * pixelsPerMinute
    }

    private var hasMidnightBanner: Bool {
        settings.dayStartMinute < 1440 && settings.dayEndMinute > 1440
    }

    private var totalTimelineHeight: CGFloat {
        CGFloat(max(60, settings.dayEndMinute - settings.dayStartMinute)) * pixelsPerMinute
            + (hasMidnightBanner ? midnightBannerHeight : 0)
    }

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

    private var dayEntries: [TimeEntry] {
        let key = selectedDay.rawValue
        return entries
            .filter { $0.dayKey == key }
            .sorted { $0.startMinute < $1.startMinute }
    }

    private var dayRecords: [IntervalRecord] {
        dayEntries.map {
            IntervalRecord(
                startMinute: $0.startMinute,
                durationMinutes: $0.durationMinutes,
                categoryID: $0.category?.id,
                note: $0.note
            )
        }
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

    private func dominantRecord(for slot: SlotAddress) -> IntervalRecord? {
        IntervalReconciler.dominantOverlap(
            in: dayRecords,
            rangeStart: slot.startMinute,
            rangeEnd: slot.startMinute + settings.intervalMinutes
        )
    }

    private var selectedCategoryIDForBar: UUID? {
        guard let first = selectedSlots.sorted().first else { return nil }
        return dominantRecord(for: first)?.categoryID
    }

    private func yOffset(for minute: Int, isEndBoundary: Bool = false) -> CGFloat {
        var y = CGFloat(minute - settings.dayStartMinute) * pixelsPerMinute
        if hasMidnightBanner {
            if isEndBoundary {
                if minute > 1440 { y += midnightBannerHeight }
            } else {
                if minute >= 1440 { y += midnightBannerHeight }
            }
        }
        return y
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            HStack(spacing: 0) {
                // Left: Proportional timeline with discrete snap slots
                VStack(spacing: 0) {
                    timelineScroll
                        .focusable()
                        .focused($isListFocused)
                        .focusEffectDisabled()
                        .onKeyPress { handleKeyPress($0) }
                        .onDeleteCommand {
                            guard !isNoteFieldFocused,
                                  !(NSApp.keyWindow?.firstResponder is NSTextView),
                                  !selectedSlots.isEmpty else { return }
                            store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                            noteText = ""
                        }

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
                                isListFocused = true
                            },
                            onApplyNote: { text, suggestedCatID in
                                applyNote(text, suggestedCategoryID: suggestedCatID)
                            },
                            onFillDown: fillDown,
                            onClear: {
                                store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                                noteText = ""
                                isListFocused = true
                            },
                            onDismiss: {
                                selectedSlots.removeAll()
                                anchorSlot = nil
                                cursorSlot = nil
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
                    anchorSlot = nil
                    cursorSlot = nil
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Today") {
                    selectedDay = currentLogicalSlot.dayKey
                    selectedSlots.removeAll()
                    anchorSlot = nil
                    cursorSlot = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    selectedDay = selectedDay.addingDays(1)
                    selectedSlots.removeAll()
                    anchorSlot = nil
                    cursorSlot = nil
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
                            anchorSlot = nil
                            cursorSlot = nil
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

    private var timelineScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    // Layer 1: Discrete snap rows (time rail, lines, click targets)
                    VStack(spacing: 0) {
                        ForEach(Array(slots.enumerated()), id: \.element) { idx, minute in
                            let address = SlotAddress(dayKey: selectedDay, startMinute: minute)
                            let isSelected = selectedSlots.contains(address)
                            let isCurrent = address == currentLogicalSlot
                            let isMidnight = minute == 1440
                            let formatted = TimeSlotMath.formatMinute(minute)

                            VStack(spacing: 0) {
                                if isMidnight && hasMidnightBanner {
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
                                    .frame(height: midnightBannerHeight)
                                    .background(Color.orange.opacity(0.05))
                                }

                                HStack(spacing: 0) {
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
                                    .frame(width: timeRailWidth, alignment: .leading)
                                    .padding(.leading, 16)

                                    Rectangle()
                                        .fill(isSelected ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.08) : Color.clear)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .overlay {
                                            if isSelected {
                                                Rectangle().strokeBorder(Color.accentColor, lineWidth: 1.8)
                                            } else if isCurrent {
                                                Rectangle().strokeBorder(Color.orange.opacity(0.75), lineWidth: 1.2)
                                            }
                                        }
                                }
                                .frame(height: rowHeight)
                                .overlay(alignment: .top) {
                                    Rectangle()
                                        .fill(minute % 60 == 0 ? Color.primary.opacity(0.14) : Color.primary.opacity(0.05))
                                        .frame(height: minute % 60 == 0 ? 1 : 0.5)
                                }
                            }
                            .id(minute)
                        }
                    }

                    // Layer 2: True proportional entry blocks (never hidden when interval changes!)
                    ForEach(dayEntries) { entry in
                        let clampedStart = max(settings.dayStartMinute, entry.startMinute)
                        let clampedEnd = min(settings.dayEndMinute, entry.startMinute + entry.durationMinutes)
                        if clampedEnd > clampedStart {
                            let yTop = yOffset(for: clampedStart)
                            let yBottom = yOffset(for: clampedEnd, isEndBoundary: true)
                            let blockHeight = max(14, yBottom - yTop)
                            let hex = entry.category?.colorHex

                            HStack(spacing: 10) {
                                if let cat = entry.category {
                                    CategoryPill(name: cat.name, colorHex: cat.colorHex, isCompact: true)
                                        .frame(minWidth: 92, alignment: .leading)
                                } else {
                                    Text("Uncategorized")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(minWidth: 92, alignment: .leading)
                                }

                                Text(entry.note.isEmpty ? "No note" : entry.note)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(entry.note.isEmpty ? Color.secondary.opacity(0.55) : Color.primary)
                                    .lineLimit(1)

                                Spacer()

                                Text("\(entry.durationMinutes)m")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: blockHeight, alignment: .center)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                hex.map { Color.sliceFill(hex: $0, colorScheme: colorScheme).opacity(colorScheme == .dark ? 0.8 : 0.72) }
                                    ?? Color(nsColor: .controlBackgroundColor).opacity(0.8)
                            )
                            .overlay(alignment: .leading) {
                                if let hex {
                                    Rectangle()
                                        .fill(Color.sliceAccent(hex: hex, colorScheme: colorScheme))
                                        .frame(width: 3.5)
                                }
                            }
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.12))
                                    .frame(height: 0.7)
                            }
                            .padding(.leading, timeRailWidth + 16)
                            .offset(y: yTop)
                            .allowsHitTesting(false)
                        }
                    }

                    // Selection borders drawn cleanly above entry blocks
                    ForEach(Array(selectedSlots), id: \.id) { addr in
                        if let idx = slots.firstIndex(of: addr.startMinute) {
                            let yTop = yOffset(for: slots[idx])
                            let yBottom = yOffset(for: slots[idx] + settings.intervalMinutes, isEndBoundary: true)
                            Rectangle()
                                .strokeBorder(Color.accentColor, lineWidth: 2)
                                .background(Color.accentColor.opacity(0.06))
                                .frame(height: max(1, yBottom - yTop))
                                .padding(.leading, timeRailWidth + 16)
                                .offset(y: yTop)
                                .allowsHitTesting(false)
                        }
                    }
                    // Live drag preview overlay
                    if let start = dragStartRow, let end = dragEndRow {
                        let low = min(start, end)
                        let high = max(start, end)
                        ForEach(low...high, id: \.self) { rowIdx in
                            if slots.indices.contains(rowIdx) {
                                let yTop = yOffset(for: slots[rowIdx])
                                let yBottom = yOffset(for: slots[rowIdx] + settings.intervalMinutes, isEndBoundary: true)
                                Rectangle()
                                    .strokeBorder(Color.accentColor, lineWidth: 2)
                                    .background(Color.accentColor.opacity(0.10))
                                    .frame(height: max(1, yBottom - yTop))
                                    .padding(.leading, timeRailWidth + 16)
                                    .offset(y: yTop)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
                .frame(height: totalTimelineHeight, alignment: .top)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard let rowIdx = rowIndex(at: location.y),
                          slots.indices.contains(rowIdx) else { return }
                    let address = SlotAddress(dayKey: selectedDay, startMinute: slots[rowIdx])
                    handleTap(address: address, rowIdx: rowIdx)
                }
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .local)
                        .onChanged { value in
                            guard let start = dragStartRow ?? rowIndex(at: value.startLocation.y),
                                  let current = rowIndex(at: value.location.y) else {
                                return
                            }
                            if dragStartRow == nil {
                                dragStartRow = start
                            }
                            if dragEndRow != current {
                                dragEndRow = current
                            }
                        }
                        .onEnded { value in
                            if let start = dragStartRow ?? rowIndex(at: value.startLocation.y),
                               let end = rowIndex(at: value.location.y),
                               slots.indices.contains(start),
                               slots.indices.contains(end) {
                                let low = min(start, end)
                                let high = max(start, end)
                                selectedSlots = Set((low...high).map {
                                    SlotAddress(dayKey: selectedDay, startMinute: slots[$0])
                                })
                                anchorSlot = SlotAddress(dayKey: selectedDay, startMinute: slots[start])
                                cursorSlot = SlotAddress(dayKey: selectedDay, startMinute: slots[end])
                                if let first = selectedSlots.sorted().first {
                                    noteText = dominantRecord(for: first)?.note ?? ""
                                }
                            }
                            dragStartRow = nil
                            dragEndRow = nil
                            isListFocused = true
                        }
                )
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

    private func rowIndex(at y: CGFloat) -> Int? {
        guard !slots.isEmpty else { return nil }
        var adjustedY = y
        if hasMidnightBanner {
            let midTop = CGFloat(1440 - settings.dayStartMinute) * pixelsPerMinute
            if adjustedY >= midTop + midnightBannerHeight {
                adjustedY -= midnightBannerHeight
            } else if adjustedY >= midTop {
                adjustedY = midTop
            }
        }
        let minuteOffset = adjustedY / pixelsPerMinute
        return max(0, min(slots.count - 1, Int(minuteOffset / CGFloat(settings.intervalMinutes))))
    }

    private func handleTap(address: SlotAddress, rowIdx: Int) {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.shift), let anchor = anchorSlot,
           let aIdx = slots.firstIndex(of: anchor.startMinute) {
            let low = min(aIdx, rowIdx)
            let high = max(aIdx, rowIdx)
            selectedSlots = Set((low...high).map { SlotAddress(dayKey: selectedDay, startMinute: slots[$0]) })
            cursorSlot = address
        } else if modifiers.contains(.command) {
            if selectedSlots.contains(address) {
                selectedSlots.remove(address)
                if cursorSlot == address { cursorSlot = selectedSlots.first }
            } else {
                selectedSlots.insert(address)
                anchorSlot = address
                cursorSlot = address
            }
        } else {
            selectedSlots = [address]
            anchorSlot = address
            cursorSlot = address
        }
        if let first = selectedSlots.sorted().first {
            noteText = dominantRecord(for: first)?.note ?? ""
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
        let src = dominantRecord(for: first)
        let srcCat = src?.categoryID.flatMap { id in categories.first(where: { $0.id == id }) }
        store.upsertSlots(
            Array(sorted.dropFirst()),
            category: srcCat,
            note: src?.note ?? "",
            updateCategory: true,
            updateNote: true,
            durationMinutes: settings.intervalMinutes,
            actionName: "Fill Down"
        )
        isListFocused = true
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
                store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                noteText = ""
                return .handled
            }
        case .escape:
            selectedSlots.removeAll()
            anchorSlot = nil
            cursorSlot = nil
            return .handled
        default:
            if press.characters == "\u{7F}" || press.characters == "\u{08}" || press.characters == "\u{F728}" {
                if !selectedSlots.isEmpty {
                    store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                    noteText = ""
                    return .handled
                }
            }
            break
        }
        return .ignored
    }

    private func move(delta: Int, extend: Bool) {
        guard let current = cursorSlot ?? anchorSlot ?? selectedSlots.first,
              let idx = slots.firstIndex(of: current.startMinute) else {
            let initial = SlotAddress(dayKey: selectedDay, startMinute: slots.first ?? settings.dayStartMinute)
            selectedSlots = [initial]
            anchorSlot = initial
            cursorSlot = initial
            noteText = dominantRecord(for: initial)?.note ?? ""
            return
        }
        let nextIdx = max(0, min(slots.count - 1, idx + delta))
        let next = SlotAddress(dayKey: selectedDay, startMinute: slots[nextIdx])
        cursorSlot = next
        if extend, let anchor = anchorSlot, let aIdx = slots.firstIndex(of: anchor.startMinute) {
            let low = min(aIdx, nextIdx)
            let high = max(aIdx, nextIdx)
            selectedSlots = Set((low...high).map { SlotAddress(dayKey: selectedDay, startMinute: slots[$0]) })
        } else {
            selectedSlots = [next]
            anchorSlot = next
        }
        noteText = dominantRecord(for: next)?.note ?? ""
    }
}
