import SwiftUI
import SwiftData
import SliceCore

struct WeekGridView: View {
    @Binding var selectedDay: DayKey

    @Environment(SliceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var selectedSlots: Set<SlotAddress> = []
    @State private var anchorSlot: SlotAddress?
    @State private var noteText: String = ""
    @State private var showInspector: Bool = true
    @State private var paintMode: Bool = false
    @State private var brushCategoryID: UUID?
    @State private var dragRangePreview: Set<SlotAddress> = []
    @State private var dragStartCoords: (dayIdx: Int, rowIdx: Int)?
    @State private var clipboard: (categoryID: UUID?, note: String)?

    @FocusState private var isNoteFieldFocused: Bool
    @FocusState private var isGridFocused: Bool

    private let timeRailWidth: CGFloat = 60
    private let rowHeight: CGFloat = 26

    private var activeCategories: [SliceCategory] {
        categories.filter { !$0.isArchived }
    }

    private var categoriesByID: [UUID: CategorySnapshot] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.snapshot) })
    }

    private var allEntrySnapshots: [EntrySnapshot] {
        entries.compactMap(\.snapshot)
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

    private var entryLookup: [SlotAddress: TimeEntry] {
        let weekSet = Set(weekDays.map(\.rawValue))
        var map: [SlotAddress: TimeEntry] = [:]
        for entry in entries where weekSet.contains(entry.dayKey) {
            if let dk = entry.parsedDayKey {
                map[SlotAddress(dayKey: dk, startMinute: entry.startMinute)] = entry
            }
        }
        return map
    }

    private var weekTitle: String {
        guard let first = weekDays.first, let last = weekDays.last else { return "" }
        return "\(first.formattedMonthDay) – \(last.formattedMedium)"
    }

    private var inspectorReport: AnalyticsReport {
        let catSnaps = categories.map(\.snapshot)
        let entrySnaps: [EntrySnapshot]
        let filter: AnalyticsFilter
        if selectedSlots.count > 1 {
            let selSet = selectedSlots
            entrySnaps = allEntrySnapshots.filter { selSet.contains($0.address) }
            let days = selectedSlots.map(\.dayKey)
            let mins = selectedSlots.map(\.startMinute)
            filter = AnalyticsFilter(
                startDay: days.min() ?? selectedDay,
                endDay: days.max() ?? selectedDay,
                timeStartMinute: mins.min() ?? settings.dayStartMinute,
                timeEndMinute: (mins.max() ?? settings.dayEndMinute) + settings.intervalMinutes
            )
        } else {
            entrySnaps = allEntrySnapshots
            filter = AnalyticsFilter(
                startDay: weekDays.first ?? selectedDay,
                endDay: weekDays.last ?? selectedDay,
                timeStartMinute: settings.dayStartMinute,
                timeEndMinute: settings.dayEndMinute
            )
        }
        return AnalyticsEngine.compute(
            entries: entrySnaps,
            categories: catSnaps,
            filter: filter,
            weekStartsOnMonday: settings.weekStartsOnMonday
        )
    }

    private var selectedCategoryIDForBar: UUID? {
        guard let first = selectedSlots.sorted().first else { return nil }
        return entryLookup[first]?.category?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbarHeader
            Divider()

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    gridHeaderRow
                    Divider()

                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            gridBody
                                .focusable()
                                .focused($isGridFocused)
                                .focusEffectDisabled()
                                .onKeyPress { press in
                                    handleKeyPress(press)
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
                                assignCategory(cat, to: Array(selectedSlots))
                            },
                            onApplyNote: { text, suggestedCatID in
                                applyNote(text, suggestedCategoryID: suggestedCatID, to: Array(selectedSlots))
                            },
                            onFillDown: fillDownSelected,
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

                if showInspector {
                    WeekInspectorView(
                        title: selectedSlots.count > 1 ? "Selection Summary" : "Week Summary",
                        subtitle: selectedSlots.count > 1
                            ? "\(selectedSlots.count) selected slots"
                            : weekTitle,
                        report: inspectorReport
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

            Text("\(settings.intervalMinutes)m slots")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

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

    private var gridHeaderRow: some View {
        HStack(spacing: 0) {
            Text("Time")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: timeRailWidth, height: 42)

            ForEach(weekDays) { day in
                let isToday = day == currentLogicalSlot.dayKey
                let mins = dayMinutesLogged(day)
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

    // MARK: - Main Grid Body with Drag Selection

    private var gridBody: some View {
        GeometryReader { geo in
            let colWidth = max(40, (geo.size.width - timeRailWidth) / 7.0)
            let lookup = entryLookup

            VStack(spacing: 0) {
                ForEach(Array(slots.enumerated()), id: \.element) { rowIdx, minute in
                    let formatted = TimeSlotMath.formatMinute(minute)
                    let isHourMark = minute % 60 == 0
                    let isMidnight = minute == 1440

                    VStack(spacing: 0) {
                        if isMidnight {
                            midnightDivider
                        }

                        HStack(spacing: 0) {
                            // Time rail
                            HStack(spacing: 2) {
                                Text(formatted.time)
                                    .font(.system(size: 10.5, weight: isHourMark ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle(isMidnight ? Color.orange : (isHourMark ? Color.primary.opacity(0.85) : Color.secondary.opacity(0.7)))
                                if formatted.isNextDay {
                                    Text("+1")
                                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color.orange)
                                }
                            }
                            .frame(width: timeRailWidth, height: rowHeight)
                            .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))

                            // 7 Day cells
                            ForEach(Array(weekDays.enumerated()), id: \.element.id) { dayIdx, day in
                                let address = SlotAddress(dayKey: day, startMinute: minute)
                                let entry = lookup[address]
                                let prevEntry = rowIdx > 0 ? lookup[SlotAddress(dayKey: day, startMinute: slots[rowIdx - 1])] : nil
                                let continuesFromAbove = isSameVisualBlock(entry, prevEntry)
                                let isSelected = selectedSlots.contains(address) || dragRangePreview.contains(address)
                                let isCurrentNow = address == currentLogicalSlot

                                slotCell(
                                    address: address,
                                    entry: entry,
                                    continuesFromAbove: continuesFromAbove,
                                    isSelected: isSelected,
                                    isCurrentNow: isCurrentNow,
                                    isHourMark: isHourMark,
                                    dayIdx: dayIdx,
                                    rowIdx: rowIdx
                                )
                                .frame(width: colWidth, height: rowHeight)
                            }
                        }
                    }
                    .id(minute)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .local)
                    .onChanged { value in
                        guard let start = addressIndex(at: value.startLocation, colWidth: colWidth),
                              let current = addressIndex(at: value.location, colWidth: colWidth) else {
                            return
                        }
                        if dragStartCoords == nil {
                            dragStartCoords = start
                        }
                        let preview = addressesInRect(from: start, to: current)
                        dragRangePreview = preview
                    }
                    .onEnded { value in
                        if let start = addressIndex(at: value.startLocation, colWidth: colWidth),
                           let current = addressIndex(at: value.location, colWidth: colWidth) {
                            let rect = addressesInRect(from: start, to: current)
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
                                syncNoteFieldWithSelection()
                            }
                        }
                        dragRangePreview.removeAll()
                        dragStartCoords = nil
                        isGridFocused = true
                    }
            )
        }
        .frame(height: CGFloat(slots.count) * rowHeight + (slots.contains(1440) ? 20 : 0))
    }

    private var midnightDivider: some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(Color.orange.opacity(0.6))
                .frame(height: 1.5)
            Text("NEXT DAY · 00:00")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule().fill(Color.orange.opacity(0.14))
                )
            Rectangle()
                .fill(Color.orange.opacity(0.6))
                .frame(height: 1.5)
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
        .background(Color.orange.opacity(0.05))
    }

    @ViewBuilder
    private func slotCell(
        address: SlotAddress,
        entry: TimeEntry?,
        continuesFromAbove: Bool,
        isSelected: Bool,
        isCurrentNow: Bool,
        isHourMark: Bool,
        dayIdx: Int,
        rowIdx: Int
    ) -> some View {
        let hex = entry?.category?.colorHex
        let displayText: String = {
            guard let entry else { return "" }
            let trimmed = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            return entry.category?.name ?? ""
        }()

        ZStack(alignment: .leading) {
            if let hex {
                Rectangle()
                    .fill(Color.sliceFill(hex: hex, colorScheme: colorScheme))
                Rectangle()
                    .fill(Color.sliceAccent(hex: hex, colorScheme: colorScheme))
                    .frame(width: 3)
            } else {
                Rectangle()
                    .fill(address.dayKey == currentLogicalSlot.dayKey ? Color.accentColor.opacity(0.025) : Color.clear)
            }

            if !displayText.isEmpty {
                Text(continuesFromAbove ? displayText : displayText)
                    .font(.system(size: 11, weight: continuesFromAbove ? .regular : .medium))
                    .foregroundStyle(
                        hex.map { Color.sliceInk(hex: $0, colorScheme: colorScheme) } ?? Color.primary
                    )
                    .opacity(continuesFromAbove ? 0.55 : 0.95)
                    .lineLimit(1)
                    .padding(.leading, 8)
                    .padding(.trailing, 4)
            }
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(
                    continuesFromAbove
                        ? Color.primary.opacity(0.035)
                        : (isHourMark ? Color.primary.opacity(0.16) : Color.primary.opacity(0.07))
                )
                .frame(height: isHourMark && !continuesFromAbove ? 1.0 : 0.6)
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 0.75)
        }
        .overlay {
            if isSelected {
                Rectangle()
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .background(Color.accentColor.opacity(paintMode ? 0.14 : 0.08))
            } else if isCurrentNow {
                Rectangle()
                    .strokeBorder(Color.orange.opacity(0.85), lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            handleCellTap(address: address, modifiers: NSEvent.modifierFlags)
        }
        .contextMenu {
            Menu("Assign Category") {
                ForEach(activeCategories) { cat in
                    Button {
                        let targets = selectedSlots.contains(address) ? Array(selectedSlots) : [address]
                        assignCategory(cat, to: targets)
                    } label: {
                        Text(cat.shortcutKey.map { "\($0) · \(cat.name)" } ?? cat.name)
                    }
                }
            }
            Divider()
            Button("Copy") {
                if let e = entry {
                    clipboard = (e.category?.id, e.note)
                }
            }
            .disabled(entry == nil)

            Button("Paste") {
                guard let clip = clipboard else { return }
                let targets = selectedSlots.contains(address) ? Array(selectedSlots) : [address]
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
            .disabled(clipboard == nil)

            Divider()
            Button("Clear", role: .destructive) {
                let targets = selectedSlots.contains(address) ? Array(selectedSlots) : [address]
                store.clearSlots(targets)
            }
        }
    }

    // MARK: - Selection & Geometry Helpers

    private func addressIndex(at point: CGPoint, colWidth: CGFloat) -> (dayIdx: Int, rowIdx: Int)? {
        let x = point.x - timeRailWidth
        guard x >= 0 else { return nil }
        let dayIdx = max(0, min(6, Int(x / colWidth)))

        let midnightIndex = slots.firstIndex(of: 1440)
        var adjustedY = point.y
        if let midIdx = midnightIndex {
            let midTop = CGFloat(midIdx) * rowHeight
            if adjustedY >= midTop + 20 {
                adjustedY -= 20
            } else if adjustedY >= midTop {
                adjustedY = midTop
            }
        }
        let rowIdx = max(0, min(slots.count - 1, Int(adjustedY / rowHeight)))
        return (dayIdx, rowIdx)
    }

    private func addressesInRect(
        from a: (dayIdx: Int, rowIdx: Int),
        to b: (dayIdx: Int, rowIdx: Int)
    ) -> Set<SlotAddress> {
        let dMin = min(a.dayIdx, b.dayIdx)
        let dMax = max(a.dayIdx, b.dayIdx)
        let rMin = min(a.rowIdx, b.rowIdx)
        let rMax = max(a.rowIdx, b.rowIdx)
        var set = Set<SlotAddress>()
        for d in dMin...dMax {
            for r in rMin...rMax {
                set.insert(SlotAddress(dayKey: weekDays[d], startMinute: slots[r]))
            }
        }
        return set
    }

    private func handleCellTap(address: SlotAddress, modifiers: NSEvent.ModifierFlags) {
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
            selectedSlots = addressesInRect(from: (aDay, aRow), to: (bDay, bRow))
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
        syncNoteFieldWithSelection()
        isGridFocused = true
    }

    private func syncNoteFieldWithSelection() {
        let lookup = entryLookup
        if let first = selectedSlots.sorted().first {
            noteText = lookup[first]?.note ?? ""
        } else {
            noteText = ""
        }
    }

    private func isSameVisualBlock(_ a: TimeEntry?, _ b: TimeEntry?) -> Bool {
        guard let a, let b else { return false }
        return a.category?.id == b.category?.id
            && a.note.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                == b.note.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func dayMinutesLogged(_ day: DayKey) -> Int {
        let key = day.rawValue
        return entries.filter { $0.dayKey == key }.reduce(0) { $0 + $1.durationMinutes }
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

    private func fillDownSelected() {
        let sorted = selectedSlots.sorted()
        guard let first = sorted.first, sorted.count > 1 else { return }
        let source = entryLookup[first]
        store.upsertSlots(
            Array(sorted.dropFirst()),
            category: source?.category,
            note: source?.note ?? "",
            updateCategory: true,
            updateNote: true,
            durationMinutes: settings.intervalMinutes,
            actionName: "Fill Down"
        )
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        if isNoteFieldFocused { return .ignored }

        // Number keys 1..9 assign category shortcuts immediately.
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
            moveSelection(dDay: 0, dRow: -1, extend: press.modifiers.contains(.shift))
            return .handled
        case .downArrow:
            moveSelection(dDay: 0, dRow: 1, extend: press.modifiers.contains(.shift))
            return .handled
        case .leftArrow:
            moveSelection(dDay: -1, dRow: 0, extend: press.modifiers.contains(.shift))
            return .handled
        case .rightArrow:
            moveSelection(dDay: 1, dRow: 0, extend: press.modifiers.contains(.shift))
            return .handled
        case .delete, .deleteForward:
            if !selectedSlots.isEmpty {
                store.clearSlots(Array(selectedSlots))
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
            return .handled
        default:
            if press.characters == "e" && !selectedSlots.isEmpty && press.modifiers.isEmpty {
                isNoteFieldFocused = true
                return .handled
            }
        }
        return .ignored
    }

    private func moveSelection(dDay: Int, dRow: Int, extend: Bool) {
        guard let current = (extend ? selectedSlots.max() : nil) ?? anchorSlot ?? selectedSlots.first else {
            let initial = SlotAddress(dayKey: currentLogicalSlot.dayKey, startMinute: currentLogicalSlot.startMinute)
            selectedSlots = [initial]
            anchorSlot = initial
            syncNoteFieldWithSelection()
            return
        }
        guard let curDay = weekDays.firstIndex(of: current.dayKey),
              let curRow = slots.firstIndex(of: current.startMinute) else {
            return
        }
        let newDay = max(0, min(6, curDay + dDay))
        let newRow = max(0, min(slots.count - 1, curRow + dRow))
        let next = SlotAddress(dayKey: weekDays[newDay], startMinute: slots[newRow])

        if extend, let anchor = anchorSlot,
           let aDay = weekDays.firstIndex(of: anchor.dayKey),
           let aRow = slots.firstIndex(of: anchor.startMinute) {
            selectedSlots = addressesInRect(from: (aDay, aRow), to: (newDay, newRow))
        } else {
            selectedSlots = [next]
            anchorSlot = next
        }
        syncNoteFieldWithSelection()
    }
}
