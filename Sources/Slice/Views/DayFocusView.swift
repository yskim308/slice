import SwiftUI
import SwiftData
import AppKit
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
    @State private var timelineWidthBox = LayoutWidthBox(600)
    @State private var isDraggingFillHandle = false
    @State private var fillDragEndRow: Int?
    @State private var isHoveringFillHandle = false
    @State private var noteText = ""
    @State private var showDatePicker = false

    @FocusState private var isNoteFieldFocused: Bool
    @FocusState private var isListFocused: Bool

    private let timeRailWidth: CGFloat = 76

    private var layout: TimeAxisLayout {
        TimeAxisLayout(
            dayStartMinute: settings.dayStartMinute,
            dayEndMinute: settings.dayEndMinute,
            intervalMinutes: settings.intervalMinutes,
            pixelsPerHour: settings.intervalMinutes <= 10 ? 120 : 96,
            midnightBannerHeight: 24
        )
    }

    private var activeCategories: [SliceCategory] { categories.filter { !$0.isArchived } }
    private var categoriesByID: [UUID: CategorySnapshot] { Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.snapshot) }) }
    private var slots: [Int] { settings.slotsForDay }
    private var currentLogicalSlot: SlotAddress { settings.currentLogicalSlot() }
    private var selectionRowRange: ClosedRange<Int>? {
        guard !selectedSlots.isEmpty else { return nil }
        var minRow = Int.max, maxRow = Int.min
        for addr in selectedSlots {
            guard addr.dayKey == selectedDay, let r = slots.firstIndex(of: addr.startMinute) else { return nil }
            minRow = min(minRow, r); maxRow = max(maxRow, r)
        }
        guard selectedSlots.count == (maxRow - minRow + 1) else { return nil }
        return minRow...maxRow
    }

    private var dayEntries: [TimeEntry] {
        let key = selectedDay.rawValue
        return entries.filter { $0.dayKey == key }.sorted { $0.startMinute < $1.startMinute }
    }

    private var dailyReport: AnalyticsReport {
        AnalyticsEngine.compute(
            entries: dayEntries.compactMap(\.snapshot),
            categories: categories.map(\.snapshot),
            filter: AnalyticsFilter(startDay: selectedDay, endDay: selectedDay, timeStartMinute: settings.dayStartMinute, timeEndMinute: settings.dayEndMinute),
            weekStartsOnMonday: settings.weekStartsOnMonday
        )
    }

    private func dominantRecord(for slot: SlotAddress) -> IntervalRecord? {
        IntervalReconciler.dominantOverlap(in: dayEntries.map(\.intervalRecord), rangeStart: slot.startMinute, rangeEnd: slot.startMinute + settings.intervalMinutes)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    timelineScroll
                        .focusable().focused($isListFocused).focusEffectDisabled()
                        .onKeyPress { handleKeyPress($0) }
                        .onDeleteCommand {
                            guard !isNoteFieldFocused, !(NSApp.keyWindow?.firstResponder is NSTextView), !selectedSlots.isEmpty else { return }
                            store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                            noteText = ""
                        }

                    if !selectedSlots.isEmpty {
                        SlotEditorBar(
                            selectedSlots: selectedSlots.sorted(),
                            activeCategories: activeCategories,
                            allEntriesSnapshots: entries.compactMap(\.snapshot),
                            categoriesByID: categoriesByID,
                            intervalMinutes: settings.intervalMinutes,
                            currentCategoryID: selectedSlots.sorted().first.flatMap { dominantRecord(for: $0)?.categoryID },
                            noteText: $noteText,
                            isNoteFocused: $isNoteFieldFocused,
                            onAssignCategory: { cat in
                                store.upsertSlots(Array(selectedSlots), category: cat, note: nil, updateCategory: true, updateNote: false, durationMinutes: settings.intervalMinutes, actionName: "Assign Category")
                                isListFocused = true
                            },
                            onApplyNote: { text, catID in
                                store.applyNote(to: Array(selectedSlots), text: text, suggestedCategoryID: catID, categories: categories, durationMinutes: settings.intervalMinutes)
                                isNoteFieldFocused = false; isListFocused = true
                            },
                            onFillDown: {
                                store.fillDown(slots: selectedSlots, durationMinutes: settings.intervalMinutes)
                                if let first = selectedSlots.sorted().first,
                                   let entry = store.fetchEntries(forDayKeys: [first.dayKey.rawValue])[SlotAddress(dayKey: first.dayKey, startMinute: first.startMinute)] {
                                    noteText = entry.note
                                } else {
                                    noteText = ""
                                }
                                isListFocused = true
                            },
                            onClear: {
                                store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                                noteText = ""; isListFocused = true
                            },
                            onDismiss: resetSelection
                        )
                    }
                }
                .frame(maxWidth: .infinity)

                WeekInspectorView(
                    title: "Daily Diagnostic",
                    subtitle: "\(dailyReport.totalMinutes) min logged · \(Int((dailyReport.coveragePercent * 100).rounded()))% of day window",
                    report: dailyReport,
                    maxNotes: 0,
                    emptyIcon: "sun.max",
                    emptyTitle: "Empty Day",
                    emptyDescription: "Click a row and press 1–9 to assign a category."
                )
                .frame(width: 300)
            }
        }
        .onAppear { isListFocused = true }
        .onDisappear {
            if isHoveringFillHandle || isDraggingFillHandle { NSCursor.arrow.set() }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            DateNavButtons(
                todayTitle: "Today",
                onPrevious: { selectedDay = selectedDay.addingDays(-1); resetSelection() },
                onToday: { selectedDay = currentLogicalSlot.dayKey; resetSelection() },
                onNext: { selectedDay = selectedDay.addingDays(1); resetSelection() }
            )

            Button { showDatePicker.toggle() } label: {
                HStack(spacing: 6) {
                    Text(selectedDay.formattedLong).font(.title3.weight(.semibold))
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

            Spacer()
            UndoRedoButtons()
            Text("\(TimeSlotMath.formatDuration(minutes: dailyReport.totalMinutes)) logged")
                .font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var timelineScroll: some View {
        let axis = layout
        return ScrollViewReader { proxy in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    // Layer 1: Discrete snap rows
                    VStack(spacing: 0) {
                        ForEach(slots, id: \.self) { minute in
                            let address = SlotAddress(dayKey: selectedDay, startMinute: minute)
                            let isCurrent = address == currentLogicalSlot
                            let fmt = TimeSlotMath.formatMinute(minute)
                            VStack(spacing: 0) {
                                if minute == 1440 && axis.hasMidnightBanner {
                                    HStack(spacing: 8) {
                                        Rectangle().fill(Color.orange.opacity(0.6)).frame(height: 1.5)
                                        Text("NEXT DAY · 00:00").font(.system(size: 9.5, weight: .bold, design: .monospaced)).foregroundStyle(.orange)
                                            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.orange.opacity(0.14)))
                                        Rectangle().fill(Color.orange.opacity(0.6)).frame(height: 1.5)
                                    }
                                    .padding(.horizontal, 12).frame(height: axis.midnightBannerHeight)
                                    .background(Color.orange.opacity(0.05))
                                }
                                HStack(spacing: 0) {
                                    HStack(spacing: 4) {
                                        Text(fmt.time)
                                            .font(.system(size: 12, weight: minute % 60 == 0 ? .semibold : .regular, design: .monospaced))
                                            .foregroundStyle(minute == 1440 ? Color.orange : (minute % 60 == 0 ? .primary : .secondary))
                                        if fmt.isNextDay { Text("+1").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(.orange) }
                                    }
                                    .frame(width: timeRailWidth, alignment: .leading).padding(.leading, 16)

                                    Rectangle().fill(Color.clear).frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .overlay { if isCurrent { Rectangle().strokeBorder(Color.orange.opacity(0.75), lineWidth: 1.2) } }
                                }
                                .frame(height: axis.rowHeight)
                                .overlay(alignment: .top) {
                                    Rectangle().fill(minute % 60 == 0 ? Color.primary.opacity(0.14) : Color.primary.opacity(0.05))
                                        .frame(height: minute % 60 == 0 ? 1 : 0.5)
                                }
                            }
                            .id(minute)
                        }
                    }

                    // Layer 2: True proportional entry blocks
                    ForEach(dayEntries) { entry in
                        let s = max(settings.dayStartMinute, entry.startMinute)
                        let e = min(settings.dayEndMinute, entry.startMinute + entry.durationMinutes)
                        if e > s {
                            let yTop = axis.y(for: s)
                            let h = max(14, axis.y(for: e, isEndBoundary: true) - yTop)
                            let hex = entry.category?.colorHex
                            HStack(spacing: 10) {
                                if let cat = entry.category {
                                    CategoryPill(name: cat.name, colorHex: cat.colorHex, isCompact: true).frame(minWidth: 92, alignment: .leading)
                                } else {
                                    Text("Uncategorized").font(.caption).foregroundStyle(.secondary).frame(minWidth: 92, alignment: .leading)
                                }
                                Text(entry.note.isEmpty ? "No note" : entry.note)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(entry.note.isEmpty ? Color.secondary.opacity(0.55) : Color.primary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(entry.durationMinutes)m").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12).frame(height: h).frame(maxWidth: .infinity, alignment: .leading)
                            .background(hex.map { Color.sliceFill(hex: $0, colorScheme: colorScheme).opacity(colorScheme == .dark ? 0.8 : 0.72) } ?? Color(nsColor: .controlBackgroundColor).opacity(0.8))
                            .overlay(alignment: .leading) { if let hex { Rectangle().fill(Color.sliceAccent(hex: hex, colorScheme: colorScheme)).frame(width: 3.5) } }
                            .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.7) }
                            .padding(.leading, timeRailWidth + 16).offset(y: yTop)
                            .allowsHitTesting(false)
                        }
                    }

                    // Selection & drag preview overlays
                    ForEach(Array(selectedSlots), id: \.id) { addr in
                        selectionOverlay(startMinute: addr.startMinute, opacity: 0.06, axis: axis)
                    }
                    if let s = dragStartRow, let e = dragEndRow {
                        ForEach(min(s, e)...max(s, e), id: \.self) { rowIdx in
                            if slots.indices.contains(rowIdx) { selectionOverlay(startMinute: slots[rowIdx], opacity: 0.10, axis: axis) }
                        }
                    }
                    if isDraggingFillHandle, let range = selectionRowRange, let endRow = fillDragEndRow, endRow > range.upperBound,
                       slots.indices.contains(range.upperBound + 1), slots.indices.contains(endRow) {
                        let yTop = axis.y(for: slots[range.upperBound + 1])
                        let yBottom = axis.y(for: slots[endRow] + settings.intervalMinutes, isEndBoundary: true)
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.08))
                            .overlay {
                                Rectangle()
                                    .inset(by: 1)
                                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            }
                            .frame(height: max(1, yBottom - yTop))
                            .padding(.leading, timeRailWidth + 16).offset(y: yTop)
                            .allowsHitTesting(false)
                    }
                    if let range = selectionRowRange, dragStartRow == nil, slots.indices.contains(range.upperBound) {
                        let handleY = min(axis.y(for: slots[range.upperBound] + settings.intervalMinutes, isEndBoundary: true) - 1, axis.totalHeight - 5)
                        let diameter: CGFloat = (isHoveringFillHandle || isDraggingFillHandle) ? 9 : 8
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Circle()
                                .fill(Color.accentColor)
                                .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                                .frame(width: diameter, height: diameter)
                        }
                        .padding(.trailing, max(0, 6 - diameter / 2))
                        .offset(y: handleY - diameter / 2)
                        .allowsHitTesting(false)
                    }
                }
                .frame(height: axis.totalHeight, alignment: .top)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { timelineWidthBox.value = $0 }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        let overHandle = dragStartRow == nil && isNearFillHandle(loc, axis: axis)
                        if overHandle != isHoveringFillHandle {
                            isHoveringFillHandle = overHandle
                            if !isDraggingFillHandle { (overHandle ? NSCursor.crosshair : NSCursor.arrow).set() }
                        }
                    case .ended:
                        if isHoveringFillHandle {
                            isHoveringFillHandle = false
                            if !isDraggingFillHandle { NSCursor.arrow.set() }
                        }
                    }
                }
                .onTapGesture { loc in
                    guard !isNearFillHandle(loc, axis: axis) else { return }
                    guard let row = axis.rowIndex(atY: loc.y, slotCount: slots.count) else { return }
                    handleTap(SlotAddress(dayKey: selectedDay, startMinute: slots[row]), rowIdx: row)
                }
                .gesture(
                    DragGesture(minimumDistance: 3, coordinateSpace: .local)
                        .onChanged { value in
                            if !isDraggingFillHandle && dragStartRow == nil && isNearFillHandle(value.startLocation, axis: axis) {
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
                            guard let start = dragStartRow ?? axis.rowIndex(atY: value.startLocation.y, slotCount: slots.count),
                                  let cur = axis.rowIndex(atY: value.location.y, slotCount: slots.count) else { return }
                            if dragStartRow == nil { dragStartRow = start }
                            if dragEndRow != cur { dragEndRow = cur }
                        }
                        .onEnded { value in
                            if isDraggingFillHandle {
                                if let range = selectionRowRange,
                                   let endRow = fillDragEndRow ?? axis.rowIndex(atY: value.location.y, slotCount: slots.count),
                                   endRow > range.upperBound {
                                    let targetSlots = Set(((range.upperBound + 1)...endRow).map { SlotAddress(dayKey: selectedDay, startMinute: slots[$0]) })
                                    store.repeatFill(sourceSlots: selectedSlots, targetSlots: targetSlots, durationMinutes: settings.intervalMinutes)
                                    selectedSlots.formUnion(targetSlots)
                                    anchorSlot = SlotAddress(dayKey: selectedDay, startMinute: slots[range.lowerBound])
                                    cursorSlot = SlotAddress(dayKey: selectedDay, startMinute: slots[endRow])
                                    noteText = selectedSlots.sorted().first.flatMap { dominantRecord(for: $0)?.note } ?? ""
                                }
                                isDraggingFillHandle = false
                                fillDragEndRow = nil
                                isListFocused = true
                                if !isHoveringFillHandle { NSCursor.arrow.set() }
                                return
                            }
                            if let start = dragStartRow ?? axis.rowIndex(atY: value.startLocation.y, slotCount: slots.count),
                               let end = axis.rowIndex(atY: value.location.y, slotCount: slots.count) {
                                selectedSlots = Set((min(start, end)...max(start, end)).map { SlotAddress(dayKey: selectedDay, startMinute: slots[$0]) })
                                anchorSlot = SlotAddress(dayKey: selectedDay, startMinute: slots[start])
                                cursorSlot = SlotAddress(dayKey: selectedDay, startMinute: slots[end])
                                noteText = selectedSlots.sorted().first.flatMap { dominantRecord(for: $0)?.note } ?? ""
                            }
                            dragStartRow = nil; dragEndRow = nil; isListFocused = true
                        }
                )
            }
            .onAppear {
                if slots.contains(currentLogicalSlot.startMinute) && selectedDay == currentLogicalSlot.dayKey {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { proxy.scrollTo(currentLogicalSlot.startMinute, anchor: .center) }
                }
            }
        }
    }

    private func selectionOverlay(startMinute: Int, opacity: Double, axis: TimeAxisLayout) -> some View {
        let yTop = axis.y(for: startMinute)
        return Rectangle()
            .strokeBorder(Color.accentColor, lineWidth: 2)
            .background(Color.accentColor.opacity(opacity))
            .frame(height: max(1, axis.y(for: startMinute + settings.intervalMinutes, isEndBoundary: true) - yTop))
            .padding(.leading, timeRailWidth + 16).offset(y: yTop)
            .allowsHitTesting(false)
    }

    // MARK: - Selection & Shortcuts

    private func fillHandlePoint(range: ClosedRange<Int>, axis: TimeAxisLayout) -> CGPoint {
        let x = max(timeRailWidth + 24, timelineWidthBox.value - 6)
        let y = min(axis.y(for: slots[range.upperBound] + settings.intervalMinutes, isEndBoundary: true) - 1, axis.totalHeight - 5)
        return CGPoint(x: x, y: y)
    }

    private func isNearFillHandle(_ point: CGPoint, axis: TimeAxisLayout) -> Bool {
        guard let range = selectionRowRange, slots.indices.contains(range.upperBound) else { return false }
        let pt = fillHandlePoint(range: range, axis: axis)
        return abs(point.x - pt.x) <= 9 && abs(point.y - pt.y) <= 9
    }

    private func resetSelection() {
        selectedSlots.removeAll(); anchorSlot = nil; cursorSlot = nil; isNoteFieldFocused = false
    }

    private func handleTap(_ address: SlotAddress, rowIdx: Int) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.shift), let anchor = anchorSlot, let aIdx = slots.firstIndex(of: anchor.startMinute) {
            selectedSlots = Set((min(aIdx, rowIdx)...max(aIdx, rowIdx)).map { SlotAddress(dayKey: selectedDay, startMinute: slots[$0]) })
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
        noteText = selectedSlots.sorted().first.flatMap { dominantRecord(for: $0)?.note } ?? ""
        isListFocused = true
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        if isNoteFieldFocused { return .ignored }
        if (press.modifiers.isEmpty || press.modifiers == .numericPad),
           press.characters.count == 1, let ch = press.characters.first, ("1"..."9").contains(ch),
           let cat = activeCategories.first(where: { $0.shortcutKey == String(ch) }), !selectedSlots.isEmpty {
            store.upsertSlots(Array(selectedSlots), category: cat, note: nil, updateCategory: true, updateNote: false, durationMinutes: settings.intervalMinutes, actionName: "Assign Category")
            return .handled
        }
        if let delta = press.navigationDelta, delta.dRow != 0 {
            move(delta: delta.dRow, extend: press.modifiers.contains(.shift))
            return .handled
        }
        switch press.key {
        case .return:
            if !selectedSlots.isEmpty { isNoteFieldFocused = true; return .handled }
        case .escape:
            resetSelection(); return .handled
        default:
            if press.isDeleteKey && !selectedSlots.isEmpty {
                store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes); noteText = ""
                return .handled
            }
        }
        return .ignored
    }

    private func move(delta: Int, extend: Bool) {
        guard let current = cursorSlot ?? anchorSlot ?? selectedSlots.first,
              let idx = slots.firstIndex(of: current.startMinute) else {
            let initial = SlotAddress(dayKey: selectedDay, startMinute: slots.first ?? settings.dayStartMinute)
            selectedSlots = [initial]; anchorSlot = initial; cursorSlot = initial
            noteText = dominantRecord(for: initial)?.note ?? ""
            return
        }
        let nextIdx = max(0, min(slots.count - 1, idx + delta))
        let next = SlotAddress(dayKey: selectedDay, startMinute: slots[nextIdx])
        cursorSlot = next
        if extend, let anchor = anchorSlot, let aIdx = slots.firstIndex(of: anchor.startMinute) {
            selectedSlots = Set((min(aIdx, nextIdx)...max(aIdx, nextIdx)).map { SlotAddress(dayKey: selectedDay, startMinute: slots[$0]) })
        } else {
            selectedSlots = [next]; anchorSlot = next
        }
        noteText = dominantRecord(for: next)?.note ?? ""
    }
}
