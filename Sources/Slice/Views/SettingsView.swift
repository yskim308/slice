import SwiftUI
import SliceCore

struct SettingsView: View {
    @Bindable var settings: SettingsStore

    private let dayStartOptions: [Int] = Array(stride(from: 0, through: 720, by: 60)) // 00:00..12:00
    private let dayEndOptions: [Int] = Array(stride(from: 1080, through: 1800, by: 60)) // 18:00..06:00 +1

    var body: some View {
        Form {
            Section("Time Grid") {
                Picker("Slot interval", selection: $settings.intervalMinutes) {
                    ForEach(SettingsStore.intervalOptions, id: \.self) { mins in
                        Text("\(mins) minutes").tag(mins)
                    }
                }
                .help("Changing the interval updates the grid layout without deleting existing entries.")

                Picker("Day starts at", selection: $settings.dayStartMinute) {
                    ForEach(dayStartOptions, id: \.self) { min in
                        Text(TimeSlotMath.formatCompact(min)).tag(min)
                    }
                }

                Picker("Day ends at", selection: $settings.dayEndMinute) {
                    ForEach(dayEndOptions, id: \.self) { min in
                        Text(TimeSlotMath.formatCompact(min)).tag(min)
                    }
                }
                .help("Times marked +1 extend past midnight and attach to the previous logical day.")

                Toggle("Start weeks on Monday", isOn: $settings.weekStartsOnMonday)
            }

            Section("Menu Bar Companion") {
                Toggle("Show current slot time in menu bar", isOn: $settings.showMenuBarSlotLabel)
                Toggle("Show orange dot when current slot is unlogged", isOn: $settings.showUnloggedDot)
            }

            Section("Storage") {
                LabeledContent("Database") {
                    Text("~/Library/Application Support/Slice/slice.store")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 340)
    }
}
