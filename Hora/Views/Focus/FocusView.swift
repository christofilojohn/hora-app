import SwiftUI

/// Full-screen large timer.
struct FocusView: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionController.self) private var controller
    @Environment(\.dismiss) private var dismiss

    @State private var textEdit: TextEditRoute?
    @State private var showParkingLot = false
    @State private var confirmFinish = false
    @State private var confirmRestart = false
    @State private var showAlarmDenied = false
    @Environment(\.openURL) private var openURL
    @State private var container = ContainerMetrics()
    /// How much of the screen the docked software keyboard covers (0 when hidden, floating
    /// or a hardware keyboard).
    @State private var keyboardOverlap: CGFloat = 0
    @State private var parkingFieldFocused = false
    @Environment(\.hingePosture) private var posture
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if let state = controller.state, !state.isFinished {
                content(state)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        // Focus never lets the keyboard resize it. Letting it did lose the inline parking lot's
        // field on a landscape iPad: as the software keyboard came up the system's keyboard
        // avoidance re-laid the screen out and the field dropped first responder at once, so
        // the keyboard flashed and closed. Room for the keyboard is made below, only while
        // that field is being typed in.
        .ignoresSafeArea(.keyboard)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            keyboardOverlap = KeyboardOverlap.height(of: note, screenHeight: container.screenHeight)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardOverlap = 0
        }
        .sheet(item: $textEdit) { route in
            TextEditSheet(route: route)
        }
        .sheet(isPresented: $showParkingLot) {
            ParkingLotSheet()
        }
    }

    @ViewBuilder
    private func content(_ state: SessionState) -> some View {
        let color = Palette.color(state.hueIndex)
        // Flips once at zero; the running clocks below tick inside their own TimelineViews.
        let overtime = controller.isInOvertime
        // Recomputed only when the space, posture or text size changes, never per tick.
        let layout = FocusLayout.make(size: container.size, posture: posture, largeType: dynamicTypeSize >= .accessibility1)

        Group {
            switch layout.mode {
            case .stacked:
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: layout.spacing) {
                        topBar(state, inlineParkingLot: layout.inlineParkingLot)
                        labelButton(state, color: color)
                        categoryMenu(state)
                        dialAndTime(state, layout: layout, overtime: overtime, color: color)
                        controls(state, color: color, layout: layout)
                        extras(state, overtime: overtime, color: color, layout: layout)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
                    .readableWidth(layout.inlineParkingLot ? 820 : 560)
                }
                .scrollBounceBehavior(.basedOnSize)
                .modifier(KeyboardRoom(active: parkingFieldFocused, overlap: keyboardOverlap, proxy: proxy))
                }
            case .sideBySide:
                HStack(spacing: 0) {
                    // Half open: the leading pane ends exactly at the screen's middle (with a
                    // gutter), so nothing straddles the fold. Otherwise two equal panes.
                    let foldGutter: CGFloat = 28
                    dialAndTime(state, layout: layout, overtime: overtime, color: color)
                        .frame(maxHeight: .infinity)
                        .frame(width: posture == .partiallyOpen ? max(0, container.screenMidX - foldGutter / 2) : nil)
                        .frame(maxWidth: posture == .partiallyOpen ? nil : .infinity)
                    if posture == .partiallyOpen { Color.clear.frame(width: foldGutter) }
                    ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 18) {
                            topBar(state, inlineParkingLot: layout.inlineParkingLot)
                            // Roomy (iPad): the rest sits mid-pane, level with the disc.
                            if layout.inlineParkingLot { Spacer(minLength: 0) }
                            labelButton(state, color: color)
                            categoryMenu(state)
                            controls(state, color: color, layout: layout)
                            extras(state, overtime: overtime, color: color, layout: layout)
                            if layout.inlineParkingLot { Spacer(minLength: 0) }
                        }
                        .frame(minHeight: layout.inlineParkingLot ? max(0, container.size.height - 24) : nil)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 24)
                        .readableWidth(layout.inlineParkingLot ? 600 : .infinity)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .modifier(KeyboardRoom(active: parkingFieldFocused, overlap: keyboardOverlap, proxy: proxy))
                    }
                    .frame(maxWidth: .infinity)
                }
            case .tabletop:
                VStack(spacing: 0) {
                    dialAndTime(state, layout: layout, overtime: overtime, color: color)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    ScrollView {
                        VStack(spacing: 14) {
                            topBar(state, inlineParkingLot: layout.inlineParkingLot)
                            controls(state, color: color, layout: layout)
                            extras(state, overtime: overtime, color: color, layout: layout)
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                        .readableWidth(560)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .animation(.spring(duration: 0.4), value: state.isRunning)
        .animation(.spring(duration: 0.4), value: state.subtasks.count)
        .animation(.spring(duration: 0.4), value: overtime)
        .animation(.smooth, value: layout)
        // The keyboard never changes this size (see `body`), so the layout can't switch
        // modes mid-edit: a landscape iPad keyboard would otherwise take the pane below the
        // "roomy" height and swap the inline parking lot (and its field) out.
        .onGeometryChange(for: ContainerMetrics.self) { ContainerMetrics($0) } action: { container = $0 }
        .background {
            LinearGradient(
                colors: [(overtime ? Palette.overtime : color).opacity(0.28), Color(.systemBackground)],
                startPoint: .top, endPoint: .center
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.8), value: overtime)
        }
        // Handoff: with timer sync on, this timer can be picked up on a nearby device.
        .userActivity(TimerHandoff.activityType, isActive: model.timerSync.isOn) { activity in
            activity.title = "Hora timer"
            activity.isEligibleForHandoff = true
        }
        .confirmationDialog("Finish this session?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Finish") { model.finishActiveSession() }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text(state.isBreakSession ? "Break: \(Format.human(state.focused(at: .now)))" : "Focused \(Format.human(state.focused(at: .now)))")
        }
    }

    @ViewBuilder
    private func categoryMenu(_ state: SessionState) -> some View {
        if !state.isBreakSession {
            CategoryMenu(currentID: state.categoryID, fallbackName: "") { model.setCategoryForActiveSession($0) }
        }
    }

    private func dialAndTime(_ state: SessionState, layout: FocusLayout, overtime: Bool, color: Color) -> some View {
        VStack(spacing: 12) {
            FocusDial(state: state)
                .frame(width: layout.dial, height: layout.dial)
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                readout(state, now: context.date, overtime: overtime, color: color, size: layout.readout)
            }
        }
    }

    /// Below the controls, so they never move: keep-going offer, pause reasons, subtasks.
    @ViewBuilder
    private func extras(_ state: SessionState, overtime: Bool, color: Color, layout: FocusLayout) -> some View {
        if state.isQuickStart && overtime {
            KeepGoingCard(color: color)
                .transition(.scale(scale: 0.95).combined(with: .opacity))
        } else if state.isPaused, let last = state.pauses.last, last.reason == nil {
            PauseReasonBar(color: color) { reason in
                withAnimation(.snappy) { controller.setPauseReason(reason) }
                Haptics.tap()
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        if layout.inlineParkingLot && layout.mode == .stacked && state.hasMeaningfulSubtasks {
            // Roomy and stacked: subtasks and the parking lot share the space below the controls.
            HStack(alignment: .top, spacing: 16) {
                subtaskList(state, color: color)
                ParkingLotPanel(state: state, color: color, isEditing: $parkingFieldFocused)
            }
        } else {
            if state.hasMeaningfulSubtasks { subtaskList(state, color: color) }
            if layout.inlineParkingLot { ParkingLotPanel(state: state, color: color, isEditing: $parkingFieldFocused) }
        }
    }

    private func subtaskList(_ state: SessionState, color: Color) -> some View {
        SubtaskList(state: state, color: color) { subtask in
            textEdit = .subtask(subtask.id, subtask.name)
        }
        .transition(.opacity)
    }

    // MARK: Pieces

    private func topBar(_ state: SessionState, inlineParkingLot: Bool) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.headline)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Minimise timer")

            Button {
                confirmRestart = true
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.headline)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Restart timer")
            .accessibilityIdentifier("focus.restart")
            .confirmationDialog("Restart this timer?", isPresented: $confirmRestart, titleVisibility: .visible) {
                Button("Restart", role: .destructive) {
                    controller.restart()
                    Haptics.tap()
                }
                Button("Keep going", role: .cancel) {}
            } message: {
                Text(restartMessage(state))
            }

            Spacer()

            if let elsewhere = model.timerSync.heldElsewhere {
                // Another device shows the Live Activity and rings the alarm.
                Button {
                    model.continueTimerHere()
                    Haptics.tap()
                } label: {
                    Label("Continue here", systemImage: "arrow.down.to.line")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }
                .buttonStyle(.glass)
                .accessibilityHint("Moves the Live Activity and alarm from \(elsewhere) to this device")
                .accessibilityIdentifier("focus.continueHere")
            } else if let place = model.placeName(state.placeID) {
                Label(place, systemImage: "mappin.and.ellipse")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            // This session's alarm at zero (only while there's a zero ahead).
            if model.alarms.isSupported && state.isCountdown && !controller.isInOvertime {
                let rings = model.alarmRings(for: state)
                Button {
                    model.toggleAlarmForActiveSession()
                    if !rings && model.alarms.access == .denied { showAlarmDenied = true }
                    Haptics.tap()
                } label: {
                    Image(systemName: rings ? "bell.fill" : "bell.slash")
                        .font(.headline)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel(rings ? "Alarm at zero, on" : "Alarm at zero, off")
                .accessibilityIdentifier("focus.alarm")
                .alert("Alarms are off for Hora", isPresented: $showAlarmDenied) {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Button("OK", role: .cancel) {}
                }
            }

            if !state.isBreakSession {
                Button {
                    model.setActiveSessionPrivate(!state.isPrivateSession)
                    Haptics.tap()
                } label: {
                    Image(systemName: state.isPrivateSession ? "lock.fill" : "lock.open")
                        .font(.headline)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel(state.isPrivateSession ? "Private, on" : "Private, off")
                .accessibilityHint("Keeps the name off the Lock Screen, widgets, notifications and calendar")
                .accessibilityIdentifier("focus.private")
            }

            // With the parking lot inline its field is right there: no second way in.
            if !inlineParkingLot {
                Button {
                    showParkingLot = true
                } label: {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) {
                            if !state.notes.isEmpty {
                                Text("\(state.notes.count)")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.white)
                                    .padding(4)
                                    .background(Circle().fill(.red))
                                    .offset(x: 4, y: -4)
                            }
                        }
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Parking lot, \(state.notes.count) notes")
                .accessibilityIdentifier("focus.parkingLot")
                .accessibilityHint("Jot down a stray thought without leaving the timer")
            }
        }
        .padding(.top, 8)
    }

    private func labelButton(_ state: SessionState, color: Color) -> some View {
        Button {
            textEdit = .label(state.label)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: state.symbol)
                    .foregroundStyle(color)
                Text(state.label.isEmpty ? "What are you working on?" : state.label)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(state.label.isEmpty ? .secondary : .primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if state.isPrivateSession {
                    Image(systemName: "lock.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Image(systemName: "pencil")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.label.isEmpty ? "Add a label" : "Label: \(state.label)\(state.isPrivateSession ? ", private" : "")")
        .accessibilityHint("Edit what this timer is for")
    }

    private func readout(_ state: SessionState, now: Date, overtime: Bool, color: Color, size: CGFloat) -> some View {
        VStack(spacing: 6) {
            Group {
                if let r = state.remaining(at: now) {
                    Text(r > 0 ? Format.clock(r) : "+" + Format.clock(-r))
                        .foregroundStyle(overtime ? Palette.overtime : .primary)
                } else {
                    Text(Format.clock(state.focused(at: now)))
                }
            }
            .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .contentTransition(.numericText(countsDown: state.isCountdown && !overtime))
            .animation(.snappy, value: Int(state.focused(at: now)))
            .accessibilityHidden(true)

            Text(statusLine(state, now: now, overtime: overtime))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(overtime ? Palette.overtime : .secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func statusLine(_ state: SessionState, now: Date, overtime: Bool) -> String {
        if state.isPaused {
            return "Paused · \(Format.clock(now.timeIntervalSince(state.pauses.last?.start ?? now)))"
        }
        if overtime {
            if state.isBreakSession { return "Break's up" }
            return state.isQuickStart ? "Five minutes done" : "Overtime"
        }
        if let end = state.countdownEndDate(at: now) {
            return "Ends at \(Format.time(end))"
        }
        let paused = state.paused(at: now)
        return paused >= 60 ? "\(Format.human(paused)) paused" : "Since \(Format.time(state.startedAt))"
    }

    private func restartMessage(_ state: SessionState) -> String {
        let soFar = "The time so far (\(Format.human(state.focused(at: .now)))) won't be logged."
        guard let length = state.initialDuration ?? state.plannedDuration else { return "It starts again from zero. \(soFar)" }
        return "It starts again at \(Format.human(length)). \(soFar)"
    }

    private func controls(_ state: SessionState, color: Color, layout: FocusLayout) -> some View {
        HStack {
            RoundControl(title: "Split", symbol: "arrow.triangle.branch", color: .secondary, filled: false,
                         size: layout.sideControl) {
                controller.split()
                Haptics.tap()
                model.explainers.trigger(.subtasks)
            }
            .accessibilityHint("Closes the current subtask and starts the next")

            Spacer()

            RoundControl(
                title: state.isRunning ? "Pause" : "Resume",
                symbol: state.isRunning ? "pause.fill" : "play.fill",
                color: color, filled: true, size: layout.mainControl
            ) {
                controller.togglePause()
                Haptics.tap()
                if controller.state?.isPaused == true { model.explainers.trigger(.pauseReasons) }
            }

            Spacer()

            RoundControl(title: "Finish", symbol: "checkmark", color: .secondary, filled: false, size: layout.sideControl) {
                confirmFinish = true
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: 420)
    }
}

// MARK: - Controls

struct RoundControl: View {
    let title: String
    let symbol: String
    let color: Color
    var filled: Bool
    var size: CGFloat = 72
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.32, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(filled ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .frame(width: size, height: size)
                    .background {
                        if filled {
                            Circle().fill(color.gradient)
                                .shadow(color: color.opacity(0.4), radius: 12, y: 6)
                        } else {
                            Circle().fill(.thinMaterial)
                        }
                    }
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("control.\(title)")
    }
}

struct PauseReasonBar: View {
    let color: Color
    let pick: (PauseReason) -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text("What paused you?")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(PauseReason.allCases) { reason in
                    Button {
                        pick(reason)
                    } label: {
                        VStack(spacing: 4) {
                            // Symbols differ in height ("ellipsis" is a sliver); one box keeps the chips level.
                            Image(systemName: reason.symbol).frame(height: 22)
                            Text(reason.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(reason.title)
                    .accessibilityIdentifier("reason.\(reason.rawValue)")
                }
            }
        }
    }
}

struct KeepGoingCard: View {
    let color: Color
    @Environment(SessionController.self) private var controller
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 12) {
            Text("Five minutes done. Keep going?")
                .font(.headline)
            HStack(spacing: 8) {
                Button("+10 min") { controller.keepGoing(addingMinutes: 10) }
                    .buttonStyle(.borderedProminent)
                Button("+25 min") { controller.keepGoing(addingMinutes: 25) }
                    .buttonStyle(.bordered)
                Button("No limit") { controller.keepGoing(addingMinutes: nil) }
                    .buttonStyle(.bordered)
            }
            .tint(color)
            Button("Wrap up here") { model.finishActiveSession() }
                .font(.subheadline)
                .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(HueCardBackground(color: color))
    }
}

struct SubtaskList: View {
    let state: SessionState
    let color: Color
    let rename: (SubtaskRecord) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(state.subtasks.enumerated().reversed()), id: \.element.id) { index, task in
                let current = task.endedAt == nil
                Button {
                    rename(task)
                } label: {
                    HStack {
                        Text(task.name.isEmpty ? "Part \(index + 1)" : task.name)
                            .foregroundStyle(task.name.isEmpty ? .secondary : .primary)
                            .fontWeight(current ? .semibold : .regular)
                        if task.name.isEmpty {
                            Image(systemName: "pencil").font(.caption).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Group {
                            if current {
                                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                                    Text(Format.clock(state.focused(of: task, at: context.date)))
                                }
                            } else {
                                Text(Format.clock(state.focused(of: task, at: .now)))
                            }
                        }
                        .font(.body.monospacedDigit())
                        .foregroundStyle(current ? color : .secondary)
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Rename this subtask")
                if index != 0 { Divider().padding(.leading, 16) }
            }
        }
        .background(.thinMaterial, in: .rect(cornerRadius: 18))
    }
}

/// The part of the screen a docked software keyboard covers, from its frame notification.
enum KeyboardOverlap {
    static func height(of note: Notification, screenHeight: CGFloat) -> CGFloat {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return 0 }
        // The frame is in the screen's coordinates; the notification's object is that screen.
        let screen = (note.object as? UIScreen)?.bounds.height ?? screenHeight
        return height(keyboardFrame: frame, screenHeight: screen)
    }

    /// Only a keyboard docked at the bottom edge counts (a floating or split iPad keyboard,
    /// or just the shortcuts bar of a hardware keyboard, leaves the layout alone).
    nonisolated static func height(keyboardFrame frame: CGRect, screenHeight: CGFloat) -> CGFloat {
        guard frame.height > 0, screenHeight > 0, abs(frame.maxY - screenHeight) < 1 else { return 0 }
        let h = screenHeight - frame.minY
        return h > 100 ? h : 0
    }
}

/// While the inline parking lot's field is being typed in, the pane holding it gets room
/// for the keyboard and scrolls the field into view.
private struct KeyboardRoom: ViewModifier {
    let active: Bool
    let overlap: CGFloat
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        let room = active ? overlap : 0
        content
            .safeAreaPadding(.bottom, room)
            .onChange(of: room) { _, new in
                guard new > 0 else { return }
                withAnimation(.snappy) { proxy.scrollTo(ParkingLotPanel.scrollID, anchor: .bottom) }
            }
    }
}
