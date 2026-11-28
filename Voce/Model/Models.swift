import Foundation

/// What you share to be added: your public key and the name you chose. Nothing else.
struct ContactCard: Codable, Hashable {
    var key: Data
    var name: String

    static let scheme = "voce"

    /// Compact form for QR codes and links: version(1) | key(32) | name (UTF-8, max 48 bytes)
    var encoded: String {
        var d = Data([1])
        d.append(key)
        d.append(Data(name.prefix(32).utf8).prefix(48))
        return d.base64URL
    }

    init(key: Data, name: String) {
        self.key = key
        self.name = name
    }

    init?(encoded: String) {
        guard let d = Data(base64URL: encoded), d.count >= 33, d.first == 1 else { return nil }
        let bytes = [UInt8](d)
        key = Data(bytes[1..<33])
        name = String(decoding: bytes[33...], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = String(localized: "Voce User") }
    }

    var url: URL { URL(string: "\(ContactCard.scheme)://add/\(encoded)")! }

    init?(url: URL) {
        guard url.scheme == ContactCard.scheme, url.host == "add" else { return nil }
        let code = url.pathComponents.dropFirst().first ?? ""
        self.init(encoded: code)
    }

    init?(scanned: String) {
        if let url = URL(string: scanned.trimmingCharacters(in: .whitespacesAndNewlines)), let card = ContactCard(url: url) {
            self = card
        } else {
            return nil
        }
    }

    var id: String { Contact.id(for: key) }
}

struct Contact: Codable, Identifiable, Hashable {
    enum State: String, Codable { case accepted, incoming }

    var id: String
    var key: Data
    var name: String
    var nickname: String?
    var verified: Bool = false
    var blocked: Bool = false
    var state: State = .accepted
    var addedAt: Date = Date()

    var displayName: String {
        if let n = nickname?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
        return name
    }

    var card: ContactCard { ContactCard(key: key, name: name) }

    static func id(for key: Data) -> String { VoceCrypto.shortHash(key).hex }
}

struct GroupInfo: Codable, Hashable {
    var id: Data            // 16 random bytes
    var name: String
    var members: [ContactCard]   // includes me
    var creator: Data
}

struct Conversation: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case direct, group }

    var id: String
    var kind: Kind
    var contactID: String?
    var group: GroupInfo?
    var lastActivity: Date = Date()
    var unread: Int = 0
    var disappearAfter: TimeInterval?
    var muted: Bool = false
    var pinned: Bool = false
    var spokenKeyEnabled: Bool = false
    var spokenKeyConfirmed: Bool = false
    var left: Bool = false

    static func directID(_ contactID: String) -> String { "d:" + contactID }
    static func groupID(_ id: Data) -> String { "g:" + id.hex }

    var spokenKeychainAccount: String { "spoken." + id }
}

struct Message: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case text, image, voice, system }
    enum Status: Int, Codable, Comparable {
        case waiting = 0      // stored on this phone, no one nearby yet
        case sent = 1         // handed to at least one nearby phone
        case delivered = 2    // recipient confirmed
        case read = 3
        static func < (a: Status, b: Status) -> Bool { a.rawValue < b.rawValue }
    }

    var id: String
    var conversationID: String
    var senderKey: Data?          // nil = sent by me
    var kind: Kind
    var text: String?
    var attachment: String?
    var duration: Double?
    var sentAt: Date
    var receivedAt: Date?
    var status: Status = .waiting
    var deliveredTo: [String] = []
    var expiresAt: Date?
    var reactions: [String: String] = [:]   // sender id ("me" or contact id) → emoji
    var replyTo: String?
    var locked: Data?             // inner layer still sealed with a spoken key
    var usedSpokenKey: Bool = false

    var isMine: Bool { senderKey == nil }
}

struct Post: Codable, Identifiable, Hashable {
    var id: String
    var authorKey: Data?          // nil = mine
    var text: String
    var image: String?
    var createdAt: Date
    var likes: [String] = []      // contact ids who liked (my posts)
    var likedByMe: Bool = false
    var audienceGroup: String?    // group conversation id, nil = all contacts
    var recipients: [Data] = []   // for my posts: who received it

    var isMine: Bool { authorKey == nil }
}

/// The plaintext inside every encrypted envelope.
struct Payload: Codable {
    enum Kind: String, Codable {
        case intro, accept, profile
        case text, image, voice, reaction, read, timer
        case groupUpdate, groupLeave
        case post, postLike, postUnlike, postDelete
    }

    var kind: Kind
    var id: String
    var sentAt: Date
    var text: String?
    var blob: Data?
    var duration: Double?
    var groupID: Data?
    var groupName: String?
    var members: [ContactCard]?
    var target: String?
    var targets: [String]?
    var emoji: String?
    var ttl: Double?
    var card: ContactCard?
    var replyTo: String?

    init(kind: Kind, id: String = UUID().uuidString, sentAt: Date = Date()) {
        self.kind = kind
        self.id = id
        self.sentAt = sentAt
    }

    func encoded() throws -> Data {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        return try e.encode(self)
    }

    static func decode(_ data: Data) throws -> Payload {
        try PropertyListDecoder().decode(Payload.self, from: data)
    }
}

struct PendingAck: Codable, Hashable {
    var messageID: String
    var conversationID: String
    var recipientID: String
    var expires: Date
}

struct Settings: Codable, Equatable {
    var readReceipts = true
    var notificationPreviews = false
    var appLock = false
    var relayEnabled = true
    var relayOnlyWhileCharging = false
    var relayStorageMB = 50
    var filterOffensive = true
    var customBlockedWords: [String] = []
    var defaultDisappearing: TimeInterval?
}
