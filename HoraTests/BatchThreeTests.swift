import Foundation
import SwiftData
import Testing
@testable import Hora

// Tests for: schema V3, recents removal and deletion, daily target range, open features,
// insights breakdowns, the month log, routine suggestions and private timers.

private let cal = Calendar.testing
/// Friday 15 January 2027, 08:00 UTC.
private let base = Date(timeIntervalSince1970: 1_800_000_000)

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, from date: Date = base) -> Date {
    let d = cal.date(byAdding: .day, value: day, to: cal.startOfDay(for: date))!
    return cal.date(bySettingHour: hour, minute: minute, second: 0, of: d)!
}

private func sample(_ label: String, _ start: Date, focus: Double = 25, planned: Double? = 25, category: String? = nil, isPrivate: Bool = false) -> SessionSample {
    SessionSample(id: UUID(), label: label, labelKey: LabelNormalizer.normalize(label), plannedMinutes: planned,
                  focusedMinutes: focus, wallMinutes: focus, start: start,
                  hour: cal.component(.hour, from: start), weekday: cal.component(.weekday, from: start),
                  categoryKey: category, isPrivate: isPrivate)
}

// MARK: - Schema V3

@Suite("Schema V3", .serialized)
struct SchemaV3Tests {
    @Test func v2StoreMigratesToV3KeepingEverything() throws {
        let url = try TestSupport.tempDirectory().appendingPathComponent("v2.store")
        let state = TestSupport.finishedState(label: "Write emails", start: base)
        do {
            let schema = Schema(versionedSchema: HoraSchemaV2.self)
            let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            let r = HoraSchemaV2.FocusSessionRecord(state: state)
            r.categoryName = "Work"
            c.mainContext.insert(r)
            c.mainContext.insert(HoraSchemaV2.TimerPreset(label: "Card", minutes: 20, hueIndex: 2, symbol: "book"))
            c.mainContext.insert(HoraSchemaV2.Category(name: "Work", hueIndex: 1, symbol: "briefcase.fill", sortOrder: 0))
            c.mainContext.insert(HoraSchemaV2.Place(latitude: 1, longitude: 2, name: "Home"))
            try c.mainContext.save()
        }
        let setup = HoraStore.open(syncRequested: false, url: url)
        #expect(setup.storeError == nil)
        let ctx = setup.container.mainContext
        let r = try #require(try ctx.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(r.id == state.id)
        #expect(r.labelKey == "writ email")
        #expect(r.pausesDistracted == 1)
        #expect(r.categoryName == "Work")
        #expect(abs(r.focusedSeconds - 30 * 60) < 0.001)
        #expect(r.isPrivate == false, "new column defaulted")
        #expect(r.hiddenFromRecents == false)
        #expect(r.state?.isPrivate == nil, "old payload decodes")
        let preset = try #require(try ctx.fetch(FetchDescriptor<TimerPreset>()).first)
        #expect(preset.label == "Card" && preset.isPrivate == false)
        #expect(try ctx.fetchCount(FetchDescriptor<Hora.Category>()) == 1)
        #expect(try ctx.fetchCount(FetchDescriptor<Place>()) == 1)
        // The new columns are writable and queryable.
        r.hiddenFromRecents = true
        try ctx.save()
        #expect(try ctx.fetch(FocusSessionRecord.recentDescriptor).isEmpty)
    }

    @Test func currentSchemaIsV4AndCloudKitCompatible() {
        #expect(HoraSchema.current.version == HoraSchemaV4.versionIdentifier)
        #expect(CloudReadinessTests.cloudKitProblems(HoraSchema.current) == [])
    }
}

// MARK: - Recents and deletion

@Suite("Recents and deleting sessions")
struct RecentsTests {
    private func finish(_ model: AppModel, _ clock: ManualTimeSource, _ label: String, minutes: Double = 10) {
        model.startSession(label: label, minutes: minutes, hueIndex: 0, symbol: "timer")
        clock.advance(minutes * 60)
        model.finishActiveSession(present: false)
        clock.advance(60)
    }

