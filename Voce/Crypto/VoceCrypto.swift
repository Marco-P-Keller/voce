import Foundation
import CryptoKit

/// All encryption in Voce uses Apple CryptoKit:
/// X25519 (key agreement), HKDF-SHA256 (key derivation), ChaCha20-Poly1305 (authenticated encryption),
/// HMAC-SHA256 and SHA-256. The optional spoken key is stretched with Argon2id.
enum VoceCrypto {
    static let protocolVersion: UInt8 = 1

    enum CryptoError: Error { case malformed, notForMe, authenticationFailed, spokenKeyRequired }

    // MARK: - Sealing

    struct Opened {
        let senderKey: Data          // sender's X25519 public key (32 bytes)
        let ackSecret: Data          // revealed by the recipient so relays can delete the envelope
        let spokenGroupID: Data?     // set when the spoken layer belongs to a group chat
        let usedSpokenKey: Bool
        let plaintext: Data?         // nil when locked with a spoken key we don't have (or a wrong one)
        let lockedInner: Data?       // still-encrypted inner layer, kept so it can be opened later
    }

    /// Seals `plaintext` for `recipient`.
    /// Layout: version(1) | ephemeral public key(32) | sealed header(32+28) | sealed body
    /// Header carries the sender's public key, so relays never learn who sent a message.
    /// Body key mixes ephemeral-static and static-static agreement (sender authentication).
    /// Body plaintext: flag(1) | ack secret(16) | content (plain, or sealed again with the spoken key).
    static func seal(_ plaintext: Data, ackSecret: Data, from sender: Curve25519.KeyAgreement.PrivateKey, to recipient: Curve25519.KeyAgreement.PublicKey, spokenKey: SymmetricKey?, spokenGroupID: Data? = nil) throws -> Data {
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let ephPub = ephemeral.publicKey.rawRepresentation
        let recPub = recipient.rawRepresentation
        let es = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
        let ss = try sender.sharedSecretFromKeyAgreement(with: recipient)

        let headerKey = es.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephPub + recPub, sharedInfo: Data("voce/header/v1".utf8), outputByteCount: 32)
        let header = try ChaChaPoly.seal(sender.publicKey.rawRepresentation, using: headerKey).combined

        let bodyKey = bodyKeyFrom(es: es, ss: ss, ephPub: ephPub, recPub: recPub, senderPub: sender.publicKey.rawRepresentation)
        precondition(ackSecret.count == 16)
        var inner = Data()
        if let spokenKey {
            inner.append(spokenGroupID == nil ? 1 : 2)
            inner.append(ackSecret)
            if let spokenGroupID { precondition(spokenGroupID.count == 16); inner.append(spokenGroupID) }
            inner.append(try ChaChaPoly.seal(plaintext, using: spokenKey).combined)
        } else {
            inner.append(0)
            inner.append(ackSecret)
            inner.append(plaintext)
        }
        let body = try ChaChaPoly.seal(inner, using: bodyKey).combined

