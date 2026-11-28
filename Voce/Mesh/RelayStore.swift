import Foundation

/// Stores encrypted envelopes on disk: the ones this phone carries for others,
/// and its own outgoing ones until they are acknowledged or expire.
@MainActor
final class RelayStore {
    struct Entry: Codable {
        var id: Data
        var mailbox: Data
        var expires: UInt32
        var ackHash: Data
        var size: Int
        var own: Bool
    }

    private struct Index: Codable {
        var entries: [Data: Entry] = [:]
        var seen: [Data: UInt32] = [:]      // envelope id → expiry
        var acks: [Data: UInt32] = [:]      // ack secret → expiry
        var relayedCount = 0
    }

    private let directory: URL
    private let indexURL: URL
    private var index = Index()
    private var saveScheduled = false

    var maxBytes = 50 * 1024 * 1024
    let maxEntries = 4000
    let maxPerMailbox = 300

    init(directory: URL) {
        self.directory = directory.appendingPathComponent("relay", isDirectory: true)
        indexURL = self.directory.appendingPathComponent("index.plist")
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let decoded = try? PropertyListDecoder().decode(Index.self, from: data) {
            index = decoded
        }
        prune()
    }

    // MARK: Queries

    var ids: [Data] { Array(index.entries.keys) }
    var ackSecrets: [Data] { Array(index.acks.keys) }
    var storedForOthersCount: Int { index.entries.values.filter { !$0.own }.count }
    var storedForOthersBytes: Int { index.entries.values.filter { !$0.own }.reduce(0) { $0 + $1.size } }
    var ownCount: Int { index.entries.values.filter { $0.own }.count }
    var relayedCount: Int { index.relayedCount }

    func has(_ id: Data) -> Bool { index.entries[id] != nil }
    func hasSeen(_ id: Data) -> Bool { index.seen[id] != nil || index.entries[id] != nil }
    func isOwn(_ id: Data) -> Bool { index.entries[id]?.own ?? false }
    func knowsAck(_ secret: Data) -> Bool { index.acks[secret] != nil }

    func envelope(_ id: Data) -> Envelope? {
        guard index.entries[id] != nil, let data = try? Data(contentsOf: fileURL(id)) else { return nil }
        return try? PropertyListDecoder().decode(Envelope.self, from: data)
    }

    // MARK: Mutations

    func markSeen(_ id: Data, expires: UInt32) {
        index.seen[id] = expires
        scheduleSave()
    }

    @discardableResult
    func add(_ envelope: Envelope, own: Bool) -> Bool {
        guard index.entries[envelope.id] == nil else { return false }
        if !own {
            let sameMailbox = index.entries.values.filter { $0.mailbox == envelope.mailbox && !$0.own }.count
            if sameMailbox >= maxPerMailbox { return false }
        }
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        guard let data = try? e.encode(envelope) else { return false }
        do {
            try data.write(to: fileURL(envelope.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { return false }
        index.entries[envelope.id] = Entry(id: envelope.id, mailbox: envelope.mailbox, expires: envelope.expires, ackHash: envelope.ackHash, size: envelope.size, own: own)
        index.seen[envelope.id] = envelope.expires
        if !own { index.relayedCount += 1 }
        enforceLimits()
        scheduleSave()
        return true
    }

    /// Records an acknowledgement and deletes the envelope it belongs to.
    /// Returns true if the ack is new.
    @discardableResult
    func addAck(_ secret: Data) -> Bool {
        guard secret.count == 16, index.acks[secret] == nil else { return false }
        let hash = VoceCrypto.shortHash(secret)
        index.acks[secret] = UInt32(Date().timeIntervalSince1970 + Envelope.lifetime)
        for (id, entry) in index.entries where entry.ackHash == hash { remove(id) }
        if index.acks.count > 8000 {
            let oldest = index.acks.sorted { $0.value < $1.value }.prefix(index.acks.count - 8000)
            for (k, _) in oldest { index.acks[k] = nil }
        }
        scheduleSave()
        return true
    }

    func remove(_ id: Data) {
        index.entries[id] = nil
        try? FileManager.default.removeItem(at: fileURL(id))
        scheduleSave()
    }

    func clearOthers() {
        for (id, entry) in index.entries where !entry.own { remove(id) }
    }

    func removeAll() {
        index = Index()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func prune() {
        let now = UInt32(Date().timeIntervalSince1970)
        for (id, entry) in index.entries where entry.expires <= now { remove(id) }
        index.seen = index.seen.filter { $0.value > now }
        index.acks = index.acks.filter { $0.value > now }
        scheduleSave()
    }

    private func enforceLimits() {
        var others = index.entries.values.filter { !$0.own }.sorted { $0.expires < $1.expires }
        var bytes = others.reduce(0) { $0 + $1.size }
        while (bytes > maxBytes || index.entries.count > maxEntries), let first = others.first {
            remove(first.id)
            bytes -= first.size
            others.removeFirst()
        }
    }

    private func fileURL(_ id: Data) -> URL { directory.appendingPathComponent(id.hex) }

    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }

    func saveNow() {
        saveScheduled = false
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        if let data = try? e.encode(index) {
            try? data.write(to: indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}
