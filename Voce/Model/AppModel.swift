import SwiftUI
import CryptoKit
import Observation
import UIKit

struct Database: Codable {
    var myName = ""
    var contacts: [Contact] = []
    var conversations: [Conversation] = []
    var messages: [String: [Message]] = [:]
    var posts: [Post] = []
    var settings = Settings()
    var pendingAcks: [String: PendingAck] = [:]
    var createdAt = Date()
}

@Observable
@MainActor
final class AppModel {
    static let shared = AppModel()

    var db = Database()
    private(set) var hasIdentity = false
    private(set) var myKey = Data()
    var nearbyCount = 0
    var meshVersion = 0
    var activeConversationID: String?
    var reviewToken = 0
    var isLocked = false
    var selectedTab: AppTab = .chats
    var pendingCard: ContactCard?
    var openConversationRequest: String?
    var toast: String?

    @ObservationIgnored var privateKey: Curve25519.KeyAgreement.PrivateKey?
    @ObservationIgnored let mesh = MeshService()
    @ObservationIgnored var relay: RelayStore
    @ObservationIgnored var watch: [Data: Data] = [:]          // mailbox → sender key (or my key for intros)
    @ObservationIgnored var pairSecrets: [Data: SymmetricKey] = [:]
    @ObservationIgnored var spokenKeys: [String: SymmetricKey] = [:]
    @ObservationIgnored private var saveScheduled = false
    @ObservationIgnored var watchDay: UInt32 = 0
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var timer: Timer?