    @Test func removeFromRecentsHidesTheLabelButKeepsTheLog() throws {
        let clock = ManualTimeSource()
        let model = TestSupport.model(clock: clock)
        finish(model, clock, "Emails")
        finish(model, clock, "Reading")
        finish(model, clock, "emails")
        let recent = try model.context.fetch(FocusSessionRecord.recentDescriptor)
        let latestEmails = try #require(recent.first { $0.labelKey == LabelNormalizer.normalize("Emails") })
        model.hideFromRecents(latestEmails)

        let after = try model.context.fetch(FocusSessionRecord.recentDescriptor)
        #expect(after.map(\.label) == ["Reading"], "every earlier session with that label is hidden")
        #expect(try model.context.fetchCount(FetchDescriptor<FocusSessionRecord>()) == 3, "still in the log")
        #expect(model.learning.sampleCount == 3, "still learned from")

        finish(model, clock, "Emails")
        #expect(try model.context.fetch(FocusSessionRecord.recentDescriptor).first?.label == "Emails", "a new session shows again")
    }

    @Test func deleteSessionUpdatesLearningAndTodayIncrementally() throws {
        let clock = ManualTimeSource()
        let model = TestSupport.model(clock: clock)
        finish(model, clock, "A", minutes: 20)
        finish(model, clock, "B", minutes: 30)
        #expect(abs(model.learning.aggregate(now: clock.now()).todaySeconds - 50 * 60) < 1)
        let b = try #require(try model.context.fetch(FetchDescriptor<FocusSessionRecord>()).first { $0.label == "B" })
        let revision = model.learning.revision
        model.delete(b)
        #expect(model.learning.sampleCount == 1)
        #expect(model.learning.revision == revision + 1, "one incremental change, no rebuild")
        #expect(abs(model.learning.aggregate(now: clock.now()).todaySeconds - 20 * 60) < 1)
        #expect(model.summary == nil, "an open summary of the deleted session closes")
    }
}

// MARK: - Daily target

@Suite("Daily target range")
struct DailyTargetTests {
    @Test func normalizesIntoTwoToEightHours() {
        #expect(DailyTarget.normalize(0) == 0)
        #expect(DailyTarget.normalize(30) == 120)
        #expect(DailyTarget.normalize(90) == 120)
        #expect(DailyTarget.normalize(180) == 180)
        #expect(DailyTarget.normalize(200) == 210, "snaps to 30-minute steps")
        #expect(DailyTarget.normalize(600) == 480)
        #expect(DailyTarget.options.first == 120 && DailyTarget.options.last == 480 && DailyTarget.options.count == 13)
    }

    @Test func oldStoredTargetIsMigratedOnLaunch() {
        let d = TestSupport.freshDefaults()
        d.set(60, forKey: AppModel.Keys.dailyTarget)
        let model = TestSupport.model(defaults: d)
        #expect(model.dailyTargetMinutes == 120)
        #expect(d.integer(forKey: AppModel.Keys.dailyTarget) == 120)
    }
}

// MARK: - Every feature for everyone

@Suite("Splits, notes, cards and sync for everyone")
struct OpenFeaturesTests {
    /// Siri, Shortcuts, the Live Activity: Split and Park a Thought work, with the app's model
    /// and in the file fallback.
    @Test func intentsSplitAndPark() async throws {
        let model = TestSupport.model()
        let handler: any SessionCommandHandling = model
        _ = try handler.commandStart(label: "Inbox", minutes: 15, quickStart: false)
        _ = try handler.commandSplit()
        _ = try handler.commandParkThought("Call Sam")
        #expect(model.controller.state?.subtasks.count == 2)
        #expect(model.controller.state?.notes.map(\.text) == ["Call Sam"])
        let url = try TestSupport.tempDirectory().appendingPathComponent("a.json")
        let fallback = FileSessionCommands(store: FileActiveSessionStore(url: url))
        _ = try fallback.commandStart(label: "", minutes: 5, quickStart: false)
        _ = try fallback.commandSplit()
        _ = try fallback.commandParkThought("Later")
        await fallback.commandSettle()
        let state = try #require(FileActiveSessionStore(url: url).load())
        #expect(state.subtasks.count == 2)
        #expect(state.notes.map(\.text) == ["Later"])
    }

