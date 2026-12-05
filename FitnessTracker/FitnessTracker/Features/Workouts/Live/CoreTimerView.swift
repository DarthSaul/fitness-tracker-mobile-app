import SwiftUI

/// Full-screen interval timer for a running circuit (work / rest phases from
/// `CoreWorkoutTimer`).
///
/// Layout, top to bottom:
/// - **Header**: interval count, time left in the whole circuit, and a strip
///   with one segment per phase (sized by duration, colored work / rest) that
///   fills as the circuit runs.
/// - **Ring**: the current phase's countdown inside a ring that sweeps as the
///   phase elapses, with the exercise name (work) or "Next: …" (rest) under it.
/// - **Up next**: what follows the current phase, so the user can get into
///   position during rest.
/// - **Controls**: skip back · play/pause · skip forward, then End early.
///
/// Haptics mark each phase change, the last three seconds of each phase, and
/// the finish. The screen stays awake while the timer is up.
///
/// This is the circuit timer only. The live workout's one-off rest timer
/// (`RestStopwatch` / `RestTimerSheet`) is separate and unaffected.
struct CoreTimerView: View {
    let timer: CoreWorkoutTimer
    /// Called to dismiss. `finished` is true when the circuit ran to completion
    /// (Done), false when the user ended early. The presenter uses it to decide
    /// whether to mark the saved circuit complete.
    /// The "End early" confirmation's message: what ending means here.
    var endEarlyMessage = "The circuit won't be marked complete."
    /// Optional non-destructive close (top-leading ×): leaves without ending
    /// or completing anything. Nil hides it.
    var onLeave: (() -> Void)? = nil
    let onClose: (_ finished: Bool) -> Void

    @State private var showEndConfirm = false
    /// Flips on the first press of play and never back: it fades the "Start
    /// below…" hint out and brings End early in for good.
    @State private var hasStarted = false

    var body: some View {
        ZStack {
            background
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.4), value: timer.currentPhaseIndex)

