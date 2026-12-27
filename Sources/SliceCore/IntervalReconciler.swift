import Foundation

/// Value-type representation of a half-open interval `[startMinute, startMinute + durationMinutes)` within a logical day.
public struct IntervalRecord: Sendable, Equatable, Hashable {
    public let startMinute: Int
    public let durationMinutes: Int
    public let categoryID: UUID?
    public let note: String

    public var endMinute: Int { startMinute + durationMinutes }

    public init(
        startMinute: Int,
        durationMinutes: Int,
        categoryID: UUID?,
        note: String
    ) {
        self.startMinute = startMinute
        self.durationMinutes = durationMinutes
        self.categoryID = categoryID
        self.note = note
    }

    public var isEmpty: Bool {
        categoryID == nil && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var slotState: SlotState {
        SlotState(durationMinutes: durationMinutes, categoryID: categoryID, note: note)
    }
}

/// Maintains the non-overlapping invariant across arbitrary mixed interval durations (e.g., 20m and 30m on the same day).
public enum IntervalReconciler {
    /// Applies a slot upsert onto `[targetStart, targetStart + targetDuration)` while clipping/splitting any overlapping entries.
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
        let tStart = targetStart
        let tEnd = targetStart + targetDuration
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Exact-bounds match: update in place preserving any untouched field.
        if let exactIdx = sorted.firstIndex(where: { $0.startMinute == tStart && $0.durationMinutes == targetDuration }) {
            let current = sorted[exactIdx]
            let newCat: UUID? = {
                if updateCategory && (!onlyAssignCategoryIfMissing || current.categoryID == nil) {
                    return categoryID
                }
                return current.categoryID
            }()
            let newNote: String = updateNote ? (trimmedNote ?? current.note) : current.note
            let updated = IntervalRecord(
                startMinute: tStart,
                durationMinutes: targetDuration,
                categoryID: newCat,
                note: newNote
            )
            var result = sorted
            if updated.isEmpty {
                result.remove(at: exactIdx)
            } else {
                result[exactIdx] = updated
            }
            return result
        }

        // General case: clip/split overlapping records and rebuild interior `[tStart, tEnd)`.
        var outside: [IntervalRecord] = []
        var overlapping: [IntervalRecord] = []

        for rec in sorted {
            if rec.endMinute <= tStart || rec.startMinute >= tEnd {
                outside.append(rec)
            } else {
                if rec.startMinute < tStart {
                    outside.append(IntervalRecord(
                        startMinute: rec.startMinute,
                        durationMinutes: tStart - rec.startMinute,
                        categoryID: rec.categoryID,
                        note: rec.note
                    ))
                }
                if rec.endMinute > tEnd {
                    outside.append(IntervalRecord(
                        startMinute: tEnd,
                        durationMinutes: rec.endMinute - tEnd,
                        categoryID: rec.categoryID,
                        note: rec.note
                    ))
                }
                let clipStart = max(rec.startMinute, tStart)
                let clipEnd = min(rec.endMinute, tEnd)
                if clipEnd > clipStart {
                    overlapping.append(IntervalRecord(
                        startMinute: clipStart,
                        durationMinutes: clipEnd - clipStart,
                        categoryID: rec.categoryID,
                        note: rec.note
                    ))
                }
            }
        }

        var interior: [IntervalRecord] = []

        if updateCategory && !(onlyAssignCategoryIfMissing && updateNote) {
            let finalNote = updateNote ? (trimmedNote ?? "") : ""
            let rec = IntervalRecord(
                startMinute: tStart,
                durationMinutes: targetDuration,
                categoryID: categoryID,
                note: finalNote
            )
            if !rec.isEmpty {
                interior.append(rec)
            }
        } else {
            // Preserve existing categories on overlapping pieces; fill uncovered gaps inside `[tStart, tEnd)`.
            var cursor = tStart
            for piece in overlapping.sorted(by: { $0.startMinute < $1.startMinute }) {
                if piece.startMinute > cursor {
                    let gapCat = updateCategory ? categoryID : nil
                    let gapNote = updateNote ? (trimmedNote ?? "") : ""
                    let gap = IntervalRecord(
                        startMinute: cursor,
                        durationMinutes: piece.startMinute - cursor,
                        categoryID: gapCat,
                        note: gapNote
                    )
                    if !gap.isEmpty {
                        interior.append(gap)
                    }
                }
                let mergedCat = (updateCategory && (!onlyAssignCategoryIfMissing || piece.categoryID == nil))
                    ? categoryID
                    : piece.categoryID
                let mergedNote = updateNote ? (trimmedNote ?? piece.note) : piece.note
                let updated = IntervalRecord(
                    startMinute: piece.startMinute,
                    durationMinutes: piece.durationMinutes,
                    categoryID: mergedCat,
                    note: mergedNote
                )
                if !updated.isEmpty {
                    interior.append(updated)
                }
                cursor = max(cursor, piece.endMinute)
            }
            if cursor < tEnd {
                let gapCat = updateCategory ? categoryID : nil
                let gapNote = updateNote ? (trimmedNote ?? "") : ""
                let gap = IntervalRecord(
                    startMinute: cursor,
                    durationMinutes: tEnd - cursor,
                    categoryID: gapCat,
                    note: gapNote
                )
                if !gap.isEmpty {
                    interior.append(gap)
                }
            }
            interior = coalesceAdjacentIdentical(interior)
        }

