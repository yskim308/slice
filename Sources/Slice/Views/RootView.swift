import SwiftUI
import SwiftData
import SliceCore

enum SidebarSection: String, CaseIterable, Identifiable {
    case weekGrid = "Week Grid"
    case dayFocus = "Day Focus"
    case month = "Month"
    case logTable = "Log Table"
    case analytics = "Analytics"
    case categories = "Categories"
    case importExport = "Import / Export"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .weekGrid: return "rectangle.grid.3x2"
        case .dayFocus: return "calendar.day.timeline.left"
        case .month: return "calendar"
        case .logTable: return "list.bullet.rectangle"
        case .analytics: return "chart.bar.xaxis"
        case .categories: return "tag"
        case .importExport: return "arrow.up.arrow.down.square"
        }
    }

    var group: String {
        switch self {
        case .weekGrid, .dayFocus, .month, .logTable:
            return "Log"
        case .analytics:
            return "Analyze"
        case .categories, .importExport:
            return "Manage"
        }
    }
}

struct RootView: View {
    @Environment(SettingsStore.self) private var settings

    @State private var selectedSection: SidebarSection = .weekGrid
    @State private var selectedDay: DayKey = .today()

    private var todayLogicalDay: DayKey {
        settings.currentLogicalSlot().dayKey
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedSection) {
                Section("Log") {
                    sidebarRow(.weekGrid, shortcut: "1")
                    sidebarRow(.dayFocus, shortcut: "2")
                    sidebarRow(.month, shortcut: "3")
                    sidebarRow(.logTable, shortcut: "4")
                }
                Section("Analyze") {
                    sidebarRow(.analytics, shortcut: "5")
                }
                Section("Manage") {
                    sidebarRow(.categories, shortcut: "6")
                    sidebarRow(.importExport, shortcut: "7")
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .bottom) {
                TodaySummaryCard(todayDay: todayLogicalDay)
            }
            .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 250)
        } detail: {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            selectedDay = todayLogicalDay
        }
    }

    private func sidebarRow(_ section: SidebarSection, shortcut: Character) -> some View {
        Label(section.rawValue, systemImage: section.systemImage)
            .tag(section)
            .background(
                Button("") {
                    selectedSection = section
                }
                .keyboardShortcut(KeyEquivalent(shortcut), modifiers: .command)
                .hidden()
            )
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedSection {
        case .weekGrid:
            WeekGridView(selectedDay: $selectedDay)
        case .dayFocus:
            DayFocusView(selectedDay: $selectedDay)
        case .month:
            MonthOverviewView(
                selectedDay: $selectedDay,
                onOpenDayFocus: { day in
                    selectedDay = day
                    selectedSection = .dayFocus
                },
                onOpenWeekGrid: { day in
                    selectedDay = day
                    selectedSection = .weekGrid
                }
            )
        case .logTable:
            LogTableView { day in
                selectedDay = day
                selectedSection = .weekGrid
            }
        case .analytics:
            AnalyticsView()
        case .categories:
            CategoriesView()
        case .importExport:
            ImportExportView()
        }
    }

    private func placeholder(title: String, icon: String) -> some View {
        ContentUnavailableView(
            title,
            systemImage: icon,
            description: Text("Coming in the next milestone.")
        )
    }

}

private struct TodaySummaryCard: View {
    let todayDay: DayKey

    @Query(sort: \SliceCategory.sortOrder) private var categories: [SliceCategory]
    @Query private var todayEntries: [TimeEntry]

    init(todayDay: DayKey) {
        self.todayDay = todayDay
        let key = todayDay.rawValue
        _todayEntries = Query(filter: #Predicate<TimeEntry> { $0.dayKey == key })
    }

    private var todayMinutes: Int {
        todayEntries.reduce(0) { $0 + $1.durationMinutes }
    }

    private var todayBreakdown: [(colorHex: String, minutes: Int)] {
        var map: [UUID: Int] = [:]
        for entry in todayEntries {
            if let cid = entry.category?.id {
                map[cid, default: 0] += entry.durationMinutes
            }
        }
        return categories.compactMap { cat in
            guard let m = map[cat.id], m > 0 else { return nil }
            return (cat.colorHex, m)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Today")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(TimeSlotMath.formatDuration(minutes: todayMinutes))
                    .font(.caption.monospacedDigit().weight(.medium))
            }

            GeometryReader { geo in
                let total = max(1, todayMinutes)
                HStack(spacing: 1) {
                    if todayBreakdown.isEmpty {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.primary.opacity(0.08))
                    } else {
                        ForEach(Array(todayBreakdown.enumerated()), id: \.offset) { _, segment in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(hex: segment.colorHex))
                                .frame(width: max(3, geo.size.width * CGFloat(segment.minutes) / CGFloat(total)))
                        }
                    }
                }
            }
            .frame(height: 8)
            .clipShape(RoundedRectangle(cornerRadius: 4))

            Text(todayDay.formattedMedium)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .padding(10)
    }
}
