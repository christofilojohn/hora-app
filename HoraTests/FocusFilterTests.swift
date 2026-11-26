import Foundation
import SwiftData
import Testing
@testable import Hora

@Suite("Focus filter")
struct FocusFilterTests {
    private let work = Category.starters[0]
    private let study = Category.starters[1]

    // MARK: Pure value

    @Test func effectiveSettingsFollowTheFilterOnlyWhereItSaysSo() {
        let none = FocusOverrides.inactive
        #expect(none.isEmpty)
        #expect(none.alarmOn(setting: true) && !none.alarmOn(setting: false))
        #expect(none.suggestionsOn(setting: true) && !none.suggestionsOn(setting: false))

        let o = FocusOverrides(alarm: false, suggestions: true)
        #expect(!o.alarmOn(setting: true))
        #expect(o.suggestionsOn(setting: false))
        #expect(!o.changesNewTimers)
        #expect(FocusOverrides(privateByDefault: true).changesNewTimers)
    }

    @Test func newSessionDefaultsAndDeletedCategoryFallback() {
        let o = FocusOverrides(privateByDefault: true, categoryID: work.id)
        let exists: (UUID) -> Bool = { $0 == work.id || $0 == study.id }
        #expect(o.applied(categoryID: nil, isPrivate: false, isBreak: false, exists: exists) == (work.id, true))
        #expect(o.applied(categoryID: study.id, isPrivate: false, isBreak: false, exists: exists).categoryID == study.id,
                "the card's own category wins")
        #expect(o.applied(categoryID: nil, isPrivate: false, isBreak: true, exists: exists) == (nil, false), "breaks stay breaks")
        // Deleted since the filter was set up: ignored, the rest still applies.
        #expect(o.applied(categoryID: nil, isPrivate: false, isBreak: false, exists: { _ in false }) == (nil, true))
        #expect(o.defaultCategory(exists: { _ in false }) == nil)
    }

    @Test func persistsAndClearsAsOneValue() {
        let d = TestSupport.freshDefaults()
        #expect(FocusOverrides.load(d) == .inactive)
        let o = FocusOverrides(alarm: true, suggestions: false, privateByDefault: true, categoryID: work.id)
        o.save(d)
        #expect(FocusOverrides.load(d) == o)
        FocusOverrides.inactive.save(d)
        #expect(d.object(forKey: FocusOverrides.storageKey) == nil, "no Focus, nothing stored")
    }

    @Test func debugSpecParses() {
        let o = FocusOverrides.parse("alarm=off,suggestions=on,private=on,category=work") { $0.lowercased() == "work" ? work.id : nil }
        #expect(o == FocusOverrides(alarm: false, suggestions: true, privateByDefault: true, categoryID: work.id))
        #expect(FocusOverrides.parse("category=Nope,bogus,alarm=maybe") { _ in nil } == .inactive)
    }

    @Test func intentParametersMapToOverrides() {
        #expect(HoraFocusFilter().overrides == .inactive, "defaults change nothing (also what a Focus turning off sends)")
        let f = HoraFocusFilter(alarm: .off, suggestions: .on, privateTimers: true,
                                category: CategoryEntity(id: work.id, name: "Work", symbol: "briefcase.fill"))
        #expect(f.overrides == FocusOverrides(alarm: false, suggestions: true, privateByDefault: true, categoryID: work.id))
        #expect(HoraFocusFilter.summary(f.overrides, categoryName: "Work") == "Alarm off · Suggestions on · Private · Work")
        #expect(HoraFocusFilter.summary(.inactive, categoryName: nil) == "No changes")
    }

    @Test @MainActor func categoryQueryListsCategoriesAndKeepsDeletedOnesResolvable() async throws {
        let model = TestSupport.model()
        let previous = FocusFilterBridge.handler
        FocusFilterBridge.handler = model
        defer { FocusFilterBridge.handler = previous }
        let query = CategoryEntityQuery()
        let all = try await query.suggestedEntities()
        #expect(all.map(\.name) == Category.starters.map(\.name))
        let gone = UUID()
        let found = try await query.entities(for: [work.id, gone])
        #expect(found.map(\.id) == [work.id, gone])
        #expect(found[1].name == "Deleted category")
    }

    // MARK: Through the app model

    @Test @MainActor func overridesPersistThroughTheModelAndApplyOnLaunch() {
        let d = TestSupport.freshDefaults()
        let model = TestSupport.model(defaults: d)
        model.applyFocusFilter(FocusOverrides(alarm: true))
        #expect(model.effectiveAlarmOn)
        let relaunched = TestSupport.model(defaults: d)
        #expect(relaunched.focusOverrides.alarm == true)
        #expect(relaunched.alarms.enabled, "the alarm service starts with the effective setting")
        relaunched.applyFocusFilter(.inactive)
        #expect(!relaunched.effectiveAlarmOn)
        #expect(FocusOverrides.load(d) == .inactive)
    }

    @Test @MainActor func aPinnedDebugFilterIsNotReplaced() {
        let model = TestSupport.model()
        model.focusOverrides = FocusOverrides(suggestions: false)
        model.focusFilterPinned = true
        model.applyFocusFilter(.inactive)
        #expect(model.focusOverrides.suggestions == false)
    }

    @Test @MainActor func newSessionsGetTheFocusDefaultsEverywhere() throws {
        let model = TestSupport.model()
        model.focusOverrides = FocusOverrides(privateByDefault: true, categoryID: work.id)

        model.startJustFive(present: false)
        #expect(model.controller.state?.categoryID == work.id)
        #expect(model.controller.state?.isPrivateSession == true)
        #expect(model.controller.state?.hueIndex == work.hue, "the category sets the colour")
        model.finishActiveSession(present: false)

        // A quick start / card with its own category keeps it.
        model.startQuick(QuickStartEntry(minutes: 25, hueIndex: 3, categoryID: study.id, label: "Read"), present: false)
        #expect(model.controller.state?.categoryID == study.id)
        #expect(model.controller.state?.isPrivateSession == true)
        model.finishActiveSession(present: false)

        // Siri / Shortcuts.
        _ = try model.commandStart(label: "Plan", minutes: 10, quickStart: false)
        #expect(model.controller.state?.categoryID == work.id)
        model.finishActiveSession(present: false)

        // New Timer already showed them: what the user chose stands.
        model.startSession(label: "x", minutes: 5, hueIndex: 0, symbol: "timer", categoryID: nil, isPrivate: false, focusDefaults: false)
        #expect(model.controller.state?.categoryID == nil)
        #expect(model.controller.state?.isPrivateSession == false)
        model.finishActiveSession(present: false)

        // Breaks never.
        model.startBreak()
        #expect(model.controller.state?.categoryID == nil)
        model.finishActiveSession(present: false)

        // The category is deleted: no category, still private.
        let c = try #require(model.category(id: work.id))
        model.deleteCategory(c)
        #expect(model.focusDefaultCategoryID == nil)
        model.startJustFive(present: false)
        #expect(model.controller.state?.categoryID == nil)
        #expect(model.controller.state?.isPrivateSession == true)
    }

    @Test @MainActor func theRunningSessionIsLeftAlone() {
        let model = TestSupport.model()
        model.startSession(label: "Open", minutes: 25, hueIndex: 0, symbol: "timer")
        model.focusOverrides = FocusOverrides(privateByDefault: true, categoryID: work.id)
        #expect(model.controller.state?.isPrivateSession == false)
        #expect(model.controller.state?.categoryID == nil)
    }

    @Test @MainActor func alarmIsReplannedWhenTheFilterChanges() async {
        let fake = FakeAlarmScheduler()
        let d = TestSupport.freshDefaults()
        d.set(false, forKey: AppModel.Keys.alarmOnTimeUp)
        let model = TestSupport.model(defaults: d, alarmScheduler: fake)
        model.startSession(label: "Write", minutes: 25, hueIndex: 0, symbol: "timer")
        await model.alarms.settle()
        #expect(fake.only == nil, "setting off")

        model.applyFocusFilter(FocusOverrides(alarm: true))
        await model.alarms.settle()
        #expect(fake.only?.id == model.controller.state?.id, "the Focus turns it on")
        #expect(model.alarms.covers(model.controller.state!, now: model.controller.timeSource.now()),
                "so the plain notification steps aside")

        model.applyFocusFilter(.inactive)
        await model.alarms.settle()
        #expect(fake.only == nil, "back to the setting when the Focus ends")

        model.alarmOnTimeUp = true
        await model.alarms.settle()
        #expect(fake.only != nil)
        model.applyFocusFilter(FocusOverrides(alarm: false))
        await model.alarms.settle()
        #expect(fake.only == nil, "the Focus turns it off")
        model.alarmOnTimeUp = true // the user's setting doesn't beat the Focus
        await model.alarms.settle()
        #expect(fake.only == nil)
    }

    @Test @MainActor func alarmNeedsPermissionAndNeverAsksFromTheFilter() async {
        let fake = FakeAlarmScheduler(access: .notDetermined)
        let model = TestSupport.model(alarmScheduler: fake)
        model.startSession(label: "Write", minutes: 25, hueIndex: 0, symbol: "timer")
        model.applyFocusFilter(FocusOverrides(alarm: true))
        await model.alarms.settle()
        #expect(fake.only == nil)
        #expect(model.alarms.access == .notDetermined, "nothing was asked for")
    }

    @Test @MainActor func suggestionsAreRemovedAndRestored() throws {
        let clock = ManualTimeSource()
        let cal = Calendar.current
        let today = cal.startOfDay(for: clock.now())
        clock.set(today.addingTimeInterval(12 * 3600))
        let model = TestSupport.model(clock: clock)
        model.suggestTimers = true
        // The same label at 18:30 on this weekday for four weeks.
        let samples = (1...4).map { w -> SessionSample in
            let start = cal.date(byAdding: .day, value: -7 * w, to: today)!.addingTimeInterval(18.5 * 3600)
            return SessionSample(id: UUID(), label: "Chinese study", labelKey: LabelNormalizer.normalize("Chinese study"),
                                 plannedMinutes: 30, focusedMinutes: 28, wallMinutes: 28, start: start,
                                 hour: cal.component(.hour, from: start), weekday: cal.component(.weekday, from: start))
        }
        model.learning.replaceAll(samples)
        model.refreshSuggestions()
        #expect(!model.suggestions.ledger.scheduledIDs.isEmpty)

        model.applyFocusFilter(FocusOverrides(suggestions: false))
        #expect(!model.effectiveSuggestionsOn)
        #expect(model.suggestions.ledger.scheduledIDs.isEmpty, "pending suggestions removed while the Focus is on")

        model.applyFocusFilter(.inactive)
        #expect(!model.suggestions.ledger.scheduledIDs.isEmpty, "and planned again when it ends")
    }
}
