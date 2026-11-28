import Foundation
import CryptoKit
import MultipeerConnectivity

/// Store-and-forward sync between nearby phones.
///
/// 1. When two phones connect, each offers the IDs of the envelopes it carries and the
///    acknowledgements it knows.
/// 2. Each side requests what it hasn't seen yet.
/// 3. An envelope addressed to one of my mailboxes is opened; I publish its ack so every relay deletes it.
/// 4. Anything else is stored (if relaying is on) and offered to the next phone I meet.
extension AppModel {
    func wireMesh() {
        mesh.onPeersChanged = { [weak self] count in
            self?.nearbyCount = count
            self?.meshVersion += 1
        }
        mesh.onPeerConnected = { [weak self] peer in self?.greet(peer) }
        mesh.onFrame = { [weak self] frame, peer in self?.handle(frame, from: peer) }
    }

    private func greet(_ peer: MCPeerID) {
        mesh.send(.hello(Hello(version: 1, relays: relayAllowed)), to: [peer])
        let ids = relay.ids
        for chunk in stride(from: 0, to: ids.count, by: 500) {
            mesh.send(.inventory(Array(ids[chunk..<min(chunk + 500, ids.count)])), to: [peer])
        }
        let acks = relay.ackSecrets
        for chunk in stride(from: 0, to: acks.count, by: 1000) {
            mesh.send(.acks(Array(acks[chunk..<min(chunk + 1000, acks.count)])), to: [peer])
        }
    }

    private func handle(_ frame: Frame, from peer: MCPeerID) {
        switch frame {
        case .hello:
            break
        case .inventory(let ids):
            let wanted = ids.prefix(2000).filter { $0.count == 16 && !relay.hasSeen($0) }
            if !wanted.isEmpty { mesh.send(.request(Array(wanted)), to: [peer]) }
        case .request(let ids):
            for id in ids.prefix(2000) {
                guard let env = relay.envelope(id) else { continue }
                mesh.send(.envelope(env), to: [peer])
                if relay.isOwn(id) { markHandedOff(ackHash: env.ackHash) }
            }
        case .envelope(let env):
            receiveEnvelope(env, from: peer)
        case .acks(let secrets):
            var fresh: [Data] = []
            for s in secrets.prefix(10_000) where relay.addAck(s) {
                fresh.append(s)
                processAck(s)
            }
            if !fresh.isEmpty { mesh.broadcast(.acks(fresh), except: peer) }
        }
        meshVersion += 1
    }

    private func receiveEnvelope(_ env: Envelope, from peer: MCPeerID) {
        guard !relay.hasSeen(env.id), env.isValid() else { return }
        if watch[env.mailbox] != nil, open(env) {
            relay.markSeen(env.id, expires: env.expires)
            return
        }
        relay.markSeen(env.id, expires: env.expires)
        guard relayAllowed, env.hops < Envelope.maxHops else { return }
        var forwarded = env
        forwarded.hops += 1
        if relay.add(forwarded, own: false) {
            mesh.broadcast(.inventory([forwarded.id]), except: peer)
        }
    }

    private func markHandedOff(ackHash: Data) {
        guard let pending = db.pendingAcks[ackHash.hex] else { return }
        updateMessage(pending.messageID, in: pending.conversationID) { m in
            if m.status < .sent { m.status = .sent }
        }
    }

    func processAck(_ secret: Data) {
        let hash = VoceCrypto.shortHash(secret).hex
        guard let pending = db.pendingAcks.removeValue(forKey: hash) else { return }
        updateMessage(pending.messageID, in: pending.conversationID) { m in
            if !m.deliveredTo.contains(pending.recipientID) { m.deliveredTo.append(pending.recipientID) }
            if m.status < .delivered { m.status = .delivered }
        }
        if pending.conversationID != "feed" {
            ReviewMoments.shared.record(.firstDelivered, model: self)
        }
        save()
    }

    // MARK: - Mailboxes

    func pairSecret(for key: Data) -> SymmetricKey? {
        if let s = pairSecrets[key] { return s }
        guard let privateKey, let s = VoceCrypto.pairSecret(me: privateKey, them: key) else { return nil }
        pairSecrets[key] = s
        return s
    }

