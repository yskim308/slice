import SwiftUI
import SliceCore

struct SlotEditorBar: View {
    let selectedSlots: [SlotAddress]
    let activeCategories: [SliceCategory]
    let allEntriesSnapshots: [EntrySnapshot]
    let categoriesByID: [UUID: CategorySnapshot]
    let intervalMinutes: Int
    let currentCategoryID: UUID?
    var inputMode: GridInputMode = .normal
    @Binding var noteText: String
    var isNoteFocused: FocusState<Bool>.Binding
    let onAssignCategory: (SliceCategory?) -> Void
    let onApplyNote: (String, UUID?) -> Void
    let onFillDown: () -> Void
    let onClear: () -> Void
    let onDismiss: () -> Void

    private var summaryText: String {
        guard let first = selectedSlots.first, let last = selectedSlots.last else {
            return "No slots selected"
        }
        let totalMins = selectedSlots.count * intervalMinutes
        if selectedSlots.count == 1 {
            return "\(first.dayKey.formattedShort) · \(TimeSlotMath.formatRange(startMinute: first.startMinute, durationMinutes: intervalMinutes))"
        }
        let uniqueDays = Set(selectedSlots.map(\.dayKey))
        if uniqueDays.count == 1 {
            let start = TimeSlotMath.formatCompact(first.startMinute)
            let end = TimeSlotMath.formatCompact(last.startMinute + intervalMinutes)
            return "\(first.dayKey.formattedShort) · \(start)–\(end) (\(selectedSlots.count) slots · \(TimeSlotMath.formatDuration(minutes: totalMins)))"
        }
        return "\(selectedSlots.count) slots across \(uniqueDays.count) days · \(TimeSlotMath.formatDuration(minutes: totalMins))"
    }

    private var modeTint: Color {
        switch inputMode {
        case .normal: return .secondary
        case .visual: return .purple
        case .insert: return .green
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(inputMode.rawValue)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(modeTint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(modeTint.opacity(0.14)))
                Text(summaryText)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                Spacer()
                Text("1–9 category · i insert · v visual · d clear · ⌘D fill down")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Clear selection (Esc)")
            }

            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(activeCategories) { cat in
                            CategoryPill(
                                name: cat.name,
                                colorHex: cat.colorHex,
                                shortcutKey: cat.shortcutKey,
                                isSelected: currentCategoryID == cat.id,
                                isCompact: true
                            ) {
                                onAssignCategory(cat)
                            }
                        }
                    }
                }

                NoteAutocompleteField(
                    text: $noteText,
                    preferredCategoryID: currentCategoryID,
                    entries: allEntriesSnapshots,
                    categoriesByID: categoriesByID,
                    isFocused: isNoteFocused,
                    onSelectSuggestion: { suggestion in
                        onApplyNote(suggestion.text, suggestion.primaryCategoryID)
                    },
                    onSubmit: {
                        onApplyNote(noteText, nil)
                    }
                )
                .frame(minWidth: 220, idealWidth: 280, maxWidth: 340)

                Button("Apply") {
                    onApplyNote(noteText, nil)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    onFillDown()
                } label: {
                    Label("Fill Down", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("d", modifiers: .command)
                .help("Fill down from top selected cell or cell above (⌘D)")

                Button(role: .destructive) {
                    onClear()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Clear selected slots (⌫)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }
}