        var out = Data([protocolVersion])
        out.append(ephPub)
        out.append(header)
        out.append(body)
        return out
    }

    static func open(_ sealed: Data, with me: Curve25519.KeyAgreement.PrivateKey, spokenKeyFor: (_ sender: Data, _ groupID: Data?) -> SymmetricKey?) throws -> Opened {
        let bytes = [UInt8](sealed)
        let headerLength = 32 + 12 + 16
        guard bytes.count > 1 + 32 + headerLength + 28, bytes[0] == protocolVersion else { throw CryptoError.malformed }
        let ephPub = Data(bytes[1..<33])
        let header = Data(bytes[33..<(33 + headerLength)])
        let body = Data(bytes[(33 + headerLength)...])
        let eph = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephPub)
        let recPub = me.publicKey.rawRepresentation
        let es = try me.sharedSecretFromKeyAgreement(with: eph)
        let headerKey = es.hkdfDerivedSymmetricKey(using: SHA256.self, salt: ephPub + recPub, sharedInfo: Data("voce/header/v1".utf8), outputByteCount: 32)
        guard let senderPub = try? ChaChaPoly.open(ChaChaPoly.SealedBox(combined: header), using: headerKey) else { throw CryptoError.notForMe }
        let sender = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: senderPub)
        let ss = try me.sharedSecretFromKeyAgreement(with: sender)
        let bodyKey = bodyKeyFrom(es: es, ss: ss, ephPub: ephPub, recPub: recPub, senderPub: senderPub)
        guard let innerData = try? ChaChaPoly.open(ChaChaPoly.SealedBox(combined: body), using: bodyKey) else {
            throw CryptoError.authenticationFailed
        }
        let inner = [UInt8](innerData)
        guard inner.count >= 17 else { throw CryptoError.malformed }
        let flag = inner[0]
        let ack = Data(inner[1..<17])
        if flag == 0 {
            return Opened(senderKey: senderPub, ackSecret: ack, spokenGroupID: nil, usedSpokenKey: false, plaintext: Data(inner[17...]), lockedInner: nil)
        }
        var groupID: Data?
        var rest = Data(inner[17...])
        if flag == 2 {
            guard inner.count >= 33 else { throw CryptoError.malformed }
            groupID = Data(inner[17..<33])
            rest = Data(inner[33...])
        }
        if let key = spokenKeyFor(senderPub, groupID), let plain = try? openSpokenLayer(rest, key: key) {
            return Opened(senderKey: senderPub, ackSecret: ack, spokenGroupID: groupID, usedSpokenKey: true, plaintext: plain, lockedInner: nil)
        }
        return Opened(senderKey: senderPub, ackSecret: ack, spokenGroupID: groupID, usedSpokenKey: true, plaintext: nil, lockedInner: rest)
    }

    static func openSpokenLayer(_ data: Data, key: SymmetricKey) throws -> Data {
        try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: data), using: key)
    }

    private static func bodyKeyFrom(es: SharedSecret, ss: SharedSecret, ephPub: Data, recPub: Data, senderPub: Data) -> SymmetricKey {
        let ikm = es.withUnsafeBytes { Data($0) } + ss.withUnsafeBytes { Data($0) }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: ikm), salt: ephPub + recPub + senderPub, info: Data("voce/body/v1".utf8), outputByteCount: 32)
    }

    // MARK: - Rotating mailbox IDs

    /// Day number (UTC) used for mailbox rotation.
    static func dayNumber(_ date: Date = Date()) -> UInt32 { UInt32(date.timeIntervalSince1970 / 86_400) }

    /// The mailbox a message from `sender` to `recipient` is addressed to on `day`.
    /// Derived from the pair's shared secret, so relays can't link it to either person,
    /// and it changes every day.
    static func mailbox(pairSecret: SymmetricKey, recipient: Data, day: UInt32) -> Data {
        var msg = Data("voce/mailbox/v1".utf8)
        msg.append(recipient)
        withUnsafeBytes(of: day.littleEndian) { msg.append(contentsOf: $0) }
        let mac = HMAC<SHA256>.authenticationCode(for: msg, using: pairSecret)
        return Data(mac).prefix(16)
    }

    /// Mailbox for first contact (before the recipient knows the sender).
    static func introMailbox(recipient: Data, day: UInt32) -> Data {
        var msg = Data("voce/intro/v1".utf8)
        msg.append(recipient)
        withUnsafeBytes(of: day.littleEndian) { msg.append(contentsOf: $0) }
        return Data(SHA256.hash(data: msg)).prefix(16)
    }

    static func pairSecret(me: Curve25519.KeyAgreement.PrivateKey, them: Data) -> SymmetricKey? {
        guard let pub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: them),
              let shared = try? me.sharedSecretFromKeyAgreement(with: pub) else { return nil }
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("voce/pair/v1".utf8), sharedInfo: Data(), outputByteCount: 32)
    }

    // MARK: - Spoken key

    static let spokenKeyMinimumLength = 12

    static func normalizeSpoken(_ phrase: String) -> String {
        phrase.precomposedStringWithCompatibilityMapping
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Derives the second-layer key from a passphrase both people agreed on out loud.
    /// The salt is bound to the conversation (both public keys, or the group ID), so the same phrase
    /// gives a different key in every chat.
    static func deriveSpokenKey(phrase: String, context: Data) -> SymmetricKey {
        let normalized = normalizeSpoken(phrase)
        let salt = [UInt8](Data(SHA256.hash(data: Data("voce/spoken/v1".utf8) + context)).prefix(16))
        let tag = Argon2id.hash(password: Array(normalized.utf8), salt: salt, parameters: .spokenKey)
        return SymmetricKey(data: tag)
    }

    static func spokenContext(_ a: Data, _ b: Data) -> Data {
        a.lexicographicallyPrecedes(b) ? a + b : b + a
    }

    enum Strength: Int { case tooShort, weak, good, strong }

    static func strength(of phrase: String) -> Strength {
        let n = normalizeSpoken(phrase)
        if n.count < spokenKeyMinimumLength { return .tooShort }
        let words = n.split(separator: " ").count
        let unique = Set(n).count
        if words >= 4 || n.count >= 24, unique >= 10 { return .strong }
        if words >= 3 || n.count >= 16, unique >= 7 { return .good }
        return .weak
    }

    // MARK: - Safety number

    /// 60-digit number both people compare to make sure no one swapped keys.
    static func safetyNumber(_ a: Data, _ b: Data) -> String {
        let ordered = a.lexicographicallyPrecedes(b) ? [a, b] : [b, a]
        var digits = ""
        for key in ordered {
            var h = Data(SHA512.hash(data: Data("voce/safety/v1".utf8) + key))
            for _ in 0..<512 { h = Data(SHA512.hash(data: h + key)) }
            let bytes = [UInt8](h)
            for chunk in 0..<6 {
                let o = chunk * 5
                let v = (UInt64(bytes[o]) << 32) | (UInt64(bytes[o + 1]) << 24) | (UInt64(bytes[o + 2]) << 16) | (UInt64(bytes[o + 3]) << 8) | UInt64(bytes[o + 4])
                digits += String(format: "%05llu", v % 100_000)
            }
        }
        return digits
    }

    // MARK: - Proof of work

    /// Leading zero bits required for an envelope. Larger envelopes cost more.
    static func powDifficulty(bodySize: Int) -> Int { bodySize > 64 * 1024 ? 18 : 16 }

    static func powDigest(prefix: Data, nonce: UInt64) -> SHA256.Digest {
        var d = prefix
        withUnsafeBytes(of: nonce.littleEndian) { d.append(contentsOf: $0) }
        return SHA256.hash(data: d)
    }

    static func leadingZeroBits(_ digest: SHA256.Digest) -> Int {
        var count = 0
        for byte in digest {
            if byte == 0 { count += 8; continue }
            count += byte.leadingZeroBitCount
            break
        }
        return count
    }

    static func solvePoW(prefix: Data, difficulty: Int) -> UInt64 {
        var nonce = UInt64.random(in: 0..<UInt64.max / 2)
        while leadingZeroBits(powDigest(prefix: prefix, nonce: nonce)) < difficulty { nonce &+= 1 }
        return nonce
    }

    static func randomBytes(_ n: Int) -> Data {
        var d = Data(count: n)
        d.withUnsafeMutableBytes { _ = SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }
        return d
    }

    static func shortHash(_ data: Data) -> Data { Data(SHA256.hash(data: data)).prefix(16) }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }

    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let b = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(b)
            index = next
        }
        self = data
    }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL: String) {
        var s = base64URL.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        self.init(base64Encoded: s)
    }
}
