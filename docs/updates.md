# Hora updates

The one source for the website's update history. Newest first. After editing, run
`python3 tools/make_updates.py` and deploy `site/` (see docs/release-checklist.md).

Format: `## <version> · <when>` then one summary line, then `- **Title**: detail` items.
Put `draft` in place of `<when>` to keep an entry off the website until it ships.

## 1.2.1 · draft
Apple Watch: a fix and an alarm.

- **Apple Watch fix**: the watch app no longer closes when you start, pause or finish a timer from your wrist.
- **Alarm on your wrist**: a timer that rings also rings on your Apple Watch, once Hora has been open on the watch during it.

## 1.2 · draft
One timer on every device.

- **Timer sync**: with iCloud sync on, the running timer shows on your other devices, and you can pause, resume or finish it from any of them.
- **Continue here**: move the Live Activity and the alarm to the device in your hand, or pick the timer up with Handoff.
- **Honest conflicts**: if two devices disagree, Hora keeps the later timer, saves the earlier one to your log, and tells you why a timer ended.
- **Settings follow you**: Quick starts and the daily target are the same everywhere.
- **Hora on Apple Watch**: see the running timer on your wrist, pause, split or finish it, start any of your timers or a custom one, and add complications to your watch face.
- **Action button**: Shortcuts actions on the watch start, pause and finish a timer.
- **Restart a timer**: begin the running timer again from now; its calendar event moves with it.
- **Sync without a restart**: turning on iCloud sync takes effect straight away.
- **Truer Lock Screen progress**: the Live Activity bar stays right after a pause.

## 1.1 · November 2026

The first update: alarms you set per timer, and a quicker way to move on to the next thing.

- **An alarm per timer**: Each timer can ring like an alarm, stay quiet, or follow your setting. Flip it for the running timer with the bell.
- **Start the next timer straight away**: Start a new timer while one is running: one quick question, and the finished one is saved as usual.
- **Siri, Shortcuts and widgets keep up**: They can start a timer while another runs; the running one is saved first.
- **A clearer first run**: The introduction now asks whether timers should ring like an alarm.
- **An icon for every look**: Dark, clear and tinted Home Screen styles each get their own version of the icon.

## 1.0 · November 2026

The first release of Hora.

- **Time you can see**: A shrinking disc on screen, on the Lock Screen and in the Dynamic Island.
- **Overtime is fine**: No hard stop at zero, with an optional alarm when the plan is up.
- **Split and park**: Lap a session into named parts and park stray thoughts by typing or speaking.
- **A log that tells the truth**: History, a month view, insights by day, hour and place, and optional calendar events.
- **Private by design**: No account, no analytics, no ads; iCloud sync is optional and off by default.
