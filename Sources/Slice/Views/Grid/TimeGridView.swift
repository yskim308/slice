import SwiftUI
import SwiftData
import AppKit
import SliceCore

enum TimeGridMode: Equatable {
    case week
    case day
}

private struct GridCoords: Equatable, Hashable {
    let dayIdx: Int
    let rowIdx: Int
}

private struct SelectionBounds: Equatable {
    let minDay: Int
    let maxDay: Int
    let minRow: Int
    let maxRow: Int
}

private struct GridEntryBlock: Equatable, Identifiable {
    let id: UUID
    let record: IntervalRecord
    let colorHex: String?
    let categoryName: String?
    let noteText: String
    let displayText: String
}

struct TimeGridView: View {
    let mode: TimeGridMode
    @Binding var selectedDay: DayKey
    @Binding var showInspector: Bool

    @Environment(SliceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var selectedSlots: Set<SlotAddress> = []
    @State private var anchorSlot: SlotAddress?
    @State private var cursorSlot: SlotAddress?
    @State private var noteText = ""
    @State private var inspectorScope: TimeGridMode
    @State private var showDatePicker = false

    init(mode: TimeGridMode, selectedDay: Binding<DayKey>, showInspector: Binding<Bool>) {
        self.mode = mode
        self._selectedDay = selectedDay
        self._showInspector = showInspector
        self._inspectorScope = State(initialValue: mode)
    }
    @State private var dragStartCoords: GridCoords?
    @State private var dragEndCoords: GridCoords?
    @State private var isDraggingFillHandle = false
    @State private var fillDragEndRow: Int?
    @State private var isHoveringFillHandle = false
    @State private var isVisualMode = false
    @State private var hoveredCoords: GridCoords?
    @State private var clipboard: (categoryID: UUID?, note: String)?
    @State private var columnsWidthBox = LayoutWidthBox(700)
    @State private var keyMonitorBox = KeyDownMonitorBox()

    @FocusState private var isNoteFieldFocused: Bool

    private var inputMode: GridInputMode {
        if isNoteFieldFocused { return .insert }
        if isVisualMode { return .visual }
        return .normal
    }

    private var isDayMode: Bool { mode == .day }
    private var timeRailWidth: CGFloat { isDayMode ? 72 : 60 }
    private var weekDays: [DayKey] { selectedDay.daysInWeek(weekStartsOnMonday: settings.weekStartsOnMonday) }
    private var visibleDays: [DayKey] { isDayMode ? [selectedDay] : weekDays }
    private var inspectorDay: DayKey { cursorSlot?.dayKey ?? selectedSlots.sorted().first?.dayKey ?? selectedDay }
    private var colCount: Int { max(1, visibleDays.count) }
    private var currentColumnWidth: CGFloat { max(40, columnsWidthBox.value / CGFloat(colCount)) }

    private var layout: TimeAxisLayout {
        TimeAxisLayout(
            dayStartMinute: settings.dayStartMinute,
            dayEndMinute: settings.dayEndMinute,
            intervalMinutes: settings.intervalMinutes,
            pixelsPerHour: isDayMode
                ? (settings.intervalMinutes <= 10 ? 120 : 96)
                : (settings.intervalMinutes <= 10 ? 108 : 78),
            midnightBannerHeight: isDayMode ? 24 : 20
        )
    }

    private var activeCategories: [SliceCategory] { categories.filter { !$0.isArchived } }
    private var categoriesByID: [UUID: CategorySnapshot] { Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.snapshot) }) }
    private var slots: [Int] { settings.slotsForDay }
    private var currentLogicalSlot: SlotAddress { settings.currentLogicalSlot() }
    private var weekTitle: String {
        guard let first = weekDays.first, let last = weekDays.last else { return "" }
        return "\(first.formattedMonthDay) – \(last.formattedMedium)"
    }

    private var selectionBounds: SelectionBounds? {
        guard !selectedSlots.isEmpty else { return nil }
        var minDay = Int.max, maxDay = Int.min, minRow = Int.max, maxRow = Int.min
        for addr in selectedSlots {
            guard let d = visibleDays.firstIndex(of: addr.dayKey),
                  let r = slots.firstIndex(of: addr.startMinute) else { return nil }
            minDay = min(minDay, d); maxDay = max(maxDay, d)
            minRow = min(minRow, r); maxRow = max(maxRow, r)
        }
        let expectedCount = (maxDay - minDay + 1) * (maxRow - minRow + 1)
        guard selectedSlots.count == expectedCount else { return nil }
        return SelectionBounds(minDay: minDay, maxDay: maxDay, minRow: minRow, maxRow: maxRow)
    }

    private struct GridDataBundle {
        let blocksByDay: [DayKey: [GridEntryBlock]]
        let snapshots: [EntrySnapshot]
        let dayMinutes: [DayKey: Int]

        func dominant(for slot: SlotAddress, interval: Int) -> IntervalRecord? {
            let recs = (blocksByDay[slot.dayKey] ?? []).map(\.record)
            return IntervalReconciler.dominantOverlap(in: recs, rangeStart: slot.startMinute, rangeEnd: slot.startMinute + interval)
        }
    }

    private var gridData: GridDataBundle {
        let days = visibleDays
        let dayMap = Dictionary(uniqueKeysWithValues: days.map { ($0.rawValue, $0) })
        var rawByDay: [DayKey: [TimeEntry]] = [:]
        var snapshots: [EntrySnapshot] = []
        var dayMins: [DayKey: Int] = [:]

        for entry in entries {
            guard let dk = dayMap[entry.dayKey] else { continue }
            rawByDay[dk, default: []].append(entry)
            snapshots.append(EntrySnapshot(
                id: entry.id, dayKey: dk, startMinute: entry.startMinute,
                durationMinutes: entry.durationMinutes, categoryID: entry.category?.id,
                note: entry.note, updatedAt: entry.updatedAt
            ))
            dayMins[dk, default: 0] += entry.durationMinutes
        }

        var blocksByDay: [DayKey: [GridEntryBlock]] = [:]
        for day in days {
            blocksByDay[day] = (rawByDay[day] ?? [])
                .sorted { $0.startMinute < $1.startMinute }
                .map { entry in
                    let trimmed = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
                    return GridEntryBlock(
                        id: entry.id, record: entry.intervalRecord, colorHex: entry.category?.colorHex,
                        categoryName: entry.category?.name, noteText: trimmed,
                        displayText: trimmed.isEmpty ? (entry.category?.name ?? "") : trimmed
                    )
                }
        }
        return GridDataBundle(blocksByDay: blocksByDay, snapshots: snapshots, dayMinutes: dayMins)
    }

    private func inspectorReport(from bundle: GridDataBundle) -> AnalyticsReport {
        let interval = settings.intervalMinutes
        let (snaps, filter): ([EntrySnapshot], AnalyticsFilter) = {
            if selectedSlots.count > 1 {
                let filtered = bundle.snapshots.filter { s in
                    selectedSlots.contains { $0.dayKey == s.dayKey && TimeSlotMath.overlapMinutes(entryStart: s.startMinute, entryDuration: s.durationMinutes, rangeStart: $0.startMinute, rangeEnd: $0.startMinute + interval) > 0 }
                }
                let f = AnalyticsFilter(
                    startDay: selectedSlots.map(\.dayKey).min() ?? selectedDay,
                    endDay: selectedSlots.map(\.dayKey).max() ?? selectedDay,
                    timeStartMinute: selectedSlots.map(\.startMinute).min() ?? settings.dayStartMinute,
                    timeEndMinute: (selectedSlots.map(\.startMinute).max() ?? settings.dayEndMinute) + interval
                )
                return (filtered, f)
            }
            if inspectorScope == .day {
                let targetDay = inspectorDay
                let key = targetDay.rawValue
                let daySnaps = entries.compactMap { $0.dayKey == key ? $0.snapshot : nil }
                return (daySnaps, AnalyticsFilter(
                    startDay: targetDay, endDay: targetDay,
                    timeStartMinute: settings.dayStartMinute, timeEndMinute: settings.dayEndMinute
                ))
            }
            let weekKeySet = Set(weekDays.map(\.rawValue))
            let weekSnaps = entries.compactMap { weekKeySet.contains($0.dayKey) ? $0.snapshot : nil }
            return (weekSnaps, AnalyticsFilter(
                startDay: weekDays.first ?? selectedDay, endDay: weekDays.last ?? selectedDay,
                timeStartMinute: settings.dayStartMinute, timeEndMinute: settings.dayEndMinute
            ))
        }()
        return AnalyticsEngine.compute(entries: snaps, categories: categories.map(\.snapshot), filter: filter, weekStartsOnMonday: settings.weekStartsOnMonday)
    }

    private var contextTargetSlots: [SlotAddress] {
        if let h = hoveredCoords, visibleDays.indices.contains(h.dayIdx), slots.indices.contains(h.rowIdx) {
            let addr = SlotAddress(dayKey: visibleDays[h.dayIdx], startMinute: slots[h.rowIdx])
            return selectedSlots.contains(addr) ? Array(selectedSlots) : [addr]
        }
        return Array(selectedSlots)
    }

    var body: some View {
        let bundle = gridData
        let report = inspectorReport(from: bundle)
        keyMonitorBox.onKeyDown = { handleKeyDown($0, bundle: bundle) }
        return VStack(spacing: 0) {
            toolbarHeader(dayTotalMinutes: bundle.dayMinutes[selectedDay] ?? 0)
            Divider()
            VStack(spacing: 0) {
                if !isDayMode {
                    gridHeaderRow(dayMinutes: bundle.dayMinutes)
                    Divider()
                }
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        gridBody(bundle: bundle)
                    }
                    .onAppear {
                        let shouldCenter = !isDayMode || selectedDay == currentLogicalSlot.dayKey
                        let target = shouldCenter && slots.contains(currentLogicalSlot.startMinute) ? currentLogicalSlot.startMinute : slots.first
                        if let target, shouldCenter {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { proxy.scrollTo(target, anchor: .center) }
                        }
                    }
                    .onChange(of: cursorSlot) { oldSlot, newSlot in
                        guard let minute = newSlot?.startMinute else { return }
                        if oldSlot == nil {
                            DispatchQueue.main.async { proxy.scrollTo(minute) }
                        } else {
                            proxy.scrollTo(minute)
                        }
                    }
                    .onChange(of: dragEndCoords?.rowIdx) { _, row in
                        if let row, slots.indices.contains(row) {
                            proxy.scrollTo(slots[row])
                        }
                    }
                    .onChange(of: fillDragEndRow) { _, row in
                        if let row, slots.indices.contains(row) {
                            proxy.scrollTo(slots[row])
                        }
                    }
                }

                if !selectedSlots.isEmpty {
                    let firstCatID = selectedSlots.sorted().first.flatMap { bundle.dominant(for: $0, interval: settings.intervalMinutes)?.categoryID }
                    SlotEditorBar(
                        selectedSlots: selectedSlots.sorted(),
                        activeCategories: activeCategories,
                        allEntriesSnapshots: entries.compactMap(\.snapshot),
                        categoriesByID: categoriesByID,
                        intervalMinutes: settings.intervalMinutes,
                        currentCategoryID: firstCatID,
                        inputMode: inputMode,
                        noteText: $noteText,
                        isNoteFocused: $isNoteFieldFocused,
                        onAssignCategory: { assignCategory($0, to: Array(selectedSlots)) },
                        onApplyNote: { text, catID in
                            store.applyNote(to: Array(selectedSlots), text: text, suggestedCategoryID: catID, categories: categories, durationMinutes: settings.intervalMinutes)
                            isVisualMode = false; resignTextFocus()
                        },
                        onFillDown: {
                            store.fillDown(slots: selectedSlots, durationMinutes: settings.intervalMinutes)
                            if let first = selectedSlots.sorted().first,
                               let entry = store.fetchEntries(forDayKeys: [first.dayKey.rawValue])[SlotAddress(dayKey: first.dayKey, startMinute: first.startMinute)] {
                                noteText = entry.note
                            } else {
                                noteText = ""
                            }
                            isVisualMode = false; resignTextFocus()
                        },
                        onClear: {
                            store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                            noteText = ""; isVisualMode = false; resignTextFocus()
                        },
                        onDismiss: resetSelection
                    )
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showInspector.toggle() } label: {
                    Label("Toggle Inspector", systemImage: "sidebar.right")
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help("Toggle Inspector (⌥⌘I)")
            }
        }
        .inspector(isPresented: $showInspector) {
            let isMulti = selectedSlots.count > 1
            let title = isMulti ? "Selection Summary" : (inspectorScope == .day ? "Day Summary" : "Week Summary")
            let subtitle: String = {
                if isMulti { return "\(selectedSlots.count) selected slots" }
                if inspectorScope == .day {
                    return "\(inspectorDay.formattedShort) · \(Int((report.coveragePercent * 100).rounded()))% of day"
                }
                return weekTitle
            }()
            WeekInspectorView(
                title: title,
                subtitle: subtitle,
                report: report,
                scope: $inspectorScope,
                isSelectionSummary: isMulti,
                maxNotes: inspectorScope == .day && !isMulti ? 0 : 6,
                emptyIcon: inspectorScope == .day && !isMulti ? "sun.max" : "chart.pie",
                emptyTitle: inspectorScope == .day && !isMulti ? "Empty Day" : "No Logged Time",
                emptyDescription: inspectorScope == .day && !isMulti
                    ? "Click a row and press 1–9 to assign a category."
                    : "Select slots and press 1–9 or click a category to start logging."
            )
            .inspectorColumnWidth(min: 220, ideal: 256, max: 320)
        }
        .onChange(of: mode) { _, newMode in
            inspectorScope = newMode
            showDatePicker = false
            resetSelection()
        }
        .background(WindowHostingProbe { keyMonitorBox.hostWindow = $0 })
        .onAppear {
            keyMonitorBox.install()
        }
        .onChange(of: isNoteFieldFocused) { wasFocused, nowFocused in
            if wasFocused && !nowFocused {
                keyMonitorBox.hostWindow?.makeFirstResponder(nil)
            }
        }
        .onDisappear {
            keyMonitorBox.remove()
            if isHoveringFillHandle || isDraggingFillHandle {
                NSCursor.arrow.set()
            }
        }
    }

    private func toolbarHeader(dayTotalMinutes: Int) -> some View {
        let step = isDayMode ? 1 : 7
        return HStack(spacing: 12) {
            DateNavButtons(
                todayTitle: "Today",
                onPrevious: { selectedDay = selectedDay.addingDays(-step); if isDayMode { resetSelection() } },
                onToday: { selectedDay = currentLogicalSlot.dayKey; if isDayMode { resetSelection() } },
                onNext: { selectedDay = selectedDay.addingDays(step); if isDayMode { resetSelection() } }
            )

            if isDayMode {
                Button { showDatePicker.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(selectedDay.formattedLong).font(.title3.weight(.semibold)).lineLimit(1)
                        Image(systemName: "calendar").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showDatePicker) {
                    DatePicker("Jump to date", selection: Binding(
                        get: { selectedDay.toDate() },
                        set: { selectedDay = DayKey(date: $0); showDatePicker = false; resetSelection() }
                    ), displayedComponents: .date)
                    .datePickerStyle(.graphical).labelsHidden().padding(12)
                }
            } else {
                Text(weekTitle).font(.title3.weight(.semibold)).lineLimit(1)
            }

            Text("\(settings.intervalMinutes)m snap")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .help("Change snap interval in Settings (⌘,)")

            Spacer()

            if isDayMode {
                Text("\(TimeSlotMath.formatDuration(minutes: dayTotalMinutes)) logged")
                    .font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }

            UndoRedoButtons()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func gridHeaderRow(dayMinutes: [DayKey: Int]) -> some View {
        HStack(spacing: 0) {
            Text("Time").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                .frame(width: timeRailWidth, height: 42)
            ForEach(visibleDays) { day in
                let isToday = day == currentLogicalSlot.dayKey
                let mins = dayMinutes[day] ?? 0
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Text(day.weekdayShort).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isToday ? Color.accentColor : .secondary)
                        Text("\(day.day)").font(.system(size: 12, weight: isToday ? .bold : .semibold))
                            .foregroundStyle(isToday ? Color.white : .primary)
                            .padding(.horizontal, isToday ? 6 : 0).padding(.vertical, 1)
                            .background(Capsule().fill(isToday ? Color.accentColor : .clear))
                    }
                    Text(mins > 0 ? TimeSlotMath.formatHours(minutes: mins) : "—")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(mins > 0 ? .secondary : .tertiary)
                }
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(isToday ? Color.accentColor.opacity(0.05) : .clear)
                .overlay(alignment: .leading) { Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1) }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func gridBody(bundle: GridDataBundle) -> some View {
        let axis = layout

        return HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(slots, id: \.self) { minute in
                        if minute == 1440 && axis.hasMidnightBanner { Color.clear.frame(width: 1, height: axis.midnightBannerHeight) }
                        Color.clear.frame(width: 1, height: axis.rowHeight).id(minute)
                    }
                }
                .allowsHitTesting(false)

                TimeGridTimeRailCanvas(slots: slots, layout: axis)
                    .allowsHitTesting(false)
            }
            .frame(width: timeRailWidth, height: axis.totalHeight)

            ZStack(alignment: .topLeading) {
                TimeGridDataCanvas(
                    visibleDays: visibleDays, slots: slots, blocksByDay: bundle.blocksByDay,
                    todayKey: currentLogicalSlot.dayKey, isDayMode: isDayMode,
                    layout: axis, colorScheme: colorScheme
                )
                .allowsHitTesting(false)

                TimeGridSelectionCanvas(
                    visibleDays: visibleDays, slots: slots, selectedSlots: selectedSlots,
                    currentLogicalSlot: currentLogicalSlot, hoveredCoords: hoveredCoords,
                    dragStartCoords: dragStartCoords, dragEndCoords: dragEndCoords,
                    selectionBounds: selectionBounds, fillDragEndRow: fillDragEndRow,
                    isHoveringFillHandle: isHoveringFillHandle, isDraggingFillHandle: isDraggingFillHandle,
                    isVisualMode: isVisualMode, layout: axis
                )
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity).frame(height: axis.totalHeight)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnsWidthBox.value = $0 }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let loc):
                    let overHandle = dragStartCoords == nil && isNearFillHandle(loc, axis: axis)
                    if overHandle != isHoveringFillHandle {
                        isHoveringFillHandle = overHandle
                        if !isDraggingFillHandle {
                            (overHandle ? NSCursor.crosshair : NSCursor.arrow).set()
                        }
                    }
                    let next = overHandle ? nil : coords(at: loc)
                    if next != hoveredCoords { hoveredCoords = next }
                case .ended:
                    if isHoveringFillHandle {
                        isHoveringFillHandle = false
                        if !isDraggingFillHandle { NSCursor.arrow.set() }
                    }
                    if hoveredCoords != nil { hoveredCoords = nil }
                }
            }
            .onTapGesture { loc in
                guard !isNearFillHandle(loc, axis: axis) else { return }
                guard let c = coords(at: loc) else { return }
                handleCellTap(SlotAddress(dayKey: visibleDays[c.dayIdx], startMinute: slots[c.rowIdx]), bundle: bundle)
            }
            .gesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .local)
                    .onChanged { value in
                        if !isDraggingFillHandle && dragStartCoords == nil && isNearFillHandle(value.startLocation, axis: axis) {
                            isDraggingFillHandle = true
                            fillDragEndRow = axis.rowIndex(atY: value.location.y, slotCount: slots.count)
                            NSCursor.crosshair.set()
                            return
                        }
                        if isDraggingFillHandle {
                            let nextRow = axis.rowIndex(atY: value.location.y, slotCount: slots.count)
                            if fillDragEndRow != nextRow { fillDragEndRow = nextRow }
                            return
                        }
                        guard let start = dragStartCoords ?? coords(at: value.startLocation),
                              let cur = coords(at: value.location) else { return }
                        if dragStartCoords == nil { dragStartCoords = start }
                        if dragEndCoords != cur { dragEndCoords = cur }
                    }
                    .onEnded { value in
                        if isDraggingFillHandle {
                            if let bounds = selectionBounds,
                               let endRow = fillDragEndRow ?? axis.rowIndex(atY: value.location.y, slotCount: slots.count),
                               endRow > bounds.maxRow {
                                var targetSlots = Set<SlotAddress>()
                                for d in bounds.minDay...bounds.maxDay {
                                    for r in (bounds.maxRow + 1)...endRow {
                                        targetSlots.insert(SlotAddress(dayKey: visibleDays[d], startMinute: slots[r]))
                                    }
                                }
                                store.repeatFill(sourceSlots: selectedSlots, targetSlots: targetSlots, durationMinutes: settings.intervalMinutes)
                                selectedSlots.formUnion(targetSlots)
                                anchorSlot = SlotAddress(dayKey: visibleDays[bounds.minDay], startMinute: slots[bounds.minRow])
                                cursorSlot = SlotAddress(dayKey: visibleDays[bounds.maxDay], startMinute: slots[endRow])
                                syncNote(bundle: bundle)
                            }
                            isDraggingFillHandle = false
                            fillDragEndRow = nil
                            resignTextFocus()
                            if !isHoveringFillHandle { NSCursor.arrow.set() }
                            return
                        }
                        if let start = dragStartCoords ?? coords(at: value.startLocation),
                           let end = coords(at: value.location) {
                            isVisualMode = false
                            selectedSlots = addressesInRect(from: start, to: end)
                            anchorSlot = SlotAddress(dayKey: visibleDays[start.dayIdx], startMinute: slots[start.rowIdx])
                            cursorSlot = SlotAddress(dayKey: visibleDays[end.dayIdx], startMinute: slots[end.rowIdx])
                            syncNote(bundle: bundle)
                        }
                        dragStartCoords = nil; dragEndCoords = nil; resignTextFocus()
                    }
            )
            .contextMenu {
                let targets = contextTargetSlots
                let firstRecord = targets.first.flatMap { bundle.dominant(for: $0, interval: settings.intervalMinutes) }
                Menu("Assign Category") {
                    ForEach(activeCategories) { cat in
                        Button(cat.shortcutKey.map { "\($0) · \(cat.name)" } ?? cat.name) { assignCategory(cat, to: targets) }
                    }
                }.disabled(targets.isEmpty)
                Divider()
                Button("Copy") { if let r = firstRecord { clipboard = (r.categoryID, r.note) } }.disabled(firstRecord == nil)
                Button("Paste") {
                    guard let clip = clipboard, !targets.isEmpty else { return }
                    let cat = clip.categoryID.flatMap { id in categories.first { $0.id == id } }
                    store.upsertSlots(targets, category: cat, note: clip.note, updateCategory: true, updateNote: true, durationMinutes: settings.intervalMinutes, actionName: "Paste")
                }.disabled(clipboard == nil || targets.isEmpty)
                Divider()
                Button("Clear", role: .destructive) { store.clearSlots(targets, durationMinutes: settings.intervalMinutes) }.disabled(targets.isEmpty)
            }
        }
        .frame(maxWidth: .infinity).frame(height: axis.totalHeight)
    }

    // MARK: - Helpers & Keyboard

    private func resignTextFocus() {
        isNoteFieldFocused = false
        keyMonitorBox.hostWindow?.makeFirstResponder(nil)
    }

    private func resetSelection() {
        isVisualMode = false; selectedSlots.removeAll(); anchorSlot = nil; cursorSlot = nil; resignTextFocus()
    }

    private func ensureSelection(bundle: GridDataBundle) {
        guard selectedSlots.isEmpty else { return }
        let initial = visibleDays.contains(currentLogicalSlot.dayKey)
            ? currentLogicalSlot
            : SlotAddress(dayKey: selectedDay, startMinute: slots.first ?? settings.dayStartMinute)
        selectedSlots = [initial]; anchorSlot = initial; cursorSlot = initial
        syncNote(bundle: bundle)
    }

    private func coords(at point: CGPoint) -> GridCoords? {
        guard point.x >= 0, let row = layout.rowIndex(atY: point.y, slotCount: slots.count) else { return nil }
        return GridCoords(dayIdx: max(0, min(colCount - 1, Int(point.x / currentColumnWidth))), rowIdx: row)
    }

    private func addressesInRect(from a: GridCoords, to b: GridCoords) -> Set<SlotAddress> {
        var set = Set<SlotAddress>()
        for d in min(a.dayIdx, b.dayIdx)...max(a.dayIdx, b.dayIdx) {
            for r in min(a.rowIdx, b.rowIdx)...max(a.rowIdx, b.rowIdx) {
                set.insert(SlotAddress(dayKey: visibleDays[d], startMinute: slots[r]))
            }
        }
        return set
    }

    private func fillHandlePoint(bounds: SelectionBounds, axis: TimeAxisLayout) -> CGPoint {
        let x = min(CGFloat(bounds.maxDay + 1) * currentColumnWidth - 1, columnsWidthBox.value - 5)
        let y = min(axis.y(for: slots[bounds.maxRow] + settings.intervalMinutes, isEndBoundary: true) - 1, axis.totalHeight - 5)
        return CGPoint(x: x, y: y)
    }

    private func isNearFillHandle(_ point: CGPoint, axis: TimeAxisLayout) -> Bool {
        guard let bounds = selectionBounds, slots.indices.contains(bounds.maxRow) else { return false }
        let pt = fillHandlePoint(bounds: bounds, axis: axis)
        return abs(point.x - pt.x) <= 9 && abs(point.y - pt.y) <= 9
    }

    private func handleCellTap(_ address: SlotAddress, bundle: GridDataBundle) {
        isVisualMode = false
        let mods = NSEvent.modifierFlags
        if mods.contains(.shift), let anchor = anchorSlot,
           let aDay = visibleDays.firstIndex(of: anchor.dayKey), let aRow = slots.firstIndex(of: anchor.startMinute),
           let bDay = visibleDays.firstIndex(of: address.dayKey), let bRow = slots.firstIndex(of: address.startMinute) {
            selectedSlots = addressesInRect(from: GridCoords(dayIdx: aDay, rowIdx: aRow), to: GridCoords(dayIdx: bDay, rowIdx: bRow))
            cursorSlot = address
        } else if mods.contains(.command) {
            if selectedSlots.contains(address) {
                selectedSlots.remove(address)
                if cursorSlot == address { cursorSlot = selectedSlots.first }
            } else {
                selectedSlots.insert(address); anchorSlot = address; cursorSlot = address
            }
        } else {
            selectedSlots = [address]; anchorSlot = address; cursorSlot = address
        }
        syncNote(bundle: bundle); resignTextFocus()
    }

    private func syncNote(bundle: GridDataBundle) {
        noteText = selectedSlots.sorted().first.flatMap { bundle.dominant(for: $0, interval: settings.intervalMinutes)?.note } ?? ""
    }

    private func assignCategory(_ category: SliceCategory?, to targets: [SlotAddress]) {
        store.upsertSlots(targets, category: category, note: nil, updateCategory: true, updateNote: false, durationMinutes: settings.intervalMinutes, actionName: "Assign Category")
        isVisualMode = false; resignTextFocus()
    }

    private func handleKeyDown(_ event: NSEvent, bundle: GridDataBundle) -> Bool {
        guard !isNoteFieldFocused, !showDatePicker else { return false }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard mods.isSubset(of: [.shift]) else { return false }
        let isShift = mods.contains(.shift)
        let chars = event.charactersIgnoringModifiers ?? ""

        if !isShift, chars.count == 1, let ch = chars.first, ("1"..."9").contains(ch),
           let matched = activeCategories.first(where: { $0.shortcutKey == String(ch) }), !selectedSlots.isEmpty {
            assignCategory(matched, to: Array(selectedSlots))
            return true
        }
        if let delta = event.navigationDelta {
            if delta.dRow != 0 || colCount > 1 {
                moveSelection(dDay: delta.dDay, dRow: delta.dRow, extend: isVisualMode || isShift, bundle: bundle)
            }
            return true
        }
        if !isShift {
            switch event.keyCode {
            case 36, 76: // Return / Enter
                if !selectedSlots.isEmpty { isVisualMode = false; isNoteFieldFocused = true; return true }
            case 53: // Escape
                if isVisualMode {
                    isVisualMode = false
                    if let focus = cursorSlot ?? anchorSlot {
                        selectedSlots = [focus]; anchorSlot = focus; cursorSlot = focus
                        syncNote(bundle: bundle)
                    }
                    return true
                } else if !selectedSlots.isEmpty {
                    resetSelection()
                    return true
                }
            default:
                if event.isDeleteKey && !selectedSlots.isEmpty {
                    store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                    noteText = ""; isVisualMode = false
                    return true
                }
                switch chars {
                case "i":
                    isVisualMode = false
                    if selectedSlots.isEmpty {
                        ensureSelection(bundle: bundle)
                        DispatchQueue.main.async { isNoteFieldFocused = true }
                    } else {
                        isNoteFieldFocused = true
                    }
                    return true
                case "v":
                    if isVisualMode {
                        isVisualMode = false
                    } else {
                        ensureSelection(bundle: bundle)
                        if anchorSlot == nil { anchorSlot = selectedSlots.sorted().first }
                        if cursorSlot == nil { cursorSlot = anchorSlot }
                        isVisualMode = true
                    }
                    return true
                case "d":
                    if !selectedSlots.isEmpty {
                        store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                        noteText = ""; isVisualMode = false
                        return true
                    }
                case "e":
                    if !selectedSlots.isEmpty { isVisualMode = false; isNoteFieldFocused = true; return true }
                default:
                    break
                }
            }
        }
        return false
    }

    private func moveSelection(dDay: Int, dRow: Int, extend: Bool, bundle: GridDataBundle) {
        guard let current = cursorSlot ?? anchorSlot ?? selectedSlots.first else {
            let initial = visibleDays.contains(currentLogicalSlot.dayKey)
                ? currentLogicalSlot
                : SlotAddress(dayKey: selectedDay, startMinute: slots.first ?? settings.dayStartMinute)
            selectedSlots = [initial]; anchorSlot = initial; cursorSlot = initial
            syncNote(bundle: bundle); return
        }
        guard let curDay = visibleDays.firstIndex(of: current.dayKey),
              let curRow = slots.firstIndex(of: current.startMinute) else { return }
        let newDay = max(0, min(colCount - 1, curDay + dDay))
        let newRow = max(0, min(slots.count - 1, curRow + dRow))
        let next = SlotAddress(dayKey: visibleDays[newDay], startMinute: slots[newRow])
        cursorSlot = next
        if extend, let anchor = anchorSlot,
           let aDay = visibleDays.firstIndex(of: anchor.dayKey), let aRow = slots.firstIndex(of: anchor.startMinute) {
            selectedSlots = addressesInRect(from: GridCoords(dayIdx: aDay, rowIdx: aRow), to: GridCoords(dayIdx: newDay, rowIdx: newRow))
        } else {
            selectedSlots = [next]; anchorSlot = next
        }
        syncNote(bundle: bundle)
    }
}

