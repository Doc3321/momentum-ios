import MomentumKit
import SwiftUI

/// Focus: work on one thing, timed by the server. Abandoning first pauses and
/// asks whether the urge is worth acting on (Epictetus, *Enchiridion* 1.5).
struct FocusView: View {
    @Environment(AppModel.self) private var app
    @State private var minutes = 25
    @State private var intention = ""

    private var focus: FocusController { app.focus }

    var body: some View {
        ScrollView {
            VStack(spacing: Tokens.s6) {
                if let error = focus.error {
                    ErrorLine(error: error) { Task { await focus.refresh() } }
                }
                switch focus.phase {
                case .idle, .completed, .abandoned, .expired:
                    setup
                case .running, .paused:
                    timer
                case .confirmingAbandon:
                    abandonPrompt
                }
            }
            .padding(Tokens.gutter)
        }
        .background(Tokens.background.ignoresSafeArea())
        .navigationTitle("Focus")
        .task { await focus.refresh() }
    }

    // MARK: Setup

    private var setup: some View {
        VStack(alignment: .leading, spacing: Tokens.s5) {
            if let last = focus.finished {
                Text(last.status == .completed
                     ? "Last session: \(last.plannedMinutes) min on \(last.title)."
                     : "Last session ended early. That's information, not failure.")
                    .font(.mMeta).foregroundStyle(Tokens.muted)
            }
            VStack(alignment: .leading, spacing: Tokens.s2) {
                SectionLabel(title: "What are you working on?")
                TextField("One thing", text: $intention, axis: .vertical)
                    .font(.mBody)
                    .padding(Tokens.s3)
                    .background(Tokens.sunken, in: RoundedRectangle(cornerRadius: Tokens.radiusControl))
            }
            VStack(alignment: .leading, spacing: Tokens.s2) {
                SectionLabel(title: "Length")
                HStack(spacing: Tokens.s2) {
                    ForEach([15, 25, 50, 90], id: \.self) { m in
                        Chip(title: "\(m) min", active: minutes == m) { minutes = m }
                    }
                }
            }
            Button {
                Task { await focus.start(minutes: minutes, kind: minutes >= 50 ? .deepWork : .pomodoro, intention: intention) }
            } label: {
                Text("Start").font(.mBody.weight(.semibold)).frame(maxWidth: .infinity, minHeight: Tokens.target)
            }
            .buttonStyle(.glassProminent)
            .tint(Tokens.signal)
            .disabled(focus.isBusy)
        }
    }

    // MARK: Timer

    private var timer: some View {
        VStack(spacing: Tokens.s6) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = focus.remaining(at: context.date)
                let planned = Double((focus.session?.plannedMinutes ?? 1) * 60)
                ZStack {
                    Circle().stroke(Tokens.border, lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: max(0, min(1, Double(remaining) / planned)))
                        .stroke(Tokens.signal, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: Tokens.s1) {
                        Text(FocusClock.format(remaining))
                            .font(.mHero)
                            .monospacedDigit()
                            .foregroundStyle(Tokens.foreground)
                        Text(focus.phase == .paused ? "Paused" : (focus.session?.title ?? ""))
                            .font(.mMeta).foregroundStyle(Tokens.muted).lineLimit(1)
                    }
                    .padding(Tokens.s6)
                }
                .frame(width: 240, height: 240)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(remaining / 60) minutes \(remaining % 60) seconds left\(focus.phase == .paused ? ", paused" : "")")
            }

            HStack(spacing: Tokens.s3) {
                if focus.phase == .running {
                    controlButton("Pause", "pause.fill") { await focus.send(.pause) }
                } else {
                    controlButton("Resume", "play.fill") { await focus.send(.resume) }
                }
                controlButton("Finish", "checkmark") { await focus.send(.complete) }
                controlButton("Stop", "xmark") { await focus.send(.requestAbandon) }
            }
            .padding(Tokens.s2)
            .glassEffect(.regular, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Tokens.s6)
    }

    private func controlButton(_ title: String, _ symbol: String, _ action: @escaping @MainActor () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 56, height: 56)
        }
        .buttonStyle(.plain)
        .disabled(focus.isBusy)
        .accessibilityLabel(title)
    }

    // MARK: Abandon prompt

    private var abandonPrompt: some View {
        VStack(alignment: .leading, spacing: Tokens.s5) {
            Text("The clock is paused.")
                .font(.mTitle)
            Text("Is this urge to stop true, or just an impression? Wait a moment before you decide.")
                .font(.mBody).foregroundStyle(Tokens.muted)
            Text("Epictetus, Enchiridion 1.5").font(.mCaption).foregroundStyle(Tokens.faint)
            Button {
                Task { await focus.send(.resume) }
            } label: {
                Text("Keep going").font(.mBody.weight(.semibold)).frame(maxWidth: .infinity, minHeight: Tokens.target)
            }
            .buttonStyle(.glassProminent)
            .tint(Tokens.signal)
            Button(role: .destructive) {
                Task { await focus.send(.abandon) }
            } label: {
                Text("Stop the session").frame(maxWidth: .infinity, minHeight: Tokens.target)
            }
            .buttonStyle(.glass)
        }
        .disabled(focus.isBusy)
    }
}
