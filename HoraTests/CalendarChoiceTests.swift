import Foundation
import Testing
@testable import Hora

@Suite("Calendar choice")
struct CalendarChoiceTests {
    let work = StoredCalendar(identifier: "work-id", title: "Work", colorHex: "#FF0000")
    let personal = StoredCalendar(identifier: "personal-id", title: "Personal", colorHex: "#00FF00")
    let categoryID = UUID()

    @Test func categoryOverrideThenSettingThenSystemDefault() {
        var prefs = CalendarPreferences(defaultCalendar: personal, perCategory: [categoryID: work])
        let all: (String) -> Bool = { _ in true }
        #expect(prefs.resolve(categoryID: categoryID, isUsable: all) == .init(calendar: work, source: .category, unavailable: nil))
        #expect(prefs.resolve(categoryID: UUID(), isUsable: all) == .init(calendar: personal, source: .setting, unavailable: nil))
        #expect(prefs.resolve(categoryID: nil, isUsable: all).calendar == personal)
        prefs.defaultCalendar = nil
        #expect(prefs.resolve(categoryID: nil, isUsable: all) == .init(calendar: nil, source: .systemDefault, unavailable: nil))
    }

    @Test func missingCalendarsFallBackAndAreReported() {
        let prefs = CalendarPreferences(defaultCalendar: personal, perCategory: [categoryID: work])
        // The category's calendar was deleted: the default setting takes over.
        let r1 = prefs.resolve(categoryID: categoryID) { $0 == "personal-id" }
        #expect(r1.calendar == personal)
        #expect(r1.source == .setting)
        #expect(r1.unavailable == work)
        // Nothing usable (e.g. permission downgraded to write-only): system default, still saved.
        let r2 = prefs.resolve(categoryID: categoryID) { _ in false }
        #expect(r2.calendar == nil)
        #expect(r2.source == .systemDefault)
        #expect(r2.unavailable == work)
        let r3 = CalendarPreferences(defaultCalendar: personal).resolve(categoryID: nil) { _ in false }
        #expect(r3.unavailable == personal)
    }

    @Test func choicesStayLocalAndCategoryDeletionDropsTheOverride() throws {
        let defaults = TestSupport.freshDefaults()
        let a = TestSupport.model(defaults: defaults)
        let workCategory = try #require(a.category(id: Hora.Category.starters[0].id))
        a.calendarPrefs.defaultCalendar = personal
        a.calendarPrefs.perCategory[workCategory.id] = work
        let b = TestSupport.model(defaults: defaults)
        #expect(b.calendarPrefs.defaultCalendar == personal, "persisted as one local value")
        #expect(b.calendarPrefs.perCategory[workCategory.id] == work)
        a.deleteCategory(workCategory)
        #expect(a.calendarPrefs.perCategory[workCategory.id] == nil)
    }

    @Test func saveLogNamesTheCalendarAndStaysBounded() {
        var log = CalendarSaveLog()
        let first = UUID()
        log.record("Work", for: first)
        #expect(log.title(for: first) == "Work")
        for _ in 0..<CalendarSaveLog.limit { log.record("X", for: UUID()) }
        #expect(log.title(for: first) == nil, "oldest dropped")
    }

    @Test func calendarExplainerIsInTheCatalogue() {
        let e = ExplainerCatalogue.explainer(.calendarChoice)
        #expect(e.action == .allowCalendarList)
        #expect(e.body.contains("never your events"))
    }
}
