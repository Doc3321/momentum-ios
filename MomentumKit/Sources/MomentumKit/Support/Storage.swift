import Foundation
import Security

/// Where the signed-in session lives. The app, widgets and App Intents share it.
public protocol CredentialStore: Sendable {
    func load() -> Credentials?
    func save(_ credentials: Credentials) throws
    func clear()
}

/// The Keychain, in an access group shared with the widget extension (the app
/// group id doubles as a keychain access group on iOS). Readable after first
/// unlock so widgets and Live Activities refresh on a locked phone.
public final class KeychainCredentialStore: CredentialStore {
    private let service: String
    private let account = "device-session"
    private let accessGroup: String?

    public init(service: String = "com.doc3321.momentum.session", accessGroup: String? = SharedContainer.appGroup) {
        self.service = service
        self.accessGroup = accessGroup
    }

    private func query(group: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    public func load() -> Credentials? {
        for group in [accessGroup, nil] {
            var q = query(group: group)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
                return try? MomentumJSON.decoder().decode(Credentials.self, from: data)
            }
            if group == nil { break }
        }
        return nil
    }

    public func save(_ credentials: Credentials) throws {
        let data = try MomentumJSON.encoder().encode(credentials)
        clear()
        var status = add(data, group: accessGroup)
        // Unsigned builds (simulator CI) or a profile without the app group cannot use the
        // shared access group: keep the session in the app's own Keychain instead.
        if status != errSecSuccess, accessGroup != nil { status = add(data, group: nil) }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private func add(_ data: Data, group: String?) -> OSStatus {
        var q = query(group: group)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil)
    }

    public func clear() {
        SecItemDelete(query(group: accessGroup) as CFDictionary)
        SecItemDelete(query(group: nil) as CFDictionary)
    }
}

public struct KeychainError: Error, Equatable {
    public var status: OSStatus
}

/// An in-memory store for tests and previews.
public final class MemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Credentials?

    public init(_ value: Credentials? = nil) { self.value = value }

    public func load() -> Credentials? { lock.withLock { value } }
    public func save(_ credentials: Credentials) throws { lock.withLock { value = credentials } }
    public func clear() { lock.withLock { value = nil } }
}

/// The app group shared by the app and its widget extension.
public enum SharedContainer {
    public static let appGroup = "group.com.doc3321.momentum"

    public static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroup) ?? .standard
    }

    public static var directory: URL {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
}

/// The last good Today data, written by the app and read by widgets and on cold
/// start, so the first frame shows real content even offline.
public struct TodaySnapshot: Codable, Equatable, Sendable {
    public var date: LocalDate
    public var tasks: [TaskItem]
    public var habits: [Habit]
    public var savedAt: Date

    public init(date: LocalDate, tasks: [TaskItem], habits: [Habit], savedAt: Date) {
        self.date = date
        self.tasks = tasks
        self.habits = habits
        self.savedAt = savedAt
    }
}

public enum SnapshotCache {
    static func url(in directory: URL) -> URL { directory.appendingPathComponent("today-snapshot.json") }

    public static func save(_ snapshot: TodaySnapshot, directory: URL = SharedContainer.directory) {
        guard let data = try? MomentumJSON.encoder().encode(snapshot) else { return }
        try? data.write(to: url(in: directory), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Only a snapshot from `today` counts; yesterday's tasks are not today's.
    public static func load(today: LocalDate, directory: URL = SharedContainer.directory) -> TodaySnapshot? {
        guard let data = try? Data(contentsOf: url(in: directory)),
              let snapshot = try? MomentumJSON.decoder().decode(TodaySnapshot.self, from: data),
              snapshot.date == today else { return nil }
        return snapshot
    }

    public static func clear(directory: URL = SharedContainer.directory) {
        try? FileManager.default.removeItem(at: url(in: directory))
    }
}

/// What the lists showed last and what is still to be sent, per account. Read on a cold start and offline.
public struct DeskStore: Sendable {
    private let directory: URL
    private let user: UUID

    public init(user: UUID, directory: URL = SharedContainer.directory) {
        self.user = user
        self.directory = directory
    }

    private func url(_ name: String) -> URL { directory.appendingPathComponent("\(name)-\(user.uuidString.lowercased()).json") }

    private func write(_ value: some Encodable, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        (try? Data(contentsOf: url(name))).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    public func loadBook() -> Book? { read(Book.self, "desk") }
    public func save(_ book: Book) { write(book, "desk") }
    /// Edits outlive a session that ended by itself: signing in again sends them.
    public func loadOutbox() -> Outbox { read(Outbox.self, "outbox").map(Outbox.restored) ?? Outbox() }
    public func save(_ outbox: Outbox) { write(outbox, "outbox") }

    public func clearBook() { try? FileManager.default.removeItem(at: url("desk")) }
    public func clear() {
        clearBook()
        try? FileManager.default.removeItem(at: url("outbox"))
    }
}

/// User preferences shared with widgets: ritual reminder times and the last server address.
public struct AppPreferences {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = SharedContainer.defaults) { self.defaults = defaults }

    public var lastServer: String? {
        get { defaults.string(forKey: "last_server") }
        nonmutating set { defaults.set(newValue, forKey: "last_server") }
    }

    /// nil until it is known for this account.
    public func sharedOnly(user: UUID) -> Bool? { defaults.object(forKey: "shared_only_\(user.uuidString)") as? Bool }
    public func setSharedOnly(_ value: Bool, user: UUID) { defaults.set(value, forKey: "shared_only_\(user.uuidString)") }

    public var morning: RitualTime? {
        get { time("morning", fallback: .defaultMorning) }
        nonmutating set { setTime(newValue, "morning") }
    }

    public var evening: RitualTime? {
        get { time("evening", fallback: .defaultEvening) }
        nonmutating set { setTime(newValue, "evening") }
    }

    /// "light", "dark", or nil for the phone's own setting.
    public var appearance: String? {
        get { defaults.string(forKey: "appearance") }
        nonmutating set { defaults.set(newValue, forKey: "appearance") }
    }

    /// The language I speak a new task in.
    public var voiceLanguage: String {
        get { defaults.string(forKey: "voice_language") ?? "he-IL" }
        nonmutating set { defaults.set(newValue, forKey: "voice_language") }
    }

    /// The project a shared task went to last.
    public var lastProject: UUID? {
        get { defaults.string(forKey: "last_project").flatMap(UUID.init(uuidString:)) }
        nonmutating set { defaults.set(newValue?.uuidString, forKey: "last_project") }
    }

    /// Whose page is open when I work with more than one person.
    public var partner: UUID? {
        get { defaults.string(forKey: "partner").flatMap(UUID.init(uuidString:)) }
        nonmutating set { defaults.set(newValue?.uuidString, forKey: "partner") }
    }

    private func time(_ key: String, fallback: RitualTime) -> RitualTime? {
        if defaults.bool(forKey: "\(key)_off") { return nil }
        guard defaults.object(forKey: "\(key)_hour") != nil else { return fallback }
        return RitualTime(hour: defaults.integer(forKey: "\(key)_hour"), minute: defaults.integer(forKey: "\(key)_minute"))
    }

    private func setTime(_ value: RitualTime?, _ key: String) {
        guard let value else {
            defaults.set(true, forKey: "\(key)_off")
            return
        }
        defaults.set(false, forKey: "\(key)_off")
        defaults.set(value.hour, forKey: "\(key)_hour")
        defaults.set(value.minute, forKey: "\(key)_minute")
    }
}