    /// Parts and notes go into what a session saves, and parts can be renamed.
    @Test func sessionsKeepTheirPartsAndNotes() throws {
        let model = TestSupport.model()
        model.startSession(label: "Essay", minutes: 25, hueIndex: 0, symbol: "pencil")
        model.controller.split(nextName: "Draft")
        model.controller.addNote("Email Sam")
        let state = try #require(model.controller.state)
        #expect(state.hasMeaningfulSubtasks)
        #expect(SessionReport.notes(for: state).contains("Email Sam"))
        model.controller.renameSubtask(state.subtasks[1].id, to: "Outline")
        #expect(model.controller.state?.subtasks[1].name == "Outline")
    }

    /// The Live Activity offers Split on every session but a break. Content states from
    /// builds that had a `splitLocked` flag still decode (the key is ignored).
    @Test func liveActivitySplitAndOlderContentStates() throws {
        let t = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let s = SessionState.start(label: "Essay", plannedDuration: 1500, at: t)
        let open = FocusActivityState.make(from: s, now: t)
        #expect(open.showsSplit)
        let rest = SessionState.start(label: "Break", plannedDuration: 300, isBreak: true, at: t)
        #expect(!FocusActivityState.make(from: rest, now: t).showsSplit)
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(open)) as? [String: Any])
        #expect(json["splitLocked"] == nil)
        for old in [true, false] {
            json["splitLocked"] = old
            let decoded = try JSONDecoder().decode(FocusActivityState.self, from: JSONSerialization.data(withJSONObject: json))
            #expect(decoded == open)
            #expect(decoded.showsSplit)
        }
    }

    /// Turning on iCloud sync from its card just turns it on (it applies at the next launch).
    @Test func iCloudCardTurnsSyncOn() {
        let model = TestSupport.model()
        #expect(!model.iCloudSyncEnabled, "off by default")
        model.performExplainerAction(ExplainerCatalogue.explainer(.iCloud))
        #expect(model.iCloudSyncEnabled)
    }

    /// Defaults written by earlier builds are removed at launch; other settings stay.
    @Test func retiredDefaultsAreRemoved() {
        let d = TestSupport.freshDefaults()
        for key in AppModel.Keys.retired { d.set(true, forKey: key) }
        d.set(true, forKey: AppModel.Keys.suggestTimers)
        _ = TestSupport.model(defaults: d)
        for key in AppModel.Keys.retired { #expect(d.object(forKey: key) == nil) }
        #expect(d.bool(forKey: AppModel.Keys.suggestTimers))
    }
}

// MARK: - Insights breakdowns

@Suite("Insights breakdowns")
struct BreakdownTests {
    @Test func weekdayOccurrencesCountEveryDayOnce() {
        let first = cal.startOfDay(for: at(-13, 0))
        let last = cal.startOfDay(for: base)
        let counts = InsightsAggregate.weekdayOccurrences(from: first, to: last, calendar: cal)
        #expect(counts.reduce(0, +) == 14)
        #expect(counts.allSatisfy { $0 == 2 })
        let odd = InsightsAggregate.weekdayOccurrences(from: cal.startOfDay(for: at(-2, 0)), to: last, calendar: cal)
        #expect(odd.reduce(0, +) == 3)
    }

    @Test func weekdayAveragesIncludeEmptyDays() {
        // Two weeks of history; the same weekday as `base` gets 60 min once and 0 once.
        let history = [sample("A", at(-13, 9), focus: 10), sample("B", at(-7, 9), focus: 60)]
        let a = InsightsAggregate.compute(from: history, now: base, calendar: cal)
        let wd = cal.component(.weekday, from: at(-7, 9)) - 1
        #expect(a.sessionsByWeekday[wd] == 1)
        #expect(abs(a.weekdayAverageMinutes[wd] - 30) < 0.001, "60 min over two such days")
    }

    @Test func dayPartsSplitTheDay() {
        let history = [sample("a", at(-1, 7)), sample("b", at(-1, 13)), sample("c", at(-1, 19), focus: 10, planned: 25), sample("d", at(-1, 23))]
        let a = InsightsAggregate.compute(from: history, now: base, calendar: cal)
        #expect(a.dayParts.map(\.sessions) == [1, 1, 1, 1])
        #expect(a.dayParts[InsightsAggregate.DayPart.evening.rawValue].completionRate == 0)
        #expect(a.dayParts[InsightsAggregate.DayPart.morning.rawValue].completionRate == 1)
        #expect(InsightsAggregate.DayPart.of(hour: 4) == .night)
        #expect(InsightsAggregate.DayPart.of(hour: 5) == .morning)
    }

