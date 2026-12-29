import MomentumKit
import SwiftUI
import UIKit

/// One task in a list. Tap the circle: done. Tap the words: open. Swipe right: done. Swipe left: tomorrow;
/// further left: next week.
struct JobRow: View {
    enum Place { case plain, now, overdue }

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var calm
    let job: Job
    var place: Place = .plain
    var showsProject = true
    var showsProgress = true
    var canAsk = false
    let open: (Job) -> Void

    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 390
    @State private var going: Swipe?
    /// Tapped, and about to leave: a second tap within a moment takes it back.
    @State private var closing: Task<Void, Never>?

    enum Swipe { case done, tomorrow, nextWeek }

    private var desk: DeskModel { app.desk }
    private var days: Days { desk.days }
    private var checked: Bool { job.isOpen != (closing == nil) }

    var body: some View {
        ZStack {
            if offset != 0 { under }
            face.offset(x: offset)
        }
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(HorizontalPan(enabled: desk.canEdit(job), onChange: drag, onEnd: drop))
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: job.isOpen ? "Complete" : "Open again", finish)
        .accessibilityAction(named: "Tomorrow") { if job.isOpen { desk.move(job, to: days.tomorrow) } }
        .accessibilityAction(named: "Next week") { if job.isOpen { desk.move(job, to: days.nextWeek) } }
        .onDisappear { closing?.cancel() }
    }

    // MARK: Face

    private var face: some View {
        HStack(spacing: 0) {
            Button(action: tapCircle) {
                ZStack {
                    Circle().strokeBorder(checked ? .clear : Tokens.ring, lineWidth: 1.8)
                    Circle().fill(Tokens.success).opacity(checked ? 1 : 0)
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Tokens.onSuccess).opacity(checked ? 1 : 0)
                }
                .frame(width: 24, height: 24)
                .animation(Tokens.quick, value: checked)
                .frame(width: 56)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!desk.canEdit(job))
            .accessibilityLabel("\(job.isOpen ? "Complete" : "Reopen"): \(job.title)")

            Button { open(job) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(job.title).natural()
                        .font(.body)
                        .lineLimit(2)
                        .strikethrough(checked)
                        .foregroundStyle(checked ? Tokens.faint : Tokens.foreground)
                    if let meta { Text(meta.text).font(.footnote).foregroundStyle(meta.warn ? Tokens.warning : Tokens.faint).lineLimit(1) }
                }
                .padding(.vertical, Tokens.s2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            trailing
        }
        .frame(minHeight: 52)
        .background(Tokens.background)
        .overlay(alignment: .bottom) { Rectangle().fill(Tokens.border).frame(height: 0.5).padding(.leading, 56) }
    }

    private var trailing: some View {
        let late = days.late(job)
        let asks = canAsk && (desk.book?.shouldAsk(job, days) ?? false)
        return HStack(spacing: Tokens.s2) {
            if job.important, job.isOpen {
                Image(systemName: "star.fill").font(.caption2).foregroundStyle(Tokens.warning).accessibilityLabel("Important")
            }
            if late > 0 {
                Text(place == .overdue ? DeskText.count(late) : "\(DeskText.count(late)) late").foregroundStyle(Tokens.warning)
                    .accessibilityLabel("\(DeskText.count(late)) late")
            } else if job.isOpen, let due = job.due, !(place == .now && due == days.today) {
                Text(DeskText.when(due, days)).foregroundStyle(Tokens.faint)
            }
            if asks {
                Button("Ask") { withAnimation(Tokens.glide) { desk.ask(job) } }.buttonStyle(SmallPill())
                    .accessibilityLabel("Ask about \(job.title)")
            }
        }
        .font(.footnote)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
        .padding(.leading, Tokens.s3)
        .padding(.trailing, asks ? Tokens.s3 : Tokens.s5)
    }

    /// "Harbor · Dylan is waiting, 4 days"
    private var meta: (text: String, warn: Bool)? {
        guard let book = desk.book else { return nil }
        var parts: [String] = [], warn = false
        if showsProject, let project = book.project(job.projectId) { parts.append(project.name) }
        if !job.isOpen {
            let who = job.completedBy.map { $0 == book.me } ?? (job.owners.isEmpty || job.owners.contains(book.me))
            let name = who ? "You" : job.owners.compactMap { book.person($0) }.first?.inSentence
            parts.append([name, days.since(job.completedAt).map(DeskText.ago)].compactMap { $0 }.joined(separator: ", "))
        } else if book.waitsOnMe(job) {
            let name = (book.person(job.createdBy) ?? book.people.first { book.project(job.projectId)?.memberIds.contains($0.id) ?? false })?.inSentence ?? "Someone"
            let wait = days.since(job.waitingSince) ?? 0
            parts.append("\(name) is waiting" + (wait == 0 ? "" : ", \(DeskText.count(wait))"))
            warn = wait >= Book.longWait
        } else if !job.owners.isEmpty, !job.owners.contains(book.me) {
            if book.wroteToday(job, days) {
                parts.append("you wrote today")
            } else {
                if job.started, showsProgress { parts.append("in progress") }
                if let quiet = book.quiet(job, days) { parts.append("quiet for \(DeskText.count(quiet))") }
            }
        }
        return parts.isEmpty ? nil : (parts.joined(separator: " · "), warn)
    }

    // MARK: Done

    private func tapCircle() {
        if let closing {
            closing.cancel()
            self.closing = nil
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        closing = Task {
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
            finish()
            closing = nil
        }
    }

    private func finish() {
        withAnimation(Tokens.glide) { job.isOpen ? desk.complete(job) : desk.reopen(job) }
    }

    // MARK: Swipe

    private var under: some View {
        let right = offset > 0
        return HStack(spacing: Tokens.s2) {
            if !right { Spacer() }
            if right { Image(systemName: "checkmark") }
            Text(right ? (job.isOpen ? "Done" : "Open again") : going == .nextWeek ? "Next week, \(DeskText.short(days.nextWeek))" : "Tomorrow")
            if right { Spacer() }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, Tokens.s5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(going == nil ? Tokens.muted : right ? Tokens.onSuccess : Tokens.onSignal)
        .background(going == nil ? Tokens.quiet : right ? Tokens.success : Tokens.signal)
        .accessibilityHidden(true)
    }

    private func drag(_ x: CGFloat) {
        // A finished one only opens again.
        offset = job.isOpen ? x : max(0, x)
        let next: Swipe? = offset > 90 ? .done : offset < -width * 0.5 ? .nextWeek : offset < -104 ? .tomorrow : nil
        if next != going {
            going = next
            if next != nil { UISelectionFeedbackGenerator().selectionChanged() }
        }
    }

    private func drop(_ velocity: CGFloat?) {
        var go = going
        if let velocity {
            // A flick back cancels; a short quick flick is enough to go.
            if (offset > 0 && velocity < -200) || (offset < 0 && velocity > 200) { go = nil }
            else if go == nil, abs(velocity) > 500, abs(offset) > 24, (velocity > 0) == (offset > 0) { go = offset > 0 ? .done : .tomorrow }
        } else {
            go = nil
        }
        guard let go else {
            withAnimation(Tokens.glide) { offset = 0 }
            going = nil
            return
        }
        going = go
        withAnimation(calm ? nil : .easeOut(duration: 0.18)) { offset = offset > 0 ? width : -width } completion: {
            switch go {
            case .done: finish()
            case .tomorrow: withAnimation(Tokens.glide) { desk.move(job, to: days.tomorrow) }
            case .nextWeek: withAnimation(Tokens.glide) { desk.move(job, to: days.nextWeek) }
            }
            // The row may stay in this list (on a project's page): it comes back in place.
            withAnimation(Tokens.glide) { offset = 0 }
            going = nil
        }
    }
}

/// A sideways drag that leaves up and down to the list, and the screen's edge to "back".
struct HorizontalPan: UIGestureRecognizerRepresentable {
    var enabled = true
    let onChange: (CGFloat) -> Void
    /// The speed at the end, or nil when the drag was interrupted.
    let onEnd: (CGFloat?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { recognizer.isEnabled = enabled }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: onChange(recognizer.translation(in: recognizer.view).x)
        case .ended: onEnd(recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed: onEnd(nil)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view), start = pan.location(in: nil).x - pan.translation(in: nil).x
            return abs(v.x) > abs(v.y) * 1.2 && (v.x < 0 || start > 30)
        }

        /// Going back by dragging the page waits until it is clear that this isn't a swipe on a row.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other.view is UIScrollView)
        }
    }
}

/// Rows of one list.
struct JobList: View {
    let jobs: [Job]
    var place: JobRow.Place = .plain
    var showsProject = true
    var showsProgress = true
    var canAsk = false
    let open: (Job) -> Void

    var body: some View {
        ForEach(jobs) { job in
            JobRow(job: job, place: place, showsProject: showsProject, showsProgress: showsProgress, canAsk: canAsk, open: open)
                .transition(.opacity)
        }
    }
}
