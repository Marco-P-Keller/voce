import Foundation
import CryptoKit

/// What relays see and store: an opaque, encrypted envelope.
/// No sender, no recipient name, no content. Only a rotating mailbox ID, an expiry date,
/// a hash that lets the recipient's acknowledgement delete it, and a proof of work.
struct Envelope: Codable, Hashable {
    static let maxBodySize = 300 * 1024
    static let lifetime: TimeInterval = 14 * 86_400
    static let maxHops: UInt8 = 12

    var id: Data          // 16 random bytes, used for de-duplication
    var mailbox: Data     // 16 bytes, rotates daily
    var expires: UInt32   // unix time
    var hops: UInt8
    var ackHash: Data     // SHA-256(ack secret) prefix, 16 bytes
    var nonce: UInt64
    var body: Data

    var powPrefix: Data {
        var d = Data("voce/pow/v1".utf8)
        d.append(id)
        d.append(mailbox)
        withUnsafeBytes(of: expires.littleEndian) { d.append(contentsOf: $0) }
        d.append(ackHash)
        d.append(Data(SHA256.hash(data: body)))
        return d
    }

    var expiryDate: Date { Date(timeIntervalSince1970: TimeInterval(expires)) }

    func isValid(now: Date = Date()) -> Bool {
        guard id.count == 16, mailbox.count == 16, ackHash.count == 16 else { return false }
        guard body.count <= Envelope.maxBodySize, hops <= Envelope.maxHops else { return false }
        let t = now.timeIntervalSince1970
        guard TimeInterval(expires) > t, TimeInterval(expires) < t + Envelope.lifetime + 86_400 else { return false }
        let digest = VoceCrypto.powDigest(prefix: powPrefix, nonce: nonce)
        return VoceCrypto.leadingZeroBits(digest) >= VoceCrypto.powDifficulty(bodySize: body.count)
    }

    var size: Int { body.count + 80 }
}

struct Hello: Codable {
    var version: Int
    var relays: Bool
}

/// Messages exchanged between two nearby phones.
enum Frame: Codable {
    case hello(Hello)
    case inventory([Data])     // envelope IDs I can offer
    case request([Data])       // envelope IDs I'd like
    case envelope(Envelope)
    case acks([Data])          // ack secrets: "this message arrived, you can delete it"

    func encoded() -> Data? {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        return try? e.encode(self)
    }

    static func decode(_ data: Data) -> Frame? {
        try? PropertyListDecoder().decode(Frame.self, from: data)
    }
}
