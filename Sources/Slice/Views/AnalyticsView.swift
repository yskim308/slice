import SwiftUI
import SwiftData
import Charts
import SliceCore

struct AnalyticsView: View {
    @Environment(SliceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]
    @Query(sort: \SavedFilter.sortOrder) private var savedFilters: [SavedFilter]

    @State private var preset: DateRangePreset = .last7Days
    @State private var customStartDay: DayKey = DayKey.today().addingDays(-6)
    @State private var customEndDay: DayKey = .today()
    @State private var timeStartMinute: Int = 480
    @State private var timeEndMinute: Int = 1560
    @State private var allowedWeekdays: Set<Int> = AnalyticsFilter.allWeekdays
    @State private var selectedCategoryIDs: Set<UUID> = []
    @State private var noteQuery: String = ""

    @State private var breakdownStyle: BreakdownStyle = .donut
    @State private var trendGranularity: TrendGranularity = .daily
    @State private var trendScale: TrendScale = .hours

    @State private var showingSavePresetSheet = false
    @State private var newPresetName = ""
    @State private var didInitializeRange = false

    private enum BreakdownStyle: String, CaseIterable {
        case donut = "Donut"
        case bars = "Bars"
    }

    private enum TrendGranularity: String, CaseIterable {
        case daily = "Daily"
        case weekly = "Weekly"
    }

    private enum TrendScale: String, CaseIterable {
        case hours = "Hours"
        case percent = "100%"
    }

    private var allEntrySnapshots: [EntrySnapshot] {
        entries.compactMap(\.snapshot)
    }

    private var resolvedDateRange: (start: DayKey, end: DayKey) {
        if preset == .custom {
            return (min(customStartDay, customEndDay), max(customStartDay, customEndDay))
        }
        return preset.resolve(
            today: settings.currentLogicalSlot().dayKey,
            weekStartsOnMonday: settings.weekStartsOnMonday,
            allEntries: allEntrySnapshots
        )
    }

    private var activeFilter: AnalyticsFilter {
        let range = resolvedDateRange
        return AnalyticsFilter(
            startDay: range.start,
            endDay: range.end,
            timeStartMinute: timeStartMinute,
            timeEndMinute: timeEndMinute,
            allowedWeekdays: allowedWeekdays,
            selectedCategoryIDs: selectedCategoryIDs,
            noteQuery: noteQuery
        )
    }

    private var report: AnalyticsReport {
        AnalyticsEngine.compute(
            entries: allEntrySnapshots,
            categories: categories.map(\.snapshot),
            filter: activeFilter,
            weekStartsOnMonday: settings.weekStartsOnMonday
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Analytics")
                            .font(.largeTitle.bold())
                        let r = resolvedDateRange
                        Text("\(r.start.formattedMedium) – \(r.end.formattedMedium) · \(TimeSlotMath.formatCompact(timeStartMinute)) to \(TimeSlotMath.formatCompact(timeEndMinute))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Menu {
                        Button {
                            newPresetName = ""
                            showingSavePresetSheet = true
                        } label: {
                            Label("Save Current Filter...", systemImage: "bookmark.fill")
                        }
                        if !savedFilters.isEmpty {
                            Divider()
                            ForEach(savedFilters) { sf in
                                Menu(sf.name) {
                                    Button("Apply") { applySavedFilter(sf) }
                                    Button("Delete", role: .destructive) { store.deleteSavedFilter(sf) }
                                }
                            }
                        }
                    } label: {
                        Label("Presets", systemImage: "bookmark")
                    }
                    .menuStyle(.borderedButton)
                    .fixedSize()
                }

                filterCard
                kpiStrip

                if report.totalMinutes == 0 {
                    ContentUnavailableView(
                        "No Data in Selected Range",
                        systemImage: "chart.bar.xaxis",
                        description: Text("Widen the date or time-of-day range, clear filters, or log slots in the Week Grid.")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
                    .background(cardBackground)
                } else {
                    // Row 1: Category Breakdown + Trend Over Time
                    HStack(alignment: .top, spacing: 16) {
                        categoryBreakdownCard
                            .frame(maxWidth: .infinity)
                        trendOverTimeCard
                            .frame(maxWidth: .infinity)
                    }

                    // Row 2: Time-of-Day Profile + Day-of-Week Breakdown
                    HStack(alignment: .top, spacing: 16) {
                        hourlyProfileCard
                            .frame(maxWidth: .infinity)
                        weekdayProfileCard
                            .frame(maxWidth: .infinity)
                    }

                    // Row 3: Top Activities + Rhythm Heatmap
                    HStack(alignment: .top, spacing: 16) {
                        topActivitiesCard
                            .frame(maxWidth: .infinity)
                        rhythmHeatmapCard
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(22)
        }
        .onAppear {
            if !didInitializeRange {
                timeStartMinute = settings.dayStartMinute
                timeEndMinute = settings.dayEndMinute
                let r = preset.resolve(
                    today: settings.currentLogicalSlot().dayKey,
                    weekStartsOnMonday: settings.weekStartsOnMonday,
                    allEntries: allEntrySnapshots
                )
                customStartDay = r.start
                customEndDay = r.end
                didInitializeRange = true
            }
        }
        .sheet(isPresented: $showingSavePresetSheet) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Save Filter Preset")
                    .font(.headline)
                TextField("e.g., Weekday Late Nights", text: $newPresetName)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancel") { showingSavePresetSheet = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Save") {
                        store.saveFilter(name: newPresetName, filter: activeFilter, preset: preset)
                        showingSavePresetSheet = false
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 340)
        }
    }

