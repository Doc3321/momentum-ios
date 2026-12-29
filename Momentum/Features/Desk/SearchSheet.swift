import MomentumKit
import SwiftUI

/// Find any task or project, open Settings, and reach what isn't part of every day.
struct SearchSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var opened: Opened?
    @FocusState private var focused: Bool

    struct Opened: Identifiable { let id: UUID }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Tokens.s1) {
                TextField("Search", text: $text)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .padding(.horizontal, Tokens.s4)
                    .frame(minHeight: Tokens.target)
                    .background(Tokens.quiet, in: Capsule())
                    .accessibilityIdentifier("search.text")
                RoundIcon(symbol: "xmark", label: "Close") { dismiss() }
            }
            .padding(.leading, Tokens.gutter).padding(.trailing, Tokens.s2).padding(.top, Tokens.s6).padding(.bottom, Tokens.s1)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let book = app.desk.book { results(book) } else { route(.settings) }
                }
                .padding(.bottom, Tokens.s8)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .overlay(alignment: .bottom) { ToastBar().padding(.bottom, Tokens.s2) }
        .presentationDetents([.large])
        .deskSheet()
        .sheet(item: $opened) { JobSheet(id: $0.id) }
    }

    @ViewBuilder
    private func results(_ book: Book) -> some View {
        let query = text.trimmingCharacters(in: .whitespaces).lowercased()
        let open: (Job) -> Void = { opened = Opened(id: $0.id) }
        if query.isEmpty {
            route(.settings)
            if !book.doneLately.isEmpty {
                ListHeader("Done lately", book.doneLately.count)
                JobList(jobs: book.doneLately, open: open)
            }
            Text("Also here").font(.subheadline.weight(.semibold)).foregroundStyle(Tokens.foreground)
                .frame(maxWidth: .infinity, minHeight: Tokens.target, alignment: .leading).gutter().padding(.top, 6)
            ForEach(Route.allCases.filter { $0 != .settings }) { route($0) }
        } else {
            let projects = book.projects.filter { $0.name.lowercased().contains(query) }
            let routes = Route.allCases.filter { $0.title.lowercased().hasPrefix(query) }
            let jobs = Array(book.search(query).prefix(60))
            ForEach(routes) { route($0) }
            ForEach(projects) { project in
                line("square.stack", project.name) {
                    app.projectPath = [project.id]
                    app.selectedTab = .projects
                    dismiss()
                }
            }
            JobList(jobs: jobs, open: open)
            if jobs.isEmpty, projects.isEmpty, routes.isEmpty { QuietLine("No match.") }
        }
    }

    private func route(_ route: Route) -> some View { line(route.symbol, route.title) { app.sheet = .route(route) } }

    private func line(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Tokens.s3) {
                Image(systemName: symbol).foregroundStyle(Tokens.faint).frame(width: 24).accessibilityHidden(true)
                Text(title).font(.body).foregroundStyle(Tokens.foreground)
                Spacer()
            }
            .gutter().frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
