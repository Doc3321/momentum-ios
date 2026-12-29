import MomentumKit
import SwiftUI

/// One thing that waits on me, with everything needed to answer it here.
struct DecisionCard: View {
    @Environment(AppModel.self) private var app
    let item: WaitingItem
    let position: Int
    let total: Int
    @State private var detail: ItemDetail?
    @State private var noteOpen = false
    @State private var note = ""
    @FocusState private var noteFocused: Bool

    private var queue: AnswerQueue { app.answers }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            Text(origin).font(.mMeta).foregroundStyle(Tokens.faint)
            Text(item.name)
                .font(.mTitle)
                .foregroundStyle(Tokens.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("decision.title")
            if let reason {
                Text(reason).font(.mBody).foregroundStyle(Tokens.muted).lineLimit(5)
            }
            if noteOpen {
                TextField("What should change?", text: $note, axis: .vertical)
                    .font(.mBody)
                    .lineLimit(2...6)
                    .focused($noteFocused)
                    .padding(Tokens.s3)
                    .background(Tokens.elevated, in: RoundedRectangle(cornerRadius: Tokens.radiusControl, style: .continuous))
                    .accessibilityIdentifier("decision.note")
            }
            buttons.padding(.top, Tokens.s1)
            HStack {
                NavigationLink(value: WorkRoute.item(item.id)) {
                    Text("Open the item").font(.mMeta.weight(.semibold)).foregroundStyle(Tokens.signal).frame(minHeight: Tokens.target)
                }
                .buttonStyle(.plain)
                Spacer()
                if total > 1 {
                    Text("\(position) of \(total)").font(.mMeta).monospacedDigit().foregroundStyle(Tokens.faint)
                }
            }
        }
        .padding(Tokens.s6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.raised, in: RoundedRectangle(cornerRadius: Tokens.radiusPanel, style: .continuous))
        .task(id: item.id) {
            // Who asked and why; the card works without it.
            detail = try? await app.client?.send(API.item(item.id))
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if noteOpen {
            HStack(spacing: Tokens.s2) {
                Button("Return it") {
                    if let text = trimmedOrNil(note) { queue.answer(item, .giveBack(note: String(text.prefix(5000)))) }
                }
                .buttonStyle(.pillProminent)
                .disabled(trimmedOrNil(note) == nil || !queue.state.acceptsAnswer)
                Button("Cancel") { noteOpen = false }.buttonStyle(.pill)
            }
        } else {
            HStack(spacing: Tokens.s2) {
                Button("Approve") { queue.answer(item, .approve) }
                    .buttonStyle(.pillProminent)
                    .accessibilityIdentifier("decision.approve")
                Button("Return") { noteOpen = true; noteFocused = true }
                    .buttonStyle(.pill)
                    .accessibilityIdentifier("decision.return")
                if total > 1 {
                    Button("Later") { withAnimation(Tokens.sheet) { queue.postpone(item) } }.buttonStyle(.pill)
                }
            }
            .disabled(!queue.state.acceptsAnswer)
        }
    }

    private var origin: String {
        var parts = [item.boardName]
        if let since = item.waitingSince { parts.append("asked \(since.formatted(.relative(presentation: .named)))") }
        if let due = item.dueDate { parts.append("due \(DateText.relative(due, today: app.today).lowercased())") }
        return parts.joined(separator: ", ")
    }

    /// The last update, or the item's description.
    private var reason: String? {
        guard let detail, detail.item.id == item.id else { return nil }
        if let last = detail.updates.max(by: { $0.createdAt < $1.createdAt }) {
            return [last.author.displayName, last.body].compactMap { $0 }.joined(separator: ": ")
        }
        return trimmedOrNil(detail.description)
    }
}
