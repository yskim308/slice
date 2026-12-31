import SwiftUI
import Charts
import SliceCore

struct WeekInspectorView: View {
    let title: String
    let subtitle: String
    let report: AnalyticsReport
    @Binding var scope: TimeGridMode
    var isSelectionSummary: Bool = false
    var maxNotes: Int = 6
    var emptyIcon: String = "chart.pie"
    var emptyTitle: String = "No Logged Time"
    var emptyDescription: String = "Select slots and press 1–9 or click a category to start logging."

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !isSelectionSummary {
                    Picker("Inspector Scope", selection: $scope) {
                        Text("Day").tag(TimeGridMode.day)
                        Text("Week").tag(TimeGridMode.week)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }

                if report.totalMinutes == 0 || report.categoryTotals.isEmpty {
                    ContentUnavailableView(emptyTitle, systemImage: emptyIcon, description: Text(emptyDescription))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    ZStack {
                        Chart(report.categoryTotals) { item in
                            SectorMark(angle: .value("Minutes", item.minutes), innerRadius: .ratio(0.62), angularInset: 1.5)
                                .cornerRadius(4)
                                .foregroundStyle(Color(hex: item.colorHex))
                        }
                        .frame(height: 180)
                        VStack(spacing: 2) {
                            Text(TimeSlotMath.formatHours(minutes: report.totalMinutes))
                                .font(.title2.bold().monospacedDigit())
                            Text("\(report.totalMinutes) min")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Breakdown").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(report.categoryTotals) { item in
                            HStack(spacing: 8) {
                                CategorySwatchDot(colorHex: item.colorHex, size: 10)
                                Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Spacer()
                                Text(TimeSlotMath.formatDuration(minutes: item.minutes))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text("\(Int((item.percentage * 100).rounded()))%")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .frame(width: 34, alignment: .trailing)
                            }
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Top Activities").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        if report.topNotes.isEmpty {
                            Text("Add notes to see activity breakdowns.").font(.caption).foregroundStyle(.tertiary)
                        } else {
                            let notes = maxNotes > 0 ? Array(report.topNotes.prefix(maxNotes)) : report.topNotes
                            ForEach(notes) { note in
                                HStack(spacing: 8) {
                                    CategorySwatchDot(colorHex: note.primaryColorHex, size: 8)
                                    Text(note.displayName).font(.system(size: 12)).lineLimit(1)
                                    Spacer()
                                    Text(TimeSlotMath.formatDuration(minutes: note.minutes))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