    /// Everyone who may write to me: contacts (not blocked) and members of my groups.
    var correspondents: [Data] {
        var keys = Set(db.contacts.filter { !$0.blocked }.map(\.key))
        for conv in db.conversations where conv.kind == .group && !conv.left {
            for m in conv.group?.members ?? [] where m.key != myKey { keys.insert(m.key) }
        }
        return Array(keys)
    }

    func rebuildWatchIfNeeded() {
        if VoceCrypto.dayNumber() != watchDay { rebuildWatch() }
    }

    func rebuildWatch() {
        guard hasIdentity else { return }
        let today = VoceCrypto.dayNumber()
        watchDay = today
        var w: [Data: Data] = [:]
        let days = (today - 15)...(today + 1)
        for key in correspondents {
            guard let secret = pairSecret(for: key) else { continue }
            for d in days { w[VoceCrypto.mailbox(pairSecret: secret, recipient: myKey, day: d)] = key }
        }
        for d in days { w[VoceCrypto.introMailbox(recipient: myKey, day: d)] = myKey }
        watch = w
    }

    // MARK: - Sending

    /// Encrypts a payload for one recipient, adds proof of work and puts it into the outbox.
    func send(_ payload: Payload, to key: Data, conversationID: String? = nil, trackMessage: String? = nil, intro: Bool = false, spoken: (SymmetricKey, Data?)? = nil) async {
        guard let privateKey, let recipient = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: key), let plain = try? payload.encoded() else { return }
        let ack = VoceCrypto.randomBytes(16)
        guard let body = try? VoceCrypto.seal(plain, ackSecret: ack, from: privateKey, to: recipient, spokenKey: spoken?.0, spokenGroupID: spoken?.1) else { return }
        guard body.count <= Envelope.maxBodySize else { return }
        let day = VoceCrypto.dayNumber()
        let mailbox: Data
        if intro {
            mailbox = VoceCrypto.introMailbox(recipient: key, day: day)
        } else {
            guard let secret = pairSecret(for: key) else { return }
            mailbox = VoceCrypto.mailbox(pairSecret: secret, recipient: key, day: day)
        }
        var env = Envelope(id: VoceCrypto.randomBytes(16), mailbox: mailbox, expires: UInt32(Date().timeIntervalSince1970 + Envelope.lifetime), hops: 0, ackHash: VoceCrypto.shortHash(ack), nonce: 0, body: body)
        let prefix = env.powPrefix
        let difficulty = VoceCrypto.powDifficulty(bodySize: body.count)
        env.nonce = await Task.detached(priority: .userInitiated) { VoceCrypto.solvePoW(prefix: prefix, difficulty: difficulty) }.value
        guard hasIdentity else { return }
        if let trackMessage, let conversationID {
            db.pendingAcks[env.ackHash.hex] = PendingAck(messageID: trackMessage, conversationID: conversationID, recipientID: Contact.id(for: key), expires: env.expiryDate)
        }
        relay.add(env, own: true)
        mesh.broadcast(.inventory([env.id]))
        meshVersion += 1
        save()
    }

    // MARK: - Receiving

    /// Returns true if the envelope was for me.
    private func open(_ env: Envelope) -> Bool {
        guard let privateKey else { return false }
        let opened: VoceCrypto.Opened
        do {
            opened = try VoceCrypto.open(env.body, with: privateKey) { [weak self] sender, groupID in
                guard let self else { return nil }
                if let groupID { return self.spokenKey(for: Conversation.groupID(groupID)) }
                return self.spokenKey(for: Conversation.directID(Contact.id(for: sender)))
            }
        } catch {
            return false
        }
        if relay.addAck(opened.ackSecret) { mesh.broadcast(.acks([opened.ackSecret])) }

        if let c = contact(key: opened.senderKey), c.blocked { return true }
        if let plain = opened.plaintext, let payload = try? Payload.decode(plain) {
            receive(payload, from: opened.senderKey, usedSpokenKey: opened.usedSpokenKey)
        } else if let locked = opened.lockedInner {
            storeLocked(locked, from: opened.senderKey, groupID: opened.spokenGroupID, envelopeID: env.id)
        }
        return true
    }
}
