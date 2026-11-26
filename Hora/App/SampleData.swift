#if DEBUG
import Foundation
import SwiftData

/// Generates a few weeks of plausible history so insights and predictions show up
/// immediately. Debug builds only.
enum SampleData {
    private struct Habit {
        let label: String
        let planned: Double?
        /// Typical actual/planned focused ratio (or minutes when open-ended).
        let ratio: Double
        let hours: [Int]
        let hue: Int
        let symbol: String
        let subtasks: [String]
        /// Index into `Category.starters`: 0 Work, 1 Study, 2 Personal, 3 Free time.
        let category: Int
    }

    private static let habits: [Habit] = [
        Habit(label: "Write thesis chapter", planned: 25, ratio: 1.6, hours: [9, 10, 11], hue: 3, symbol: "pencil.and.scribble", subtasks: ["Outline", "Draft", "Edit"], category: 1),
        Habit(label: "Answer emails", planned: 15, ratio: 1.35, hours: [13, 14, 17], hue: 5, symbol: "envelope", subtasks: [], category: 0),
        Habit(label: "Spanish practice", planned: 15, ratio: 1.0, hours: [8, 20, 21], hue: 0, symbol: "graduationcap", subtasks: [], category: 2),
        Habit(label: "Code review", planned: 50, ratio: 1.1, hours: [14, 15, 16], hue: 4, symbol: "laptopcomputer", subtasks: ["PR #1", "PR #2"], category: 0),
        Habit(label: "Read paper", planned: 25, ratio: 1.25, hours: [10, 16, 19], hue: 2, symbol: "book", subtasks: [], category: 1),
        Habit(label: "Tidy the flat", planned: 15, ratio: 1.7, hours: [18, 19], hue: 7, symbol: "house", subtasks: ["Kitchen", "Desk"], category: 3),
        Habit(label: "Plan the week", planned: nil, ratio: 20, hours: [9, 18], hue: 9, symbol: "sparkles", subtasks: [], category: 2),
    ]

    static func seed(into context: ModelContext, days: Int = 28, now: Date = .now) {
        var rng = SeededGenerator(seed: 42)
        let cal = Calendar.current
        let home = Place(latitude: 52.5200, longitude: 13.4050, name: "Home")
        let library = Place(latitude: 52.5180, longitude: 13.3930, name: "Library")
        context.insert(home)
        context.insert(library)

        for dayOffset in stride(from: days, through: 1, by: -1) {
            guard let day = cal.date(byAdding: .day, value: -dayOffset, to: cal.startOfDay(for: now)) else { continue }
            let weekday = cal.component(.weekday, from: day)
            let isWeekend = weekday == 1 || weekday == 7
            if dayOffset % 9 == 0 { continue } // the occasional day off
            let count = isWeekend ? Int.random(in: 1...2, using: &rng) : Int.random(in: 2...4, using: &rng)
            var usedHours = Set<Int>()
            for _ in 0..<count {
                let habit = habits.randomElement(using: &rng)!
                guard let hour = habit.hours.randomElement(using: &rng), !usedHours.contains(hour) else { continue }
                usedHours.insert(hour)
                let minute = Int.random(in: 0...45, using: &rng)
                guard let start = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { continue }
                let place = (habit.label.contains("thesis") || habit.label.contains("paper")) && !isWeekend
                    ? (Bool.random(using: &rng) ? library : home) : home
                let state = makeSession(habit: habit, start: start, place: place.id, rng: &rng)
                let record = FocusSessionRecord(state: state)
                let category = Category.starters[habit.category]
                record.categoryName = category.name
                record.categoryHue = category.hue
                record.savedToCalendar = Bool.random(using: &rng)
                context.insert(record)
                place.visitCount += 1
            }
            // Two steady routines, for routine suggestions: Chinese study most weekday
            // evenings, and a private journal on Sunday mornings.
            if !isWeekend, dayOffset % 4 != 0, let start = cal.date(bySettingHour: 18, minute: 30 + Int.random(in: -10...10, using: &rng), second: 0, of: day) {
                let habit = Habit(label: "Chinese study", planned: 30, ratio: 1.05, hours: [18], hue: 1, symbol: "character.book.closed", subtasks: [], category: 1)
                let record = FocusSessionRecord(state: makeSession(habit: habit, start: start, place: home.id, rng: &rng))
                record.categoryName = Category.starters[1].name
                record.categoryHue = Category.starters[1].hue
                context.insert(record)
            }
            if weekday == 1, let start = cal.date(bySettingHour: 9, minute: 15, second: 0, of: day) {
                let habit = Habit(label: "Journal", planned: 20, ratio: 1.0, hours: [9], hue: 2, symbol: "book", subtasks: [], category: 2)
                var state = makeSession(habit: habit, start: start, place: home.id, rng: &rng)
                state.isPrivate = true
                let record = FocusSessionRecord(state: state)
                record.categoryName = Category.starters[2].name
                record.categoryHue = Category.starters[2].hue
                context.insert(record)
            }
        }
        try? context.save()
    }

    private static func makeSession(habit: Habit, start: Date, place: UUID, rng: inout SeededGenerator) -> SessionState {
        let category = Category.starters[habit.category]
        var s = SessionState.start(label: habit.label, plannedDuration: habit.planned.map { $0 * 60 },
                                   hueIndex: category.hue, symbol: habit.symbol, categoryID: category.id, at: start)
        s.placeID = place
        let targetFocus: Double = {
            let noise = Double.random(in: 0.8...1.2, using: &rng)
            if let p = habit.planned { return p * habit.ratio * noise * 60 }
            return habit.ratio * noise * 60
        }()

        var t = start
        var focused = 0.0
        let pauses = Int.random(in: 0...3, using: &rng)
        let chunk = targetFocus / Double(pauses + 1)
        let splitsEvery = habit.subtasks.isEmpty ? nil : targetFocus / Double(habit.subtasks.count)
        var nextSplit = splitsEvery
        var subIndex = 0
        s.renameSubtask(s.subtasks[0].id, to: habit.subtasks.first ?? "")

        for i in 0...pauses {
            // Run a chunk, splitting along the way.
            var remainingChunk = chunk
            while let ns = nextSplit, focused + remainingChunk > ns, subIndex < habit.subtasks.count - 1 {
                let step = ns - focused
                t += step; focused += step; remainingChunk -= step
                subIndex += 1
                s.split(at: t, nextName: habit.subtasks[subIndex])
                nextSplit = ns + (splitsEvery ?? 0)
            }
            t += remainingChunk; focused += remainingChunk
            if i < pauses {
                s.pause(at: t)
                s.setPauseReason([PauseReason.takingBreak, .distracted, .interrupted, .other, nil].randomElement(using: &rng)!)
                t += Double.random(in: 2...14, using: &rng) * 60
                s.resume(at: t)
            }
        }
        if Int.random(in: 0..<5, using: &rng) == 0 {
            s.addNote(["Buy oat milk", "Email Sam about Friday", "Look up that paper on attention", "Book dentist"].randomElement(using: &rng)!, at: t)
        }
        s.finish(at: t)
        return s
    }
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
#endif
