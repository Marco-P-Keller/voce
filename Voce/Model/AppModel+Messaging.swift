import Foundation
import CryptoKit

extension AppModel {
    // MARK: - Spoken keys

    func spokenKey(for conversationID: String) -> SymmetricKey? {
        if let k = spokenKeys[conversationID] { return k }
        guard let conv = conversation(conversationID), conv.spokenKeyEnabled, let data = Keychain.get(conv.spokenKeychainAccount) else { return nil }
        let k = SymmetricKey(data: data)
        spokenKeys[conversationID] = k
        return k
    }

    func spokenContext(for conv: Conversation) -> Data? {
        switch conv.kind {
        case .group: return conv.group?.id
        case .direct:
            guard let cid = conv.contactID, let c = contact(cid) else { return nil }
            return VoceCrypto.spokenContext(myKey, c.key)
        }
    }

    /// Derives the key (Argon2id, off the main thread) and stores it in the Keychain.
    func setSpokenKey(_ phrase: String, for conversationID: String) async {
        guard let conv = conversation(conversationID), let context = spokenContext(for: conv) else { return }
        let key = await Task.detached(priority: .userInitiated) { VoceCrypto.deriveSpokenKey(phrase: phrase, context: context) }.value
        Keychain.set(key.withUnsafeBytes { Data($0) }, for: conv.spokenKeychainAccount)
        spokenKeys[conversationID] = key
        updateConversation(conversationID) {
            $0.spokenKeyEnabled = true
            $0.spokenKeyConfirmed = false
        }
        addSystemMessage(String(localized: "Spoken key turned on. New messages are encrypted twice."), to: conversationID)
        unlockMessages(in: conversationID)
    }

    func removeSpokenKey(for conversationID: String) {
        guard let conv = conversation(conversationID) else { return }
        Keychain.delete(conv.spokenKeychainAccount)
        spokenKeys[conversationID] = nil
        updateConversation(conversationID) {
            $0.spokenKeyEnabled = false
            $0.spokenKeyConfirmed = false
        }
        addSystemMessage(String(localized: "Spoken key turned off."), to: conversationID)
    }

    func lockedCount(in conversationID: String) -> Int {
        messages(in: conversationID).filter { $0.locked != nil }.count
    }

    /// Tries to open messages that arrived sealed with a spoken key.
    func unlockMessages(in conversationID: String) {
        guard let key = spokenKey(for: conversationID) else { return }
        let locked = messages(in: conversationID).filter { $0.locked != nil }
        var opened = 0
        for m in locked {
            guard let sealed = m.locked, let sender = m.senderKey,
                  let plain = try? VoceCrypto.openSpokenLayer(sealed, key: key),
                  let payload = try? Payload.decode(plain) else { continue }
            db.messages[conversationID]?.removeAll { $0.id == m.id }
            receive(payload, from: sender, usedSpokenKey: true)
            opened += 1
        }
        if opened > 0 { save() }
    }

    func storeLocked(_ sealed: Data, from sender: Data, groupID: Data?, envelopeID: Data) {
        let convID: String
        if let groupID {
            convID = Conversation.groupID(groupID)
            guard conversation(convID) != nil else { return }
        } else {
            guard let c = contact(key: sender) else { return }
            convID = ensureDirectConversation(c.id).id
        }
        let id = "locked-" + envelopeID.hex
        guard !messages(in: convID).contains(where: { $0.id == id }) else { return }
        var m = Message(id: id, conversationID: convID, senderKey: sender, kind: .text, text: nil, sentAt: Date())
        m.locked = sealed
        m.receivedAt = Date()
        append(m, to: convID)
        bumpUnread(convID)
        Notifier.shared.notify(title: notificationTitle(for: convID, sender: sender), body: String(localized: "Locked message. Enter your spoken key to read it."), conversationID: convID, model: self)
    }

    // MARK: - Conversations

    @discardableResult
    func ensureDirectConversation(_ contactID: String) -> Conversation {
        let id = Conversation.directID(contactID)
        if let c = conversation(id) { return c }
        var conv = Conversation(id: id, kind: .direct, contactID: contactID)
        conv.disappearAfter = db.settings.defaultDisappearing
        db.conversations.append(conv)
        save()
        return conv
    }

