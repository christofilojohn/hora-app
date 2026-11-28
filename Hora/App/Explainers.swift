import Foundation
import Observation

// One-off explainer cards. Explanations live here instead of in small print across the
// screens: each card shows once, the first time it's relevant, and every card can be
// replayed any time from Settings → Learn.

/// Stable ids. `bit` is the card's position in the persisted seen-set and must never change.
enum ExplainerID: String, CaseIterable, Identifiable, Sendable {
    case privacy
    case dictation
    case subtasks
    case pauseReasons
    case parkingLot
    case overtime
    case summary
    case learning
    case notifications
    case location
    case iCloud
    case liveActivity
    case categories
    case calendarChoice
    case suggestions
    case privateTimers
    case places
    case alarm
    case focusFilter
    case watch
    case timerSync

    var id: String { rawValue }

    var bit: Int {
        switch self {
        case .privacy: 0
        case .dictation: 1
        case .subtasks: 2
        case .pauseReasons: 3
        case .parkingLot: 4
        case .overtime: 5
        case .summary: 6
        case .learning: 7
        case .notifications: 8
        case .location: 9
        case .iCloud: 10
        case .liveActivity: 11
        case .categories: 12
        case .calendarChoice: 13
        case .suggestions: 14
        case .privateTimers: 15
        case .places: 16
        case .alarm: 17
        case .focusFilter: 18
        case .watch: 19
        case .timerSync: 20
        }
    }
}

struct Explainer: Identifiable, Equatable, Sendable {
    enum Group: String, CaseIterable, Sendable {
        case basics = "Basics"
        case focus = "Focus"
        case learningAndPrivacy = "Learning & privacy"
        case extras = "Extras"
    }

    /// What the card's big picture is made of (all from the app's own motifs).
    enum Art: Equatable, Sendable {
        /// The shrinking disc, animating.
        case shrinkingDisc
        /// A dial with a growing overtime ring.
        case overtimeRing
        /// A segmented ring (laps) in the standard medallion: one session split into parts.
        case splitDisc
        /// A large symbol on a tinted disc.
        case symbol(String)
    }

    /// The card's main button. Without an action it just says "Got it".
    enum Action: Equatable, Sendable {
        case allowNotifications
        case enableLocation
        case enableICloud
        case allowCalendarList
        case enableSuggestions
        case enableAlarm

        var title: String {
            switch self {
            case .allowNotifications: "Allow notifications"
            case .enableLocation: "Turn on place learning"
            case .enableICloud: "Turn on iCloud sync"
            case .allowCalendarList: "Show my calendars"
            case .enableSuggestions: "Turn on suggestions"
            case .enableAlarm: "Turn on the alarm"
            }
        }
    }

    /// When a trigger may show the card.
    enum Timing: Equatable, Sendable {
        /// Right away (counts as the one card a running session may show).
        case now
        /// Never during a running session: waits until it's finished.
        case whenIdle
    }

    let id: ExplainerID
    let group: Group
    let hue: Int
    let art: Art
    let title: String
    let body: String
    var action: Action?
    var timing: Timing = .now
}