    @Test func weeklyTrendAndWeekOverWeek() {
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: base)!.start
        let history = [
            sample("old", cal.date(byAdding: .weekOfYear, value: -20, to: thisWeek)!, focus: 99),
            sample("lw1", thisWeek.addingTimeInterval(-7 * 86_400 + 3600), focus: 40),   // last week, before "now - 7 days"
            sample("lw2", thisWeek.addingTimeInterval(-86_400), focus: 30),               // last week, after that point
            sample("tw", thisWeek.addingTimeInterval(3600), focus: 50),
        ]
        let a = InsightsAggregate.compute(from: history, now: base, calendar: cal)
        #expect(a.weeks.count == InsightsAggregate.weekCount)
        #expect(a.weeks.last?.start == thisWeek)
        #expect(a.weeks.last?.minutes == 50)
        #expect(a.weeks[a.weeks.count - 2].minutes == 70)
        #expect(a.weeks.map(\.minutes).reduce(0, +) == 120, "older than 12 weeks is left out")
        #expect(a.thisWeekSoFarMinutes == 50)
        #expect(a.lastWeekToDateMinutes == 40)
        #expect(abs((a.weekOverWeekChange ?? 0) - 0.25) < 0.0001)
    }
}

// MARK: - Month log

@Suite("Month log")
struct MonthLogTests {
    @Test func buildsDaysDotsAndIntensity() {
        let month = cal.dateInterval(of: .month, for: base)!.start   // 1 January 2027 (a Friday)
        let d3 = cal.date(byAdding: .day, value: 2, to: month)!
        let entries = [
            MonthLog.Entry(start: d3.addingTimeInterval(3600), focusedSeconds: 3600, isBreak: false, hue: 1),
            MonthLog.Entry(start: d3.addingTimeInterval(7200), focusedSeconds: 600, isBreak: false, hue: 4),
            MonthLog.Entry(start: d3.addingTimeInterval(9000), focusedSeconds: 300, isBreak: true, hue: 6),
            MonthLog.Entry(start: month.addingTimeInterval(-3600), focusedSeconds: 3600, isBreak: false, hue: 2), // previous month
        ]
        let log = MonthLog.build(month: base, entries: entries, calendar: cal)
        #expect(log.days.count == 31)
        #expect(log.leadingBlanks == 5, "Friday under Friday with Sunday-first weeks")
        let day = log.days[2]
        #expect(day.sessions == 3)
        #expect(abs(day.focusedMinutes - 70) < 0.001, "breaks don't count as focus")
        #expect(day.hues == [1, 4], "most focus first, breaks add no colour")
        #expect(log.activeDays == 1)
        #expect(log.intensity(day) == 1)
        #expect(log.intensity(log.days[0]) == 0)
    }
}

// MARK: - Routine suggestions

@Suite("Routine suggestions")
struct RoutineTests {
    /// "Chinese study" on the weekday of `base`, around 18:30, for `weeks` weeks.
    private func routine(weeks: Int, label: String = "Chinese study", isPrivate: Bool = false) -> [SessionSample] {
        (1...weeks).map { w in sample(label, at(-7 * w, 18, 30 + (w % 2 == 0 ? 10 : -5)), focus: 28, planned: 30, isPrivate: isPrivate) }
            .sorted { $0.start < $1.start }
    }

    @Test func detectsARepeatedSlot() throws {
        let patterns = RoutineDetector.detect(history: routine(weeks: 4), now: base, calendar: cal)
        let p = try #require(patterns.first)
        #expect(patterns.count == 1)
        #expect(p.label == "Chinese study")
        #expect(p.weekday == cal.component(.weekday, from: base))
        #expect(abs(p.minuteOfDay - (18 * 60 + 35)) <= 5)
        #expect(p.usualMinutes == 30)
        #expect(p.occurrences == 4)
        #expect(p.key == RoutineDetector.stableKey(LabelNormalizer.normalize("Chinese study")))
        #expect(!p.key.contains("chin"), "the key carries no name")
    }

