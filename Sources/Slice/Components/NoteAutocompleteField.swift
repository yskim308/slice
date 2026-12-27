import SwiftUI
import SliceCore

struct NoteAutocompleteField: View {
    @Binding var text: String
    var placeholder: String = "Note (e.g., atcoder, youtube, lunch)..."
    var preferredCategoryID: UUID? = nil
    let entries: [EntrySnapshot]
    let categoriesByID: [UUID: CategorySnapshot]
    var isFocused: FocusState<Bool>.Binding
    var onSelectSuggestion: (NoteSuggestion) -> Void
    var onSubmit: () -> Void

    @State private var showSuggestions = false
    @State private var highlightedIndex: Int = 0
    @Environment(\.colorScheme) private var colorScheme

    private var suggestions: [NoteSuggestion] {
        NoteSuggestionEngine.suggest(
            query: text,
            preferredCategoryID: preferredCategoryID,
            entries: entries,
            limit: 7
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "text.alignleft")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .focused(isFocused)
                    .onChange(of: text) { _, _ in
                        highlightedIndex = 0
                        if isFocused.wrappedValue {
                            showSuggestions = !suggestions.isEmpty
                        }
                    }
                    .onChange(of: isFocused.wrappedValue) { _, focused in
                        if focused {
                            highlightedIndex = 0
                            showSuggestions = !suggestions.isEmpty
                        } else {
                            // Brief delay lets click on suggestion fire before hiding.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                                if !isFocused.wrappedValue {
                                    showSuggestions = false
                                }
                            }
                        }
                    }
                    .onKeyPress(.downArrow) {
                        guard showSuggestions, !suggestions.isEmpty else { return .ignored }
                        highlightedIndex = (highlightedIndex + 1) % suggestions.count
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        guard showSuggestions, !suggestions.isEmpty else { return .ignored }
                        highlightedIndex = (highlightedIndex - 1 + suggestions.count) % suggestions.count
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        if showSuggestions {
                            showSuggestions = false
                            return .handled
                        }
                        isFocused.wrappedValue = false
                        return .handled
                    }
                    .onKeyPress(.tab) {
                        guard showSuggestions, suggestions.indices.contains(highlightedIndex) else {
                            return .ignored
                        }
                        accept(suggestions[highlightedIndex])
                        return .handled
                    }
                    .onSubmit {
                        if showSuggestions,
                           suggestions.indices.contains(highlightedIndex),
                           !text.isEmpty,
                           suggestions[highlightedIndex].text.lowercased() != text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                           suggestions[highlightedIndex].text.lowercased().hasPrefix(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                            accept(suggestions[highlightedIndex])
                        } else {
                            showSuggestions = false
                            onSubmit()
                        }
                    }

                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isFocused.wrappedValue ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: isFocused.wrappedValue ? 1.5 : 1)
            )
        }
        .popover(
            isPresented: Binding(
                get: { showSuggestions && !suggestions.isEmpty },
                set: { if !$0 { showSuggestions = false } }
            ),
            arrowEdge: .top
        ) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                    let cat = suggestion.primaryCategoryID.flatMap { categoriesByID[$0] }
                    Button {
                        accept(suggestion)
                    } label: {
                        HStack(spacing: 8) {
                            if let cat {
                                CategorySwatchDot(colorHex: cat.colorHex, size: 8)
                            } else {
                                Circle()
                                    .fill(Color.secondary.opacity(0.35))
                                    .frame(width: 8, height: 8)
                            }
                            Text(suggestion.text)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 12)
                            if let cat {
                                Text(cat.name)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text("×\(suggestion.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(index == highlightedIndex ? Color.accentColor.opacity(colorScheme == .dark ? 0.35 : 0.16) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(6)
            .frame(minWidth: 260, maxWidth: 360)
        }
    }

    private func accept(_ suggestion: NoteSuggestion) {
        text = suggestion.text
        showSuggestions = false
        onSelectSuggestion(suggestion)
    }
}
