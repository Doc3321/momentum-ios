import MomentumKit
import SwiftUI

/// Two tones in one line: a white statement, then a grey one.
struct TwoTone: View {
    let lead: String
    var rest: String?

    var body: some View {
        Text("\(Text(lead).foregroundStyle(Tokens.foreground))\(Text(rest.map { " " + $0 } ?? "").foregroundStyle(Tokens.faint))")
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .listRowSeparator(.hidden)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The screen's headline.
struct ScreenTitle: View {
    let lead: String
    var rest: String?

    var body: some View {
        TwoTone(lead: lead, rest: rest).font(.mDisplay).padding(.top, Tokens.s2).padding(.bottom, Tokens.s3)
    }
}

/// A heading between groups of rows.
struct GroupTitle: View {
    let lead: String
    var rest: String?

    var body: some View {
        TwoTone(lead: lead, rest: rest).font(.mTitle).padding(.top, Tokens.s8).padding(.bottom, Tokens.s2)
    }
}

/// Pill button: the accent for the one main action, a quiet surface for the rest.
struct PillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        PillLabel(configuration: configuration, prominent: prominent)
    }

    private struct PillLabel: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .font(.mBody.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, Tokens.s5)
                .frame(minHeight: Tokens.target)
                .foregroundStyle(prominent ? Tokens.onSignal : configuration.role == .destructive ? Tokens.destructive : Tokens.foreground)
                .background(prominent ? Tokens.signal : Tokens.quiet, in: Capsule())
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .contentShape(Capsule())
        }
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
    static var pillProminent: PillButtonStyle { PillButtonStyle(prominent: true) }
}

/// Small grey section label with an optional mono count (no rule line, sentence case).
struct SectionLabel: View {
    let title: String
    var count: Int?

    var body: some View {
        HStack(spacing: Tokens.s2) {
            Text(title)
            if let count {
                Text("\(count)").monospacedDigit()
            }
        }
        .font(.mSection)
        .foregroundStyle(Tokens.faint)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One sentence of what this screen is for and its one action. No illustrations.
struct EmptyState: View {
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            Text(message)
                .font(.mBody)
                .foregroundStyle(Tokens.muted)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.pillProminent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Tokens.s6)
    }
}

/// Inline, non-blocking error line with a retry.
struct ErrorLine: View {
    let error: APIError
    var retry: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s2) {
            Image(systemName: error.isOffline ? "wifi.slash" : "exclamationmark.circle")
                .foregroundStyle(error.isOffline ? Tokens.muted : Tokens.destructive)
                .accessibilityHidden(true)
            Text(error.userMessage)
                .font(.mMeta)
                .foregroundStyle(Tokens.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let retry {
                Button("Retry", action: retry)
                    .font(.mMeta.weight(.semibold))
                    .frame(minHeight: Tokens.target)
            }
        }
    }
}

/// Renders a `LoadState`: content (with an inline error when stale), the empty
/// sentence, a 404 "not on this server yet" note, or a spinner the first time.
struct LoadView<Value: LoadableContent, Content: View>: View {
    let state: LoadState<Value>
    let emptyMessage: String
    var unavailableMessage = "This isn't available on your server yet."
    var emptyActionTitle: String?
    var emptyAction: (() -> Void)?
    let retry: () -> Void
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        switch state {
        case .idle, .loading(previous: nil):
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 120)
                .accessibilityLabel("Loading")
        case .loading(let previous?):
            content(previous)
        case .loaded(let value):
            content(value)
        case .empty:
            EmptyState(message: emptyMessage, actionTitle: emptyActionTitle, action: emptyAction)
        case .failed(let error, let previous):
            if let previous {
                // Siblings, not a VStack: inside a List the rows must stay rows.
                ErrorLine(error: error, retry: retry)
                content(previous)
            } else if error == .notFound {
                EmptyState(message: unavailableMessage)
            } else {
                ErrorLine(error: error, retry: retry)
                    .padding(.vertical, Tokens.s4)
            }
        }
    }
}

/// The circular task checkbox (fills with the signal colour when done).
struct CheckCircle: View {
    let done: Bool

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(done ? Tokens.signal : Tokens.borderStrong, lineWidth: 1.5)
            if done {
                Circle().fill(Tokens.signal)
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Tokens.onSignal)
            }
        }
        .frame(width: 22, height: 22)
        .animation(Tokens.quick, value: done)
    }
}

