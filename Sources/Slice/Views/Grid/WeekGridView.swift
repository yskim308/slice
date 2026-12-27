import SwiftUI
import SwiftData
import AppKit
import SliceCore

struct GridCoords: Equatable, Hashable {
    let dayIdx: Int
    let rowIdx: Int
}

private struct WeekEntryBlock: Equatable, Identifiable {
    let id: UUID
    let startMinute: Int
    let durationMinutes: Int
    let categoryID: UUID?
    let colorHex: String?
    let displayText: String
    let note: String
    let continuesFromAbove: Bool

    var endMinute: Int { startMinute + durationMinutes }
}

struct WeekGridView: View {
    @Binding var selectedDay: DayKey

    @Environment(SliceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var selectedSlots: Set<SlotAddress> = []
    @State private var anchorSlot: SlotAddress?
    @State private var cursorSlot: SlotAddress?
    @State private var noteText: String = ""
    @State private var showInspector: Bool = true
    @State private var paintMode: Bool = false
    @State private var brushCategoryID: UUID?
    @State private var dragStartCoords: GridCoords?
    @State private var dragEndCoords: GridCoords?
    @State private var hoveredCoords: GridCoords?
    @State private var clipboard: (categoryID: UUID?, note: String)?
    @State private var gridWidth: CGFloat = 700

    @FocusState private var isNoteFieldFocused: Bool
    @FocusState private var isGridFocused: Bool

    private let timeRailWidth: CGFloat = 60
    private let midnightBannerHeight: CGFloat = 20

    private var pixelsPerHour: CGFloat {
        settings.intervalMinutes <= 10 ? 108 : 78
    }

    private var pixelsPerMinute: CGFloat {
        pixelsPerHour / 60.0
    }

    private var rowHeight: CGFloat {
        CGFloat(settings.intervalMinutes) * pixelsPerMinute
    }

    private var activeCategories: [SliceCategory] {
        categories.filter { !$0.isArchived }
    }

    private var categoriesByID: [UUID: CategorySnapshot] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.snapshot) })
    }

    private var weekDays: [DayKey] {
        selectedDay.daysInWeek(weekStartsOnMonday: settings.weekStartsOnMonday)
    }

    private var slots: [Int] {
        settings.slotsForDay
    }

    private var currentLogicalSlot: SlotAddress {
        settings.currentLogicalSlot()
    }

    private var hasMidnightBanner: Bool {
        settings.dayStartMinute < 1440 && settings.dayEndMinute > 1440
    }

    private var totalGridHeight: CGFloat {
        CGFloat(max(60, settings.dayEndMinute - settings.dayStartMinute)) * pixelsPerMinute
            + (hasMidnightBanner ? midnightBannerHeight : 0)
    }

    private var weekTitle: String {
        guard let first = weekDays.first, let last = weekDays.last else { return "" }
        return "\(first.formattedMonthDay) – \(last.formattedMedium)"
    }

    private struct WeekDataBundle {
        let blocksByDay: [DayKey: [WeekEntryBlock]]
        let recordsByDay: [DayKey: [IntervalRecord]]
        let weekSnapshots: [EntrySnapshot]
        let dayMinutes: [DayKey: Int]
    }

    private var weekData: WeekDataBundle {
        let days = weekDays
        let dayKeyStrings = Set(days.map(\.rawValue))
        var dayKeyByString: [String: DayKey] = [:]
        dayKeyByString.reserveCapacity(7)
        for d in days {
            dayKeyByString[d.rawValue] = d
        }

        var rawByDay: [DayKey: [TimeEntry]] = [:]
        var snapshots: [EntrySnapshot] = []
        var dayMins: [DayKey: Int] = [:]

        for entry in entries where dayKeyStrings.contains(entry.dayKey) {
            guard let dk = dayKeyByString[entry.dayKey] else { continue }
            rawByDay[dk, default: []].append(entry)
            snapshots.append(EntrySnapshot(
                id: entry.id,
                dayKey: dk,
                startMinute: entry.startMinute,
                durationMinutes: entry.durationMinutes,
                categoryID: entry.category?.id,
                note: entry.note,
                updatedAt: entry.updatedAt
            ))
            dayMins[dk, default: 0] += entry.durationMinutes
        }

        var blocksByDay: [DayKey: [WeekEntryBlock]] = [:]
        var recordsByDay: [DayKey: [IntervalRecord]] = [:]

        for day in days {
            let sorted = (rawByDay[day] ?? []).sorted { $0.startMinute < $1.startMinute }
            var blocks: [WeekEntryBlock] = []
            var recs: [IntervalRecord] = []
            blocks.reserveCapacity(sorted.count)
            recs.reserveCapacity(sorted.count)

            var prevEnd: Int? = nil
            var prevCatID: UUID? = nil
            var prevNoteLower: String? = nil

            for entry in sorted {
                let catID = entry.category?.id
                let trimmed = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
                let noteLower = trimmed.lowercased()
                let continues = prevEnd == entry.startMinute && catID == prevCatID && noteLower == prevNoteLower
                let display = trimmed.isEmpty ? (entry.category?.name ?? "") : trimmed

                blocks.append(WeekEntryBlock(
                    id: entry.id,
                    startMinute: entry.startMinute,
                    durationMinutes: entry.durationMinutes,
                    categoryID: catID,
                    colorHex: entry.category?.colorHex,
                    displayText: display,
                    note: entry.note,
                    continuesFromAbove: continues
                ))
                recs.append(IntervalRecord(
                    startMinute: entry.startMinute,
                    durationMinutes: entry.durationMinutes,
                    categoryID: catID,
                    note: entry.note
                ))

                prevEnd = entry.startMinute + entry.durationMinutes
                prevCatID = catID
                prevNoteLower = noteLower
            }

            blocksByDay[day] = blocks
            recordsByDay[day] = recs
        }

        return WeekDataBundle(
            blocksByDay: blocksByDay,
            recordsByDay: recordsByDay,
            weekSnapshots: snapshots,
            dayMinutes: dayMins
        )
    }

    private func dominantRecord(for slot: SlotAddress, in bundle: WeekDataBundle) -> IntervalRecord? {
        let recs = bundle.recordsByDay[slot.dayKey] ?? []
        return IntervalReconciler.dominantOverlap(
            in: recs,
            rangeStart: slot.startMinute,
            rangeEnd: slot.startMinute + settings.intervalMinutes
        )
    }

    private func makeInspectorReport(from bundle: WeekDataBundle) -> AnalyticsReport {
        let catSnaps = categories.map(\.snapshot)
        let filter: AnalyticsFilter
        if selectedSlots.count > 1 {
            let days = selectedSlots.map(\.dayKey)
            let mins = selectedSlots.map(\.startMinute)
            // Compute overlap across only the selected slot ranges.
            let selSet = selectedSlots
            let interval = settings.intervalMinutes
            let filteredSnaps = bundle.weekSnapshots.filter { snap in
                selSet.contains { addr in
                    addr.dayKey == snap.dayKey &&
                    TimeSlotMath.overlapMinutes(
                        entryStart: snap.startMinute,
                        entryDuration: snap.durationMinutes,
                        rangeStart: addr.startMinute,
                        rangeEnd: addr.startMinute + interval
                    ) > 0
                }
            }
            filter = AnalyticsFilter(
                startDay: days.min() ?? selectedDay,
                endDay: days.max() ?? selectedDay,
                timeStartMinute: mins.min() ?? settings.dayStartMinute,
                timeEndMinute: (mins.max() ?? settings.dayEndMinute) + interval
            )
            return AnalyticsEngine.compute(
                entries: filteredSnaps,
                categories: catSnaps,
                filter: filter,
                weekStartsOnMonday: settings.weekStartsOnMonday
            )
        } else {
            filter = AnalyticsFilter(
                startDay: weekDays.first ?? selectedDay,
                endDay: weekDays.last ?? selectedDay,
                timeStartMinute: settings.dayStartMinute,
                timeEndMinute: settings.dayEndMinute
            )
            return AnalyticsEngine.compute(
                entries: bundle.weekSnapshots,
                categories: catSnaps,
                filter: filter,
                weekStartsOnMonday: settings.weekStartsOnMonday
            )
        }
    }

    private var contextTargetSlots: [SlotAddress] {
        if let hovered = hoveredCoords,
           weekDays.indices.contains(hovered.dayIdx),
           slots.indices.contains(hovered.rowIdx) {
            let addr = SlotAddress(dayKey: weekDays[hovered.dayIdx], startMinute: slots[hovered.rowIdx])
            return selectedSlots.contains(addr) ? Array(selectedSlots) : [addr]
        }
        return Array(selectedSlots)
    }

    var body: some View {
        let bundle = weekData

        VStack(spacing: 0) {
            toolbarHeader
            Divider()

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    gridHeaderRow(dayMinutes: bundle.dayMinutes)
                    Divider()

                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            gridBody(bundle: bundle)
                                .focusable()
                                .focused($isGridFocused)
                                .focusEffectDisabled()
                                .onKeyPress { press in
                                    handleKeyPress(press, bundle: bundle)
                                }
                                .onDeleteCommand {
                                    guard !isNoteFieldFocused,
                                          !(NSApp.keyWindow?.firstResponder is NSTextView),
                                          !selectedSlots.isEmpty else { return }
                                    store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                                    noteText = ""
                                }
                        }
                        .onAppear {
                            let target = slots.contains(currentLogicalSlot.startMinute) ? currentLogicalSlot.startMinute : slots.first
                            if let target {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                    proxy.scrollTo(target, anchor: .center)
                                }
                            }
                        }
                    }

                    if !selectedSlots.isEmpty {
                        let firstSelectedCatID = selectedSlots.sorted().first.flatMap { dominantRecord(for: $0, in: bundle)?.categoryID }
                        SlotEditorBar(
                            selectedSlots: selectedSlots.sorted(),
                            activeCategories: activeCategories,
                            allEntriesSnapshots: entries.compactMap(\.snapshot),
                            categoriesByID: categoriesByID,
                            intervalMinutes: settings.intervalMinutes,
                            currentCategoryID: firstSelectedCatID,
                            noteText: $noteText,
                            isNoteFocused: $isNoteFieldFocused,
                            onAssignCategory: { cat in
                                assignCategory(cat, to: Array(selectedSlots))
                            },
                            onApplyNote: { text, suggestedCatID in
                                applyNote(text, suggestedCategoryID: suggestedCatID, to: Array(selectedSlots))
                            },
                            onFillDown: { fillDownSelected(bundle: bundle) },
                            onClear: {
                                store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                                noteText = ""
                                isGridFocused = true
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

                if showInspector {
                    WeekInspectorView(
                        title: selectedSlots.count > 1 ? "Selection Summary" : "Week Summary",
                        subtitle: selectedSlots.count > 1
                            ? "\(selectedSlots.count) selected slots"
                            : weekTitle,
                        report: makeInspectorReport(from: bundle)
                    )
                    .frame(width: 256)
                }
            }
        }
        .onAppear {
            if brushCategoryID == nil {
                brushCategoryID = activeCategories.first?.id
            }
            isGridFocused = true
        }
    }

    // MARK: - Header Toolbar

    private var toolbarHeader: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Button {
                    selectedDay = selectedDay.addingDays(-7)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Today") {
                    selectedDay = currentLogicalSlot.dayKey
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    selectedDay = selectedDay.addingDays(7)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text(weekTitle)
                .font(.title3.weight(.semibold))

            Text("\(settings.intervalMinutes)m snap")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .help("Change snap interval in Settings (⌘,)")

            Spacer()

            // Undo / Redo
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

            // Paint brush mode for rapid dragging
            HStack(spacing: 6) {
                Toggle(isOn: $paintMode) {
                    Label("Paint", systemImage: "paintbrush.pointed")
                        .font(.caption.weight(.medium))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Drag across cells to paint directly with the chosen category")

                if paintMode {
                    ForEach(activeCategories) { cat in
                        Button {
                            brushCategoryID = cat.id
                        } label: {
                            HStack(spacing: 4) {
                                CategorySwatchDot(colorHex: cat.colorHex, size: 9)
                                Text(cat.name)
                                    .font(.caption2.weight(brushCategoryID == cat.id ? .bold : .regular))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(brushCategoryID == cat.id ? Color.accentColor.opacity(0.18) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Toggle Week Inspector")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Sticky Day Columns Header

    private func gridHeaderRow(dayMinutes: [DayKey: Int]) -> some View {
        HStack(spacing: 0) {
            Text("Time")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: timeRailWidth, height: 42)

            ForEach(weekDays) { day in
                let isToday = day == currentLogicalSlot.dayKey
                let mins = dayMinutes[day] ?? 0
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Text(day.weekdayShort)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
                        Text("\(day.day)")
                            .font(.system(size: 12, weight: isToday ? .bold : .semibold))
                            .foregroundStyle(isToday ? Color.white : Color.primary)
                            .padding(.horizontal, isToday ? 6 : 0)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(isToday ? Color.accentColor : Color.clear)
                            )
                    }
                    Text(mins > 0 ? TimeSlotMath.formatHours(minutes: mins) : "—")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(mins > 0 ? .secondary : .tertiary)
                }
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(isToday ? Color.accentColor.opacity(0.05) : Color.clear)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Two-Layer Proportional Canvas Grid Body

    private func gridBody(bundle: WeekDataBundle) -> some View {
        let colWidth = max(40, (gridWidth - timeRailWidth) / 7.0)

        return ZStack(alignment: .topLeading) {
            // Invisible scroll anchors
            VStack(spacing: 0) {
                ForEach(slots, id: \.self) { minute in
                    if minute == 1440 && hasMidnightBanner {
                        Color.clear.frame(width: 1, height: midnightBannerHeight)
                    }
                    Color.clear.frame(width: 1, height: rowHeight).id(minute)
                }
            }
            .allowsHitTesting(false)

            // Layer 1: Proportional data canvas (entries drawn at exact start/end times + faint snap grid lines)
            WeekGridDataCanvas(
                weekDays: weekDays,
                slots: slots,
                blocksByDay: bundle.blocksByDay,
                dayStartMinute: settings.dayStartMinute,
                dayEndMinute: settings.dayEndMinute,
                todayKey: currentLogicalSlot.dayKey,
                timeRailWidth: timeRailWidth,
                pixelsPerMinute: pixelsPerMinute,
                midnightBannerHeight: midnightBannerHeight,
                hasMidnightBanner: hasMidnightBanner,
                colorScheme: colorScheme
            )
            .allowsHitTesting(false)

            // Layer 2: Lightweight snap-grid selection / drag / hover overlay
            WeekGridSelectionCanvas(
                weekDays: weekDays,
                slots: slots,
                selectedSlots: selectedSlots,
                currentLogicalSlot: currentLogicalSlot,
                hoveredCoords: hoveredCoords,
                dragStartCoords: dragStartCoords,
                dragEndCoords: dragEndCoords,
                paintMode: paintMode,
                dayStartMinute: settings.dayStartMinute,
                intervalMinutes: settings.intervalMinutes,
                timeRailWidth: timeRailWidth,
                pixelsPerMinute: pixelsPerMinute,
                midnightBannerHeight: midnightBannerHeight,
                hasMidnightBanner: hasMidnightBanner
            )
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .frame(height: totalGridHeight)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { gridWidth = geo.size.width }
                    .onChange(of: geo.size.width) { _, newWidth in
                        if abs(newWidth - gridWidth) > 0.5 {
                            gridWidth = newWidth
                        }
                    }
            }
        )
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                let next = addressIndex(at: location, colWidth: colWidth)
                if next != hoveredCoords {
                    hoveredCoords = next
                }
            case .ended:
                if hoveredCoords != nil {
                    hoveredCoords = nil
                }
            }
        }
        .onTapGesture { location in
            guard let coords = addressIndex(at: location, colWidth: colWidth) else { return }
            let address = SlotAddress(dayKey: weekDays[coords.dayIdx], startMinute: slots[coords.rowIdx])
            handleCellTap(address: address, modifiers: NSEvent.modifierFlags, bundle: bundle)
        }
        .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .local)
                .onChanged { value in
                    guard let start = dragStartCoords ?? addressIndex(at: value.startLocation, colWidth: colWidth),
                          let current = addressIndex(at: value.location, colWidth: colWidth) else {
                        return
                    }
                    if dragStartCoords == nil {
                        dragStartCoords = start
                    }
                    if dragEndCoords != current {
                        dragEndCoords = current
                    }
                }
                .onEnded { value in
                    if let start = dragStartCoords ?? addressIndex(at: value.startLocation, colWidth: colWidth),
                       let end = addressIndex(at: value.location, colWidth: colWidth) {
                        let rect = addressesInRect(from: start, to: end)
                        if paintMode {
                            let brushCat = activeCategories.first(where: { $0.id == brushCategoryID }) ?? activeCategories.first
                            store.upsertSlots(
                                Array(rect),
                                category: brushCat,
                                note: nil,
                                updateCategory: true,
                                updateNote: false,
                                durationMinutes: settings.intervalMinutes,
                                actionName: "Paint Slots"
                            )
                        } else {
                            selectedSlots = rect
                            anchorSlot = SlotAddress(dayKey: weekDays[start.dayIdx], startMinute: slots[start.rowIdx])
                            cursorSlot = SlotAddress(dayKey: weekDays[end.dayIdx], startMinute: slots[end.rowIdx])
                            syncNoteFieldWithSelection(bundle: bundle)
                        }
                    }
                    dragStartCoords = nil
                    dragEndCoords = nil
                    isGridFocused = true
                }
        )
        .contextMenu {
            let targets = contextTargetSlots
            let firstRecord = targets.first.flatMap { dominantRecord(for: $0, in: bundle) }

            Menu("Assign Category") {
                ForEach(activeCategories) { cat in
                    Button {
                        assignCategory(cat, to: targets)
                    } label: {
                        Text(cat.shortcutKey.map { "\($0) · \(cat.name)" } ?? cat.name)
                    }
                }
            }
            .disabled(targets.isEmpty)

            Divider()

            Button("Copy") {
                if let r = firstRecord {
                    clipboard = (r.categoryID, r.note)
                }
            }
            .disabled(firstRecord == nil)

            Button("Paste") {
                guard let clip = clipboard, !targets.isEmpty else { return }
                let cat = clip.categoryID.flatMap { id in categories.first(where: { $0.id == id }) }
                store.upsertSlots(
                    targets,
                    category: cat,
                    note: clip.note,
                    updateCategory: true,
                    updateNote: true,
                    durationMinutes: settings.intervalMinutes,
                    actionName: "Paste"
                )
            }
            .disabled(clipboard == nil || targets.isEmpty)

            Divider()

            Button("Clear", role: .destructive) {
                store.clearSlots(targets, durationMinutes: settings.intervalMinutes)
            }
            .disabled(targets.isEmpty)
        }
    }

    // MARK: - Selection & Geometry Helpers

    private func addressIndex(at point: CGPoint, colWidth: CGFloat) -> GridCoords? {
        let x = point.x - timeRailWidth
        guard x >= 0, !slots.isEmpty else { return nil }
        let dayIdx = max(0, min(6, Int(x / colWidth)))

        var adjustedY = point.y
        if hasMidnightBanner {
            let midTop = CGFloat(1440 - settings.dayStartMinute) * pixelsPerMinute
            if adjustedY >= midTop + midnightBannerHeight {
                adjustedY -= midnightBannerHeight
            } else if adjustedY >= midTop {
                adjustedY = midTop
            }
        }
        let minuteOffset = adjustedY / pixelsPerMinute
        let rowIdx = max(0, min(slots.count - 1, Int(minuteOffset / CGFloat(settings.intervalMinutes))))
        return GridCoords(dayIdx: dayIdx, rowIdx: rowIdx)
    }

    private func addressesInRect(from a: GridCoords, to b: GridCoords) -> Set<SlotAddress> {
        let dMin = min(a.dayIdx, b.dayIdx)
        let dMax = max(a.dayIdx, b.dayIdx)
        let rMin = min(a.rowIdx, b.rowIdx)
        let rMax = max(a.rowIdx, b.rowIdx)
        var set = Set<SlotAddress>()
        set.reserveCapacity((dMax - dMin + 1) * (rMax - rMin + 1))
        for d in dMin...dMax {
            for r in rMin...rMax {
                set.insert(SlotAddress(dayKey: weekDays[d], startMinute: slots[r]))
            }
        }
        return set
    }

    private func handleCellTap(
        address: SlotAddress,
        modifiers: NSEvent.ModifierFlags,
        bundle: WeekDataBundle
    ) {
        if paintMode {
            let brushCat = activeCategories.first(where: { $0.id == brushCategoryID }) ?? activeCategories.first
            store.upsertSlots(
                [address],
                category: brushCat,
                note: nil,
                updateCategory: true,
                updateNote: false,
                durationMinutes: settings.intervalMinutes,
                actionName: "Paint Slots"
            )
            isGridFocused = true
            return
        }

        if modifiers.contains(.shift), let anchor = anchorSlot,
           let aDay = weekDays.firstIndex(of: anchor.dayKey),
           let aRow = slots.firstIndex(of: anchor.startMinute),
           let bDay = weekDays.firstIndex(of: address.dayKey),
           let bRow = slots.firstIndex(of: address.startMinute) {
            selectedSlots = addressesInRect(from: GridCoords(dayIdx: aDay, rowIdx: aRow), to: GridCoords(dayIdx: bDay, rowIdx: bRow))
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
        syncNoteFieldWithSelection(bundle: bundle)
        isGridFocused = true
    }

    private func syncNoteFieldWithSelection(bundle: WeekDataBundle) {
        if let first = selectedSlots.sorted().first {
            noteText = dominantRecord(for: first, in: bundle)?.note ?? ""
        } else {
            noteText = ""
        }
    }

    // MARK: - Actions & Keyboard Shortcuts

    private func assignCategory(_ category: SliceCategory?, to targets: [SlotAddress]) {
        store.upsertSlots(
            targets,
            category: category,
            note: nil,
            updateCategory: true,
            updateNote: false,
            durationMinutes: settings.intervalMinutes,
            actionName: "Assign Category"
        )
        isGridFocused = true
    }

    private func applyNote(_ text: String, suggestedCategoryID: UUID?, to targets: [SlotAddress]) {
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
        isGridFocused = true
    }

    private func fillDownSelected(bundle: WeekDataBundle) {
        let sorted = selectedSlots.sorted()
        guard let first = sorted.first, sorted.count > 1 else { return }
        let source = dominantRecord(for: first, in: bundle)
        let sourceCat = source?.categoryID.flatMap { id in categories.first(where: { $0.id == id }) }
        store.upsertSlots(
            Array(sorted.dropFirst()),
            category: sourceCat,
            note: source?.note ?? "",
            updateCategory: true,
            updateNote: true,
            durationMinutes: settings.intervalMinutes,
            actionName: "Fill Down"
        )
        isGridFocused = true
    }

    private func handleKeyPress(_ press: KeyPress, bundle: WeekDataBundle) -> KeyPress.Result {
        if isNoteFieldFocused { return .ignored }

        if press.modifiers.isEmpty || press.modifiers == .numericPad {
            let chars = press.characters
            if chars.count == 1, let ch = chars.first, ("1"..."9").contains(ch) {
                if let matched = activeCategories.first(where: { $0.shortcutKey == String(ch) }),
                   !selectedSlots.isEmpty {
                    assignCategory(matched, to: Array(selectedSlots))
                    return .handled
                }
            }
        }

        switch press.key {
        case .upArrow:
            moveSelection(dDay: 0, dRow: -1, extend: press.modifiers.contains(.shift), bundle: bundle)
            return .handled
        case .downArrow:
            moveSelection(dDay: 0, dRow: 1, extend: press.modifiers.contains(.shift), bundle: bundle)
            return .handled
        case .leftArrow:
            moveSelection(dDay: -1, dRow: 0, extend: press.modifiers.contains(.shift), bundle: bundle)
            return .handled
        case .rightArrow:
            moveSelection(dDay: 1, dRow: 0, extend: press.modifiers.contains(.shift), bundle: bundle)
            return .handled
        case .delete, .deleteForward:
            if !selectedSlots.isEmpty {
                store.clearSlots(Array(selectedSlots), durationMinutes: settings.intervalMinutes)
                noteText = ""
                return .handled
            }
        case .return:
            if !selectedSlots.isEmpty {
                isNoteFieldFocused = true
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
            if press.characters == "e" && !selectedSlots.isEmpty && press.modifiers.isEmpty {
                isNoteFieldFocused = true
                return .handled
            }
        }
        return .ignored
    }

    private func moveSelection(dDay: Int, dRow: Int, extend: Bool, bundle: WeekDataBundle) {
        guard let current = cursorSlot ?? anchorSlot ?? selectedSlots.first else {
            let initial = SlotAddress(dayKey: currentLogicalSlot.dayKey, startMinute: currentLogicalSlot.startMinute)
            selectedSlots = [initial]
            anchorSlot = initial
            cursorSlot = initial
            syncNoteFieldWithSelection(bundle: bundle)
            return
        }
        guard let curDay = weekDays.firstIndex(of: current.dayKey),
              let curRow = slots.firstIndex(of: current.startMinute) else {
            return
        }
        let newDay = max(0, min(6, curDay + dDay))
        let newRow = max(0, min(slots.count - 1, curRow + dRow))
        let next = SlotAddress(dayKey: weekDays[newDay], startMinute: slots[newRow])

        cursorSlot = next
        if extend, let anchor = anchorSlot,
           let aDay = weekDays.firstIndex(of: anchor.dayKey),
           let aRow = slots.firstIndex(of: anchor.startMinute) {
            selectedSlots = addressesInRect(from: GridCoords(dayIdx: aDay, rowIdx: aRow), to: GridCoords(dayIdx: newDay, rowIdx: newRow))
        } else {
            selectedSlots = [next]
            anchorSlot = next
        }
        syncNoteFieldWithSelection(bundle: bundle)
    }
}

// MARK: - Coordinate Mapping Helper

private func timeAxisY(
    minute: Int,
    dayStartMinute: Int,
    pixelsPerMinute: CGFloat,
    hasMidnightBanner: Bool,
    midnightBannerHeight: CGFloat,
    isEndBoundary: Bool = false
) -> CGFloat {
    var y = CGFloat(minute - dayStartMinute) * pixelsPerMinute
    if hasMidnightBanner {
        if isEndBoundary {
            if minute > 1440 { y += midnightBannerHeight }
        } else {
            if minute >= 1440 { y += midnightBannerHeight }
        }
    }
    return y
}

// MARK: - Layer 1: Proportional Data Canvas

private struct WeekGridDataCanvas: View, Equatable {
    let weekDays: [DayKey]
    let slots: [Int]
    let blocksByDay: [DayKey: [WeekEntryBlock]]
    let dayStartMinute: Int
    let dayEndMinute: Int
    let todayKey: DayKey
    let timeRailWidth: CGFloat
    let pixelsPerMinute: CGFloat
    let midnightBannerHeight: CGFloat
    let hasMidnightBanner: Bool
    let colorScheme: ColorScheme

    var body: some View {
        Canvas { context, size in
            let colWidth = max(40, (size.width - timeRailWidth) / 7.0)
            let railBg = Color(nsColor: .controlBackgroundColor).opacity(0.45)
            let lineSubtle = Color.primary.opacity(0.07)
            let lineHour = Color.primary.opacity(0.16)
            let colDivider = Color.primary.opacity(0.08)
            let todayTint = Color.accentColor.opacity(0.025)

            // Time rail background
            context.fill(Path(CGRect(x: 0, y: 0, width: timeRailWidth, height: size.height)), with: .color(railBg))

            // Today column subtle tint
            if let todayIdx = weekDays.firstIndex(of: todayKey) {
                let x = timeRailWidth + CGFloat(todayIdx) * colWidth
                context.fill(Path(CGRect(x: x, y: 0, width: colWidth, height: size.height)), with: .color(todayTint))
            }

            // 1. Draw actual stored entry blocks at their true proportional Y position & height!
            for (dayIdx, day) in weekDays.enumerated() {
                guard let blocks = blocksByDay[day], !blocks.isEmpty else { continue }
                let x = timeRailWidth + CGFloat(dayIdx) * colWidth

                for block in blocks {
                    let clampedStart = max(dayStartMinute, block.startMinute)
                    let clampedEnd = min(dayEndMinute, block.endMinute)
                    guard clampedEnd > clampedStart else { continue }

                    // Split cleanly across midnight banner if an entry straddles 1440.
                    let segments: [(Int, Int)]
                    if hasMidnightBanner && clampedStart < 1440 && clampedEnd > 1440 {
                        segments = [(clampedStart, 1440), (1440, clampedEnd)]
                    } else {
                        segments = [(clampedStart, clampedEnd)]
                    }

                    for (segIdx, seg) in segments.enumerated() {
                        let yTop = timeAxisY(
                            minute: seg.0,
                            dayStartMinute: dayStartMinute,
                            pixelsPerMinute: pixelsPerMinute,
                            hasMidnightBanner: hasMidnightBanner,
                            midnightBannerHeight: midnightBannerHeight
                        )
                        let yBottom = timeAxisY(
                            minute: seg.1,
                            dayStartMinute: dayStartMinute,
                            pixelsPerMinute: pixelsPerMinute,
                            hasMidnightBanner: hasMidnightBanner,
                            midnightBannerHeight: midnightBannerHeight,
                            isEndBoundary: true
                        )
                        let height = max(1, yBottom - yTop)
                        let rect = CGRect(x: x, y: yTop, width: colWidth, height: height)

                        if let hex = block.colorHex {
                            context.fill(Path(rect), with: .color(Color.sliceFill(hex: hex, colorScheme: colorScheme)))
                            let stripe = CGRect(x: x, y: yTop, width: 3, height: height)
                            context.fill(Path(stripe), with: .color(Color.sliceAccent(hex: hex, colorScheme: colorScheme)))
                        }

                        // Subtle separator line at the top of each distinct entry
                        if !block.continuesFromAbove || segIdx > 0 {
                            context.fill(Path(CGRect(x: x, y: yTop, width: colWidth, height: 0.7)), with: .color(Color.primary.opacity(0.14)))
                        } else {
                            context.fill(Path(CGRect(x: x, y: yTop, width: colWidth, height: 0.5)), with: .color(Color.primary.opacity(0.04)))
                        }

                        // Label (shown only on first segment and if tall enough to read cleanly)
                        if segIdx == 0 && !block.displayText.isEmpty && height >= 12 {
                            let ink = block.colorHex.map { Color.sliceInk(hex: $0, colorScheme: colorScheme) } ?? Color.primary
                            let resolved = context.resolve(
                                Text(block.displayText)
                                    .font(.system(size: 11, weight: block.continuesFromAbove ? .regular : .medium))
                                    .foregroundColor(ink.opacity(block.continuesFromAbove ? 0.55 : 0.95))
                            )
                            context.drawLayer { layer in
                                layer.clip(to: Path(CGRect(x: x + 8, y: yTop, width: max(0, colWidth - 12), height: height)))
                                layer.draw(resolved, at: CGPoint(x: x + 8, y: yTop + min(height / 2, 13)), anchor: .leading)
                            }
                        }
                    }
                }
            }

            // 2. Draw faint snap grid lines & time rail labels on top of backgrounds
            for minute in slots {
                let y = timeAxisY(
                    minute: minute,
                    dayStartMinute: dayStartMinute,
                    pixelsPerMinute: pixelsPerMinute,
                    hasMidnightBanner: hasMidnightBanner,
                    midnightBannerHeight: midnightBannerHeight
                )
                let isHourMark = minute % 60 == 0
                let isMidnight = minute == 1440
                let lineH: CGFloat = isHourMark ? 0.9 : 0.5
                context.fill(
                    Path(CGRect(x: timeRailWidth, y: y, width: size.width - timeRailWidth, height: lineH)),
                    with: .color(isHourMark ? lineHour : lineSubtle)
                )

                let formatted = TimeSlotMath.formatMinute(minute)
                let timeColor: Color = isMidnight ? .orange : (isHourMark ? .primary.opacity(0.85) : .secondary.opacity(0.7))
                let timeText = formatted.isNextDay
                    ? (Text(formatted.time)
                        .font(.system(size: 10.5, weight: isHourMark ? .semibold : .regular, design: .monospaced))
                        .foregroundColor(timeColor)
                       + Text(" +1")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.orange))
                    : Text(formatted.time)
                        .font(.system(size: 10.5, weight: isHourMark ? .semibold : .regular, design: .monospaced))
                        .foregroundColor(timeColor)

                context.draw(
                    context.resolve(timeText),
                    at: CGPoint(x: timeRailWidth / 2, y: y + 10),
                    anchor: .center
                )
            }

            // Always draw crisp hour ticks even if snap interval doesn't land on :00
            let firstHour = (dayStartMinute + 59) / 60 * 60
            var h = firstHour
            while h < dayEndMinute {
                if !slots.contains(h) {
                    let y = timeAxisY(
                        minute: h,
                        dayStartMinute: dayStartMinute,
                        pixelsPerMinute: pixelsPerMinute,
                        hasMidnightBanner: hasMidnightBanner,
                        midnightBannerHeight: midnightBannerHeight
                    )
                    context.fill(
                        Path(CGRect(x: timeRailWidth, y: y, width: size.width - timeRailWidth, height: 0.9)),
                        with: .color(lineHour)
                    )
                }
                h += 60
            }

            // 3. Midnight banner
            if hasMidnightBanner {
                let bannerTop = CGFloat(1440 - dayStartMinute) * pixelsPerMinute
                let bannerRect = CGRect(x: 0, y: bannerTop, width: size.width, height: midnightBannerHeight)
                context.fill(Path(bannerRect), with: .color(Color(nsColor: .windowBackgroundColor)))
                context.fill(Path(bannerRect), with: .color(Color.orange.opacity(0.08)))
                let midY = bannerTop + midnightBannerHeight / 2
                context.fill(Path(CGRect(x: 8, y: midY - 0.75, width: size.width - 16, height: 1.5)), with: .color(Color.orange.opacity(0.55)))

                let labelText = context.resolve(
                    Text("NEXT DAY · 00:00")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.orange)
                )
                let labelSize = labelText.measure(in: CGSize(width: 200, height: midnightBannerHeight))
                let pillRect = CGRect(
                    x: (size.width - labelSize.width - 14) / 2,
                    y: bannerTop + 2,
                    width: labelSize.width + 14,
                    height: midnightBannerHeight - 4
                )
                context.fill(Path(roundedRect: pillRect, cornerRadius: 8), with: .color(Color(nsColor: .windowBackgroundColor)))
                context.fill(Path(roundedRect: pillRect, cornerRadius: 8), with: .color(Color.orange.opacity(0.14)))
                context.draw(labelText, at: CGPoint(x: size.width / 2, y: midY), anchor: .center)
            }

            // 4. Vertical column dividers
            for dayIdx in 0..<7 {
                let x = timeRailWidth + CGFloat(dayIdx) * colWidth
                context.fill(Path(CGRect(x: x, y: 0, width: 0.75, height: size.height)), with: .color(colDivider))
            }
        }
    }
}

// MARK: - Layer 2: Lightweight Snap-Grid Selection / Drag / Hover Overlay Canvas

private struct WeekGridSelectionCanvas: View {
    let weekDays: [DayKey]
    let slots: [Int]
    let selectedSlots: Set<SlotAddress>
    let currentLogicalSlot: SlotAddress
    let hoveredCoords: GridCoords?
    let dragStartCoords: GridCoords?
    let dragEndCoords: GridCoords?
    let paintMode: Bool
    let dayStartMinute: Int
    let intervalMinutes: Int
    let timeRailWidth: CGFloat
    let pixelsPerMinute: CGFloat
    let midnightBannerHeight: CGFloat
    let hasMidnightBanner: Bool

    var body: some View {
        Canvas { context, size in
            let colWidth = max(40, (size.width - timeRailWidth) / 7.0)

            func cellRect(dayIdx: Int, startMinute: Int) -> CGRect {
                let x = timeRailWidth + CGFloat(dayIdx) * colWidth
                let yTop = timeAxisY(
                    minute: startMinute,
                    dayStartMinute: dayStartMinute,
                    pixelsPerMinute: pixelsPerMinute,
                    hasMidnightBanner: hasMidnightBanner,
                    midnightBannerHeight: midnightBannerHeight
                )
                let yBottom = timeAxisY(
                    minute: startMinute + intervalMinutes,
                    dayStartMinute: dayStartMinute,
                    pixelsPerMinute: pixelsPerMinute,
                    hasMidnightBanner: hasMidnightBanner,
                    midnightBannerHeight: midnightBannerHeight,
                    isEndBoundary: true
                )
                return CGRect(x: x, y: yTop, width: colWidth, height: max(1, yBottom - yTop))
            }

            // Current logical slot orange border
            if let curDayIdx = weekDays.firstIndex(of: currentLogicalSlot.dayKey),
               slots.contains(currentLogicalSlot.startMinute) {
                let rect = cellRect(dayIdx: curDayIdx, startMinute: currentLogicalSlot.startMinute).insetBy(dx: 0.75, dy: 0.75)
                context.stroke(Path(rect), with: .color(Color.orange.opacity(0.85)), lineWidth: 1.5)
            }

            // Subtle hover highlight
            if let hovered = hoveredCoords, dragStartCoords == nil,
               slots.indices.contains(hovered.rowIdx) {
                let rect = cellRect(dayIdx: hovered.dayIdx, startMinute: slots[hovered.rowIdx])
                context.fill(Path(rect), with: .color(Color.accentColor.opacity(paintMode ? 0.12 : 0.05)))
            }

            // Committed selection borders
            if !selectedSlots.isEmpty {
                for addr in selectedSlots {
                    guard let dIdx = weekDays.firstIndex(of: addr.dayKey) else { continue }
                    let rect = cellRect(dayIdx: dIdx, startMinute: addr.startMinute)
                    context.fill(Path(rect), with: .color(Color.accentColor.opacity(0.08)))
                    context.stroke(Path(rect.insetBy(dx: 1, dy: 1)), with: .color(Color.accentColor), lineWidth: 2)
                }
            }

            // Live drag preview rectangle
            if let start = dragStartCoords, let end = dragEndCoords {
                let dMin = min(start.dayIdx, end.dayIdx)
                let dMax = max(start.dayIdx, end.dayIdx)
                let rMin = min(start.rowIdx, end.rowIdx)
                let rMax = max(start.rowIdx, end.rowIdx)
                for d in dMin...dMax {
                    for r in rMin...rMax {
                        guard slots.indices.contains(r) else { continue }
                        let rect = cellRect(dayIdx: d, startMinute: slots[r])
                        context.fill(Path(rect), with: .color(Color.accentColor.opacity(paintMode ? 0.18 : 0.10)))
                        context.stroke(Path(rect.insetBy(dx: 1, dy: 1)), with: .color(Color.accentColor), lineWidth: 2)
                    }
                }
            }
        }
    }
}