    // MARK: - Filter Card

    private var filterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Date Range Row
            HStack(spacing: 12) {
                Picker("Range", selection: $preset) {
                    ForEach(DateRangePreset.allCases) { p in
                        Text(p.rawValue).tag(p)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: preset) { _, newPreset in
                    if newPreset != .custom {
                        let r = newPreset.resolve(
                            today: settings.currentLogicalSlot().dayKey,
                            weekStartsOnMonday: settings.weekStartsOnMonday,
                            allEntries: allEntrySnapshots
                        )
                        customStartDay = r.start
                        customEndDay = r.end
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    DatePicker(
                        "From",
                        selection: Binding(
                            get: { resolvedDateRange.start.toDate() },
                            set: { d in
                                customStartDay = DayKey(date: d)
                                customEndDay = max(customStartDay, resolvedDateRange.end)
                                preset = .custom
                            }
                        ),
                        displayedComponents: .date
                    )
                    .labelsHidden()

                    Text("→")
                        .foregroundStyle(.secondary)

                    DatePicker(
                        "To",
                        selection: Binding(
                            get: { resolvedDateRange.end.toDate() },
                            set: { d in
                                customEndDay = DayKey(date: d)
                                customStartDay = min(resolvedDateRange.start, customEndDay)
                                preset = .custom
                            }
                        ),
                        displayedComponents: .date
                    )
                    .labelsHidden()
                }
            }

            Divider()

            // Time-of-Day Range Row
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Label("Time of Day", systemImage: "clock")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Text("\(TimeSlotMath.formatCompact(timeStartMinute)) – \(TimeSlotMath.formatCompact(timeEndMinute))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))

                    Spacer()

                    HStack(spacing: 6) {
                        timePresetChip("Full Day", start: settings.dayStartMinute, end: settings.dayEndMinute)
                        timePresetChip("Morning", start: 480, end: 720)
                        timePresetChip("Afternoon", start: 720, end: 1080)
                        timePresetChip("Evening", start: 1080, end: 1380)
                        if settings.dayEndMinute > 1380 {
                            timePresetChip("Late Night", start: 1380, end: settings.dayEndMinute)
                        }
                    }
                }

                TimeRangeSlider(
                    lowerMinute: $timeStartMinute,
                    upperMinute: $timeEndMinute,
                    minBound: settings.dayStartMinute,
                    maxBound: settings.dayEndMinute,
                    step: settings.intervalMinutes
                )
            }

            Divider()

            // Weekdays + Categories + Note Query
            HStack(spacing: 14) {
                // Day of week pills
                HStack(spacing: 3) {
                    let order = settings.weekStartsOnMonday ? [2, 3, 4, 5, 6, 7, 1] : [1, 2, 3, 4, 5, 6, 7]
                    let labels = [1: "S", 2: "M", 3: "T", 4: "W", 5: "T", 6: "F", 7: "S"]
                    ForEach(order, id: \.self) { wd in
                        let active = allowedWeekdays.contains(wd)
                        Button {
                            if active && allowedWeekdays.count > 1 {
                                allowedWeekdays.remove(wd)
                            } else {
                                allowedWeekdays.insert(wd)
                            }
                        } label: {
                            Text(labels[wd] ?? "?")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                                )
                                .foregroundStyle(active ? Color.white : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    Button("Wkdy") { allowedWeekdays = AnalyticsFilter.weekdaysOnly }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .padding(.leading, 4)
                    Button("Wknd") { allowedWeekdays = AnalyticsFilter.weekendsOnly }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                    Button("All") { allowedWeekdays = AnalyticsFilter.allWeekdays }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                }

                Divider().frame(height: 20)

                // Category multi-select chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(categories) { cat in
                            let selected = selectedCategoryIDs.contains(cat.id)
                            CategoryPill(
                                name: cat.name,
                                colorHex: cat.colorHex,
                                isSelected: selected,
                                isCompact: true
                            ) {
                                if selected {
                                    selectedCategoryIDs.remove(cat.id)
                                } else {
                                    selectedCategoryIDs.insert(cat.id)
                                }
                            }
                            .opacity(selectedCategoryIDs.isEmpty || selected ? 1.0 : 0.45)
                        }
                    }
                }

                // Note filter
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Filter note...", text: $noteQuery)
                        .textFieldStyle(.plain)
                        .frame(width: 120)
                    if !noteQuery.isEmpty {
                        Button {
                            noteQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    private func timePresetChip(_ title: String, start: Int, end: Int) -> some View {
        let clampedStart = max(settings.dayStartMinute, min(settings.dayEndMinute - settings.intervalMinutes, start))
        let clampedEnd = max(clampedStart + settings.intervalMinutes, min(settings.dayEndMinute, end))
        let isActive = timeStartMinute == clampedStart && timeEndMinute == clampedEnd

        return Button(title) {
            timeStartMinute = clampedStart
            timeEndMinute = clampedEnd
        }
        .buttonStyle(.plain)
        .font(.caption2.weight(isActive ? .semibold : .regular))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(isActive ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06)))
        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
    }

    // MARK: - KPI Strip

    private var kpiStrip: some View {
        HStack(spacing: 12) {
            kpiCard(
                title: "Total Logged",
                value: TimeSlotMath.formatHours(minutes: report.totalMinutes),
                subtitle: "\(report.totalMinutes) min across \(report.activeDaysCount) day(s)",
                icon: "clock.fill"
            )
            kpiCard(
                title: "Daily Average",
                value: TimeSlotMath.formatHours(minutes: Int(report.averageMinutesPerActiveDay.rounded())),
                subtitle: "per active day",
                icon: "chart.line.uptrend.xyaxis"
            )
            kpiCard(
                title: "Top Category",
                value: report.categoryTotals.first?.name ?? "—",
                subtitle: report.categoryTotals.first.map {
                    "\(Int(($0.percentage * 100).rounded()))% · \(TimeSlotMath.formatDuration(minutes: $0.minutes))"
                } ?? "no data",
                icon: "star.fill",
                dotHex: report.categoryTotals.first?.colorHex
            )
            kpiCard(
                title: "Window Coverage",
                value: "\(Int((report.coveragePercent * 100).rounded()))%",
                subtitle: "of \(report.matchingDaysCount) matching day(s)",
                icon: "square.grid.3x3.fill"
            )
            kpiCard(
                title: "Longest Streak",
                value: TimeSlotMath.formatDuration(minutes: report.longestStreakMinutes),
                subtitle: report.longestStreakCategoryName ?? "consecutive run",
                icon: "flame.fill"
            )
        }
    }

    private func kpiCard(title: String, value: String, subtitle: String, icon: String, dotHex: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if let dotHex {
                    CategorySwatchDot(colorHex: dotHex, size: 8)
                } else {
                    Image(systemName: icon)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.title2.bold().monospacedDigit())
                .lineLimit(1)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(cardBackground)
    }

    // MARK: - Chart 1: Category Breakdown

    private var categoryBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Category Breakdown")
                    .font(.headline)
                Spacer()
                Picker("Style", selection: $breakdownStyle) {
                    ForEach(BreakdownStyle.allCases, id: \.self) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }

            if breakdownStyle == .donut {
                HStack(spacing: 16) {
                    ZStack {
                        Chart(report.categoryTotals) { item in
                            SectorMark(
                                angle: .value("Minutes", item.minutes),
                                innerRadius: .ratio(0.6),
                                angularInset: 1.5
                            )
                            .cornerRadius(4)
                            .foregroundStyle(Color(hex: item.colorHex))
                        }
                        .frame(width: 200, height: 200)

                        VStack(spacing: 2) {
                            Text(TimeSlotMath.formatHours(minutes: report.totalMinutes))
                                .font(.title2.bold().monospacedDigit())
                            Text("\(report.totalMinutes) min")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(report.categoryTotals) { item in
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
                                    .frame(width: 36, alignment: .trailing)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                Chart(report.categoryTotals) { item in
                    BarMark(
                        x: .value("Hours", item.hours),
                        y: .value("Category", item.name)
                    )
                    .foregroundStyle(Color(hex: item.colorHex))
                    .cornerRadius(4)
                    .annotation(position: .trailing) {
                        Text("\(TimeSlotMath.formatDuration(minutes: item.minutes)) (\(Int((item.percentage * 100).rounded()))%)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: 200)
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Chart 2: Trend Over Time

    private var trendOverTimeCard: some View {
        let points = trendGranularity == .daily ? report.dailyTrends : report.weeklyTrends
        let totalsByBucket: [String: Int] = Dictionary(grouping: points, by: \.bucketKey)
            .mapValues { $0.reduce(0) { $0 + $1.minutes } }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Trend Over Time")
                    .font(.headline)
                Spacer()
                Picker("Granularity", selection: $trendGranularity) {
                    ForEach(TrendGranularity.allCases, id: \.self) { g in
                        Text(g.rawValue).tag(g)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 118)

                Picker("Scale", selection: $trendScale) {
                    ForEach(TrendScale.allCases, id: \.self) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 106)
            }

            Chart(points) { pt in
                let bucketTotal = max(1, totalsByBucket[pt.bucketKey] ?? 1)
                let val = trendScale == .hours ? pt.hours : (Double(pt.minutes) / Double(bucketTotal)) * 100.0
                BarMark(
                    x: .value("Period", pt.label),
                    y: .value(trendScale == .hours ? "Hours" : "Share %", val)
                )
                .foregroundStyle(Color(hex: pt.colorHex))
            }
            .chartYAxisLabel(trendScale == .hours ? "Hours" : "%")
            .frame(height: 200)
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Chart 3: Time-of-Day Profile

    private var hourlyProfileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Time-of-Day Profile")
                    .font(.headline)
                Spacer()
                Text("avg min / active day per hour")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Chart(report.hourlyProfile) { pt in
                BarMark(
                    x: .value("Hour", pt.label),
                    y: .value("Minutes", pt.averageMinutesPerActiveDay)
                )
                .foregroundStyle(Color(hex: pt.colorHex))
            }
            .chartYAxisLabel("min")
            .frame(height: 210)
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Chart 4: Day-of-Week Breakdown

    private var weekdayProfileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Day-of-Week Pattern")
                    .font(.headline)
                Spacer()
                Text("avg hours per day")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if report.weekdayProfile.isEmpty {
                ContentUnavailableView("Not enough data", systemImage: "calendar")
                    .frame(height: 210)
            } else {
                Chart(report.weekdayProfile) { pt in
                    BarMark(
                        x: .value("Weekday", pt.label),
                        y: .value("Avg Hours", pt.averageHours)
                    )
                    .foregroundStyle(Color(hex: pt.colorHex))
                }
                .chartYAxisLabel("hours")
                .frame(height: 210)
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Chart 5: Top Activities (Notes)

    private var topActivitiesCard: some View {
        let top = Array(report.topNotes.prefix(12))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Top Activities")
                    .font(.headline)
                Spacer()
                if !noteQuery.isEmpty {
                    Button("Clear filter") { noteQuery = "" }
                        .buttonStyle(.borderless)
                        .font(.caption)
                } else {
                    Text("Click a bar to filter")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if top.isEmpty {
                ContentUnavailableView(
                    "No Notes Logged",
                    systemImage: "text.alignleft",
                    description: Text("Add short notes like \"atcoder\" or \"youtube\" to see activity rankings.")
                )
                .frame(height: 240)
            } else {
                VStack(spacing: 6) {
                    let maxMins = max(1, top.first?.minutes ?? 1)
                    ForEach(top) { note in
                        Button {
                            noteQuery = note.displayName
                        } label: {
                            HStack(spacing: 10) {
                                CategorySwatchDot(colorHex: note.primaryColorHex, size: 8)
                                Text(note.displayName)
                                    .font(.system(size: 12, weight: .medium))
                                    .frame(width: 120, alignment: .leading)
                                    .lineLimit(1)

                                GeometryReader { geo in
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(Color(hex: note.primaryColorHex))
                                        .frame(width: max(4, geo.size.width * CGFloat(note.minutes) / CGFloat(maxMins)), height: 14)
                                }
                                .frame(height: 14)

                                Text(TimeSlotMath.formatDuration(minutes: note.minutes))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 56, alignment: .trailing)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(minHeight: 240, alignment: .top)
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Chart 6: Rhythm Heatmap

    private var rhythmHeatmapCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Rhythm Heatmap")
                    .font(.headline)
                Spacer()
                Text("dominant category by day × hour")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if report.heatmapCells.isEmpty {
                ContentUnavailableView("No Heatmap Data", systemImage: "square.grid.3x3")
                    .frame(height: 240)
            } else {
                Chart(report.heatmapCells) { cell in
                    let opacity = 0.28 + 0.72 * min(1.0, Double(cell.totalMinutes) / 60.0)
                    let hourLabel = TimeSlotMath.formatMinute(cell.logicalHour * 60)
                    let yLabel = hourLabel.isNextDay ? "\(hourLabel.time) +" : hourLabel.time
                    RectangleMark(
                        x: .value("Day", cell.dayKey.formattedMonthDay),
                        y: .value("Hour", yLabel)
                    )
                    .foregroundStyle(Color(hex: cell.dominantColorHex).opacity(opacity))
                    .cornerRadius(2)
                }
                .frame(height: 240)
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Helpers

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 1)
            )
    }

    private func applySavedFilter(_ sf: SavedFilter) {
        preset = DateRangePreset(rawValue: sf.datePresetRaw) ?? .custom
        if let s = DayKey(rawValue: sf.customStartDayKey) { customStartDay = s }
        if let e = DayKey(rawValue: sf.customEndDayKey) { customEndDay = e }
        timeStartMinute = max(settings.dayStartMinute, min(settings.dayEndMinute - settings.intervalMinutes, sf.timeStartMinute))
        timeEndMinute = max(timeStartMinute + settings.intervalMinutes, min(settings.dayEndMinute, sf.timeEndMinute))
        allowedWeekdays = AnalyticsFilter.decodeWeekdaysMask(sf.weekdaysMask)
        noteQuery = sf.noteQuery
        selectedCategoryIDs = sf.selectedCategoryIDs
    }
}
