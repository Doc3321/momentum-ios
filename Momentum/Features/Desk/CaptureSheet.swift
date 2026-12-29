import MomentumKit
import SwiftUI

/// What a new task starts with, from the screen it was opened on.
struct CapturePreset: Hashable {
    var person: UUID?
    var project: UUID?
    var speak = false
}

/// A new task in one line. Who, when and where are read from the sentence, and each can be tapped to change.
struct CaptureSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let preset: CapturePreset
    @State private var text = ""
    @State private var menu: Menu?
    // What was chosen by hand wins over the sentence.
    @State private var person: Choice<UUID>?
    @State private var due: Choice<LocalDate>?
    @State private var project: Choice<UUID>?
    @State private var dictation = Dictation()
    @FocusState private var focused: Bool

    enum Menu { case due, project }
    /// Chosen by hand: a value, or explicitly nothing.
    struct Choice<Value: Equatable>: Equatable { var value: Value? }

    private struct Reading {
        var title: String
        /// nil: me.
        var person: DeskPerson?
        var project: DeskProject?
        var due: LocalDate?
    }

    var body: some View {
        FittedSheet {
            if let book = app.desk.book {
                let now = reading(book)
                VStack(alignment: .leading, spacing: 0) {
                    line(now)
                    if let hint = dictation.hint { Text(hint).font(.footnote).foregroundStyle(Tokens.faint).gutter().padding(.bottom, Tokens.s1) }
                    options(now, book)
                }
            } else {
                QuietLine("Your lists are still loading.")
            }
        }
        .onAppear {
            if preset.speak { dictation.start(language: app.prefs.voiceLanguage, after: text) } else { focused = true }
        }
        .onDisappear { dictation.stop() }
        .onChange(of: dictation.text) { _, spoken in if let spoken { text = spoken } }
    }

    private func reading(_ book: Book) -> Reading {
        let line = CaptureLine.read(text, book: book, days: app.desk.days)
        let who = person.map(\.value) ?? line.person ?? preset.person
        var home = project.map(\.value) ?? line.project ?? preset.project
        // Another person can only hold it inside a project they are in.
        if let who, home.flatMap({ book.project($0)?.memberIds.contains(who) }) != true {
            home = Draft.home(for: who, in: book, last: app.prefs.lastProject)
        }
        return Reading(title: line.title, person: home == nil ? nil : book.person(who), project: book.project(home), due: due.map(\.value) ?? line.due)
    }

    private func line(_ now: Reading) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            TextField(now.person.map { "What should \($0.inSentence) do?" } ?? "What needs doing?", text: $text, axis: .vertical)
                .font(.title3)
                .lineLimit(1...6)
                .focused($focused)
                .submitLabel(.done)
                .padding(.vertical, 10)
                .onChange(of: text) { _, new in
                    if new.contains("\n") { text = new.replacing("\n", with: " "); add() }
                }
                .accessibilityIdentifier("capture.text")
            Button {
                dictation.listening ? dictation.stop() : dictation.start(language: app.prefs.voiceLanguage, after: text)
            } label: {
                Image(systemName: dictation.listening ? "waveform" : "mic")
                    .foregroundStyle(dictation.listening ? Tokens.destructive : Tokens.foreground)
                    .symbolEffect(.variableColor, isActive: dictation.listening)
                    .frame(width: Tokens.target, height: Tokens.target).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dictation.listening ? "Stop listening" : "Speak")
            Button(action: add) {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(Tokens.onSignal)
                    .frame(width: 38, height: 38).background(Tokens.signal, in: Circle())
                    .opacity(now.title.isEmpty ? 0.4 : 1)
                    .frame(width: Tokens.target, height: Tokens.target)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add")
            .accessibilityIdentifier("capture.add")
        }
        .padding(.leading, Tokens.s5).padding(.trailing, Tokens.s2)
    }

    @ViewBuilder
    private func options(_ now: Reading, _ book: Book) -> some View {
        switch menu {
        case .due:
            HStack(spacing: 0) { back; WhenPicker(days: app.desk.days, due: now.due) { due = Choice(value: $0); show(nil) } }
        case .project:
            HStack(spacing: 0) {
                back
                ProjectPicker(projects: book.projects.filter(\.canWrite), chosen: now.project?.id) { id in
                    project = Choice(value: id)
                    // Private means mine.
                    if id == nil { person = Choice(value: nil) }
                    show(nil)
                }
            }
        case nil:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let other = app.desk.partner, Draft.home(for: other.id, in: book, last: nil) != nil {
                        chip(now.person != nil, action: {
                            person = Choice(value: now.person == nil ? other.id : nil)
                            if now.person == nil, project?.value == nil { project = nil }
                        }) {
                            if let person = now.person { Initial(text: person.initial, mine: true, size: 20) }
                            Text(now.person?.short ?? "You")
                        }
                        .accessibilityLabel(now.person.map { "For \($0.short). Tap for you" } ?? "For you. Tap for \(other.short)")
                        .accessibilityIdentifier("capture.who")
                    }
                    chip(now.due != nil, action: { show(.due) }) {
                        Image(systemName: "calendar").font(.footnote)
                        Text(DeskText.when(now.due, app.desk.days))
                    }
                    if !book.projects.isEmpty {
                        chip(now.project != nil, action: { show(.project) }) {
                            Image(systemName: now.project == nil ? "lock" : "square.stack").font(.footnote)
                            Text(now.project?.name ?? "Only you")
                        }
                        .accessibilityLabel(now.project.map { "In \($0.name)" } ?? "No project, only you see it")
                    }
                }
                .padding(.horizontal, Tokens.s4)
            }
        }
    }

    private var back: some View {
        Button { show(nil) } label: {
            Image(systemName: "chevron.left").foregroundStyle(Tokens.muted).frame(width: Tokens.target, height: Tokens.target).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
    }

    private func show(_ next: Menu?) { withAnimation(Tokens.quick) { menu = next } }

    /// Tinted when it says something other than the default.
    private func chip(_ set: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { label() }
                .font(set ? .subheadline.weight(.semibold) : .subheadline)
                .foregroundStyle(set ? Tokens.signal : Tokens.foreground)
                .padding(.horizontal, 13)
                .frame(minHeight: 36)
                .background(set ? Tokens.signalSoft : Tokens.quiet, in: Capsule())
                .frame(minHeight: Tokens.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func add() {
        guard let book = app.desk.book else { return }
        let now = reading(book)
        guard !now.title.isEmpty else { focused = true; return }
        dictation.stop()
        let id = UUID(), title = String(now.title.prefix(300))
        let when = now.due.map { ", \(DeskText.when($0, app.desk.days, inSentence: true))" } ?? ""
        let edit: Edit, label: String
        if let project = now.project {
            app.prefs.lastProject = project.id
            edit = .addItem(id: id, project: project.id, title: title, owners: [now.person?.id ?? book.me], due: now.due)
            label = now.person.map { "For \($0.inSentence), \(project.name)" } ?? "Added to \(project.name)"
        } else {
            edit = .addTask(id: id, title: title, due: now.due)
            label = "Added"
        }
        withAnimation(Tokens.glide) { app.desk.act(label + when, [edit]) }
        dismiss()
    }
}
