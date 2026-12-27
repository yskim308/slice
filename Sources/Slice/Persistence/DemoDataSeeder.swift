import Foundation
import SwiftData
import SliceCore

enum DemoDataSeeder {
    /// Seeds a realistic week of mixed-interval entries (20m and 30m) into an in-memory store for screenshots/demos.
    @MainActor
    static func seed(into store: SliceStore, today: DayKey = .today()) {
        let good = store.fetchCategory(named: "Good")
        let bad = store.fetchCategory(named: "Bad")
        let neutral = store.fetchCategory(named: "Neutral")
        let social = store.fetchCategory(named: "Social")

        let weekDays = today.daysInWeek(weekStartsOnMonday: false)

        func log(_ dayIdx: Int, _ startMinute: Int, _ duration: Int, _ cat: SliceCategory?, _ note: String) {
            guard weekDays.indices.contains(dayIdx) else { return }
            let day = weekDays[dayIdx]
            store.upsertSlots(
                [SlotAddress(dayKey: day, startMinute: startMinute)],
                category: cat,
                note: note,
                updateCategory: true,
                updateNote: true,
                durationMinutes: duration,
                actionName: "Demo"
            )
        }

        // Day 0 (Sun): 20m intervals, strong study + project + evening social & late-night wind-down
        let sunPlan: [(Int, Int, SliceCategory?, String)] = [
            (600, 20, neutral, "coffee"),
            (620, 20, good, "read"),
            (640, 20, good, "read"),
            (660, 20, bad, "youtube"),
            (680, 20, good, "atcoder"),
            (700, 20, good, "atcoder"),
            (720, 20, good, "atcoder"),
            (740, 20, good, "atcoder"),
            (760, 20, neutral, "lunch"),
            (780, 20, neutral, "lunch"),
            (800, 20, bad, "rot"),
            (820, 20, good, "project"),
            (840, 20, good, "project"),
            (860, 20, good, "project"),
            (880, 20, good, "project"),
            (900, 20, neutral, "coffee run"),
            (920, 20, good, "project"),
            (940, 20, good, "project"),
            (960, 20, good, "gym"),
            (980, 20, good, "gym"),
            (1000, 20, good, "gym"),
            (1020, 20, neutral, "shower"),
            (1040, 20, social, "dinner w/ fam"),
            (1060, 20, social, "dinner w/ fam"),
            (1080, 20, social, "dinner w/ fam"),
            (1100, 20, social, "call sammi"),
            (1120, 20, social, "call sammi"),
            (1140, 20, good, "atcoder"),
            (1160, 20, good, "atcoder"),
            (1180, 20, good, "atcoder"),
            (1200, 20, bad, "youtube"),
            (1220, 20, bad, "youtube"),
            (1240, 20, neutral, "rest"),
            (1260, 20, good, "journal"),
            (1420, 20, bad, "youtube"),
            (1440, 20, bad, "rot"),
            (1460, 20, good, "read")
        ]
        for (m, d, c, n) in sunPlan { log(0, m, d, c, n) }

        // Day 1 (Mon): 20m intervals
        for m in stride(from: 540, to: 720, by: 20) { log(1, m, 20, good, "deep work") }
        log(1, 720, 20, neutral, "lunch")
        log(1, 740, 20, neutral, "lunch")
        log(1, 760, 20, bad, "youtube")
        log(1, 780, 20, bad, "youtube")
        for m in stride(from: 800, to: 1000, by: 20) { log(1, m, 20, good, "project") }
        for m in stride(from: 1000, to: 1060, by: 20) { log(1, m, 20, neutral, "errands") }
        for m in stride(from: 1080, to: 1160, by: 20) { log(1, m, 20, social, "dinner") }
        for m in stride(from: 1200, to: 1320, by: 20) { log(1, m, 20, good, "atcoder") }
        for m in stride(from: 1320, to: 1380, by: 20) { log(1, m, 20, bad, "rot") }
        log(1, 1440, 20, bad, "youtube")

        // Day 2 (Tue): 30m intervals — demonstrates mixed intervals rendering side-by-side!
        for m in stride(from: 540, to: 720, by: 30) { log(2, m, 30, good, "swift app") }
        log(2, 720, 30, neutral, "lunch")
        log(2, 750, 30, bad, "rot")
        for m in stride(from: 780, to: 960, by: 30) { log(2, m, 30, good, "swift app") }
        for m in stride(from: 960, to: 1050, by: 30) { log(2, m, 30, good, "gym") }
        log(2, 1050, 30, neutral, "shower")
        for m in stride(from: 1110, to: 1230, by: 30) { log(2, m, 30, social, "out w/ friends") }
        log(2, 1260, 30, good, "read")
        log(2, 1290, 30, bad, "youtube")
        log(2, 1440, 30, good, "journal")

        // Day 3 (Wed): 20m intervals
        for m in stride(from: 600, to: 720, by: 20) { log(3, m, 20, good, "oss") }
        log(3, 720, 20, neutral, "coffee run")
        for m in stride(from: 740, to: 820, by: 20) { log(3, m, 20, bad, "rot") }
        for m in stride(from: 820, to: 1000, by: 20) { log(3, m, 20, good, "atcoder") }
        for m in stride(from: 1000, to: 1060, by: 20) { log(3, m, 20, neutral, "dinner") }
        for m in stride(from: 1080, to: 1180, by: 20) { log(3, m, 20, social, "call sammi") }
        for m in stride(from: 1200, to: 1280, by: 20) { log(3, m, 20, good, "piano") }
        for m in stride(from: 1280, to: 1360, by: 20) { log(3, m, 20, bad, "youtube") }

        // Day 4 (Thu): 30m intervals
        for m in stride(from: 570, to: 750, by: 30) { log(4, m, 30, good, "work") }
        log(4, 750, 30, neutral, "lunch")
        for m in stride(from: 780, to: 960, by: 30) { log(4, m, 30, good, "project") }
        for m in stride(from: 990, to: 1080, by: 30) { log(4, m, 30, social, "dinner") }
        for m in stride(from: 1110, to: 1230, by: 30) { log(4, m, 30, good, "atcoder") }
        for m in stride(from: 1230, to: 1290, by: 30) { log(4, m, 30, bad, "rot") }
        log(4, 1440, 30, bad, "youtube")

        // Day 5 (Fri): 20m intervals
        for m in stride(from: 600, to: 680, by: 20) { log(5, m, 20, bad, "rot") }
        for m in stride(from: 680, to: 820, by: 20) { log(5, m, 20, good, "project") }
        log(5, 820, 20, neutral, "lunch")
        for m in stride(from: 840, to: 1000, by: 20) { log(5, m, 20, good, "atcoder") }
        for m in stride(from: 1000, to: 1120, by: 20) { log(5, m, 20, social, "dinner w/ fam") }
        for m in stride(from: 1140, to: 1260, by: 20) { log(5, m, 20, good, "read") }
        for m in stride(from: 1260, to: 1340, by: 20) { log(5, m, 20, bad, "youtube") }

        // Day 6 (Sat): 20m intervals
        log(6, 620, 20, good, "read")
        log(6, 640, 20, good, "news")
        for m in stride(from: 660, to: 740, by: 20) { log(6, m, 20, good, "config") }
        for m in stride(from: 740, to: 840, by: 20) { log(6, m, 20, social, "call sammi") }
        log(6, 840, 20, neutral, "lunch")
        log(6, 860, 20, neutral, "lunch")
        for m in stride(from: 900, to: 1000, by: 20) { log(6, m, 20, good, "atcoder") }
        for m in stride(from: 1000, to: 1080, by: 20) { log(6, m, 20, good, "gym") }
        for m in stride(from: 1080, to: 1160, by: 20) { log(6, m, 20, bad, "rot") }
        for m in stride(from: 1200, to: 1340, by: 20) { log(6, m, 20, good, "atcoder") }
        log(6, 1340, 20, bad, "youtube")
        log(6, 1360, 20, bad, "youtube")
        log(6, 1440, 20, bad, "youtube")

        // Also seed a previous week so Month Overview looks rich.
        for offset in 1...10 {
            let pastDay = weekDays[0].addingDays(-offset)
            let isWeekend = pastDay.weekday == 1 || pastDay.weekday == 7
            let goodEnd = isWeekend ? 780 : 900
            for m in stride(from: 540, to: goodEnd, by: 30) {
                store.upsertSlots(
                    [SlotAddress(dayKey: pastDay, startMinute: m)],
                    category: m % 180 == 120 ? bad : good,
                    note: m % 180 == 120 ? "youtube" : "atcoder",
                    updateCategory: true,
                    updateNote: true,
                    durationMinutes: 30,
                    actionName: "Demo"
                )
            }
            for m in stride(from: 960, to: 1080, by: 30) {
                store.upsertSlots(
                    [SlotAddress(dayKey: pastDay, startMinute: m)],
                    category: isWeekend ? social : neutral,
                    note: isWeekend ? "friends" : "dinner",
                    updateCategory: true,
                    updateNote: true,
                    durationMinutes: 30,
                    actionName: "Demo"
                )
            }
        }
    }
}

private extension SliceStore {
    func fetchCategory(named name: String) -> SliceCategory? {
        let all = (try? modelContext.fetch(FetchDescriptor<SliceCategory>())) ?? []
        return all.first { $0.name.lowercased() == name.lowercased() }
    }
}