    @Test func needsRepetitionRecencyAndATightCluster() {
        #expect(RoutineDetector.detect(history: routine(weeks: 2), now: base, calendar: cal).isEmpty, "two times isn't a routine")
        let stale = routine(weeks: 4).map { s -> SessionSample in var s = s; s.start -= 30 * 86_400; return s }
        #expect(RoutineDetector.detect(history: stale, now: base, calendar: cal).isEmpty, "not seen for weeks")
        let scattered = [9, 13, 18, 22].enumerated().map { i, h in sample("Gym", at(-7 * (i + 1), h)) }.sorted { $0.start < $1.start }
        #expect(RoutineDetector.detect(history: scattered, now: base, calendar: cal).isEmpty, "different times of day")
    }

    @Test func plannerCapsSkipsDoneBusyAndResting() throws {
        var patterns = RoutineDetector.detect(history: routine(weeks: 4), now: base, calendar: cal)
        for label in ["Piano", "Run"] {
            patterns += RoutineDetector.detect(history: routine(weeks: 4, label: label), now: base, calendar: cal)
        }
        #expect(patterns.count == 3)
        let plan = SuggestionPlanner.plan(patterns: patterns, now: base, calendar: cal, doneToday: [], ledger: SuggestionLedger())
        #expect(plan.count == SuggestionPlanner.perDay, "at most two a day")
        let fire = try #require(plan.first?.fireDate)
        #expect(fire < at(0, 18, 35) && fire > at(0, 18, 0), "a few minutes before the usual start")

        let doneKey = LabelNormalizer.normalize("Chinese study")
        let withoutDone = SuggestionPlanner.plan(patterns: patterns, now: base, calendar: cal, doneToday: [doneKey], ledger: SuggestionLedger())
        #expect(!withoutDone.contains { $0.pattern.labelKey == doneKey })

        let busy = SuggestionPlanner.plan(patterns: patterns, now: base, calendar: cal, doneToday: [], ledger: SuggestionLedger(), busyUntil: at(0, 20))
        #expect(busy.allSatisfy { $0.fireDate >= at(0, 20) }, "nothing while a session runs")

        var ledger = SuggestionLedger()
        let id = patterns[0].id
        for _ in 0..<SuggestionLedger.dismissalLimit { ledger.dismissed(id, now: base) }
        #expect(ledger.isResting(id, now: base))
        let rested = SuggestionPlanner.plan(patterns: patterns, now: base, calendar: cal, doneToday: [], ledger: ledger)
        #expect(!rested.contains { $0.pattern.id == id }, "backs off after repeated dismissals")
        ledger.accepted(id)
        #expect(!ledger.isResting(id, now: base))
    }

    @Test func nextWeekIsPlannedToo() {
        let patterns = RoutineDetector.detect(history: routine(weeks: 4), now: base, calendar: cal)
        let late = at(0, 21)
        let plan = SuggestionPlanner.plan(patterns: patterns, now: late, calendar: cal, doneToday: [], ledger: SuggestionLedger())
        #expect(plan.isEmpty, "today's slot has passed; the next is 7 days out, beyond the 7-day horizon (0...6)")
        let wider = SuggestionPlanner.plan(patterns: patterns, now: late, calendar: cal, doneToday: [], ledger: SuggestionLedger(), horizonDays: 8)
        #expect(wider.count == 1)
    }

    @Test func privateRoutinesUseNeutralCopy() throws {
        let p = try #require(RoutineDetector.detect(history: routine(weeks: 3, isPrivate: true), now: base, calendar: cal).first)
        #expect(p.isPrivate)
        let copy = SuggestionPlanner.copy(for: p)
        #expect(copy.title == "Your usual timer?")
        #expect(!copy.body.contains("Chinese"))
        var open = p
        open.isPrivate = false
        #expect(SuggestionPlanner.copy(for: open).title == "Set a timer for “Chinese study”?")
    }

    @Test func serviceIsANoOpWhenNothingChanged() {
        let service = SuggestionService(defaults: TestSupport.freshDefaults(), schedulesNotifications: false)
        let history = routine(weeks: 4)
        service.refresh(enabled: true, history: history, revision: 1, now: base.addingTimeInterval(-3600 * 2), busyUntil: nil, calendar: cal)
        #expect(service.patterns.count == 1)
        #expect(service.ledger.scheduledIDs.count >= 1)
        service.refresh(enabled: false, history: history, revision: 1, now: base, busyUntil: nil, calendar: cal)
        #expect(service.ledger.scheduledIDs.isEmpty, "turning it off removes what was scheduled")
    }
}