/// A task row: circle, title, meta line (project · due · estimate in mono).
struct TaskRow: View {
    let task: TaskItem
    let today: LocalDate
    var showDue = true
    let onComplete: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.s3) {
            Button(action: onComplete) {
                CheckCircle(done: task.status == .done)
                    .frame(width: Tokens.target, height: Tokens.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.status == .done ? "Completed: \(task.title)" : "Complete \(task.title)")
            .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 5 }

            VStack(alignment: .leading, spacing: 2) {
                Text(task.title)
                    .font(.mBody)
                    .foregroundStyle(task.status == .done ? Tokens.muted : Tokens.foreground)
                    .strikethrough(task.status == .done, color: Tokens.faint)
                if let meta = meta {
                    Text(meta)
                        .font(.mMeta)
                        .monospacedDigit()
                        .foregroundStyle(task.isOverdue(today: today) ? Tokens.destructive : Tokens.muted)
                }
            }
            Spacer(minLength: 0)
            if task.priority >= 3 {
                Image(systemName: "flag.fill")
                    .font(.mCaption)
                    .foregroundStyle(Tokens.warning)
                    .accessibilityLabel("High priority")
            }
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }

    private var meta: String? {
        var parts: [String] = []
        if showDue, let due = task.dueDate {
            parts.append(DateText.relative(due, today: today))
        }
        if let time = task.dueTime { parts.append(String(time.prefix(5))) }
        if let minutes = task.estimateMinutes { parts.append("\(minutes) min") }
        if task.subtaskCount > 0 { parts.append("\(task.subtasksDone)/\(task.subtaskCount)") }
        if task.blocked { parts.append("blocked") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Habit ring: thin progress arc, tap = log.
struct HabitRing: View {
    let habit: Habit

    private var progress: Double {
        let target = Double(max(habit.targetCount, 1))
        return habit.isDoneToday ? 1 : min(Double(habit.today.count) / target, 1)
    }

    var body: some View {
        ZStack {
            Circle().stroke(Tokens.border, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(habit.isDoneToday ? Tokens.signal : Tokens.signal.opacity(0.7), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if habit.isDoneToday {
                Image(systemName: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(Tokens.signal)
            } else if habit.targetCount > 1 {
                Text("\(habit.today.count)").font(.caption2).monospacedDigit().foregroundStyle(Tokens.muted)
            }
        }
        .frame(width: 40, height: 40)
        .animation(Tokens.quick, value: progress)
    }
}

/// Pill chip (22 pt high), soft signal when active.
struct Chip: View {
    let title: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.mMeta.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, Tokens.s3)
                .padding(.vertical, Tokens.s1 + 2)
                .foregroundStyle(active ? Tokens.signal : Tokens.muted)
                .background(active ? Tokens.signalSoft : Tokens.sunken, in: Capsule())
                .frame(minHeight: Tokens.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A coloured status pill for work items.
struct StatusPill: View {
    let label: String
    let hex: String?

    var body: some View {
        Text(label)
            .font(.mCaption.weight(.semibold))
            .padding(.horizontal, Tokens.s2)
            .padding(.vertical, 3)
            .foregroundStyle(Tokens.color(hex: hex))
            .background(Tokens.color(hex: hex).opacity(0.14), in: RoundedRectangle(cornerRadius: Tokens.radiusControl))
    }
}

enum DateText {
    /// "Today", "Tomorrow", "Yesterday", weekday within a week, else "Dec 3".
    static func relative(_ date: LocalDate, today: LocalDate) -> String {
        let delta = today.days(until: date)
        switch delta {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case 2...6:
            return date.start(in: .current).formatted(.dateTime.weekday(.wide))
        default:
            return date.start(in: .current).formatted(.dateTime.month(.abbreviated).day())
        }
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

/// Applies the canvas and hides the default list background.
struct Canvas: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(Tokens.background.ignoresSafeArea())
    }
}

extension View {
    func canvas() -> some View { modifier(Canvas()) }

    /// Plain list row on the canvas: no card, hairline separators only.
    func canvasRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparatorTint(Tokens.border)
            .listRowInsets(EdgeInsets(top: 0, leading: Tokens.gutter, bottom: 0, trailing: Tokens.gutter))
    }
}