    func append(_ message: Message, to conversationID: String) {
        db.messages[conversationID, default: []].append(message)
        updateConversation(conversationID) { $0.lastActivity = max($0.lastActivity, message.receivedAt ?? message.sentAt) }
        save()
    }

    func updateMessage(_ id: String, in conversationID: String, _ change: (inout Message) -> Void) {
        guard let i = db.messages[conversationID]?.firstIndex(where: { $0.id == id }) else { return }
        change(&db.messages[conversationID]![i])
        save()
    }

    func addSystemMessage(_ text: String, to conversationID: String) {
        let m = Message(id: UUID().uuidString, conversationID: conversationID, senderKey: nil, kind: .system, text: text, sentAt: Date(), status: .read)
        append(m, to: conversationID)
    }

    private func bumpUnread(_ conversationID: String) {
        guard activeConversationID != conversationID else { return }
        updateConversation(conversationID) { $0.unread += 1 }
    }

    func markRead(_ conversationID: String) {
        updateConversation(conversationID) { $0.unread = 0 }
        guard let conv = conversation(conversationID), conv.kind == .direct, db.settings.readReceipts,
              let cid = conv.contactID, let c = contact(cid), c.state == .accepted, !c.blocked else { return }
        let unreadIncoming = messages(in: conversationID).filter { !$0.isMine && $0.kind != .system && $0.locked == nil && $0.status != .read }
        guard !unreadIncoming.isEmpty else { return }
        for m in unreadIncoming { updateMessage(m.id, in: conversationID) { $0.status = .read } }
        var p = Payload(kind: .read)
        p.targets = unreadIncoming.map(\.id)
        Task { await send(p, to: c.key) }
    }

    /// Recipients of a conversation, excluding me.
    func recipients(of conv: Conversation) -> [Data] {
        switch conv.kind {
        case .direct:
            guard let cid = conv.contactID, let c = contact(cid), !c.blocked else { return [] }
            return [c.key]
        case .group:
            guard !conv.left else { return [] }
            return (conv.group?.members ?? []).map(\.key).filter { $0 != myKey && contact(key: $0)?.blocked != true }
        }
    }

    private func spokenTuple(_ conv: Conversation) -> (SymmetricKey, Data?)? {
        guard let key = spokenKey(for: conv.id) else { return nil }
        return (key, conv.kind == .group ? conv.group?.id : nil)
    }

    // MARK: - Sending messages

    func sendText(_ text: String, in conversationID: String, replyTo: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var p = Payload(kind: .text)
        p.text = String(trimmed.prefix(4000))
        p.replyTo = replyTo
        deliver(p, kind: .text, in: conversationID, attachment: nil)
    }

    func sendImage(_ jpeg: Data, caption: String?, in conversationID: String) {
        guard let file = storeMedia(jpeg, ext: "jpg") else { return }
        var p = Payload(kind: .image)
        p.blob = jpeg
        p.text = caption
        deliver(p, kind: .image, in: conversationID, attachment: file)
    }

    func sendVoice(_ audio: Data, duration: Double, in conversationID: String) {
        guard let file = storeMedia(audio, ext: "m4a") else { return }
        var p = Payload(kind: .voice)
        p.blob = audio
        p.duration = duration
        deliver(p, kind: .voice, in: conversationID, attachment: file)
    }

    private func deliver(_ payload: Payload, kind: Message.Kind, in conversationID: String, attachment: String?) {
        guard let conv = conversation(conversationID) else { return }
        var p = payload
        if conv.kind == .group { p.groupID = conv.group?.id }
        p.ttl = conv.disappearAfter
        var m = Message(id: p.id, conversationID: conversationID, senderKey: nil, kind: kind, text: p.text, attachment: attachment, duration: p.duration, sentAt: p.sentAt)
        m.replyTo = p.replyTo
        m.usedSpokenKey = conv.spokenKeyEnabled
        if let ttl = conv.disappearAfter { m.expiresAt = Date().addingTimeInterval(ttl) }
        append(m, to: conversationID)
        let spoken = spokenTuple(conv)
        for key in recipients(of: conv) {
            Task { await send(p, to: key, conversationID: conversationID, trackMessage: m.id, spoken: spoken) }
        }
        let sentCount = UserDefaults.standard.integer(forKey: "voce.sentCount") + 1
        UserDefaults.standard.set(sentCount, forKey: "voce.sentCount")
        if sentCount == 30 { ReviewMoments.shared.record(.chatty, model: self) }
    }

