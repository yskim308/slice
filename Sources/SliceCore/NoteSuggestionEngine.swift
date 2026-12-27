import Foundation

public struct NoteSuggestion: Sendable, Identifiable, Equatable {
    public let text: String
    public let count: Int
    public let primaryCategoryID: UUID?
    public let lastUsedDay: DayKey

    public var id: String { text.lowercased() }

    public init(text: String, count: Int, primaryCategoryID: UUID?, lastUsedDay: DayKey) {
        self.text = text
        self.count = count
        self.primaryCategoryID = primaryCategoryID
        self.lastUsedDay = lastUsedDay
    }
}

public enum NoteSuggestionEngine {
    /// Suggests previously logged notes paired with their most frequently used category.
    public static func suggest(
        query: String,
        preferredCategoryID: UUID? = nil,
        entries: [EntrySnapshot],
        limit: Int = 8
    ) -> [NoteSuggestion] {
        struct Accumulator {
            var count: Int = 0
            var casingCounts: [String: Int] = [:]
            var categoryCounts: [UUID: Int] = [:]
            var lastDay: DayKey
        }

        var map: [String: Accumulator] = [:]
        for entry in entries {
            let trimmed = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            var acc = map[key] ?? Accumulator(lastDay: entry.dayKey)
            acc.count += 1
            acc.casingCounts[trimmed, default: 0] += 1
            if let cid = entry.categoryID {
                acc.categoryCounts[cid, default: 0] += 1
            }
            if entry.dayKey > acc.lastDay {
                acc.lastDay = entry.dayKey
            }
            map[key] = acc
        }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        struct Ranked {
            let suggestion: NoteSuggestion
            let tier: Int // 0 = exact prefix, 1 = substring, 2 = empty query
            let matchesPreferred: Bool
        }

        var ranked: [Ranked] = []
        for (key, acc) in map {
            let tier: Int
            if trimmedQuery.isEmpty {
                tier = 2
            } else if key.hasPrefix(trimmedQuery) {
                tier = 0
            } else if key.contains(trimmedQuery) {
                tier = 1
            } else {
                continue
            }

            let display = acc.casingCounts.max(by: { $0.value < $1.value })?.key ?? key
            // Don't offer an identical-only match when user already typed it exactly and there are no extras.
            let primaryCat = acc.categoryCounts.max(by: { $0.value < $1.value })?.key
            let matchesPreferred = preferredCategoryID != nil && primaryCat == preferredCategoryID

            ranked.append(Ranked(
                suggestion: NoteSuggestion(
                    text: display,
                    count: acc.count,
                    primaryCategoryID: primaryCat,
                    lastUsedDay: acc.lastDay
                ),
                tier: tier,
                matchesPreferred: matchesPreferred
            ))
        }

        ranked.sort { a, b in
            if a.tier != b.tier { return a.tier < b.tier }
            if a.matchesPreferred != b.matchesPreferred { return a.matchesPreferred && !b.matchesPreferred }
            if a.suggestion.count != b.suggestion.count { return a.suggestion.count > b.suggestion.count }
            if a.suggestion.lastUsedDay != b.suggestion.lastUsedDay { return a.suggestion.lastUsedDay > b.suggestion.lastUsedDay }
            return a.suggestion.text.localizedCaseInsensitiveCompare(b.suggestion.text) == .orderedAscending
        }

        return Array(ranked.prefix(max(1, limit)).map(\.suggestion))
    }
}