// MARK: - Layer 0: Fixed-Width Time Rail Canvas

private struct TimeGridTimeRailCanvas: View, Equatable {
    let slots: [Int]
    let layout: TimeAxisLayout

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: size.height)), with: .color(Color(nsColor: .controlBackgroundColor).opacity(0.45)))

            for minute in slots {
                let y = layout.y(for: minute)
                let isHour = minute % 60 == 0
                let fmt = TimeSlotMath.formatMinute(minute)
                let color: Color = minute == 1440 ? .orange : (isHour ? .primary.opacity(0.85) : .secondary.opacity(0.7))
                let font = Font.system(size: 10.5, weight: isHour ? .semibold : .regular, design: .monospaced)
                let label = fmt.isNextDay
                    ? (Text(fmt.time).font(font).foregroundColor(color) + Text(" +1").font(.system(size: 8.5, weight: .bold, design: .monospaced)).foregroundColor(.orange))
                    : Text(fmt.time).font(font).foregroundColor(color)
                context.draw(context.resolve(label), at: CGPoint(x: size.width / 2, y: y + 10), anchor: .center)
            }

            if layout.hasMidnightBanner {
                let top = CGFloat(1440 - layout.dayStartMinute) * layout.pixelsPerMinute
                let midY = top + layout.midnightBannerHeight / 2
                context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: layout.midnightBannerHeight)), with: .color(Color(nsColor: .windowBackgroundColor)))
                context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: layout.midnightBannerHeight)), with: .color(Color.orange.opacity(0.08)))
                context.fill(Path(CGRect(x: 8, y: midY - 0.75, width: max(0, size.width - 8), height: 1.5)), with: .color(Color.orange.opacity(0.55)))
            }
        }
    }
}