// MARK: - Private timers

@Suite("Private timers")
struct PrivateTimerTests {
    private func privateState() -> SessionState {
        var s = SessionState.start(label: "Therapy homework", plannedDuration: 1500, symbol: "brain.head.profile", isPrivate: true, at: base)
        s.renameSubtask(s.subtasks[0].id, to: "Worksheet")
        s.split(at: base.addingTimeInterval(600), nextName: "Reflection")
        s.addNote("Call Dr. Lee", at: base.addingTimeInterval(700))
        return s
    }

    @Test func publicSurfacesGetNeutralCopy() {
        let s = privateState()
        #expect(s.displayLabel == "Therapy homework", "the app itself shows the name")
        #expect(s.publicLabel == "Focus session")
        #expect(s.publicSymbol == "lock.fill")
        #expect(s.publicSubtaskTitle == "Part 2")
        let activity = FocusActivityState.make(from: s, now: base.addingTimeInterval(800))
        #expect(activity.label == "Focus session")
        #expect(activity.subtask == "Part 2")
        #expect(activity.isPrivate == true)
    }

    @Test func calendarTitleAndNotesKeepTimesButNotNames() {
        var s = privateState()
        s.pause(at: base.addingTimeInterval(800))
        s.setPauseReason(.interrupted)
        s.resume(at: base.addingTimeInterval(900))
        s.finish(at: base.addingTimeInterval(1800))
        #expect(SessionReport.title(for: s) == "Focus session")
        let notes = SessionReport.notes(for: s)
        #expect(!notes.contains("Worksheet") && !notes.contains("Reflection"))
        #expect(notes.contains("• Part 1") && notes.contains("• Part 2"))
        #expect(!notes.contains("Call Dr. Lee") && !notes.contains("Parking lot"))
        #expect(notes.contains("Focused:") && notes.contains("Paused:") && notes.contains("interrupted"))

        var open = s
        open.isPrivate = nil
        #expect(SessionReport.notes(for: open).contains("Worksheet"))
        #expect(SessionReport.notes(for: open).contains("Call Dr. Lee"))
    }

    @Test func oldJSONWithoutTheFlagDecodes() throws {
        var s = SessionState.start(label: "x", plannedDuration: 60, at: base)
        s.isPrivate = nil
        let data = try JSONEncoder.hora.encode(s)
        #expect(!String(decoding: data, as: UTF8.self).contains("isPrivate"))
        let back = try JSONDecoder.hora.decode(SessionState.self, from: data)
        #expect(!back.isPrivateSession)
    }

    @Test func privateSessionIsLoggedAndLearnedWithItsName() throws {
        let clock = ManualTimeSource()
        let model = TestSupport.model(clock: clock)
        model.startSession(label: "Therapy homework", minutes: 20, hueIndex: 2, symbol: "book", isPrivate: true)
        #expect(model.controller.state?.isPrivateSession == true)
        model.setActiveSessionPrivate(false)
        #expect(model.controller.state?.isPrivateSession == false)
        model.setActiveSessionPrivate(true)
        clock.advance(20 * 60)
        model.finishActiveSession(present: false)
        let r = try #require(try model.context.fetch(FetchDescriptor<FocusSessionRecord>()).first)
        #expect(r.label == "Therapy homework")
        #expect(r.isPrivate)
        #expect(model.learning.history.last?.isPrivate == true)
        #expect(model.learning.history.last?.label == "Therapy homework")
    }
}

// MARK: - Layout

@Suite("Pinned card metrics")
struct ActiveCardMetricsTests {
    @Test func phoneKeepsItsSizesAndWideScalesGently() {
        let phone = ActiveCardMetrics(width: 361)
        #expect(!phone.wide && phone.dial == 76 && phone.time == 40 && phone.button == 50)
        let duo = ActiveCardMetrics(width: 560)
        #expect(duo.wide && duo.dial == 104)
        let ipad13 = ActiveCardMetrics(width: 968)
        #expect(ipad13.dial <= 128 && ipad13.time <= 64, "no billboard on a 13-inch iPad")
        #expect(ActiveCardMetrics(width: 2000) == ActiveCardMetrics(width: 1000))
    }
}