enum ExplainerCatalogue {
    static let all: [Explainer] = [
        Explainer(id: .privacy, group: .learningAndPrivacy, hue: 6, art: .symbol("lock.shield.fill"),
                  title: "Yours, and only yours",
                  body: "Kept on \(DeviceNoun.this) by default, or in your own private iCloud if you turn on sync. No servers of ours, no accounts, no analytics, no third parties."),
        Explainer(id: .dictation, group: .basics, hue: 4, art: .symbol("mic.fill"),
                  title: "Say it instead",
                  body: "Hold the mic and speak. It's turned into text right here on your \(DeviceNoun.name)."),
        Explainer(id: .subtasks, group: .focus, hue: 2, art: .splitDisc,
                  title: "Split into parts",
                  body: "Each split starts the next part, like a stopwatch lap. Pauses never count towards a part."),
        Explainer(id: .pauseReasons, group: .focus, hue: 5, art: .symbol("cup.and.saucer.fill"),
                  title: "Pausing is fine",
                  body: "Tap why you paused if you like. It's optional, and only ever shows you your own pattern."),
        Explainer(id: .parkingLot, group: .focus, hue: 9, art: .symbol("tray.and.arrow.down.fill"),
                  title: "Park the thought",
                  body: "Get it out of your head and back to work. Parked thoughts wait for you on the summary."),
        Explainer(id: .overtime, group: .focus, hue: 0, art: .overtimeRing,
                  title: "Running over is fine",
                  body: "At zero the timer keeps counting, so you can finish your thought and your log stays honest.",
                  timing: .whenIdle),
        Explainer(id: .summary, group: .basics, hue: 8, art: .symbol("calendar.badge.plus"),
                  title: "Your session, saved",
                  body: "Every session lands in your history. Add it to your calendar if you like; you pick which one."),
        Explainer(id: .learning, group: .learningAndPrivacy, hue: 9, art: .symbol("lightbulb.max.fill"),
                  title: "It learns your real durations",
                  body: "After a few similar sessions Hora suggests how long things really take you. Worked out on \(DeviceNoun.this)."),
        Explainer(id: .notifications, group: .extras, hue: 0, art: .symbol("bell.badge.fill"),
                  title: "A heads-up at zero",
                  body: "One notification when a countdown ends, even if Hora is closed.",
                  action: .allowNotifications),
        Explainer(id: .alarm, group: .extras, hue: 0, art: .symbol("alarm.waves.left.and.right.fill"),
                  title: "An alarm at zero",
                  body: "When a countdown ends, Hora rings like a Clock alarm, even on silent. Stop silences it and the timer keeps counting; Finish ends the session. Each timer can have its own.",
                  action: .enableAlarm),
        Explainer(id: .focusFilter, group: .extras, hue: 4, art: .symbol("moon.fill"),
                  title: "Different rules per Focus",
                  body: "In iOS Settings → Focus, pick a Focus, then Add Filter → Hora. While it's on, Hora can switch the alarm and suggestions, and start new timers private or in a category."),
        Explainer(id: .watch, group: .extras, hue: 5, art: .symbol("applewatch"),
                  title: "On your wrist",
                  body: "The running timer is on your wrist: pause, split, finish or start one. Your iPhone keeps the session. A timer that rings also rings on your watch once you've opened Hora there."),
        Explainer(id: .location, group: .learningAndPrivacy, hue: 7, art: .symbol("mappin.and.ellipse"),
                  title: "Learn where you focus best",
                  body: "One reading, to about 100 m, as a session starts or when you add a place, never tracking. Kept on \(DeviceNoun.this), or in your private iCloud with sync on. Delete it any time.",
                  action: .enableLocation),
        Explainer(id: .places, group: .learningAndPrivacy, hue: 3, art: .symbol("house.fill"),
                  title: "Name your places",
                  body: "Add where you are, like Home or Library. Sessions you start there are filed under that name. One reading each time, kept with your other Hora data."),
        Explainer(id: .iCloud, group: .learningAndPrivacy, hue: 4, art: .symbol("icloud.fill"),
                  title: "Sync with your iCloud",
                  body: "Timers, history, places and the running timer go to your own private iCloud, visible only to you.",
                  action: .enableICloud),
        Explainer(id: .timerSync, group: .extras, hue: 4, art: .symbol("arrow.triangle.2.circlepath"),
                  title: "One timer, every device",
                  body: "With iCloud sync on, the running timer shows on your other devices. One of them shows the Live Activity and rings; tap Continue here to move that. iCloud can take a moment."),
        Explainer(id: .liveActivity, group: .extras, hue: 3, art: .shrinkingDisc,
                  title: "On your Lock Screen too",
                  body: "The running timer shows on the Lock Screen and in the Dynamic Island. Add the Hora widget for a one-tap start."),
        Explainer(id: .calendarChoice, group: .extras, hue: 1, art: .symbol("calendar"),
                  title: "Pick a calendar",
                  body: "To list your calendars, Hora needs to see their names. It reads names only, never your events.",
                  action: .allowCalendarList),
        Explainer(id: .categories, group: .basics, hue: 1, art: .symbol("paintpalette.fill"),
                  title: "Colours mean something",
                  body: "Name what each colour is for, like Work or Free time. Insights then show where your time goes."),
        Explainer(id: .privateTimers, group: .learningAndPrivacy, hue: 2, art: .symbol("lock.fill"),
                  title: "Private timers",
                  body: "The name stays inside Hora. Lock Screen, widgets, notifications, Siri and your calendar just say “Focus session”."),
        Explainer(id: .suggestions, group: .extras, hue: 5, art: .symbol("bell.and.waveform.fill"),
                  title: "Your usual, on time",
                  body: "When you start the same thing at the same time most weeks, Hora can nudge you a few minutes before. At most two a day.",
                  action: .enableSuggestions),
    ]