    func react(_ emoji: String?, to messageID: String, in conversationID: String) {
        guard let conv = conversation(conversationID) else { return }
        updateMessage(messageID, in: conversationID) { m in
            if let emoji, m.reactions["me"] != emoji { m.reactions["me"] = emoji } else { m.reactions["me"] = nil }
        }
        var p = Payload(kind: .reaction)
        p.target = messageID
        p.emoji = messages(in: conversationID).first { $0.id == messageID }?.reactions["me"] ?? ""
        if conv.kind == .group { p.groupID = conv.group?.id }
        let spoken = spokenTuple(conv)
        for key in recipients(of: conv) { Task { await send(p, to: key, spoken: spoken) } }
    }

    func deleteMessage(_ messageID: String, in conversationID: String) {
        if let m = messages(in: conversationID).first(where: { $0.id == messageID }) { deleteMedia(m.attachment) }
        db.messages[conversationID]?.removeAll { $0.id == messageID }
        save()
    }

    func setDisappearing(_ ttl: TimeInterval?, in conversationID: String) {
        guard let conv = conversation(conversationID) else { return }
        updateConversation(conversationID) { $0.disappearAfter = ttl }
        addSystemMessage(DisappearingOption.describe(ttl), to: conversationID)
        var p = Payload(kind: .timer)
        p.ttl = ttl
        if conv.kind == .group { p.groupID = conv.group?.id }
        for key in recipients(of: conv) { Task { await send(p, to: key) } }
    }

    func purgeExpiredMessages() {
        let now = Date()
        var changed = false
        for (convID, list) in db.messages {
            let expired = list.filter { ($0.expiresAt ?? .distantFuture) <= now }
            guard !expired.isEmpty else { continue }
            for m in expired { deleteMedia(m.attachment) }
            db.messages[convID] = list.filter { ($0.expiresAt ?? .distantFuture) > now }
            changed = true
        }
        let ackNow = Date()
        let before = db.pendingAcks.count
        db.pendingAcks = db.pendingAcks.filter { $0.value.expires > ackNow }
        if changed || before != db.pendingAcks.count { save() }
    }

    func deleteConversation(_ conversationID: String) {
        for m in messages(in: conversationID) { deleteMedia(m.attachment) }
        db.messages[conversationID] = nil
        if let conv = conversation(conversationID) {
            Keychain.delete(conv.spokenKeychainAccount)
            if conv.kind == .group, !conv.left {
                var p = Payload(kind: .groupLeave)
                p.groupID = conv.group?.id
                for key in recipients(of: conv) { Task { await send(p, to: key) } }
            }
        }
        spokenKeys[conversationID] = nil
        db.conversations.removeAll { $0.id == conversationID }
        save()
        rebuildWatch()
    }

    func clearHistory(_ conversationID: String) {
        for m in messages(in: conversationID) { deleteMedia(m.attachment) }
        db.messages[conversationID] = []
        save()
    }

    // MARK: - Contacts

    enum AddResult { case added(Contact), alreadyKnown(Contact), isMe }

    /// Adds someone from their QR code or link and introduces myself to them.
    @discardableResult
    func addContact(_ card: ContactCard, verifiedInPerson: Bool) -> AddResult {
        if card.key == myKey { return .isMe }
        if let existing = contact(key: card.key) {
            updateContact(existing.id) {
                $0.blocked = false
                $0.state = .accepted
                if verifiedInPerson { $0.verified = true }
            }
            ensureDirectConversation(existing.id)
            rebuildWatch()
            sendIntro(to: card.key)
            return .alreadyKnown(contact(existing.id) ?? existing)
        }
        let c = Contact(id: card.id, key: card.key, name: card.name, verified: verifiedInPerson, state: .accepted)
        db.contacts.append(c)
        ensureDirectConversation(c.id)
        save()
        rebuildWatch()
        sendIntro(to: card.key)
        return .added(c)
    }

    private func sendIntro(to key: Data) {
        var p = Payload(kind: .intro)
        p.card = myCard
        Task { await send(p, to: key, intro: true) }
    }

    func acceptRequest(_ contactID: String) {
        updateContact(contactID) { $0.state = .accepted }
        guard let c = contact(contactID) else { return }
        var p = Payload(kind: .accept)
        p.card = myCard
        Task { await send(p, to: c.key) }
        markRead(Conversation.directID(contactID))
    }