    let rootURL: URL
    let mediaURL: URL
    private let dbURL: URL

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var root = support.appendingPathComponent("Voce", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        rootURL = root
        mediaURL = root.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: mediaURL, withIntermediateDirectories: true)
        dbURL = root.appendingPathComponent("voce.db")
        relay = RelayStore(directory: root)

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-resetVoce") {
            Keychain.deleteAll()
            try? FileManager.default.removeItem(at: dbURL)
        }
        #endif

        if let keyData = Keychain.get("identity.x25519"), let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: keyData) {
            privateKey = key
            myKey = key.publicKey.rawRepresentation
            hasIdentity = true
        }
        if let data = try? Data(contentsOf: dbURL), let decoded = try? PropertyListDecoder().decode(Database.self, from: data) {
            db = decoded
        }
        relay.maxBytes = db.settings.relayStorageMB * 1024 * 1024
        isLocked = db.settings.appLock && hasIdentity
        UIDevice.current.isBatteryMonitoringEnabled = true
        wireMesh()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoData") {
            DemoData.install(into: self)
            DemoData.openScreen(self)
        }
        #endif
    }

    // MARK: - Identity

    var myName: String { db.myName }
    var myCard: ContactCard { ContactCard(key: myKey, name: db.myName) }
    var myID: String { Contact.id(for: myKey) }

    func createIdentity(name: String) {
        let key = Curve25519.KeyAgreement.PrivateKey()
        Keychain.set(key.rawRepresentation, for: "identity.x25519")
        privateKey = key
        myKey = key.publicKey.rawRepresentation
        db = Database()
        db.myName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        hasIdentity = true
        save()
        rebuildWatch()
        startMesh()
    }

    func installRestored(privateKey key: Curve25519.KeyAgreement.PrivateKey, database: Database, spoken: [String: Data]) {
        Keychain.set(key.rawRepresentation, for: "identity.x25519")
        for (account, data) in spoken { Keychain.set(data, for: account) }
        privateKey = key
        myKey = key.publicKey.rawRepresentation
        db = database
        spokenKeys = [:]
        pairSecrets = [:]
        hasIdentity = true
        save()
        rebuildWatch()
        startMesh()
    }

    func rename(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != db.myName else { return }
        db.myName = trimmed
        save()
        var p = Payload(kind: .profile)
        p.card = myCard
        for c in db.contacts where !c.blocked && c.state == .accepted {
            Task { await send(p, to: c.key) }
        }
    }

    /// Deletes the identity, all chats, posts, media and relay data from this device.
    func deleteEverything() {
        mesh.stop()
        Keychain.deleteAll()
        try? FileManager.default.removeItem(at: rootURL)
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: mediaURL, withIntermediateDirectories: true)
        relay.removeAll()
        if let domain = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: domain) }
        db = Database()
        privateKey = nil
        myKey = Data()
        watch = [:]
        pairSecrets = [:]
        spokenKeys = [:]
        hasIdentity = false
        isLocked = false
        selectedTab = .chats
    }

    // MARK: - Persistence

    func save() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }

    func saveNow() {
        saveScheduled = false
        guard hasIdentity else { return }
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        if let data = try? e.encode(db) {
            try? data.write(to: dbURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        relay.saveNow()
    }

    func mediaFile(_ name: String) -> URL { mediaURL.appendingPathComponent(name) }

    func storeMedia(_ data: Data, ext: String) -> String? {
        let name = UUID().uuidString + "." + ext
        do {
            try data.write(to: mediaFile(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return name
        } catch { return nil }
    }

    func deleteMedia(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: mediaFile(name))
    }

    // MARK: - Lifecycle

    func sceneBecameActive() {
        endBackgroundTask()
        guard hasIdentity else { return }
        rebuildWatchIfNeeded()
        relay.prune()
        purgeExpiredMessages()
        if mesh.isRunning { mesh.restart() } else { startMesh() }
        startTimer()
    }

    func sceneEnteredBackground() {
        saveNow()
        if db.settings.appLock { isLocked = true }
        // Give in-flight transfers a moment to finish, then go quiet.
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "voce.mesh") { [weak self] in
            MainActor.assumeIsolated {
                self?.mesh.stop()
                self?.endBackgroundTask()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, UIApplication.shared.applicationState == .background else { return }
                self.mesh.stop()
                self.endBackgroundTask()
            }
        }
        timer?.invalidate()
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    func startMesh() {
        guard hasIdentity else { return }
        rebuildWatch()
        mesh.start()
        startTimer()
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.purgeExpiredMessages()
                self?.rebuildWatchIfNeeded()
            }
        }
    }

    func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            MainActor.assumeIsolated { if self?.toast == text { self?.toast = nil } }
        }
    }

    // MARK: - Lookups

    func contact(_ id: String) -> Contact? { db.contacts.first { $0.id == id } }
    func contact(key: Data) -> Contact? { contact(Contact.id(for: key)) }

    func conversation(_ id: String) -> Conversation? { db.conversations.first { $0.id == id } }

    func updateConversation(_ id: String, _ change: (inout Conversation) -> Void) {
        guard let i = db.conversations.firstIndex(where: { $0.id == id }) else { return }
        change(&db.conversations[i])
        save()
    }

    func updateContact(_ id: String, _ change: (inout Contact) -> Void) {
        guard let i = db.contacts.firstIndex(where: { $0.id == id }) else { return }
        change(&db.contacts[i])
        save()
    }

    func messages(in conversationID: String) -> [Message] { db.messages[conversationID] ?? [] }

    func title(for conversation: Conversation) -> String {
        switch conversation.kind {
        case .direct: return conversation.contactID.flatMap { contact($0)?.displayName } ?? String(localized: "Unknown")
        case .group: return conversation.group?.name ?? String(localized: "Group")
        }
    }

    func name(for key: Data?) -> String {
        guard let key else { return String(localized: "You") }
        if key == myKey { return String(localized: "You") }
        if let c = contact(key: key) { return c.displayName }
        for conv in db.conversations {
            if let m = conv.group?.members.first(where: { $0.key == key }) { return m.name }
        }
        return String(localized: "Unknown")
    }

    var sortedConversations: [Conversation] {
        db.conversations.filter { conv in
            if conv.kind == .direct, let cid = conv.contactID, let c = contact(cid) { return !c.blocked }
            return true
        }
        .sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.lastActivity > b.lastActivity
        }
    }

    var totalUnread: Int { sortedConversations.filter { !$0.muted }.reduce(0) { $0 + $1.unread } }

    var acceptedContacts: [Contact] {
        db.contacts.filter { !$0.blocked && $0.state == .accepted }.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    var lastMessage: (String) -> Message? {
        { [weak self] id in self?.db.messages[id]?.last }
    }

    // MARK: - Relay policy

    var relayAllowed: Bool {
        guard db.settings.relayEnabled else { return false }
        if db.settings.relayOnlyWhileCharging {
            let s = UIDevice.current.batteryState
            return s == .charging || s == .full
        }
        return true
    }

    func setRelayStorage(_ mb: Int) {
        db.settings.relayStorageMB = mb
        relay.maxBytes = mb * 1024 * 1024
        save()
    }
}

enum AppTab: Hashable { case chats, feed, nearby, settings }
