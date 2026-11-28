# Hora

*Honest timers* (App Store subtitle).

An ADHD-friendly focus timer for iPhone and iPad. Colourful timer cards like the Clock app's Timers
screen, a big shrinking disc that makes time visible, stopwatch-style splits for subtasks,
honest overtime instead of a hard stop, pause tracking with optional reasons, a parking lot
for stray thoughts, calendar logging, and insights learned on the device from your own history.

![Timers](docs/screenshots/16-active-card-running.png) ![Focus](docs/screenshots/39-focus-category.png) ![Lock Screen](docs/screenshots/19-live-activity-lock-running.png) ![Insights](docs/screenshots/36-insights-by-category.png)

## Features

- **Timers screen**: the running session is pinned at the top as a full-width card (shrinking
  disc, live time, Running/Paused/Overtime pill, pause/resume and finish buttons; dial, time
  and buttons scale up on wide panes) in a safe-area *bar*, so the system's soft scroll-edge
  effect runs under the title and the card as one surface. Idle, the title is large and
  collapses as you scroll; with a session pinned it is inline (the card is the hero). The
  card grows into Focus with a zoom transition (plain cover with Reduce Motion). A
  customisable Quick start row (add, remove, reorder, edit; up to 8; reset to defaults);
  timer cards; recent sessions; an optional soft daily target ring (2 h to 8 h).
