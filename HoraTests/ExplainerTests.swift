import Foundation
import Testing
@testable import Hora

@Suite("One-off explainers")
struct ExplainerTests {
    private func center() -> (ExplainerCenter, UserDefaults) {
        let d = TestSupport.freshDefaults()
        return (ExplainerCenter(defaults: d), d)
    }

    @Test func catalogueIsCompleteAndBitsAreUnique() {
        #expect(Set(ExplainerCatalogue.all.map(\.id)) == Set(ExplainerID.allCases))
        #expect(Set(ExplainerID.allCases.map(\.bit)).count == ExplainerID.allCases.count)
        #expect(ExplainerCatalogue.all.allSatisfy { !$0.title.isEmpty && $0.body.count <= 200 })
    }

    @Test func showsOnceAndPersistsInOneValue() {
        let (c, d) = center()
        c.trigger(.subtasks)
        #expect(c.current?.id == .subtasks)
        c.dismiss()
        c.trigger(.subtasks)
        #expect(c.current == nil, "never again by itself")
        #expect(d.integer(forKey: ExplainerCenter.storageKey) == 1 << ExplainerID.subtasks.bit)
        let reloaded = ExplainerCenter(defaults: d)
        #expect(reloaded.seen.contains(.subtasks))
        #expect(!reloaded.seen.contains(.dictation))
    }

    @Test func neverStacksAndQueuesOneAtATime() {
        let (c, _) = center()
        c.trigger(.summary)
        c.trigger(.liveActivity)
        c.trigger(.liveActivity)
        #expect(c.current?.id == .summary)
        c.dismiss()
        #expect(c.current?.id == .liveActivity)
        c.dismiss()
        #expect(c.current == nil)
    }

    @Test func aRunningSessionGetsAtMostOneCardAndOvertimeWaits() {
        let (c, _) = center()
        c.sessionStarted()
        c.trigger(.overtime)
        #expect(c.current == nil, "overtime never interrupts focus")
        c.trigger(.pauseReasons)
        #expect(c.current?.id == .pauseReasons)
        c.dismiss()
        c.trigger(.subtasks)
        #expect(c.current == nil, "second card in the same session is dropped")
        #expect(!c.seen.contains(.subtasks), "…and stays unseen for next time")
        c.sessionEnded()
        #expect(c.current?.id == .overtime, "overtime shows once the session is over")
        c.dismiss()
        c.sessionStarted()
        c.trigger(.subtasks)
        #expect(c.current?.id == .subtasks)
    }

    @Test func suppressionStopsTriggersButNotReplays() {
        let (c, _) = center()
        c.suppressed = true
        c.trigger(.dictation)
        #expect(c.current == nil)
        c.replay(.privacy)
        #expect(c.current?.id == .privacy)
        #expect(c.current?.isReplay == true)
        #expect(!c.seen.contains(.privacy))
        c.dismiss()
        c.resetSeen()
        #expect(c.seen == ExplainerSeenSet())
    }

    @Test func skipIntroSuppressesExplainersInTheApp() {
        let model = TestSupport.model()
        #expect(model.explainers.suppressed)
        model.startSession(label: "x", minutes: 5, hueIndex: 0, symbol: "timer")
        model.controller.split()
        #expect(model.explainers.current == nil)
    }
}