    func block(_ contactID: String) {
        updateContact(contactID) { $0.blocked = true }
        rebuildWatch()
        showToast(String(localized: "Blocked"))
    }

    func unblock(_ contactID: String) {
        updateContact(contactID) { $0.blocked = false; $0.state = .accepted }
        rebuildWatch()
    }

    func deleteContact(_ contactID: String) {
        deleteConversation(Conversation.directID(contactID))
        db.contacts.removeAll { $0.id == contactID }
        pairSecrets = [:]
        save()
        rebuildWatch()
    }

    func markVerified(_ contactID: String, _ verified: Bool) {
        updateContact(contactID) { $0.verified = verified }
        if verified { ReviewMoments.shared.record(.verified, model: self) }
    }

    // MARK: - Groups

    @discardableResult
    func createGroup(name: String, members: [Contact]) -> String {
        let info = GroupInfo(id: VoceCrypto.randomBytes(16), name: name.trimmingCharacters(in: .whitespacesAndNewlines), members: [myCard] + members.map(\.card), creator: myKey)
        var conv = Conversation(id: Conversation.groupID(info.id), kind: .group, group: info)
        conv.disappearAfter = db.settings.defaultDisappearing
        db.conversations.append(conv)
        addSystemMessage(String(localized: "You created the group."), to: conv.id)
        broadcastGroup(conv)
        rebuildWatch()
        return conv.id
    }

    func updateGroup(_ conversationID: String, name: String? = nil, add: [Contact] = [], remove: Data? = nil) {
        updateConversation(conversationID) { conv in
            guard var g = conv.group else { return }
            if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { g.name = name }
            for c in add where !g.members.contains(where: { $0.key == c.key }) { g.members.append(c.card) }
            if let remove { g.members.removeAll { $0.key == remove } }
            conv.group = g
        }
        guard let conv = conversation(conversationID) else { return }
        broadcastGroup(conv, extra: remove.map { [$0] } ?? [])
        rebuildWatch()
    }

    private func broadcastGroup(_ conv: Conversation, extra: [Data] = []) {
        guard let g = conv.group else { return }
        var p = Payload(kind: .groupUpdate)
        p.groupID = g.id
        p.groupName = g.name
        p.members = g.members
        for key in recipients(of: conv) + extra { Task { await send(p, to: key) } }
    }

    func leaveGroup(_ conversationID: String) {
        guard let conv = conversation(conversationID) else { return }
        var p = Payload(kind: .groupLeave)
        p.groupID = conv.group?.id
        for key in recipients(of: conv) { Task { await send(p, to: key) } }
        updateConversation(conversationID) { $0.left = true }
        addSystemMessage(String(localized: "You left the group."), to: conversationID)
        rebuildWatch()
    }

    // MARK: - Feed

    func createPost(text: String, image: Data?, audienceGroup: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || image != nil else { return }
        var recipients: [Data]
        if let audienceGroup, let conv = conversation(audienceGroup) {
            recipients = self.recipients(of: conv)
        } else {
            recipients = acceptedContacts.map(\.key)
        }
        recipients = Array(Set(recipients))
        var post = Post(id: UUID().uuidString, authorKey: nil, text: String(trimmed.prefix(2000)), image: nil, createdAt: Date(), audienceGroup: audienceGroup, recipients: recipients)
        if let image { post.image = storeMedia(image, ext: "jpg") }
        db.posts.insert(post, at: 0)
        save()
        var p = Payload(kind: .post, id: post.id, sentAt: post.createdAt)
        p.text = post.text
        p.blob = image
        for key in recipients { Task { await send(p, to: key, conversationID: "feed", trackMessage: post.id) } }
        ReviewMoments.shared.record(.firstPost, model: self)
    }

    func toggleLike(_ postID: String) {
        guard let i = db.posts.firstIndex(where: { $0.id == postID }), let author = db.posts[i].authorKey else { return }
        db.posts[i].likedByMe.toggle()
        let liked = db.posts[i].likedByMe
        save()
        let p = Payload(kind: liked ? .postLike : .postUnlike)
        var payload = p
        payload.target = postID
        Task { await send(payload, to: author) }
    }

