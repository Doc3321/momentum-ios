import MomentumKit
import SwiftUI

/// Settings: reminder times, the account and server, sign out.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var morningOn = true
    @State private var eveningOn = true
    @State private var morning = Date()
    @State private var evening = Date()
    @State private var confirmSignOut = false
    @State private var notificationsAllowed = true
    @State private var voice = "he-IL"

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: Binding(get: { app.appearance ?? "" }, set: { app.appearance = $0.isEmpty ? nil : $0 })) {
                    Text("System").tag("")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                if app.sharedOnly != true {
                    Picker("Voice language", selection: $voice) {
                        Text("Hebrew").tag("he-IL")
                        Text("English").tag("en-US")
                    }
                    .onChange(of: voice) { _, new in app.prefs.voiceLanguage = new }
                }
            }

            if app.sharedOnly != true, let people = app.desk.book?.people, !people.isEmpty {
                Section {
                    ForEach(people) { PersonNameRow(person: $0) }
                } header: {
                    Text("People")
                } footer: {
                    Text("What you call them here. Only you see it.")
                }
            }

            if app.sharedOnly != true {
                Section {
                    Toggle("Morning planning", isOn: $morningOn)
                    if morningOn { DatePicker("Time", selection: $morning, displayedComponents: .hourAndMinute) }
                    Toggle("Evening review", isOn: $eveningOn)
                    if eveningOn { DatePicker("Time", selection: $evening, displayedComponents: .hourAndMinute) }
                } header: {
                    Text("Reminders")
                } footer: {
                    Text(notificationsAllowed
                         ? "A reminder is skipped when the day is already planned or reviewed."
                         : "Notifications are off for Momentum in iOS Settings.")
                }
            }

            Section("Account") {
                if let user = app.user {
                    LabeledContent("Name", value: user.displayName)
                    LabeledContent("Email", value: user.email)
                    LabeledContent("Time zone", value: user.timezone)
                }
                if let server = app.credentials?.serverURL {
                    LabeledContent("Server", value: server.host() ?? server.absoluteString)
                }
            }

            Section {
                Toggle("Only shared work", isOn: Binding(get: { app.sharedOnly == true }, set: { app.setSharedOnly($0) }))
            } footer: {
                Text("Shows the boards you share and hides your private tasks, habits and journal. Nothing is deleted.")
            }

            Section {
                Button("Sign out", role: .destructive) { confirmSignOut = true }
                    .disabled(app.session == .signingOut)
            } footer: {
                Text("Signing out ends this device's session on the server. To use another server, sign out and enter its address.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Tokens.background)
        .navigationTitle("Settings")
        .confirmationDialog("Sign out of Momentum on this device?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await app.signOut() } }
        }
        .onAppear(perform: load)
        .onChange(of: morningOn) { _, _ in save() }
        .onChange(of: eveningOn) { _, _ in save() }
        .onChange(of: morning) { _, _ in save() }
        .onChange(of: evening) { _, _ in save() }
        .task { if app.sharedOnly != true { notificationsAllowed = await RitualNotifications.requestAuthorization() } }
    }

    private func date(_ time: RitualTime) -> Date {
        Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
    }

    private func time(_ date: Date) -> RitualTime {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return RitualTime(hour: c.hour ?? 0, minute: c.minute ?? 0)
    }

    private func load() {
        voice = app.prefs.voiceLanguage
        let m = app.prefs.morning, e = app.prefs.evening
        morningOn = m != nil
        eveningOn = e != nil
        morning = date(m ?? .defaultMorning)
        evening = date(e ?? .defaultEvening)
    }

    private func save() {
        app.prefs.morning = morningOn ? time(morning) : nil
        app.prefs.evening = eveningOn ? time(evening) : nil
        let prefs = app.prefs
        let tz = app.timeZone
        Task {
            // The plan decides whether today's reminders still apply.
            let plan = try? await app.client?.send(API.plan(app.today))
            await RitualNotifications.reschedule(
                timeZone: tz, morning: prefs.morning, evening: prefs.evening,
                todayPlanned: plan?.isPlanned ?? false, todayReviewed: plan?.isReviewed ?? false
            )
        }
    }
}

/// A nickname for someone I work with: used in every list and understood in a new task.
private struct PersonNameRow: View {
    @Environment(AppModel.self) private var app
    let person: DeskPerson
    @State private var name = ""
    @State private var error: APIError?

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            LabeledContent(person.displayName ?? "Name") {
                TextField("Name", text: $name)
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
                    .onSubmit(save)
            }
            if let error { Text(error.userMessage).font(.footnote).foregroundStyle(Tokens.destructive) }
        }
        .onAppear { name = person.name }
        .onDisappear(perform: save)
    }

    private func save() {
        guard trimmedOrNil(name) != person.name else { return }
        Task { error = await app.desk.rename(person, name) }
    }
}