    static func explainer(_ id: ExplainerID) -> Explainer {
        all.first { $0.id == id }!
    }

    static func group(_ group: Explainer.Group) -> [Explainer] {
        all.filter { $0.group == group }
    }
}

/// Which explainers have been shown, as one bitmask (one stored value for all of them).
struct ExplainerSeenSet: Equatable, Sendable {
    private(set) var rawValue: Int

    init(rawValue: Int = 0) { self.rawValue = rawValue }

    func contains(_ id: ExplainerID) -> Bool { rawValue & (1 << id.bit) != 0 }
    mutating func insert(_ id: ExplainerID) { rawValue |= 1 << id.bit }
}

/// Decides which explainer (if any) is on screen. At most one at a time, never stacked:
/// - each card shows once, the first time it's triggered, then never again by itself;
/// - a running session gets at most one card; later triggers in the same session are
///   dropped (still unseen, so they show the next time they're relevant);
/// - `.whenIdle` cards (overtime) wait until the session is over;
/// - cards triggered while another is showing wait their turn;
/// - replays (from Learn) ignore all of that.
@Observable
final class ExplainerCenter {
    struct Presentation: Identifiable, Equatable {
        let explainer: Explainer
        let isReplay: Bool
        var id: ExplainerID { explainer.id }
    }

    private(set) var current: Presentation?
    private(set) var seen: ExplainerSeenSet
    /// Set by `-skipIntro` (automation): triggers do nothing; replays still work.
    var suppressed = false

    @ObservationIgnored private var waiting: [ExplainerID] = []
    @ObservationIgnored private var deferred: [ExplainerID] = []
    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var shownThisSession = 0
    @ObservationIgnored private let defaults: UserDefaults

    static let storageKey = "seenExplainers"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        seen = ExplainerSeenSet(rawValue: defaults.integer(forKey: Self.storageKey))
    }

    /// Something relevant happened for the first time (maybe).
    func trigger(_ id: ExplainerID) {
        guard !suppressed, !seen.contains(id) else { return }
        guard current?.id != id, !waiting.contains(id), !deferred.contains(id) else { return }
        let explainer = ExplainerCatalogue.explainer(id)
        if sessionActive {
            if explainer.timing == .whenIdle {
                deferred.append(id)
                return
            }
            guard shownThisSession == 0, current == nil else { return }
        }
        if current != nil {
            waiting.append(id)
            return
        }
        present(explainer, replay: false)
    }

    /// Opens a card on purpose (Learn, or a toggle that needs its pre-permission card).
    func replay(_ id: ExplainerID) {
        current = Presentation(explainer: ExplainerCatalogue.explainer(id), isReplay: true)
    }

    func dismiss() {
        current = nil
        showNext()
    }

    func sessionStarted() {
        sessionActive = true
        shownThisSession = 0
    }

    func sessionEnded() {
        sessionActive = false
        shownThisSession = 0
        waiting.append(contentsOf: deferred.filter { !waiting.contains($0) })
        deferred.removeAll()
        if current == nil { showNext() }
    }

    /// Counts a card as seen without showing it (its question was answered elsewhere, e.g.
    /// the alarm page of the introduction).
    func markSeen(_ id: ExplainerID) {
        guard !seen.contains(id) else { return }
        seen.insert(id)
        defaults.set(seen.rawValue, forKey: Self.storageKey)
    }

    func resetSeen() {
        seen = ExplainerSeenSet()
        defaults.set(0, forKey: Self.storageKey)
    }

    private func present(_ explainer: Explainer, replay: Bool) {
        current = Presentation(explainer: explainer, isReplay: replay)
        seen.insert(explainer.id)
        defaults.set(seen.rawValue, forKey: Self.storageKey)
        if sessionActive { shownThisSession += 1 }
    }

    private func showNext() {
        while let next = waiting.first {
            waiting.removeFirst()
            guard !seen.contains(next) else { continue }
            let explainer = ExplainerCatalogue.explainer(next)
            if sessionActive && (explainer.timing == .whenIdle || shownThisSession > 0) {
                if explainer.timing == .whenIdle { deferred.append(next) }
                continue
            }
            present(explainer, replay: false)
            return
        }
    }
}