    func deletePost(_ postID: String) {
        guard let post = db.posts.first(where: { $0.id == postID }) else { return }
        deleteMedia(post.image)
        db.posts.removeAll { $0.id == postID }
        save()
        guard post.isMine else { return }
        var p = Payload(kind: .postDelete)
        p.target = postID
        for key in post.recipients { Task { await send(p, to: key) } }
    }

    var visiblePosts: [Post] {
        db.posts.filter { post in
            guard let author = post.authorKey else { return true }
            guard let c = contact(key: author) else { return false }
            return !c.blocked
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - Incoming

    func receive(_ p: Payload, from sender: Data, usedSpokenKey: Bool) {
        let senderID = Contact.id(for: sender)
        let known = contact(senderID)

        switch p.kind {
        case .intro:
            guard let card = p.card, card.key == sender else { return }
            if let known {
                updateContact(known.id) { $0.name = card.name }
            } else {
                let c = Contact(id: senderID, key: sender, name: String(card.name.prefix(32)), state: .incoming)
                db.contacts.append(c)
                let conv = ensureDirectConversation(c.id)
                addSystemMessage(String(localized: "\(c.name) added you. Accept to chat, or block."), to: conv.id)
                bumpUnread(conv.id)
                save()
                rebuildWatch()
                Notifier.shared.notify(title: c.name, body: String(localized: "Wants to chat with you on Voce."), conversationID: conv.id, model: self)
            }
            return
        case .accept, .profile:
            if let card = p.card, card.key == sender, known != nil {
                updateContact(senderID) { $0.name = String(card.name.prefix(32)) }
            }
            return
        default:
            break
        }

        // Everything else needs a known sender: a contact, or a member of a shared group.
        let groupConvID = p.groupID.map { Conversation.groupID($0) }
        if p.kind == .groupUpdate {
            handleGroupUpdate(p, from: sender)
            return
        }
        if let groupConvID {
            guard let conv = conversation(groupConvID), conv.group?.members.contains(where: { $0.key == sender }) == true else { return }
        } else if known == nil {
            return
        }

        switch p.kind {
        case .text, .image, .voice:
            let convID = groupConvID ?? ensureDirectConversation(senderID).id
            guard !messages(in: convID).contains(where: { $0.id == p.id }) else { return }
            var attachment: String?
            if let blob = p.blob {
                attachment = storeMedia(blob, ext: p.kind == .voice ? "m4a" : "jpg")
            }
            let kind: Message.Kind = p.kind == .image ? .image : (p.kind == .voice ? .voice : .text)
            var m = Message(id: p.id, conversationID: convID, senderKey: sender, kind: kind, text: p.text, attachment: attachment, duration: p.duration, sentAt: p.sentAt)
            m.receivedAt = Date()
            m.replyTo = p.replyTo
            m.usedSpokenKey = usedSpokenKey
            if let ttl = p.ttl, ttl > 0 { m.expiresAt = Date().addingTimeInterval(ttl) }
            append(m, to: convID)
            if usedSpokenKey, conversation(convID)?.spokenKeyConfirmed == false {
                updateConversation(convID) { $0.spokenKeyConfirmed = true }
                ReviewMoments.shared.record(.spokenKey, model: self)
            }
            if activeConversationID == convID {
                markRead(convID)
            } else {
                bumpUnread(convID)
                let preview: String
                switch kind {
                case .image: preview = String(localized: "Photo")
                case .voice: preview = String(localized: "Voice message")
                default: preview = ContentFilter.shared.clean(p.text ?? "")
                }
                Notifier.shared.notify(title: notificationTitle(for: convID, sender: sender), body: preview, conversationID: convID, model: self)
            }
            ReviewMoments.shared.record(.firstReceived, model: self)

        case .reaction:
            guard let target = p.target else { return }
            let convID = groupConvID ?? Conversation.directID(senderID)
            updateMessage(target, in: convID) { m in
                if let e = p.emoji, !e.isEmpty { m.reactions[senderID] = String(e.prefix(2)) } else { m.reactions[senderID] = nil }
            }

        case .read:
            let convID = Conversation.directID(senderID)
            for id in p.targets ?? [] {
                updateMessage(id, in: convID) { if $0.isMine { $0.status = .read } }
            }

        case .timer:
            let convID = groupConvID ?? ensureDirectConversation(senderID).id
            updateConversation(convID) { $0.disappearAfter = p.ttl }
            addSystemMessage(DisappearingOption.describe(p.ttl), to: convID)

        case .groupLeave:
            guard let groupConvID else { return }
            let leaverName = name(for: sender)
            updateConversation(groupConvID) { conv in conv.group?.members.removeAll { $0.key == sender } }
            addSystemMessage(String(localized: "\(leaverName) left the group."), to: groupConvID)
            rebuildWatch()

        case .post:
            guard known?.state == .accepted || known?.state == .incoming else { return }
            guard !db.posts.contains(where: { $0.id == p.id }) else { return }
            var post = Post(id: p.id, authorKey: sender, text: p.text ?? "", image: nil, createdAt: p.sentAt)
            if let blob = p.blob { post.image = storeMedia(blob, ext: "jpg") }
            db.posts.append(post)
            save()
            meshVersion += 1

        case .postLike, .postUnlike:
            guard let target = p.target, let i = db.posts.firstIndex(where: { $0.id == target && $0.isMine }) else { return }
            if p.kind == .postLike {
                if !db.posts[i].likes.contains(senderID) { db.posts[i].likes.append(senderID) }
            } else {
                db.posts[i].likes.removeAll { $0 == senderID }
            }
            save()

        case .postDelete:
            guard let target = p.target, let post = db.posts.first(where: { $0.id == target && $0.authorKey == sender }) else { return }
            deleteMedia(post.image)
            db.posts.removeAll { $0.id == target }
            save()

        default:
            break
        }
    }

    private func handleGroupUpdate(_ p: Payload, from sender: Data) {
        guard let gid = p.groupID, gid.count == 16, let members = p.members, members.contains(where: { $0.key == sender }) else { return }
        let convID = Conversation.groupID(gid)
        let iAmMember = members.contains { $0.key == myKey }
        if let existing = conversation(convID) {
            guard existing.group?.members.contains(where: { $0.key == sender }) == true else { return }
            let oldName = existing.group?.name
            updateConversation(convID) { conv in
                conv.group?.members = Array(members.prefix(64))
                let current = conv.group?.name ?? ""
                conv.group?.name = String((p.groupName ?? current).prefix(48))
                if !iAmMember { conv.left = true }
            }
            if let n = p.groupName, n != oldName {
                addSystemMessage(String(localized: "Group renamed to \(n)."), to: convID)
            }
            if !iAmMember { addSystemMessage(String(localized: "You were removed from the group."), to: convID) }
        } else {
            // Only accept new groups from people I know.
            guard iAmMember, let inviter = contact(key: sender), inviter.state == .accepted || inviter.state == .incoming else { return }
            let info = GroupInfo(id: gid, name: String((p.groupName ?? String(localized: "Group")).prefix(48)), members: Array(members.prefix(64)), creator: sender)
            let conv = Conversation(id: convID, kind: .group, group: info)
            db.conversations.append(conv)
            addSystemMessage(String(localized: "\(inviter.displayName) added you to the group."), to: convID)
            bumpUnread(convID)
            Notifier.shared.notify(title: info.name, body: String(localized: "\(inviter.displayName) added you to the group."), conversationID: convID, model: self)
        }
        save()
        rebuildWatch()
    }

    func notificationTitle(for conversationID: String, sender: Data) -> String {
        guard let conv = conversation(conversationID) else { return "Voce" }
        if conv.kind == .group { return "\(name(for: sender)) · \(title(for: conv))" }
        return name(for: sender)
    }
}

enum DisappearingOption: CaseIterable, Identifiable {
    case off, hour, day, week

    var id: Self { self }

    var seconds: TimeInterval? {
        switch self {
        case .off: return nil
        case .hour: return 3600
        case .day: return 86_400
        case .week: return 604_800
        }
    }

    var title: String {
        switch self {
        case .off: return String(localized: "Off")
        case .hour: return String(localized: "1 Hour")
        case .day: return String(localized: "1 Day")
        case .week: return String(localized: "1 Week")
        }
    }

    init(_ seconds: TimeInterval?) {
        self = DisappearingOption.allCases.first { $0.seconds == seconds } ?? .off
    }

    static func describe(_ seconds: TimeInterval?) -> String {
        switch DisappearingOption(seconds) {
        case .off: return String(localized: "Disappearing messages turned off.")
        case .hour: return String(localized: "Messages now disappear after 1 hour.")
        case .day: return String(localized: "Messages now disappear after 1 day.")
        case .week: return String(localized: "Messages now disappear after 1 week.")
        }
    }
}
