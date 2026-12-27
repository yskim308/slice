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

    @State private var breakdownStyle: BreakdownStyle = .donut
    @State private var showingSavePresetSheet = false
    @State private var newPresetName = ""
    @State private var didInitializeRange = false

    private enum BreakdownStyle: String, CaseIterable {
        case donut = "Donut"
        case bars = "Bars"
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
            allowedWeekdays: allowedWeekdays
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
            VStack(alignment: .leading, spacing: 20) {
                headerRow
                filterCard
                breakdownCard
            }
            .padding(24)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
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

    // MARK: - Header

    private var headerRow: some View {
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
    }

    // MARK: - Filter Card

    private var filterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Row 1: Date Range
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

            // Row 2: Time-of-Day Range + Weekdays
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Label("Time of Day", systemImage: "clock")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Text("\(TimeSlotMath.formatCompact(timeStartMinute)) – \(TimeSlotMath.formatCompact(timeEndMinute))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))

                    Spacer()

                    HStack(spacing: 5) {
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
                                .frame(width: 24, height: 22)
                                .background(
                                    RoundedRectangle(cornerRadius: 5)
                                        .fill(active ? Color.accentColor : Color.primary.opacity(0.06))
                                )
                                .foregroundStyle(active ? Color.white : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    Button("Wkdy") { allowedWeekdays = AnalyticsFilter.weekdaysOnly }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                        .padding(.leading, 6)
                    Button("Wknd") { allowedWeekdays = AnalyticsFilter.weekendsOnly }
                        .buttonStyle(.borderless)
                        .font(.caption2)
                    Button("All") { allowedWeekdays = AnalyticsFilter.allWeekdays }
                        .buttonStyle(.borderless)
                        .font(.caption2)

                    Spacer()
                }
                .padding(.top, 2)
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

    // MARK: - Hero Category Breakdown Card

    private var breakdownCard: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Category Breakdown")
                        .font(.title3.weight(.semibold))
                    if report.totalMinutes > 0 {
                        Text("\(TimeSlotMath.formatHours(minutes: report.totalMinutes)) · \(report.totalMinutes) min across \(report.activeDaysCount) day(s)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Spacer()
                Picker("Style", selection: $breakdownStyle) {
                    ForEach(BreakdownStyle.allCases, id: \.self) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 140)
            }

            if report.totalMinutes == 0 || report.categoryTotals.isEmpty {
                ContentUnavailableView(
                    "No Data in Selected Range",
                    systemImage: "chart.pie",
                    description: Text("Widen the date or time-of-day range, or log slots in the Week Grid.")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 64)
            } else if breakdownStyle == .donut {
                HStack(alignment: .center, spacing: 36) {
                    ZStack {
                        Chart(report.categoryTotals) { item in
                            SectorMark(
                                angle: .value("Minutes", item.minutes),
                                innerRadius: .ratio(0.62),
                                angularInset: 1.8
                            )
                            .cornerRadius(5)
                            .foregroundStyle(Color(hex: item.colorHex))
                        }
                        .frame(width: 260, height: 260)

                        VStack(spacing: 3) {
                            Text(TimeSlotMath.formatHours(minutes: report.totalMinutes))
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("\(report.totalMinutes) min")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(report.categoryTotals) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 10) {
                                    CategorySwatchDot(colorHex: item.colorHex, size: 11)
                                    Text(item.name)
                                        .font(.system(size: 14, weight: .semibold))
                                    Spacer()
                                    Text(TimeSlotMath.formatDuration(minutes: item.minutes))
                                        .font(.system(size: 13, weight: .medium))
                                        .monospacedDigit()
                                    Text("(\(item.minutes) min)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    Text("\(Int((item.percentage * 100).rounded()))%")
                                        .font(.system(size: 14, weight: .bold))
                                        .monospacedDigit()
                                        .frame(width: 44, alignment: .trailing)
                                }

                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.primary.opacity(0.06))
                                        Capsule()
                                            .fill(Color(hex: item.colorHex))
                                            .frame(width: max(4, geo.size.width * CGFloat(item.percentage)))
                                    }
                                }
                                .frame(height: 6)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 8)
            } else {
                Chart(report.categoryTotals) { item in
                    BarMark(
                        x: .value("Hours", item.hours),
                        y: .value("Category", item.name)
                    )
                    .foregroundStyle(Color(hex: item.colorHex))
                    .cornerRadius(6)
                    .annotation(position: .trailing) {
                        Text("\(TimeSlotMath.formatDuration(minutes: item.minutes)) · \(item.minutes) min (\(Int((item.percentage * 100).rounded()))%)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .chartXAxisLabel("Hours")
                .frame(height: max(220, CGFloat(report.categoryTotals.count) * 48))
                .padding(.vertical, 8)
            }
        }
        .padding(24)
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
    }
}
