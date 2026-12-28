import Foundation

/// Value-type representation of a half-open interval `[startMinute, startMinute + durationMinutes)` within a logical day.
public struct IntervalRecord: Sendable, Equatable, Hashable {
    public let startMinute: Int
    public let durationMinutes: Int
    public let categoryID: UUID?
    public let note: String

    public var endMinute: Int { startMinute + durationMinutes }
    public var isEmpty: Bool { categoryID == nil && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var slotState: SlotState { SlotState(durationMinutes: durationMinutes, categoryID: categoryID, note: note) }

    public init(startMinute: Int, durationMinutes: Int, categoryID: UUID?, note: String) {
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.categoryID = categoryID
        self.note = note
    }
}

/// Maintains the non-overlapping invariant across mixed interval durations (e.g., 20m and 30m on the same day).
public enum IntervalReconciler {
    public static func reconcileUpsert(
        existing: [IntervalRecord],
        targetStart: Int,
        targetDuration: Int,
        categoryID: UUID?,
        note: String?,
        updateCategory: Bool,
        updateNote: Bool,
        onlyAssignCategoryIfMissing: Bool = false
    ) -> [IntervalRecord] {
        guard targetDuration > 0 else { return normalize(existing) }
        let sorted = normalize(existing)
        let tStart = targetStart, tEnd = targetStart + targetDuration
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Exact-bounds match: update in place preserving any untouched field.
        if let idx = sorted.firstIndex(where: { $0.startMinute == tStart && $0.durationMinutes == targetDuration }) {
            let cur = sorted[idx]
            let newCat = (updateCategory && (!onlyAssignCategoryIfMissing || cur.categoryID == nil)) ? categoryID : cur.categoryID
            let updated = IntervalRecord(
                startMinute: tStart, durationMinutes: targetDuration,
                categoryID: newCat, note: updateNote ? (trimmedNote ?? cur.note) : cur.note
            )
            var result = sorted
            if updated.isEmpty { result.remove(at: idx) } else { result[idx] = updated }
            return result
        }

        let (outside, overlapping) = partition(sorted, start: tStart, end: tEnd)
        var interior: [IntervalRecord] = []

        if updateCategory && !(onlyAssignCategoryIfMissing && updateNote) {
            let rec = IntervalRecord(startMinute: tStart, durationMinutes: targetDuration, categoryID: categoryID, note: updateNote ? (trimmedNote ?? "") : "")
            if !rec.isEmpty { interior.append(rec) }
        } else {
            func appendGap(_ from: Int, _ to: Int) {
                guard to > from else { return }
                let gap = IntervalRecord(startMinute: from, durationMinutes: to - from, categoryID: updateCategory ? categoryID : nil, note: updateNote ? (trimmedNote ?? "") : "")
                if !gap.isEmpty { interior.append(gap) }
            }
            var cursor = tStart
            for piece in overlapping {
                appendGap(cursor, piece.startMinute)
                let mergedCat = (updateCategory && (!onlyAssignCategoryIfMissing || piece.categoryID == nil)) ? categoryID : piece.categoryID
                let updated = IntervalRecord(startMinute: piece.startMinute, durationMinutes: piece.durationMinutes, categoryID: mergedCat, note: updateNote ? (trimmedNote ?? piece.note) : piece.note)
                if !updated.isEmpty { interior.append(updated) }
                cursor = max(cursor, piece.endMinute)
            }
            appendGap(cursor, tEnd)
            interior = coalesce(interior)
        }

        return (outside + interior).sorted { $0.startMinute < $1.startMinute }
    }

    public static func reconcileClear(existing: [IntervalRecord], targetStart: Int, targetDuration: Int) -> [IntervalRecord] {
        guard targetDuration > 0 else { return normalize(existing) }
        return partition(normalize(existing), start: targetStart, end: targetStart + targetDuration).outside
            .sorted { $0.startMinute < $1.startMinute }
    }

    /// Google Sheets-style Fill Down within a single day column:
    /// - 1 selected slot copies the slot immediately above it.
    /// - 2+ selected slots copy the topmost selected slot to all other selected slots below it.
    public static func reconcileFillDown(existing: [IntervalRecord], selectedStarts: [Int], durationMinutes: Int) -> [IntervalRecord] {
        let sorted = Array(Set(selectedStarts)).sorted()
        guard durationMinutes > 0, let first = sorted.first else { return normalize(existing) }
        let sourceStart = sorted.count == 1 ? first - durationMinutes : first
        let targets = sorted.count == 1 ? [first] : Array(sorted.dropFirst())
        let source = dominantOverlap(in: existing, rangeStart: sourceStart, rangeEnd: sourceStart + durationMinutes)

        return targets.reduce(normalize(existing)) { current, targetStart in
            if let source {
                return reconcileUpsert(
                    existing: current, targetStart: targetStart, targetDuration: durationMinutes,
                    categoryID: source.categoryID, note: source.note,
                    updateCategory: true, updateNote: true
                )
            } else {
                return reconcileClear(existing: current, targetStart: targetStart, targetDuration: durationMinutes)
            }
        }
    }