// MARK: - Layer 1: Proportional Data Canvas

private struct TimeGridDataCanvas: View, Equatable {
    let visibleDays: [DayKey]
    let slots: [Int]
    let blocksByDay: [DayKey: [GridEntryBlock]]
    let todayKey: DayKey
    let isDayMode: Bool
    let layout: TimeAxisLayout
    let colorScheme: ColorScheme

    var body: some View {
        Canvas { context, size in
            let count = max(1, visibleDays.count)
            let colWidth = max(40, size.width / CGFloat(count))
            let lineSubtle = Color.primary.opacity(0.07)
            let lineHour = Color.primary.opacity(0.16)

            if !isDayMode, let todayIdx = visibleDays.firstIndex(of: todayKey) {
                context.fill(Path(CGRect(x: CGFloat(todayIdx) * colWidth, y: 0, width: colWidth, height: size.height)), with: .color(Color.accentColor.opacity(0.025)))
            }

            // Stored entries at exact proportional start/end times
            for (dayIdx, day) in visibleDays.enumerated() {
                let x = CGFloat(dayIdx) * colWidth
                for block in blocksByDay[day] ?? [] {
                    let s = max(layout.dayStartMinute, block.record.startMinute)
                    let e = min(layout.dayEndMinute, block.record.endMinute)
                    guard e > s else { continue }
                    let segments = (layout.hasMidnightBanner && s < 1440 && e > 1440) ? [(s, 1440), (1440, e)] : [(s, e)]

                    for (segIdx, seg) in segments.enumerated() {
                        let yTop = layout.y(for: seg.0)
                        let h = max(1, layout.y(for: seg.1, isEndBoundary: true) - yTop)
                        let rect = CGRect(x: x, y: yTop, width: colWidth, height: h)
                        if let hex = block.colorHex {
                            context.fill(Path(rect), with: .color(Color.sliceFill(hex: hex, colorScheme: colorScheme)))
                            context.fill(Path(CGRect(x: x, y: yTop, width: isDayMode ? 3.5 : 3, height: h)), with: .color(Color.sliceAccent(hex: hex, colorScheme: colorScheme)))
                        }
                        context.fill(Path(CGRect(x: x, y: yTop, width: colWidth, height: 0.6)), with: .color(Color.primary.opacity(0.14)))

                        if segIdx == 0 {
                            if isDayMode && h >= 14 {
                                let midY = yTop + min(h / 2, 16)
                                let durResolved = context.resolve(
                                    Text("\(block.record.durationMinutes)m")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(.secondary)
                                )
                                let durWidth = durResolved.measure(in: CGSize(width: 80, height: h)).width
                                context.draw(durResolved, at: CGPoint(x: x + colWidth - 12, y: midY), anchor: .trailing)

                                let badgeX = x + 12
                                var noteStartX = badgeX + 98
                                if let catName = block.categoryName, let hex = block.colorHex {
                                    let ink = Color.sliceInk(hex: hex, colorScheme: colorScheme)
                                    let catResolved = context.resolve(
                                        Text(catName).font(.system(size: 11, weight: .semibold)).foregroundColor(ink)
                                    )
                                    let catSize = catResolved.measure(in: CGSize(width: 140, height: h))
                                    let pillH = min(h - 4, 20)
                                    let pillW = catSize.width + 16
                                    let pillRect = CGRect(x: badgeX, y: midY - pillH / 2, width: pillW, height: pillH)
                                    context.fill(Path(roundedRect: pillRect, cornerRadius: pillH / 2), with: .color(Color.sliceFill(hex: hex, colorScheme: colorScheme)))
                                    context.stroke(Path(roundedRect: pillRect, cornerRadius: pillH / 2), with: .color(Color.sliceAccent(hex: hex, colorScheme: colorScheme).opacity(0.65)), lineWidth: 1)
                                    context.draw(catResolved, at: CGPoint(x: badgeX + 8, y: midY), anchor: .leading)
                                    noteStartX = max(noteStartX, pillRect.maxX + 12)
                                } else {
                                    let uncatResolved = context.resolve(
                                        Text("Uncategorized").font(.system(size: 11)).foregroundColor(.secondary)
                                    )
                                    context.draw(uncatResolved, at: CGPoint(x: badgeX, y: midY), anchor: .leading)
                                }

                                let noteClipWidth = max(0, (x + colWidth - 20 - durWidth) - noteStartX)
                                if noteClipWidth > 12 {
                                    let noteResolved = context.resolve(
                                        Text(block.noteText.isEmpty ? "No note" : block.noteText)
                                            .font(.system(size: 12.5))
                                            .foregroundColor(block.noteText.isEmpty ? Color.secondary.opacity(0.55) : Color.primary)
                                    )
                                    context.drawLayer { layer in
                                        layer.clip(to: Path(CGRect(x: noteStartX, y: yTop, width: noteClipWidth, height: h)))
                                        layer.draw(noteResolved, at: CGPoint(x: noteStartX, y: midY), anchor: .leading)
                                    }
                                }
                            } else if !isDayMode && !block.displayText.isEmpty && h >= 12 {
                                let ink = block.colorHex.map { Color.sliceInk(hex: $0, colorScheme: colorScheme) } ?? .primary
                                let resolved = context.resolve(Text(block.displayText).font(.system(size: 11, weight: .medium)).foregroundColor(ink.opacity(0.95)))
                                context.drawLayer { layer in
                                    layer.clip(to: Path(CGRect(x: x + 8, y: yTop, width: max(0, colWidth - 12), height: h)))
                                    layer.draw(resolved, at: CGPoint(x: x + 8, y: yTop + min(h / 2, 13)), anchor: .leading)
                                }
                            }
                        }
                    }
                }
            }

            // Faint snap grid lines
            for minute in slots {
                let y = layout.y(for: minute)
                let isHour = minute % 60 == 0
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: isHour ? 0.9 : 0.5)), with: .color(isHour ? lineHour : lineSubtle))
            }

            // Ensure crisp :00 hour ticks even when snap interval skips them
            var h = ((layout.dayStartMinute + 59) / 60) * 60
            while h < layout.dayEndMinute {
                if !slots.contains(h) {
                    context.fill(Path(CGRect(x: 0, y: layout.y(for: h), width: size.width, height: 0.9)), with: .color(lineHour))
                }
                h += 60
            }

            if layout.hasMidnightBanner {
                let top = CGFloat(1440 - layout.dayStartMinute) * layout.pixelsPerMinute
                let midY = top + layout.midnightBannerHeight / 2
                context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: layout.midnightBannerHeight)), with: .color(Color(nsColor: .windowBackgroundColor)))
                context.fill(Path(CGRect(x: 0, y: top, width: size.width, height: layout.midnightBannerHeight)), with: .color(Color.orange.opacity(0.08)))
                context.fill(Path(CGRect(x: 0, y: midY - 0.75, width: max(0, size.width - 8), height: 1.5)), with: .color(Color.orange.opacity(0.55)))
                let label = context.resolve(Text("NEXT DAY · 00:00").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundColor(.orange))
                let ls = label.measure(in: CGSize(width: 200, height: layout.midnightBannerHeight))
                let pill = CGRect(x: (size.width - ls.width - 14) / 2, y: top + 2, width: ls.width + 14, height: layout.midnightBannerHeight - 4)
                context.fill(Path(roundedRect: pill, cornerRadius: 8), with: .color(Color(nsColor: .windowBackgroundColor)))
                context.fill(Path(roundedRect: pill, cornerRadius: 8), with: .color(Color.orange.opacity(0.14)))
                context.draw(label, at: CGPoint(x: size.width / 2, y: midY), anchor: .center)
            }

            for dayIdx in 0..<count {
                context.fill(Path(CGRect(x: CGFloat(dayIdx) * colWidth, y: 0, width: 0.75, height: size.height)), with: .color(Color.primary.opacity(0.08)))
            }
        }
    }
}