- **Recents**: long-press a row for **Remove from Recents** (hides that label from the list;
  every session stays in the log, Insights and learning; a new session with that label shows
  again) or **Delete Session…** (confirmed; removes it from the log, and learning, insights,
  today's total and widgets update incrementally; a calendar event already written stays).
- **Private timers**: a Private toggle on New/Edit Timer and a lock button in Focus. The name
  stays in the app (log, Insights, learning, a small lock glyph next to it) but every public
  surface gets neutral copy: Live Activity/Dynamic Island, widgets and controls ("Focus
  session", a lock symbol, subtasks as "Part N"), notifications, Siri/Shortcuts replies,
  routine suggestions ("Your usual timer?") and the calendar (title "Focus session"; notes
  keep times and pauses but list subtasks as "Part 1…" and omit parking-lot thoughts).
- **Routine suggestions** (off by default, Settings → Sessions): when you start the same label
  on the same weekday around the same time (3+ days in the last 8 weeks, within ±45 min,
  seen in the last 3 weeks), a local notification a few minutes before: "Set a timer for
  “Chinese study”?" with Start (its usual length) / Not today. At most 2 a day, none while a
  session runs or for a label already done today, and a pattern rests 4 weeks after 3
  "Not today"s in a row.
- **Alarm when time's up** (off by default, Settings → Sessions; iOS 26 AlarmKit): turning it
  on shows a one-off card, then asks for alarm permission. A countdown then gets one system
  alarm at its planned end (rings like a Clock alarm, through silent mode and Focus), titled
  with the timer's name ("Focus session" for a private timer, "Break's up" for a break,
  "Five minutes done" for Just 5). **Stop** silences it and the session runs on into
  overtime (the alarm never ends a session); **Finish** ends it (the same `FinishIntent` as
  the Live Activity's button). Tinted with the session's colour. While an alarm covers a
  session's end the plain "Time's up" notification isn't scheduled; with the setting off,
  not allowed (Settings says so, with Open Settings) or unsupported (the toggle is hidden;
  e.g. an iPhone app on a Mac) the notification works as before. The end-of-countdown
  notification is **Time Sensitive** either way.
  **Per timer (1.1)**: New/Edit Timer has *Alarm: Default / On / Off* (stored on the card,
  carried into the session; one-off timers too), and Focus has a bell next to the lock that
  turns it on or off for the running session (bell / bell.slash shows whether it will ring;
  hidden for count-ups and once in overtime). **Precedence** (`AlarmPolicy.rings`, one pure
  function): a session's or its card's explicit On/Off wins over the Focus filter, which wins
  over the setting; Default defers. Quick starts, Just 5, Recents, Siri/Shortcuts and widgets
  start with Default; a routine suggestion follows the card with the same name, if any.
  Choosing On before Hora was ever allowed to set alarms shows the alarm card first and asks
  from its button (never from the background); denied keeps the choice and says "Alarms are
  off for Hora". When a session won't ring, the Time Sensitive notification fires as before.
  The introduction asks once ("Ring like an alarm?", hidden without AlarmKit); people who
  saw the 1.0 introduction get the alarm card once instead (only if the alarm is off and
  they never saw that card).
- **Starting a timer while one runs (1.1)**: every in-app start (cards, quick starts,
  Recents, New Timer) asks one compact question anchored to what was tapped (a popover on
  iPad), titled with the running timer's name and focused time: **Finish and start**
  (default; saved exactly as Finish would, calendar auto-save and learning included, no
  summary, and the new timer's Focus opens at once), **Discard and start** (destructive;
  only while the running one has under a minute of focus: past that one tap would throw
  away real work, and a finished session can still be deleted from Recents) and Cancel.
  Same timer again (same name and length): "Finish and restart" / "Discard and restart". A
  break: "End break and start". A session under 5 seconds old with nothing written into it
  is replaced silently (a mis-tap). Siri, Shortcuts, widgets, controls and a suggestion's
  Start can't ask: they finish the running session and say so ("Finished “Write thesis”,
  started “Reading”.", public names only). Rules: `StartReplacement` (pure, unit-tested);
  one path: `AppModel.start(_:replacing:)`.
- **Focus filter** (iOS Settings → Focus → a Focus → Focus Filters → Add Filter →
  Hora): while that Focus is on, **Alarm at zero** On/Off and **Routine suggestions** On/Off
  override the settings ("As in Hora" leaves them alone; a timer's own alarm On/Off still
  wins), **Private timers** makes new
  sessions private, and **Default category** files new sessions under one of your categories.
  Defaults apply to every new start (New Timer preselects them with a small moon, cards and
  quick starts without a category of their own, Just 5, Siri/Shortcuts, routine
  suggestions); breaks and the session already running are left alone. With suggestions
  off, pending suggestion notifications are removed and planned again when the Focus ends.
  An alarm turned on by a Focus still needs AlarmKit permission, never asked for from the
  background (Settings offers Allow). Settings shows an overridden row with a moon and "Set
  by Focus" (toggle locked) and a "New timers" row for the defaults. A deleted category is
  ignored (the rest of the filter still applies).
 with Weekday (average per weekday, empty days included) /
  Time (by hour plus morning/afternoon/evening/night with averages) / Category / Weeks (last
  12 weeks, this week vs. last week by the same point) cuts; and a **Month view** (toolbar
  calendar button or the row above "All sessions"): a month grid with focus intensity and
  up to three category dots per day, month paging (buttons or swipe), tap a day for its
  sessions, tap one for its summary. Side by side on wide panes.
- **Focus view**: shrinking disc, overtime ring, splits, pause reasons, parking lot, dictation
  (on-device), category switcher. On a full-screen iPad the parking lot is inline (no
  top-bar button then); Focus never lets the keyboard resize it, and only while that field
  is typed in does its pane make room for the docked software keyboard and scroll the field
  above it.
- **Places** (Settings → Location → Places, optional): "Add this place" takes one location
  reading now (asking for When In Use at that moment if it hasn't been asked) and saves it
  under a name like Home or Library; works before any session. If you're already within a
  place it says "You're at Library" with Rename instead of adding a duplicate. With place
  learning on, each session takes one reading as it starts and is filed under the place
  within 150 m (a named place wins over an unnamed one, then the nearest); readings less
  certain than 200 m are ignored, and naming a place folds unnamed places at the same spot
  (and their sessions) into it. Rows show the name, session count and a "Here" mark; tap
  to rename, swipe to delete (sessions stay, without a place). Precise Location is needed
  (with it off the screen says so, with an Open Settings button), as when location is
  denied. Named places appear under their name in Focus and Insights → By place (unnamed
  ones share one bar).
- **Categories**: name what each colour means (starters: Work, Study, Personal, Free time; all
  editable). Sessions, cards and quick starts carry a category; Insights break time down by
  category and filter by it; calendar auto-save can be switched off per category; the
  learner uses the category as a feature.
- **Live Activity + Dynamic Island**: Lock Screen/banner, compact, minimal and expanded
  presentations in the session's colour and symbol, with Pause/Resume, Split (never on a
  break) and Finish buttons. Time advances without pushes.
- **Widgets** (Home Screen small/medium, Lock Screen circular/rectangular/inline): today's
  focus, target ring, streak, Just 5 / Quick start buttons, the running session. **Controls**:
  "Just 5 minutes" and a configurable "Quick start".
- **Apple Watch (1.1)**: a companion app (needs Hora on the iPhone, which stays the single
  source of truth). Running: the shrinking disc, the time (date-based, so it keeps moving in
  the background and Always On), the public label, Running/Paused/Overtime "+3:05", and
  Pause/Resume, Split, Finish. Idle: your cards, quick starts and Just 5; tap to start (while
  a timer runs, one confirm: "Finish <name> and start?"). Out of reach, commands queue and
  the screen says "Waiting for iPhone". Complications and Smart Stack (circular ring,
  rectangular, inline, corner). A haptic at zero while Hora is open on the wrist; otherwise
  the iPhone's notification reaches the watch as iOS forwards notifications.
- **Shortcuts / Siri**: Start Focus Timer (label, minutes), Just 5 Minutes, Start Quick Start,
  Pause or Resume, Start Next Subtask, Finish Timer, Park a Thought.
- **Breaks**: after a session, "Take a 5-minute break?" starts a break timer that is logged
  separately and never counted as focus or learned from.
- **iCloud sync** (optional, off by default): presets, history, places and categories in the
  user's private CloudKit database.
- **Splash, introduction and explainers**: the launch screen hands over to an animated splash
  of the shrinking-disc motif; a 5-page skippable introduction; one-off explainer cards the
  first time something is relevant (listed below), all re-openable from Settings → Learn.
  Regular screens carry no explanatory small print.

## App icon

`python3 tools/make_icon.py [--install A]` renders three candidates and a contact sheet
(1024/180/60 px on light and dark) to `docs/icon-candidates/`, and installs the chosen one as
`AppIcon` plus the `LaunchMark` images. The installed icon is **A, "Past the mark"**: the
dial with the last sliver of its wedge, and the overtime arc that keeps going around it from
12 o'clock. `BrandMark` (splash, intro, Learn) draws the same geometry in
SwiftUI (on an indigo badge outside the splash); on launch the wedge runs out and the arc
runs on.

## Build

Requires Xcode 26+ (built with Xcode 27.2) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
`project.yml` is the source of truth; regenerate the project after adding or removing files.

```sh
xcodegen generate
xcodebuild -project Hora.xcodeproj -scheme Hora \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
xcodebuild -project Hora.xcodeproj -scheme Hora \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```

iOS 26.0+, iPhone and iPad, Swift 6 language mode (main-actor default isolation), SwiftUI + SwiftData,
ActivityKit/WidgetKit/App Intents, no third-party dependencies. Targets: `Hora` (app),
`HoraWidgets` (widget extension: Live Activity, widgets, controls), `HoraWatch` (watchOS 26+
app, embedded in `Hora.app/Watch`), `HoraWatchWidgets` (its complications), `HoraTests`,
`HoraUITests`.

### Apple Watch app

```sh
# Pair a watch simulator with the iPhone simulator once (a watch pairs with one phone):
xcrun simctl list pairs
xcrun simctl unpair <pair id>            # if the watch is paired with another phone
xcrun simctl pair <watch udid> <phone udid>
# Build the iOS app (it builds and embeds the watch app), install both, launch both:
xcodebuild -project Hora.xcodeproj -scheme Hora -destination 'platform=iOS Simulator,id=<phone>' -derivedDataPath build/dd build
xcrun simctl boot <watch>
xcrun simctl install <phone> build/dd/Build/Products/Debug-iphonesimulator/Hora.app
xcrun simctl install <watch> build/dd/Build/Products/Debug-iphonesimulator/Hora.app/Watch/HoraWatch.app
xcrun simctl launch <phone> eu.aquark.hora -skipIntro -demoSession -hideFocus
xcrun simctl launch <watch> eu.aquark.hora.watchkitapp
```

(The simulator doesn't install the embedded watch app by itself; install it as above. In
Xcode, run the `HoraWatch` scheme on the watch simulator.) Watch launch arguments (Debug):
`-demoRunning`, `-demoPaused`, `-demoOvertime`, `-demoNearZero`, `-demoIdle`, `-demoWaiting`
("Waiting for iPhone"), `-demoConfirm` (the replace confirm), `-demoPrivate` (with a demo
session); a demo never connects to the phone. `-autoCommand pause|resume|split|finish|justFive`
drives the real link once the phone's state has arrived (used to check the pairing end to
end without touching the screen). Screenshots: `docs/screenshots/b11-watch-*.png`; App Store
sizes in `docs/appstore/watch/`.

The start list ends with **Custom** (pick a length with the Digital Crown: every minute to an
hour, then every five minutes to three hours; the command carries the minutes as
`startMinutes` with kind `custom`). The watch app also has its own Shortcuts actions
(`HoraWatch/WatchIntents.swift`): **Start or Finish Timer** (one button for both, made for the
Apple Watch Ultra's Action button: Settings → Action Button → Shortcut), Start Timer, Finish
Timer and Pause or Resume. They send the same commands as the buttons on screen. Debug:
`-runShortcut toggle|start|finish|pause [minutes]` runs one over the real link, `-autoCommand
start:<title>` / `startCancel:<title>` taps a row of the start list, `-demoIdle -demoCustom`
shows the Custom screen.

Simulator builds need no signing (`DEVELOPMENT_TEAM` is empty). Unsigned simulator builds
have no App Group or iCloud entitlement: the app then keeps the shared files in a folder of
the simulated device (simulator only) and reports iCloud as unavailable.

### Launch arguments (automation and screenshots)

All builds: `-skipIntro` (never show the introduction or any one-off explainer),
`-showIntro` (force the introduction).

Debug builds (see `DebugLaunch` in `Hora/App/HoraApp.swift`): `-resetData`,
`-seedSampleData` (with categories), `-demoSession`, `-demoOvertime`, `-demoNearZero`
(30 s before zero), `-demoPaused`, `-tab insights|settings`, `-hideFocus`,
`-newTimer "<label>"`, `-latestSummary`, `-insightsScroll [-insightsBottom]`,
`-insightsCategory <Work|Study|Personal|Free time>`, `-windowSize <w>x<h>` (lay the app out
as if its window were that size, scaled to fit: e.g. `1376x1032` for a 13" iPad in
landscape, `500x1376` for a narrow window; full-screen covers included, system sheets
and explainer cards not), `-introPage <0-5>` (4 is the alarm page), `-dailyTarget <min>`,
`-syncOn` (launch as if sync had been switched on), `-resetExplainers`,
`-showExplainer <id>`, `-openLearn`, `-openCategories`, `-openPlaces`, `-editQuickStart`,
`-suggestionsOn`, `-sessionAlarm on|off` (the demo session's own alarm), `-editTimer "<label>"`
(open Edit Timer for that card), `-focusFilter <spec>` (as if a
Focus with the Hora filter were on, e.g. `alarm=off,suggestions=off,private=on,category=Work`;
any subset; it stays put, the system's real filter doesn't replace it), `-privateDemo` (with `-demoSession`: make it
private), `-timersScroll` (scroll Timers part-way under the pinned card), `-insightsBreakdown
<weekday|time|category|trend>`, `-alarmOn` (turn on "Alarm when time's up"; asks for alarm
permission if it hasn't been asked; with `-demoNearZero` the alarm rings 30 s after launch), `-monthLog`, `-monthDay <n>`, `-locationLearningOn`,
`-simulateLocation <lat>,<lon>` (a scripted location instead of Core Location, so no system
prompt: allowed, Precise on, 20 m accuracy; e.g. `52.518,13.393` is the sample data's
"Library") or `-simulateLocation notDetermined|denied|restricted|approximate|unavailable|imprecise`
(the Places states; `notDetermined` grants when asked). `-dailyTarget <min>` is
normalised to off or 2–8 h like the setting. Without `-simulateLocation` the real Core
Location path runs; on the simulator set a location with `xcrun simctl location <udid> set
<lat>,<lon>` and grant it with `xcrun simctl privacy <udid> grant location <bundle id>`.

Explainer ids: `privacy`, `dictation`, `subtasks`, `pauseReasons`, `parkingLot`, `overtime`,
`summary`, `learning`, `notifications`, `location`, `iCloud`, `liveActivity`, `categories`,
`calendarChoice`, `suggestions`, `privateTimers`, `places`, `alarm`, `focusFilter`, `watch`
(Learn only, iPhone only). Calendar automation (debug): `-autoSave`, `-calendarDefault <title>`,
`-finishNow`, and `CalendarProbe` (`-calendarProbe`, `-calendarProbeCreate <title>`,
`-calendarProbeDelete <title>`, `-calendarProbeEvents`, `-calendarChooserProbe`).
The `CalendarChoiceUITests` test needs Hora to have full calendar access and a calendar
titled "Work log" on the simulator (create it with `-calendarProbeCreate "Work log"`);
it skips otherwise.

## Architecture

```
Hora/
  App/        HoraApp (entry, store opening, crash-loop guard, debug args), AppModel
              (coordinator, App Intent handler), Explainers (catalogue, seen-set, presenter),
              SyncStatus, HoraShortcuts, SampleData (DEBUG)
  Engine/     SessionState – pure, Codable session value + all time maths (date-based)
              SessionController – one active session, TimeSource, async file persistence, observers
              FocusActivityState – the small self-advancing state for Live Activity/widgets
  Models/     Schema (V1 as shipped, V2 current, migration plan), Models (record helpers,
              fetch descriptors, starters), StoreMaintenance (backfill, dedupe), HoraStore
              (open local/CloudKit with fallbacks), Entitlements (runtime entitlement check)
  Learning/   LearningCore – pure: similarity, kNN duration model, suggestions, place clustering
              InsightsAggregate – pure single-pass insights and breakdowns
              MonthLog – pure month grid; Routines – pure routine detection + suggestion planner
  Shared/     compiled into app and widget extension: App Group paths, widget snapshot,
              ActivityAttributes, App Intents, quick-start list, session commands
  Services/   Speech, Calendar, Location, Notifications, LearningService, LiveActivityService,
              SyncMonitor, SessionReport, SuggestionService
  Views/      Timers, Focus, Summary, Insights, Settings, Intro, Explainers, Components
  WatchShared/ compiled into the iOS app and both watch targets (pure Foundation): the wire
              format (WatchWire), the watch's face mapping, outbox and context merge (WatchFace)
HoraWidgets/  Live Activity + Dynamic Island, Today widget, controls
HoraWatch/    the watch app: WatchStore, WatchConnectivity client, screens, debug launch
HoraWatchWidgets/  watch complications / Smart Stack
HoraWatchShared/   watch-only: the last context on disk, the dial, the mark, the face schedule
Config/       Info.plist additions and entitlements for every target
```

**Data model.** SwiftData, versioned (`HoraSchemaV1` = 1.0 exactly, `HoraSchemaV2` and
`HoraSchemaV3` frozen, `HoraSchemaV4` = current (1.1), `HoraMigrationPlan`). V4 adds
`TimerPreset.alarmMode` (Int, default 0 = Default, 1 On, 2 Off; read through
`alarmChoice`); nothing else changes. V2 → V3 is now a plain lightweight stage and the
duplicate merge runs after V3 → V4 with the current types (frozen schemas never run current
code); tested from a V3 store written by V3's own types, with and without duplicates. The
active-session JSON gains an optional `alarm` (older JSON decodes); session records get no
new column. V3 adds `isPrivate` (cards and sessions) and
`hiddenFromRecents` (sessions), both defaulted, plus an index on (isBreak, hiddenFromRecents,
finishedAt) for the Recents query; V2 → V3 is a custom stage with no `willMigrate` (the new
columns come through the lightweight part) whose `didMigrate` merges duplicates with the
current types. Frozen schemas never call code written for current types: V2's initialiser and
the V1 → V2 backfill use `HoraSchemaV2`'s own classes. Tested from a real 1.0 store (through
V2 to V3) and from a V2 store written by the V2 types. The active-session JSON and stored
timelines gain an optional `isPrivate` (older JSON decodes). V2 is CloudKit-compatible: every property optional or
defaulted, no unique constraints, no relationships. `FocusSessionRecord` stores every
derived value a list, chart, insight or the learner needs (focused/paused/wall/overtime
seconds, start hour, weekday, normalised label key, pause counts by reason, subtask/note
counts, break flag, category id + copy of its name/hue); the full timeline stays as one
compact JSON payload (`stateData`), read only when a single session is opened or exported.
`#Index` on id, startedAt, finishedAt, labelKey, placeID, categoryID and (isBreak, startedAt).
Rows have a logical `id` (deterministic for built-in cards, categories and quick starts)
plus a random `instanceID`; duplicates created by sync are merged with a deterministic
winner (earliest `createdAt`, then smallest `instanceID`) so devices agree.

**Migration from 1.0.** Lightweight part adds the columns and drops the unique constraints;
the custom stage creates the starter categories, files sessions and cards whose colour
matches a starter under it, fills the new derived columns from each stored timeline (the
1.0 scalar columns are kept exactly), assigns `instanceID`s and dedupes. Tested against a
real store written by 1.0 (`HoraTests/Fixtures/v1-default.store`).

**Efficiency.** Learning and insights work on `SessionSample`s built from stored scalars,
loaded once at launch on a background `ModelContext` and then updated incrementally
(archive/delete/edit); a full rebuild only follows sync imports. kNN similarity is computed
once per distinct label per query; predictions and insights are cached until the history
changes (insights also per category filter and per day). Predictions/suggestions use the
most recent 3,000 sessions. Recents and History use fetch limits. The active-session JSON
is written off the main thread, only when the state changes, and flushed before
backgrounding and after every App Intent. Ticks don't invalidate screens: only
`TimelineView`s showing time re-render.

**Live Activity.** `FocusActivityState` describes the clock by an anchor date, so the system
advances it: `Text(timerInterval:)` and `ProgressView(timerInterval:)`. Measured on the iOS
26.5 simulator: on the locked Lock Screen `Text(date, style: .timer)` renders coarsely
("<1 minute"), so it isn't used. `Text(timerInterval:)` stops at 0:00; the activity's stale
date is the zero crossing and the app sends the overtime state as soon as it runs (in the
foreground it does so at zero). Updates are sent only when what's shown changes.

**Alarm (AlarmKit).** `AlarmPlanner` (pure, unit-tested) turns session + setting +
permission into the one alarm wanted, or none: only while a countdown runs towards zero
(paused, open-ended, overtime and finished sessions get none). `AlarmService` is a session
observer like the notification and Live Activity services and applies changes one at a time
through `AlarmScheduling` (`AlarmKitScheduler` in the app, a fake in tests): pause cancels,
resume/extend/rename reschedule, finish/delete cancel. The alarm's id is the session's id;
the first pass after launch keeps its own alarm if the time still matches and cancels
anything else. Each alarm is a **fixed-date alert with no AlarmKit countdown**, so there is
no second Live Activity next to Hora's own and the widget extension needs no AlarmKit UI.
`NSAlarmKitUsageDescription` lives in `Config/Hora-Info.plist` (Xcode has no
`INFOPLIST_KEY_` setting for it). If scheduling fails, the plain notification is used.

To check on a device: Settings → Sessions → Alarm when time's up → Turn on the alarm →
Allow. Start a 1-minute timer (New Timer), lock the phone, wait: a full-screen alarm with
the timer's name, Stop and Finish. Stop: Hora still shows the session in overtime. Repeat
and tap Finish: the session is saved. Pause before zero: no alarm. Make the timer private:
the alarm says "Focus session". Turn the setting off: the plain notification comes back.
From Xcode, `-alarmOn -demoNearZero` rings 30 s after launch. On the iOS 26.5 simulator AlarmKit
works end to end (permission prompt, alarm in the Dynamic Island with Finish and Stop):
`AlarmUITests` turns it on through the card; with `TEST_RUNNER_HORA_ALARM_DEMO=1` it also
waits for a real alarm and taps Stop, and `TEST_RUNNER_HORA_SHOTS=<dir>` saves the pictures
(`docs/screenshots/b5-*.png`). AlarmKit permission isn't covered by `simctl privacy`, so the
test answers the system prompt.

**Focus filter.** `HoraFocusFilter` (`Hora/App/FocusFilter.swift`, app target only) is a
`SetFocusFilterIntent` (AppIntents: `AppIntent` + `InstanceDisplayRepresentable`, so an
instance `displayRepresentation`; `static var current: Self { get async throws }`, which
throws `SetFocusFilterIntentError.notFound` when no Focus with the filter is on; optional
`appContext`, not used). Parameters: two `FocusSetting` enums (As in Hora / On / Off), a
Bool and an optional `CategoryEntity` (its `EntityQuery` reads the categories from the app
model; an id that no longer exists resolves to a "Deleted category" placeholder so the rest
still applies). `perform()` hands a pure `FocusOverrides` value to `AppModel`, which stores
it as one JSON value in defaults and re-plans the alarm (`AlarmService.enabled` = effective
setting) and suggestions. All defaults in a filter = no overrides, which is also what clears
them. On every foreground the app re-reads `current` (`notFound` clears; other errors keep
the last state). Decisions read `effectiveAlarmOn` / `effectiveSuggestionsOn` and
`startSession(… focusDefaults:)`.

To check on a device: iOS Settings → Focus → (e.g.) Work → Focus Filters → Add Filter →
Hora; set Alarm at zero Off, Private timers on, Default category Work. Turn the Focus on in
Control Center, open Hora: Settings shows the alarm row "Set by Focus" (locked) and "New
timers: Private · Work"; New Timer has Work and Private preselected; Just 5 is private and
filed under Work. Turn the Focus off and come back: everything is as before. Repeat with
Routine suggestions Off (no suggestion arrives while the Focus is on, they come back after),
and with Alarm at zero On while the setting is off (a 1-minute timer rings).
The iOS 27.2 simulator's Settings app has no Focus pane, so the system side (adding the
filter, `perform()`, `current`) can only be checked on a device; in the simulator use
`-focusFilter`. `FocusFilterUITests` covers Settings, New Timer and the card; with
`TEST_RUNNER_HORA_SHOTS=<dir>` it saves `docs/screenshots/b7-*.png`.

 are `LiveActivityIntent`s (run in the app process);
the app installs its `AppModel` as the handler, so Siri, Shortcuts, widget, control and
Live Activity buttons drive the same controller, archive, Live Activity and widgets. A
file-based fallback handles the case of an intent running without the app model.

**Apple Watch link.** The iPhone is the source of truth; the watch has no SwiftData store and
never touches CloudKit. `WatchLink` (`Hora/Services/WatchLink.swift`) is a `SessionObserver`
created at launch only where `WCSession.isSupported()` (never on iPad); it does nothing
until a paired watch has Hora installed (`canSend`). Phone → watch: one `WatchContext`
(running session as a `FocusActivityState` plus id, hue and public symbol; the start list:
cards in Timers order with public copy for private ones and the category's colour, quick
starts, Just 5; the ids of the last 8 commands handled; a revision date) sent with
`updateApplicationContext` (latest wins), also `sendMessageData` while reachable, and
`transferCurrentComplicationUserInfo` when the session changed and Hora's complication is on
the face (daily budget permitting). Pushes are coalesced per run-loop turn, deduplicated
(identical content apart from the revision is never sent again) and throttled to one per
0.5 s with a trailing send (`WatchPushGate`, pure). Triggers: every session change, quick
start edits, `ModelContext.didSave` (cards, categories; also sync imports), becoming
active, and the watch app being (re)installed or becoming reachable. Watch → phone:
`WatchCommand` (pause, resume, split, finish with the session id they target; start with
card / quick / Just 5 and its id; a UUID and issue date) as `sendMessageData` with a reply
carrying the new context, or, when unreachable or the message fails, `transferUserInfo`
(queued; the watch shows "Waiting for iPhone" until a context lists the command as handled,
or 10 min pass). The phone runs commands through `SessionCommands`' handler (`AppModel`:
`commandTogglePause`, `commandSplit`, `commandFinish`, `commandStart`/`commandStartQuick`,
and the new `commandStartCard`), i.e. the Siri/widget path with the unattended
finish-and-start rule, so logging, alarms, Live Activity and calendar behave the same; then
it settles (file flushed, Live Activity and alarm applied) for a background launch.
`WatchCommandPolicy` (pure) drops a command for another session, a pause when already
paused (and so on), a session command older than 10 min and a start older than 2 min.
A duplicate (message, then its queued copy) is ignored by id. Wire format: JSON in one
`Data` value under key `hora`, `v` = 1, unknown fields ignored, unknown enum values decode
as `.unknown`, one unreadable start entry drops only itself. On the watch, `WatchFace`
(pure, tested from the iOS suite) maps a snapshot and a date to the disc, ring and a
date-based clock (`Text(timerInterval:)`), and `WatchFaceSchedule` redraws the disc every
second, every minute in Always On (`.lowFrequency`), and at the zero crossing. The watch
keeps the last context in its own App Group container (same group id
`group.eu.aquark.hora`, a separate container on the watch) for launch and complications,
and reloads complication timelines when the session changes. Haptic at zero: only while the
watch app is active (`WKInterfaceDevice.play(.notification)`). The watch and its complications
declare no required-reason APIs (`HoraWatch/PrivacyInfo.xcprivacy`,
`HoraWatchWidgets/PrivacyInfo.xcprivacy`; `PrivacyPolicyTests` checks them in the bundle).

## Adaptive layout (foldables, wide and short screens)

Layouts are driven by the space a view gets, not by device model:

- **Focus**: `FocusLayout` (pure, unit-tested) picks *stacked* (one column; the disc shrinks
  so the time and Split/Pause/Finish always fit without scrolling, from 320×548 up and at
  large text sizes; pause reasons and subtasks sit below the controls), *side by side*
  (wide and short, e.g. 951×669: disc and time on the leading half, everything else on the
  trailing half, disc sized from the height) or *tabletop* (half-open and taller than wide:
  disc on the top half, controls on the bottom half).
- **Hinge**: iOS 27.1+ `UIHingeInteraction` reports the hinge status (closed / partially /
  fully open). It doesn't report where the fold is, so a half-open device is assumed to
  fold across the middle of its longer side: the side-by-side split then lands exactly on
  the screen's centre line (safe-area insets accounted for), with a gutter, so nothing
  straddles it. On iOS 26 the layouts are purely size-driven.
- **Timers**: adaptive card grid (3–4 columns when wide); the active-session card spans the
  content width (same 16 pt margins and 1000 pt cap as the sections; `ActiveCardMetrics`
  scales dial, time and buttons from the card's width, capped so a 13" iPad isn't a
  billboard). The splash, intro pages and explainer cards centre their content block
  vertically (explainers balance the different heights of the close button and the bottom
  buttons); the primary button stays at the bottom. **Insights**: cards in an adaptive two-column grid when wide. New Timer,
  Summary, Settings, Categories, Quick start, intro, explainers and Learn cap their
  reading width and centre it; intro and explainer pictures shrink first on short screens.
- **iPad**: the same size-driven rules. Full screen and large windows get the regular
  layouts; a narrow window (Split View, Slide Over, a small Stage Manager window) gets the
  phone layout, tab bar included. Navigation is `TabView` with `.sidebarAdaptable` (a top
  tab bar that opens into a sidebar). In a roomy pane (`FocusLayout.isRoomy`: 700×900 and
  up stacked, 1000×680 and up side by side, so never a phone or the open Duo) Focus gets a
  larger disc, time and controls, and the parking lot sits inline beside the subtasks
  (portrait) or under them (landscape). New Timer opens as a page sheet. All four
  orientations on iPad (`~ipad` key), portrait only on iPhone. Keyboard (menu bar and the
  ⌘-hold overlay): Space pause/resume (stands aside while a text field is being edited),
  ⌘N new timer, ⌘⇧S split, ⌘F show/minimise the timer, ⌘1–3 tabs, Esc minimises Focus.
  Cards lift under the pointer. One window only (single active session).
  Screenshots: `docs/screenshots/b3-*.png` (this batch: iPhone 17 Pro, iPad Pro 13", iPhone
  Duo closed/open, light and dark), `docs/screenshots/ipad-*.png` (`-emulated` ones were taken with
  `-windowSize`, since the simulator couldn't be rotated from a script).
- Horizontal chip rows no longer draw outside the safe area, so a trailing system column
  (as on the iPhone Duo) never covers them.

## Privacy

Hora is on-device by default. If you turn on iCloud sync, your data is stored in your own
private iCloud, visible only to you. No servers of ours, no accounts, no analytics, no third
parties. All learning runs on the device. Hora has no networking code of its own; the
only thing that talks to a server is SwiftData's CloudKit mirroring (only with sync on).
Hora is free, with no in-app purchases. StoreKit is used only to ask for an App Store rating.

- Dictation uses `SFSpeechRecognizer` with `requiresOnDeviceRecognition = true`.
- Calendar: "Save to Calendar" opens the system editor (no permission). Auto-save uses
  write-only access and can be turned off per category.
- Choosing a calendar (Settings → Calendar, or per category) needs full calendar access,
  asked for only when you tap that row, after a one-off card. Measured on the iOS 26.5
  simulator: with write-only access EventKit exposes a single virtual calendar and
  `calendar(withIdentifier:)` returns nil for real ones, so there is no write-only route.
  Hora reads calendar names only, never events. Without that access everything still
  saves to the default calendar. The choice is device-local and never synced; if the chosen
  calendar is gone or read-only, the session is saved to the default calendar and the row
  says "Default (previous calendar unavailable)".
- Location is off by default. One reading (When In Use, 100 m accuracy asked
  for) when you add a place or open Places, and, with place learning on, as a session
  starts; never tracking. Readings are matched to your places on the device. Places sync only with iCloud sync on. Delete them any time in Settings.
- Alarms (optional, off by default) are scheduled with AlarmKit on the device; the alarm
  carries only the public title, never a private timer's name, and nothing is sent anywhere.
- Notifications are asked for with an in-context card, never by surprise. Routine
  suggestions are local notifications computed on the device; their payload carries a
  name-free hash, never the label.
- Export your history as JSON or delete everything from Settings (with sync on, deletion
  also removes it from iCloud).

### Privacy manifest, policy and App Store answers (owner)

- **Privacy manifests**: `Hora/PrivacyInfo.xcprivacy` (app),
  `HoraWidgets/PrivacyInfo.xcprivacy` (extension) and, since 1.1, the watch app's and its
  complications' (no required-reason APIs), bundled at the root of `Hora.app` and
  `HoraWidgets.appex` (`PrivacyPolicyTests` checks both). No tracking, no tracking domains,
  no collected data types. Required-reason APIs, from an audit of both targets:
  UserDefaults (`UserDefaults.standard` only; no App Group suite) → `CA92.1`; file
  timestamps (`contentModificationDateKey` in `SessionController.migrateLegacyFile`, on the
  active-session file in the app / App Group container) → `C617.1`. The extension compiles
  `Hora/Shared` and `SessionController`, so it declares the same two. No boot time, disk
  space or active-keyboard APIs. Revisit both files when adding any of those, an App Group
  `UserDefaults(suiteName:)` (`1C8F.1`) or any SDK.
- **Privacy policy**: `docs/privacy-policy.md` is the one source. The app bundles it and
  shows it in Settings → Privacy Policy. `python3 tools/make_privacy_policy.py` renders the
  self-contained `docs/privacy-policy.html` (light/dark, no external assets) and writes the
  same page to `site/privacy.html`: `site/` is the ready-to-upload folder for static hosting
  (Cloudflare Pages: no build command, output directory `site`). Re-run it after editing
  the markdown or the values below (a unit test fails if either page is stale).
- **Placeholders** (set once, in `project.yml` under the Hora target's settings):
  `HORA_PUBLISHER_NAME` and `HORA_PRIVACY_CONTACT` fill `{{HORA_PUBLISHER_NAME}}` /
  `{{HORA_PRIVACY_CONTACT}}` in the policy, in the app (through Info.plist) and in the HTML.
  Both are set; after changing either, run `xcodegen generate` and the script. Optional
  `HORA_PRIVACY_URL` (empty by default): the hosted page; when set, the in-app policy
  offers "Open on the web".
- **App Store Connect**: App Information → **Privacy Policy URL** = where the HTML is hosted;
  App Privacy → answers in `docs/app-store-privacy-answers.md` (**Data Not Collected**, no
  tracking). Debug: `-openPrivacyPolicy` opens Settings → Privacy Policy.

The `site/` folder (marketing page `index.html`, `privacy.html`, `support.html`) is hosted on
Cloudflare Pages at https://horaapp.pages.dev. Redeploy after any change with
`npx wrangler pages deploy site --project-name horaapp --branch main`.

### Release (owner)

- `Config/ExportOptions.plist`: App Store Connect upload options for `xcodebuild -exportArchive`
  (the team comes from the archive).
- Info.plist: `ITSAppUsesNonExemptEncryption = NO` (no CryptoKit/CommonCrypto; the only hash
  is an FNV-1a label key), category `public.app-category.productivity`. Version 1.1 (2) for
  the app, the widget extension and both watch targets (1.0 (1) is live on the App Store, tagged `v1.0`).
- Hora is free: no in-app purchases; StoreKit only asks for a rating.

## iCloud sync setup (owner)

Sync is off by default and can't be tested without a team and a signed-in iCloud account.
To enable it for device builds:

1. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig` (ignored by git) and set
   `DEVELOPMENT_TEAM` there to your team id. Keep `CODE_SIGN_STYLE: Automatic`.
2. Apple Developer portal (or let Xcode's automatic signing create them):
   - App IDs `eu.aquark.hora` and `eu.aquark.hora.Widgets`.
   - On `eu.aquark.hora`: iCloud (CloudKit) with container `iCloud.eu.aquark.hora`,
     Push Notifications, App Groups `group.eu.aquark.hora`.
   - On `eu.aquark.hora.Widgets`: App Groups `group.eu.aquark.hora`.
   - (1.1) `eu.aquark.hora.watchkitapp` and `eu.aquark.hora.watchkitapp.Widgets`: App Groups
     `group.eu.aquark.hora` (a separate container on the watch).
3. CloudKit Console: open container `iCloud.eu.aquark.hora`; after a development build
   has synced once, **deploy the schema to Production** before shipping.
4. `Config/Hora.entitlements` has `aps-environment = development`; Xcode switches it for
   distribution builds.
5. To build without iCloud (e.g. a free team), set `HORA_CLOUDKIT_CONTAINER: ""` in
   `project.yml` and remove the iCloud keys from `Config/Hora.entitlements`; Settings then
   says sync isn't set up in this build.

How the app behaves: turning sync on reopens the same store file with CloudKit at once
(`AppModel.turnOnSyncNow`: the views are rebuilt on the new container and the old one stays
open and idle); turning it off applies at the next launch, because a running CloudKit mirror
can't be taken down safely. Before opening with CloudKit it
checks the running binary's entitlements and the iCloud account; if either is missing it
stays local and Settings says why. A crash-loop guard turns sync off (and says so) if a
previous launch died while starting CloudKit. The session in progress stays in its local
file; only finished sessions sync.

Verify on two devices signed into the same Apple ID: presets/categories/sessions/places
appear on both; built-in cards and starter categories don't duplicate; deleting on one
removes on the other; turning sync off keeps local data; a fresh install with sync on
picks up history; insights and suggestions update after an import.

## 1.1 notes

**Replacing efficiently.** Finish-and-start is one state transition: the old session is
finished as a value and archived (one SwiftData save, which also carries the card's "last
used" date; one incremental learning insert, no rebuild), then `SessionController.start(…
replacing: true)` installs the new session in one commit: the active-session file is
written once and every observer is called once. The Live Activity service sees a new
session id and ends the old activity and requests the new one in the same pass (no gap, no
intermediate "finished" state); the alarm service's single drain cancels the old alarm
(even while it rings in overtime) and schedules the new one; the notification service
replaces its one request; the widget snapshot is published once (the archive skips its own
publish). Measured in `ReplaceModelTests`: 1 file write, 1 observer call, learning revision
+1, 1 alarm cancel + 1 schedule. If the app dies between the archive and the file write,
launch finds the file's session already in the log and drops it.

Screenshots: `docs/screenshots/b10-*.png` (`OneOneUITests` with `TEST_RUNNER_HORA_SHOTS=<dir>`).

## Licence and contributions

Copyright © 2026 Ioannis Christofilogiannis.

Hora's source code is licensed under the [GNU General Public License, version 3](LICENSE).
It is published for transparency. Pull requests are not accepted; bug reports and ideas are
welcome in Issues (see [CONTRIBUTING.md](CONTRIBUTING.md)).

The licence covers the code only. The name "Hora", the app icon and the App Store
screenshots and artwork are not licensed: a modified version must use a different name and
icon, and must not suggest it comes from the author of Hora.

The App Store version is distributed by the copyright holder under Apple's standard terms.
