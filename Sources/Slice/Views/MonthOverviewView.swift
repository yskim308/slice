import SwiftUI
import SwiftData
import SliceCore

struct MonthOverviewView: View {
    @Binding var selectedDay: DayKey
    let onOpenDayFocus: (DayKey) -> Void
    let onOpenWeekGrid: (DayKey) -> Void

    @Environment(SettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var entries: [TimeEntry]

    @State private var displayedMonth: DayKey = .today()
    @State private var focusCategoryID: UUID? = nil

    private var gridDays: [DayKey] {
        displayedMonth.monthGridDays(weekStartsOnMonday: settings.weekStartsOnMonday)
    }

    private var weekdayHeaders: [String] {
        settings.weekStartsOnMonday
            ? ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            : ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    }

    private var todayLogical: DayKey {
        settings.currentLogicalSlot().dayKey
    }

    private var dayBreakdowns: [DayKey: (total: Int, segments: [(id: UUID, hex: String, minutes: Int)])] {
        let grouped = Dictionary(grouping: entries) { $0.dayKey }
        var result: [DayKey: (Int, [(UUID, String, Int)])] = [:]
        for (raw, dayEntries) in grouped {
            guard let dk = DayKey(rawValue: raw) else { continue }
            let total = dayEntries.reduce(0) { $0 + $1.durationMinutes }
            var byCat: [UUID: Int] = [:]
            for e in dayEntries {
                if let cid = e.category?.id {
                    byCat[cid, default: 0] += e.durationMinutes
                }
            }
            let segs: [(UUID, String, Int)] = categories.compactMap { cat in
                guard let m = byCat[cat.id], m > 0 else { return nil }
                return (cat.id, cat.colorHex, m)
            }
            result[dk] = (total, segs)
        }
        return result
    }

    private var monthTotalMinutes: Int {
        entries.filter {
            guard let dk = $0.parsedDayKey else { return false }
            return dk.year == displayedMonth.year && dk.month == displayedMonth.month
        }.reduce(0) { $0 + $1.durationMinutes }
    }

    private var maxFocusMinutesInMonth: Int {
        guard let fid = focusCategoryID else { return 1 }
        var maxVal = 1
        for (dk, data) in dayBreakdowns where dk.year == displayedMonth.year && dk.month == displayedMonth.month {
            let m = data.segments.first(where: { $0.id == fid })?.minutes ?? 0
            maxVal = max(maxVal, m)
        }
        return maxVal
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(weekdayHeaders, id: \.self) { label in
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor))

                Divider()

                let breakdowns = dayBreakdowns
                let maxFocus = maxFocusMinutesInMonth
                let columns = Array(repeating: GridItem(.flexible(), spacing: 1), count: 7)

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 1) {
                        ForEach(gridDays) { day in
                            let inMonth = day.month == displayedMonth.month && day.year == displayedMonth.year
                            let isToday = day == todayLogical
                            let info = breakdowns[day]

                            dayCell(
                                day: day,
                                inMonth: inMonth,
                                isToday: isToday,
                                totalMinutes: info?.total ?? 0,
                                segments: info?.segments ?? [],
                                maxFocus: maxFocus
                            )
                        }
                    }
                    .background(Color.primary.opacity(0.08))
                    .padding(16)
                }
            }
        }
        .onAppear {
            displayedMonth = selectedDay.monthStart()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Button {
                    displayedMonth = displayedMonth.addingMonths(-1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("This Month") {
                    displayedMonth = todayLogical.monthStart()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    displayedMonth = displayedMonth.addingMonths(1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Text(displayedMonth.formattedMonthYear)
                .font(.title3.weight(.semibold))

            Text("\(TimeSlotMath.formatHours(minutes: monthTotalMinutes)) this month")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

            Spacer()

            Picker("Mode", selection: $focusCategoryID) {
                Text("Category Bars").tag(UUID?.none)
                Divider()
                ForEach(categories.filter { !$0.isArchived }) { cat in
                    Text("\(cat.name) Heatmap").tag(Optional(cat.id))
                }
            }
            .frame(width: 190)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func dayCell(
        day: DayKey,
        inMonth: Bool,
        isToday: Bool,
        totalMinutes: Int,
        segments: [(id: UUID, hex: String, minutes: Int)],
        maxFocus: Int
    ) -> some View {
        let focusSeg = focusCategoryID.flatMap { fid in segments.first(where: { $0.id == fid }) }
        let heatOpacity: Double = {
            guard let focusSeg else { return 0 }
            return 0.2 + 0.75 * (Double(focusSeg.minutes) / Double(max(1, maxFocus)))
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(day.day)")
                    .font(.system(size: 13, weight: isToday ? .bold : .medium))
                    .foregroundStyle(isToday ? Color.white : (inMonth ? Color.primary : Color.secondary.opacity(0.5)))
                    .padding(.horizontal, isToday ? 6 : 0)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(isToday ? Color.accentColor : Color.clear))

                Spacer()

                if let fid = focusCategoryID, let focusSeg {
                    Text(TimeSlotMath.formatHours(minutes: focusSeg.minutes))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.sliceInk(hex: focusSeg.hex, colorScheme: colorScheme))
                        .opacity(fid == focusSeg.id ? 1 : 0.8)
                } else if totalMinutes > 0 {
                    Text(TimeSlotMath.formatHours(minutes: totalMinutes))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            if focusCategoryID == nil && totalMinutes > 0 {
                GeometryReader { geo in
                    HStack(spacing: 1) {
                        ForEach(segments, id: \.id) { seg in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(hex: seg.hex))
                                .frame(width: max(3, geo.size.width * CGFloat(seg.minutes) / CGFloat(totalMinutes)))
                        }
                    }
                }
                .frame(height: 10)
                .clipShape(RoundedRectangle(cornerRadius: 4))

                // Up to 2 top mini-labels
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(segments.prefix(2), id: \.id) { seg in
                        if let cat = categories.first(where: { $0.id == seg.id }) {
                            HStack(spacing: 4) {
                                CategorySwatchDot(colorHex: seg.hex, size: 6)
                                Text("\(cat.name) \(TimeSlotMath.formatDuration(minutes: seg.minutes))")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(height: 98, alignment: .topLeading)
        .background(
            Group {
                if let focusSeg {
                    Color(hex: focusSeg.hex).opacity(colorScheme == .dark ? heatOpacity * 0.6 : heatOpacity)
                } else {
                    Color(nsColor: .controlBackgroundColor).opacity(inMonth ? 1.0 : 0.45)
                }
            }
        )
        .overlay(
            Rectangle()
                .strokeBorder(isToday ? Color.accentColor : Color.clear, lineWidth: isToday ? 1.8 : 0)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            onOpenWeekGrid(day)
        }
        .onTapGesture {
            onOpenDayFocus(day)
        }
        .help("Click for Day Focus · Double-click for Week Grid")
    }
}
