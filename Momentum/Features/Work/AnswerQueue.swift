import MomentumKit
import SwiftUI
import UIKit

/// Answers to what waits on me. One answer at a time is held for `window`, then sent
/// as two idempotent writes: the update on the item, then who it waits on next.
@MainActor
@Observable
final class AnswerQueue {
    /// Longer on sample data: a slow build machine needs more than six seconds to find the Undo button.
    #if DEBUG
    static let window: Duration = .seconds(Demo.isOn ? 25 : 6)
    #else
    static let window: Duration = .seconds(6)
    #endif

    private(set) var state: AnswerState = .idle
    /// Items postponed with "Later", in order. Only the order changes, so it is not stored.
    private(set) var later: [UUID] = []
    /// Items answered here, hidden until the server's list no longer has them.
    private(set) var answered: Set<UUID> = []
    /// How many things wait on me, for the tab badge and Today. nil = unknown.
    private(set) var count: Int?

    private var waiting: [WaitingItem]?
    private var timer: Task<Void, Never>?
    private weak var app: AppModel?

    func attach(_ app: AppModel) { self.app = app }

    func detach() {
        timer?.cancel()
        state = .idle
        later = []
        answered = []
        waiting = nil
        count = nil
    }

    /// The server's latest list (nil when this server has no waiting lists).
    func received(_ items: [WaitingItem]?) {
        waiting = items
        if let items { answered.formIntersection(items.map(\.id)) }
        recount()
    }

    func open(_ items: [WaitingItem]) -> [WaitingItem] {
        DecisionQueue.order(items.filter { !answered.contains($0.id) }, answering: state.answer?.item.id, later: later)
    }

    func postpone(_ item: WaitingItem) {
        later.removeAll { $0 == item.id }
        later.append(item.id)
    }

    func answer(_ item: WaitingItem, _ kind: Answer.Kind) {
        // The previous answer's time to change is over once the next one is given.
        if case .held(let held) = state, held.item.id != item.id {
            Task {
                await flush()
                guard state.acceptsAnswer else { return }
                hold(item, kind)
            }
        } else {
            hold(item, kind)
        }
    }

    private func hold(_ item: WaitingItem, _ kind: Answer.Kind) {
        guard apply(.choose(Answer(item: item, kind: kind))) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        timer?.cancel()
        timer = Task {
            try? await Task.sleep(for: Self.window)
            guard !Task.isCancelled else { return }
            await send(.windowEnded)
        }
    }

    func undo() {
        timer?.cancel()
        _ = apply(.undo)
    }

    func retry() async { await send(.retry) }

    /// Sends a held answer now (next answer given, app going to the background).
    func flush() async {
        guard case .held = state else { return }
        timer?.cancel()
        let background = UIApplication.shared.beginBackgroundTask(withName: "answer")
        await send(.windowEnded)
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
    }

    private func send(_ event: AnswerEvent) async {
        guard apply(event), case .sending(let answer) = state else { return }
        guard let app, let client = app.client else {
            _ = apply(.failed(.unauthorized))
            return
        }
        do {
            let detail = try await client.send(API.item(answer.item.id))
            try await client.send(API.addItemUpdate(answer.item.id, body: answer.updateBody), idempotencyKey: answer.updateKey)
            let next = answer.nextWaitingOn(createdBy: detail.item.createdBy, me: app.user?.id)
            try await client.send(API.updateItem(answer.item.id, ["waiting_on_id": .optional(next)]), idempotencyKey: answer.clearKey)
            answered.insert(answer.item.id)
            _ = apply(.sent)
            app.didChangeData()
        } catch {
            _ = apply(.failed(error))
        }
    }

    private func apply(_ event: AnswerEvent) -> Bool {
        switch AnswerMachine.transition(state, event) {
        case .move(let next):
            state = next
            recount()
            return true
        case .stay:
            return false
        case .refuse:
            log.warning("answer transition refused")
            return false
        }
    }

    private func recount() { count = waiting.map { open($0).count } }
}

/// The bar that appears after an answer: take it back, or retry when it failed.
struct AnswerBar: View {
    let queue: AnswerQueue

    var body: some View {
        Group {
            switch queue.state {
            case .idle:
                EmptyView()
            case .held(let answer):
                bar(answer.kind == .approve ? "Approved" : "Returned with your note") {
                    Button("Undo") { queue.undo() }.accessibilityIdentifier("answer.undo")
                }
            case .sending:
                bar("Sending") { ProgressView() }
            case .failed(_, let error):
                bar(error.userMessage) {
                    Button("Put back") { queue.undo() }
                    Button("Retry") { Task { await queue.retry() } }
                }
            }
        }
        .animation(Tokens.sheet, value: queue.state)
    }

    private func bar(_ text: String, @ViewBuilder actions: () -> some View) -> some View {
        HStack(spacing: Tokens.s4) {
            Text(text).font(.mBodySmall).foregroundStyle(Tokens.foreground).lineLimit(2)
            Spacer(minLength: 0)
            actions()
                .font(.mBodySmall.weight(.semibold))
                .foregroundStyle(Tokens.signal)
                .frame(minHeight: Tokens.target)
        }
        .padding(.horizontal, Tokens.s5)
        .frame(minHeight: 52)
        .background(Tokens.quiet, in: Capsule())
        .padding(.horizontal, Tokens.gutter)
        .padding(.bottom, Tokens.s2)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
