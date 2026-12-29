import MomentumKit
import SwiftUI

struct JournalData: LoadableContent {
    var reviews: [Plan]
    var weeks: [Reflection]
    var isEmptyContent: Bool { reviews.isEmpty && weeks.isEmpty }
}

/// Journal: the last weeks' written reviews and recent evening reviews, read back.
struct JournalView: View {
    @Environment(AppModel.self) private var app
    @State private var loader: Loader<JournalData>?

    var body: some View {
        List {
            if let loader {
                LoadView(state: loader.state, emptyMessage: "Your evening reviews and weekly reflections will collect here.",
                         retry: { Task { await loader.load() } }) { data in
                    if !data.weeks.isEmpty {
                        Section {
                            ForEach(data.weeks, id: \.periodStart) { week in weekRow(week) }
                        } header: { SectionLabel(title: "Weekly reviews", count: data.weeks.count) }
                    }
                    if !data.reviews.isEmpty {
                        Section {
                            ForEach(data.reviews, id: \.date) { plan in dayRow(plan) }
                        } header: { SectionLabel(title: "Evenings", count: data.reviews.count) }
                    }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle("Journal")
        .refreshable { await loader?.load() }
        .task {
            if loader == nil { loader = makeLoader() }
            await loader?.load()
        }
    }

    private func weekRow(_ week: Reflection) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text("Week of \(DateText.relative(week.periodStart, today: app.today))")
                .font(.mMeta).foregroundStyle(Tokens.faint)
            entry("Went well", week.wentWell)
            entry("Got in the way", week.didntGoWell)
            entry("Next focus", week.nextFocus)
            entry("From above", week.perspective)
        }
        .padding(.vertical, Tokens.s2)
        .listRowBackground(Color.clear)
    }

    private func dayRow(_ plan: Plan) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            HStack {
                Text(DateText.relative(plan.date, today: app.today)).font(.mMeta).foregroundStyle(Tokens.faint)
                Spacer()
                if let effort = plan.effort {
                    Text("effort \(effort)/5").font(.mCaption).monospacedDigit().foregroundStyle(Tokens.faint)
                }
            }
            if let intention = plan.intention { Text("“\(intention)”").font(.mBody).italic() }
            entry("Did well", plan.reviewWell)
            entry("Fell short", plan.reviewShort)
            entry("Differently", plan.reviewNext)
            entry("Note", plan.shutdownNote)
        }
        .padding(.vertical, Tokens.s2)
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func entry(_ label: String, _ text: String?) -> some View {
        if let text = trimmedOrNil(text) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.mCaption).foregroundStyle(Tokens.muted)
                Text(text).font(.mBodySmall).foregroundStyle(Tokens.foreground)
            }
        }
    }

    private func makeLoader() -> Loader<JournalData> {
        Loader { [app] () async throws(APIError) -> JournalData in
            guard let client = app.client else { throw .unauthorized }
            let today = app.today
            let weekStart = today.startOfWeek(weekStart: app.user?.weekStart ?? 0)
            async let plans = client.result(API.plans(from: today.adding(days: -30), to: today))
            async let w0 = client.result(API.reflection(.week, start: weekStart))
            async let w1 = client.result(API.reflection(.week, start: weekStart.adding(days: -7)))
            async let w2 = client.result(API.reflection(.week, start: weekStart.adding(days: -14)))
            async let w3 = client.result(API.reflection(.week, start: weekStart.adding(days: -21)))
            let reviews = try await plans.get()
                .filter { $0.isReviewed || trimmedOrNil($0.reviewWell) != nil || trimmedOrNil($0.shutdownNote) != nil }
                .sorted { $0.date > $1.date }
            var weeks: [Reflection] = []
            for result in await [w0, w1, w2, w3] {
                if case .success(let reflection) = result, !reflection.isEmpty { weeks.append(reflection) }
            }
            return JournalData(reviews: reviews, weeks: weeks)
        }
    }
}