    /// Google Sheets-style drag-to-fill: repeats the ordered `sourceStarts` pattern cyclically across `targetStarts`.
    public static func reconcileRepeatFill(
        existing: [IntervalRecord],
        sourceStarts: [Int],
        targetStarts: [Int],
        durationMinutes: Int
    ) -> [IntervalRecord] {
        let base = normalize(existing)
        let sources = Array(Set(sourceStarts)).sorted()
        let sourceSet = Set(sources)
        let targets = Array(Set(targetStarts)).filter { !sourceSet.contains($0) }.sorted()
        guard durationMinutes > 0, !sources.isEmpty, !targets.isEmpty else { return base }

        let pattern = sources.map { dominantOverlap(in: base, rangeStart: $0, rangeEnd: $0 + durationMinutes) }
        return targets.enumerated().reduce(base) { current, item in
            let (offset, targetStart) = item
            if let source = pattern[offset % pattern.count] {
                return reconcileUpsert(
                    existing: current, targetStart: targetStart, targetDuration: durationMinutes,
                    categoryID: source.categoryID, note: source.note,
                    updateCategory: true, updateNote: true
                )
            } else {
                return reconcileClear(existing: current, targetStart: targetStart, targetDuration: durationMinutes)
            }
        }
    }

    public static func dominantOverlap(in entries: [IntervalRecord], rangeStart: Int, rangeEnd: Int) -> IntervalRecord? {
        entries.max { a, b in
            TimeSlotMath.overlapMinutes(entryStart: a.startMinute, entryDuration: a.durationMinutes, rangeStart: rangeStart, rangeEnd: rangeEnd)
                < TimeSlotMath.overlapMinutes(entryStart: b.startMinute, entryDuration: b.durationMinutes, rangeStart: rangeStart, rangeEnd: rangeEnd)
        }.flatMap { best in
            TimeSlotMath.overlapMinutes(entryStart: best.startMinute, entryDuration: best.durationMinutes, rangeStart: rangeStart, rangeEnd: rangeEnd) > 0 ? best : nil
        }
    }

    public static func diffChanges(dayKey: DayKey, before: [IntervalRecord], after: [IntervalRecord]) -> [SlotChange] {
        let beforeMap = Dictionary(uniqueKeysWithValues: normalize(before).map { ($0.startMinute, $0.slotState) })
        let afterMap = Dictionary(uniqueKeysWithValues: normalize(after).map { ($0.startMinute, $0.slotState) })
        return Set(beforeMap.keys).union(afterMap.keys).sorted().compactMap { start in
            let b = beforeMap[start], a = afterMap[start]
            return b != a ? SlotChange(address: SlotAddress(dayKey: dayKey, startMinute: start), before: b, after: a) : nil
        }
    }

    private static func partition(_ sorted: [IntervalRecord], start tStart: Int, end tEnd: Int) -> (outside: [IntervalRecord], overlapping: [IntervalRecord]) {
        var outside: [IntervalRecord] = []
        var overlapping: [IntervalRecord] = []
        for rec in sorted {
            if rec.endMinute <= tStart || rec.startMinute >= tEnd {
                outside.append(rec)
            } else {
                if rec.startMinute < tStart {
                    outside.append(IntervalRecord(startMinute: rec.startMinute, durationMinutes: tStart - rec.startMinute, categoryID: rec.categoryID, note: rec.note))
                }
                if rec.endMinute > tEnd {
                    outside.append(IntervalRecord(startMinute: tEnd, durationMinutes: rec.endMinute - tEnd, categoryID: rec.categoryID, note: rec.note))
                }
                let cs = max(rec.startMinute, tStart), ce = min(rec.endMinute, tEnd)
                if ce > cs {
                    overlapping.append(IntervalRecord(startMinute: cs, durationMinutes: ce - cs, categoryID: rec.categoryID, note: rec.note))
                }
            }
        }
        return (outside, overlapping)
    }

    private static func normalize(_ records: [IntervalRecord]) -> [IntervalRecord] {
        var byStart: [Int: IntervalRecord] = [:]
        for rec in records where rec.durationMinutes > 0 { byStart[rec.startMinute] = rec }
        return byStart.values.sorted { $0.startMinute < $1.startMinute }
    }

    private static func coalesce(_ records: [IntervalRecord]) -> [IntervalRecord] {
        guard !records.isEmpty else { return [] }
        let sorted = records.sorted { $0.startMinute < $1.startMinute }
        var merged: [IntervalRecord] = [sorted[0]]
        for rec in sorted.dropFirst() {
            if let last = merged.last, last.endMinute == rec.startMinute, last.categoryID == rec.categoryID, last.note == rec.note {
                merged[merged.count - 1] = IntervalRecord(startMinute: last.startMinute, durationMinutes: last.durationMinutes + rec.durationMinutes, categoryID: last.categoryID, note: last.note)
            } else {
                merged.append(rec)
            }
        }
        return merged
    }
}
