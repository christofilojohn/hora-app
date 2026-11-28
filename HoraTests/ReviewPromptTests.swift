import Foundation
import Testing
@testable import Hora

@Suite("Review prompt")
@MainActor
struct ReviewPromptTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func asksAfterTheThirdRealSessionOncePerVersion() {
        var p = ReviewPrompt()
        p.sessionFinished(focused: 600, isBreak: false)
        p.sessionFinished(focused: 600, isBreak: true)   // a break
        p.sessionFinished(focused: 10, isBreak: false)   // started by mistake
        p.sessionFinished(focused: 600, isBreak: false)
        #expect(!p.shouldAsk(version: "1.2", now: t0))
        p.sessionFinished(focused: 600, isBreak: false)
        #expect(p.shouldAsk(version: "1.2", now: t0))

        p.markAsked(version: "1.2", now: t0)
        #expect(!p.shouldAsk(version: "1.2", now: t0.addingTimeInterval(400 * 86400)))
        // A new version, but too soon after the last ask.
        #expect(!p.shouldAsk(version: "1.3", now: t0.addingTimeInterval(30 * 86400)))
        #expect(p.shouldAsk(version: "1.3", now: t0.addingTimeInterval(121 * 86400)))
    }

    @Test func modelAsksOnceAndRemembersAcrossLaunches() {
        let clock = ManualTimeSource()
        let defaults = TestSupport.freshDefaults()
        let model = TestSupport.model(clock: clock, defaults: defaults)
        model.reviewPromptSuppressed = false
        model.appVersion = "1.2"
        for i in 0..<3 {
            #expect(!model.takeReviewRequest())
            model.startSession(label: "Work \(i)", minutes: 25, hueIndex: 0, symbol: "timer")
            clock.advance(300)
            #expect(!model.takeReviewRequest()) // never while a timer runs
            model.finishActiveSession(present: false)
        }
        #expect(model.takeReviewRequest())
        #expect(!model.takeReviewRequest())

        let relaunched = TestSupport.model(clock: clock, defaults: defaults)
        relaunched.reviewPromptSuppressed = false
        relaunched.appVersion = "1.2"
        #expect(!relaunched.takeReviewRequest())
    }
}