        return (outside + interior).sorted { $0.startMinute < $1.startMinute }
    }

    /// Removes `[targetStart, targetStart + targetDuration)` by clipping any overlapping records strictly outside.
    public static func reconcileClear(
        existing: [IntervalRecord],
        targetStart: Int,
        targetDuration: Int
    ) -> [IntervalRecord] {
        guard targetDuration > 0 else { return normalize(existing) }
        let tStart = targetStart
        let tEnd = targetStart + targetDuration
        var result: [IntervalRecord] = []

        for rec in normalize(existing) {
            if rec.endMinute <= tStart || rec.startMinute >= tEnd {
                result.append(rec)
            } else {
                if rec.startMinute < tStart {
                    result.append(IntervalRecord(
                        startMinute: rec.startMinute,
                        durationMinutes: tStart - rec.startMinute,
                        categoryID: rec.categoryID,
                        note: rec.note
                    ))
                }
                if rec.endMinute > tEnd {
                    result.append(IntervalRecord(
                        startMinute: tEnd,
                        durationMinutes: rec.endMinute - tEnd,
                        categoryID: rec.categoryID,
                        note: rec.note
                    ))
                }
            }
        }
        return result.sorted { $0.startMinute < $1.startMinute }
    }

    /// Returns the record with the largest positive overlap in `[rangeStart, rangeEnd)`.
    public static func dominantOverlap(
        in entries: [IntervalRecord],
        rangeStart: Int,
        rangeEnd: Int
    ) -> IntervalRecord? {
        var best: IntervalRecord?
        var bestOverlap = 0
        for rec in entries {
            let ov = TimeSlotMath.overlapMinutes(
                entryStart: rec.startMinute,
                entryDuration: rec.durationMinutes,
                rangeStart: rangeStart,
                rangeEnd: rangeEnd
            )
            if ov > bestOverlap {
                bestOverlap = ov
                best = rec
            }
        }
        return best
    }

    /// Computes minimal per-`startMinute` `SlotChange` diffs for undo/redo.
    public static func diffChanges(
        dayKey: DayKey,
        before: [IntervalRecord],
        after: [IntervalRecord]
    ) -> [SlotChange] {
        let beforeMap = Dictionary(uniqueKeysWithValues: normalize(before).map { ($0.startMinute, $0.slotState) })
        let afterMap = Dictionary(uniqueKeysWithValues: normalize(after).map { ($0.startMinute, $0.slotState) })
        let allStarts = Set(beforeMap.keys).union(afterMap.keys).sorted()

        var changes: [SlotChange] = []
        for start in allStarts {
            let b = beforeMap[start]
            let a = afterMap[start]
            if b != a {
                changes.append(SlotChange(
                    address: SlotAddress(dayKey: dayKey, startMinute: start),
                    before: b,
                    after: a
                ))
            }
        }
        return changes
    }

    // MARK: - Helpers

    /// Sorts records by `startMinute` and eliminates invalid zero/negative durations or duplicate starts.
    private static func normalize(_ records: [IntervalRecord]) -> [IntervalRecord] {
        var byStart: [Int: IntervalRecord] = [:]
        for rec in records where rec.durationMinutes > 0 {
            byStart[rec.startMinute] = rec
        }
        return byStart.values.sorted { $0.startMinute < $1.startMinute }
    }

    private static func coalesceAdjacentIdentical(_ records: [IntervalRecord]) -> [IntervalRecord] {
        guard !records.isEmpty else { return [] }
        let sorted = records.sorted { $0.startMinute < $1.startMinute }
        var merged: [IntervalRecord] = [sorted[0]]
        for rec in sorted.dropFirst() {
            if let last = merged.last,
               last.endMinute == rec.startMinute,
               last.categoryID == rec.categoryID,
               last.note == rec.note {
                merged[merged.count - 1] = IntervalRecord(
                    startMinute: last.startMinute,
                    durationMinutes: last.durationMinutes + rec.durationMinutes,
                    categoryID: last.categoryID,
                    note: last.note
                )
            } else {
                merged.append(rec)
            }
        }
        return merged
    }
}