            VStack(spacing: 28) {
                if let onLeave, !timer.isFinished {
                    HStack {
                        Button {
                            timer.pause()
                            onLeave()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(.regularMaterial))
                        }
                        .accessibilityLabel("Close")
                        Spacer()
                    }
                }
                header
                Spacer(minLength: 0)
                if timer.isFinished {
                    finishedContent
                } else {
                    ring
                    upNext
                }
                Spacer(minLength: 0)
                controls
            }
            .padding()
        }
        // Mounts paused: the user starts the circuit with play when ready.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            // Safety net: stop ticking if the cover goes away for any reason.
            timer.pause()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        // Phase change: a firm tap. Finish: success.
        .sensoryFeedback(trigger: timer.currentPhaseIndex) { _, new in
            new == nil ? .success : .impact(weight: .heavy)
        }
        // 3-2-1 countdown at the end of each phase, only while running.
        .sensoryFeedback(.impact(weight: .light), trigger: timer.remaining) { _, new in
            timer.isRunning && (1...3).contains(new)
        }
        .confirmationAlert(
            "End circuit early?",
            isPresented: $showEndConfirm,
            message: endEarlyMessage,
            confirmLabel: "End",
            confirmRole: .destructive
        ) {
            timer.end()
            onClose(false)
        }
    }

    // MARK: - Phase styling

    private var currentKind: CoreWorkoutTimer.Phase.Kind? { timer.currentPhase?.kind }

    private func tint(for kind: CoreWorkoutTimer.Phase.Kind?) -> Color {
        switch kind {
        case .work: .green
        case .rest: .blue
        case nil: .green
        }
    }

    /// Phase-colored wash: green while working, blue while resting.
    private var background: Color {
        guard !timer.isFinished, let kind = currentKind else {
            return Color(uiColor: .systemBackground)
        }
        return tint(for: kind).opacity(0.12)
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                if let phase = timer.currentPhase {
                    Text("Interval \(phase.setNumber) of \(timer.totalSets)")
                } else {
                    Text("\(timer.totalSets) intervals")
                }
                Spacer()
                Text("\(formatTime(timer.totalRemaining)) left")
                    .monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)

            PhaseStrip(timer: timer)
                .frame(height: 6)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Ring

    private var ring: some View {
        let phase = timer.currentPhase
        let color = tint(for: phase?.kind)
        return VStack(spacing: 20) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.18), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: 1 - timer.phaseProgress)
                    .stroke(color, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: timer.phaseProgress)

                VStack(spacing: 4) {
                    Text(phase?.kind == .rest ? "REST" : "WORK")
                        .font(.subheadline.weight(.bold))
                        .tracking(2)
                        .foregroundStyle(color)
                    Text(formatTime(timer.remaining))
                        .font(.system(size: 76, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.default, value: timer.remaining)
                }
            }
            .frame(maxWidth: 280)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(phase?.kind == .rest ? "Rest" : "Work")
            .accessibilityValue("\(timer.remaining) seconds left")

            Text(ringCaption)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
    }

    /// Under the ring: the exercise during work; during rest, the exercise
    /// coming up (or a cool-down note on the final rest).
    private var ringCaption: String {
        guard let phase = timer.currentPhase else { return "" }
        if phase.kind == .work { return phase.label }
        if let next = timer.nextPhase, next.kind == .work { return "Next: \(next.label)" }
        return "Last rest"
    }

    // MARK: - Up next

    @ViewBuilder
    private var upNext: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.turn.down.right")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Up next")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(upNextText)
                    .font(.headline)
                    .lineLimit(1)
            }
            Spacer()
            if let next = timer.nextPhase {
                Text(formatTime(next.duration))
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(tint(for: next.kind))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private var upNextText: String {
        guard let next = timer.nextPhase else { return "Finish" }
        return next.kind == .rest ? "Rest" : next.label
    }

    // MARK: - Finished

    private var finishedContent: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 88))
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: timer.isFinished)
            Text("Circuit complete")
                .font(.title.bold())
            Text("\(timer.totalSets) intervals · \(formatTime(timer.totalDuration))")
                .font(.headline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    // MARK: - Controls

    @ViewBuilder
    private var controls: some View {
        if timer.isFinished {
            Button { onClose(true) } label: {
                Text("Done")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(.green)
        } else {
            VStack(spacing: 20) {
                // Kept in the layout once faded, so nothing below shifts.
                Text("Start below when you're ready!")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 14)
                    .opacity(hasStarted ? 0 : 1)
                    .accessibilityHidden(hasStarted)

                HStack(spacing: 40) {
                    transportButton("backward.end.fill", label: "Previous") { timer.skipBack() }

                    Button {
                        if !hasStarted {
                            withAnimation(.easeOut(duration: 0.4)) { hasStarted = true }
                        }
                        timer.toggle()
                    } label: {
                        Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 38, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 100, height: 100)
                            .background(Circle().fill(tint(for: currentKind)))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(timer.isRunning ? "Pause" : (hasStarted ? "Resume" : "Start"))

                    transportButton("forward.end.fill", label: "Skip") { timer.skipForward() }
                }
                // Visual nudge only: offset doesn't move the layout, so the
                // hint above and End early below stay exactly where they are.
                .offset(y: -5)
                .sensoryFeedback(.selection, trigger: timer.isRunning)

                // Space reserved before the first start so nothing jumps when
                // it appears; then it stays for the rest of the screen's life.
                Button("End early", role: .destructive) { showEndConfirm = true }
                    .font(.body.weight(.semibold))
                    .opacity(hasStarted ? 1 : 0)
                    .disabled(!hasStarted)
                    .accessibilityHidden(!hasStarted)
            }
        }
    }

    private func transportButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 27, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 70, height: 70)
                .background(Circle().fill(.regularMaterial))
        }
        .accessibilityLabel(label)
    }

    private func formatTime(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// One segment per phase, widths proportional to duration, work green / rest
/// blue. Segments before the current phase are full, the current one fills as it
/// runs, and later ones are faint: the shape of the circuit at a glance.
private struct PhaseStrip: View {
    let timer: CoreWorkoutTimer

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let total = CGFloat(max(1, timer.totalDuration))
            let usable = geo.size.width - spacing * CGFloat(max(0, timer.phases.count - 1))
            let current = timer.currentPhaseIndex ?? timer.phases.count
            HStack(spacing: spacing) {
                ForEach(Array(timer.phases.enumerated()), id: \.offset) { index, phase in
                    let color: Color = phase.kind == .rest ? .blue : .green
                    let fill: Double = index < current ? 1 : (index == current ? timer.phaseProgress : 0)
                    Capsule()
                        .fill(color.opacity(0.2))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(color)
                                .scaleEffect(x: fill, y: 1, anchor: .leading)
                        }
                        .frame(width: max(2, usable * CGFloat(phase.duration) / total))
                }
            }
        }
    }
}
