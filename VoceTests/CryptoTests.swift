import XCTest
import CryptoKit
@testable import Voce

final class CryptoTests: XCTestCase {
    func testBlake2bKnownAnswer() {
        let digest = Blake2b.hash(Array("abc".utf8))
        XCTAssertEqual(Data(digest).hex, "ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923")
    }

    /// RFC 9106, section 5.3 (Argon2id test vector)
    func testArgon2idRFCVector() {
        let tag = Argon2id.hash(password: [UInt8](repeating: 1, count: 32), salt: [UInt8](repeating: 2, count: 16), secret: [UInt8](repeating: 3, count: 8), associatedData: [UInt8](repeating: 4, count: 12), parameters: .init(iterations: 3, memoryKiB: 32, parallelism: 4, tagLength: 32))
        XCTAssertEqual(Data(tag).hex, "0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659")
    }

    func testSealOpenRoundTrip() throws {
        let alice = Curve25519.KeyAgreement.PrivateKey()
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let ack = VoceCrypto.randomBytes(16)
        let sealed = try VoceCrypto.seal(Data("hello".utf8), ackSecret: ack, from: alice, to: bob.publicKey, spokenKey: nil)
        let opened = try VoceCrypto.open(sealed, with: bob) { _, _ in nil }
        XCTAssertEqual(opened.plaintext, Data("hello".utf8))
        XCTAssertEqual(opened.senderKey, alice.publicKey.rawRepresentation)
        XCTAssertEqual(opened.ackSecret, ack)
        // A third party can't open it.
        let eve = Curve25519.KeyAgreement.PrivateKey()
        XCTAssertThrowsError(try VoceCrypto.open(sealed, with: eve) { _, _ in nil })
    }

    func testSpokenKeyLayer() throws {
        let alice = Curve25519.KeyAgreement.PrivateKey()
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let ctx = VoceCrypto.spokenContext(alice.publicKey.rawRepresentation, bob.publicKey.rawRepresentation)
        let keyA = VoceCrypto.deriveSpokenKey(phrase: "Purple  Otter dances at Noon", context: ctx)
        let keyB = VoceCrypto.deriveSpokenKey(phrase: "purple otter dances at noon", context: ctx)
        XCTAssertEqual(keyA.withUnsafeBytes { Data($0) }, keyB.withUnsafeBytes { Data($0) })

        let sealed = try VoceCrypto.seal(Data("secret".utf8), ackSecret: VoceCrypto.randomBytes(16), from: alice, to: bob.publicKey, spokenKey: keyA)
        let locked = try VoceCrypto.open(sealed, with: bob) { _, _ in nil }
        XCTAssertNil(locked.plaintext)
        XCTAssertNotNil(locked.lockedInner)
        let wrong = VoceCrypto.deriveSpokenKey(phrase: "something else entirely", context: ctx)
        let stillLocked = try VoceCrypto.open(sealed, with: bob) { _, _ in wrong }
        XCTAssertNil(stillLocked.plaintext)
        let unlocked = try VoceCrypto.open(sealed, with: bob) { _, _ in keyB }
        XCTAssertEqual(unlocked.plaintext, Data("secret".utf8))
        XCTAssertTrue(unlocked.usedSpokenKey)
    }

    func testGroupSpokenLayerCarriesGroupID() throws {
        let alice = Curve25519.KeyAgreement.PrivateKey()
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let gid = VoceCrypto.randomBytes(16)
        let key = SymmetricKey(size: .bits256)
        let sealed = try VoceCrypto.seal(Data("hi group".utf8), ackSecret: VoceCrypto.randomBytes(16), from: alice, to: bob.publicKey, spokenKey: key, spokenGroupID: gid)
        var seenGroup: Data?
        let opened = try VoceCrypto.open(sealed, with: bob) { _, g in seenGroup = g; return key }
        XCTAssertEqual(seenGroup, gid)
        XCTAssertEqual(opened.plaintext, Data("hi group".utf8))
    }

    func testMailboxesMatchOnBothSides() {
        let alice = Curve25519.KeyAgreement.PrivateKey()
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let sA = VoceCrypto.pairSecret(me: alice, them: bob.publicKey.rawRepresentation)!
        let sB = VoceCrypto.pairSecret(me: bob, them: alice.publicKey.rawRepresentation)!
        let day = VoceCrypto.dayNumber()
        let fromAlice = VoceCrypto.mailbox(pairSecret: sA, recipient: bob.publicKey.rawRepresentation, day: day)
        let bobWatches = VoceCrypto.mailbox(pairSecret: sB, recipient: bob.publicKey.rawRepresentation, day: day)
        XCTAssertEqual(fromAlice, bobWatches)
        XCTAssertNotEqual(fromAlice, VoceCrypto.mailbox(pairSecret: sB, recipient: bob.publicKey.rawRepresentation, day: day + 1))
    }

    func testEnvelopeProofOfWork() {
        var env = Envelope(id: VoceCrypto.randomBytes(16), mailbox: VoceCrypto.randomBytes(16), expires: UInt32(Date().timeIntervalSince1970 + 3600), hops: 0, ackHash: VoceCrypto.randomBytes(16), nonce: 0, body: Data(repeating: 7, count: 100))
        env.nonce = VoceCrypto.solvePoW(prefix: env.powPrefix, difficulty: VoceCrypto.powDifficulty(bodySize: env.body.count))
        XCTAssertTrue(env.isValid())
        env.body = Data(repeating: 8, count: 100)
        XCTAssertFalse(env.isValid())
    }

    func testSafetyNumberIsSymmetric() {
        let a = VoceCrypto.randomBytes(32), b = VoceCrypto.randomBytes(32)
        let n1 = VoceCrypto.safetyNumber(a, b)
        XCTAssertEqual(n1, VoceCrypto.safetyNumber(b, a))
        XCTAssertEqual(n1.count, 60)
    }

    func testContactCardRoundTrip() {
        let card = ContactCard(key: VoceCrypto.randomBytes(32), name: "Lisa Müller")
        let parsed = ContactCard(url: card.url)
        XCTAssertEqual(parsed, card)
    }

    func testBackupRoundTrip() throws {
        let contents = Backup.Contents(privateKey: VoceCrypto.randomBytes(32), database: Database(), media: ["a.jpg": Data([1, 2, 3])], spokenKeys: [:])
        let file = try Backup.seal(contents, password: "correct horse battery")
        let back = try Backup.open(file, password: "correct horse battery")
        XCTAssertEqual(back.privateKey, contents.privateKey)
        XCTAssertThrowsError(try Backup.open(file, password: "wrong password!"))
    }
}