// MARK: - Layer 2: Selection / Drag / Hover Overlay

private struct TimeGridSelectionCanvas: View {
    let visibleDays: [DayKey]
    let slots: [Int]
    let selectedSlots: Set<SlotAddress>
    let currentLogicalSlot: SlotAddress
    let hoveredCoords: GridCoords?
    let dragStartCoords: GridCoords?
    let dragEndCoords: GridCoords?
    let selectionBounds: SelectionBounds?
    let fillDragEndRow: Int?
    let isHoveringFillHandle: Bool
    let isDraggingFillHandle: Bool
    let isVisualMode: Bool
    let layout: TimeAxisLayout

    var body: some View {
        Canvas { context, size in
            let colWidth = max(40, size.width / CGFloat(max(1, visibleDays.count)))
            let selectionColor: Color = isVisualMode ? .purple : .accentColor
            func rect(dayIdx: Int, startMinute: Int) -> CGRect {
                let yTop = layout.y(for: startMinute)
                return CGRect(x: CGFloat(dayIdx) * colWidth, y: yTop, width: colWidth, height: max(1, layout.y(for: startMinute + layout.intervalMinutes, isEndBoundary: true) - yTop))
            }

            if let curDay = visibleDays.firstIndex(of: currentLogicalSlot.dayKey), slots.contains(currentLogicalSlot.startMinute) {
                context.stroke(Path(rect(dayIdx: curDay, startMinute: currentLogicalSlot.startMinute).insetBy(dx: 0.75, dy: 0.75)), with: .color(.orange.opacity(0.85)), lineWidth: 1.5)
            }
            if let h = hoveredCoords, dragStartCoords == nil, !isDraggingFillHandle, slots.indices.contains(h.rowIdx) {
                context.fill(Path(rect(dayIdx: h.dayIdx, startMinute: slots[h.rowIdx])), with: .color(Color.accentColor.opacity(0.05)))
            }
            for addr in selectedSlots {
                guard let d = visibleDays.firstIndex(of: addr.dayKey) else { continue }
                let r = rect(dayIdx: d, startMinute: addr.startMinute)
                context.fill(Path(r), with: .color(selectionColor.opacity(isVisualMode ? 0.12 : 0.08)))
                context.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: .color(selectionColor), lineWidth: 2)
            }
            if let s = dragStartCoords, let e = dragEndCoords {
                for d in min(s.dayIdx, e.dayIdx)...max(s.dayIdx, e.dayIdx) {
                    for row in min(s.rowIdx, e.rowIdx)...max(s.rowIdx, e.rowIdx) where slots.indices.contains(row) {
                        let r = rect(dayIdx: d, startMinute: slots[row])
                        context.fill(Path(r), with: .color(Color.accentColor.opacity(0.10)))
                        context.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: .color(.accentColor), lineWidth: 2)
                    }
                }
            }
            if isDraggingFillHandle, let bounds = selectionBounds, let endRow = fillDragEndRow, endRow > bounds.maxRow,
               slots.indices.contains(bounds.maxRow + 1), slots.indices.contains(endRow) {
                let x = CGFloat(bounds.minDay) * colWidth
                let width = CGFloat(bounds.maxDay - bounds.minDay + 1) * colWidth
                let yTop = layout.y(for: slots[bounds.maxRow + 1])
                let yBottom = layout.y(for: slots[endRow] + layout.intervalMinutes, isEndBoundary: true)
                let fillRect = CGRect(x: x, y: yTop, width: width, height: max(1, yBottom - yTop)).insetBy(dx: 1, dy: 1)
                context.fill(Path(fillRect), with: .color(Color.accentColor.opacity(0.08)))
                context.stroke(Path(fillRect), with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
            }
            if let bounds = selectionBounds, dragStartCoords == nil, slots.indices.contains(bounds.maxRow) {
                let diameter: CGFloat = (isHoveringFillHandle || isDraggingFillHandle) ? 9 : 8
                let center = CGPoint(
                    x: min(CGFloat(bounds.maxDay + 1) * colWidth - 1, size.width - 5),
                    y: min(layout.y(for: slots[bounds.maxRow] + layout.intervalMinutes, isEndBoundary: true) - 1, size.height - 5)
                )
                let handleRect = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
                context.fill(Path(ellipseIn: handleRect), with: .color(selectionColor))
                context.stroke(Path(ellipseIn: handleRect), with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 1.5)
            }
        }
    }
}
