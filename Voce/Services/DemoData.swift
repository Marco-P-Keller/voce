#if DEBUG
import UIKit
import CryptoKit

/// Sample content for development and App Store screenshots.
/// Compiled into Debug builds only; never part of a release build.
@MainActor
enum DemoData {
    static func install(into model: AppModel) {
        if !model.hasIdentity { model.createIdentity(name: "Marco") }
        guard model.db.contacts.isEmpty else { return }
        let de = Locale.current.language.languageCode?.identifier == "de"
        func t(_ en: String, _ d: String) -> String { de ? d : en }

        func person(_ name: String, verified: Bool) -> Contact {
            let key = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
            return Contact(id: Contact.id(for: key), key: key, name: name, verified: verified, state: .accepted, addedAt: Date().addingTimeInterval(-86_400 * 9))
        }
        let lisa = person("Lisa", verified: true)
        let jonas = person("Jonas", verified: true)
        let mia = person("Mia", verified: false)
        let noah = person("Noah", verified: true)
        let elena = person("Elena", verified: false)
        model.db.contacts = [lisa, jonas, mia, noah, elena]

        let now = Date()
        func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        func msg(_ conv: String, _ from: Contact?, _ text: String, _ minutes: Double, status: Message.Status = .read, spoken: Bool = false) -> Message {
            var m = Message(id: UUID().uuidString, conversationID: conv, senderKey: from?.key, kind: .text, text: text, sentAt: ago(minutes), status: status)
            m.receivedAt = ago(minutes)
            m.usedSpokenKey = spoken
            return m
        }

        // Lisa: direct chat with spoken key
        var c1 = Conversation(id: Conversation.directID(lisa.id), kind: .direct, contactID: lisa.id)
        c1.spokenKeyEnabled = true
        c1.spokenKeyConfirmed = true
        c1.lastActivity = ago(1)
        c1.pinned = true
        var lisaMessages = [
            msg(c1.id, lisa, t("Are you at the main stage?", "Bist du bei der Hauptbühne?"), 14, spoken: true),
            msg(c1.id, nil, t("Yes, left of the sound tower 🎶", "Ja, links vom Mischpult-Turm 🎶"), 13, spoken: true),
            msg(c1.id, lisa, t("No signal here at all, but this works 😄", "Hier gar kein Netz, aber das hier geht 😄"), 12, spoken: true),
            msg(c1.id, nil, t("Messages hop from phone to phone. No internet needed.", "Nachrichten springen von Handy zu Handy. Ganz ohne Internet."), 11, spoken: true),
            msg(c1.id, lisa, t("Meet at the food trucks at 9?", "Treffen um 9 bei den Foodtrucks?"), 2, spoken: true),
        ]
        var last = msg(c1.id, nil, t("Perfect. See you there!", "Perfekt. Bis gleich!"), 1, status: .delivered, spoken: true)
        last.reactions = [lisa.id: "❤️"]
        lisaMessages.append(last)

        // Group
        let gid = VoceCrypto.randomBytes(16)
        let group = GroupInfo(id: gid, name: t("Festival Crew", "Festival-Crew"), members: [model.myCard, lisa.card, jonas.card, mia.card, noah.card], creator: model.myKey)
        var c2 = Conversation(id: Conversation.groupID(gid), kind: .group, group: group)
        c2.lastActivity = ago(6)
        c2.unread = 3
        let groupMessages = [
            msg(c2.id, jonas, t("Tent is up next to the big flag ⛺️", "Zelt steht neben der großen Fahne ⛺️"), 30),
            msg(c2.id, mia, t("Who has the charger?", "Wer hat das Ladegerät?"), 12),
            msg(c2.id, noah, t("Me! Coming over now", "Ich! Komme gleich rüber"), 6),
        ]

        var c3 = Conversation(id: Conversation.directID(jonas.id), kind: .direct, contactID: jonas.id)
        c3.lastActivity = ago(55)
        c3.disappearAfter = 86_400
        let jonasMessages = [msg(c3.id, jonas, t("The hike tomorrow is on 🏔️ No signal up there, so we'll use Voce.", "Die Wanderung morgen steht 🏔️ Oben kein Netz, also Voce."), 55)]

        var c4 = Conversation(id: Conversation.directID(mia.id), kind: .direct, contactID: mia.id)
        c4.lastActivity = ago(180)
        let miaMessages = [msg(c4.id, nil, t("Landed! Wi‑Fi on the plane was off, but we could still chat 🛬", "Gelandet! Im Flugzeug kein WLAN, chatten ging trotzdem 🛬"), 180, status: .read)]

        var c5 = Conversation(id: Conversation.directID(noah.id), kind: .direct, contactID: noah.id)
        c5.lastActivity = ago(60 * 26)
        let noahMessages = [msg(c5.id, noah, t("Thanks for the spoken key tip 🔐", "Danke für den Tipp mit dem gesprochenen Schlüssel 🔐"), 60 * 26)]

        model.db.conversations = [c1, c2, c3, c4, c5]
        model.db.messages = [c1.id: lisaMessages, c2.id: groupMessages, c3.id: jonasMessages, c4.id: miaMessages, c5.id: noahMessages]

        // Feed
        let sunset = model.storeMedia(scene(.sunset), ext: "jpg")
        let lake = model.storeMedia(scene(.lake), ext: "jpg")
        model.db.posts = [
            Post(id: UUID().uuidString, authorKey: lisa.key, text: t("Golden hour from the hill. Only my friends see this. 🧡", "Goldene Stunde vom Hügel aus. Das sehen nur meine Freunde. 🧡"), image: sunset, createdAt: ago(40), likedByMe: true),
            Post(id: UUID().uuidString, authorKey: jonas.key, text: t("Day 2 at the lake. Zero bars, all good.", "Tag 2 am See. Null Balken, alles gut."), image: lake, createdAt: ago(60 * 5)),
            Post(id: UUID().uuidString, authorKey: nil, text: t("Back home. Thanks for the best weekend, crew!", "Wieder zuhause. Danke für das beste Wochenende, Crew!"), image: nil, createdAt: ago(60 * 20), likes: [lisa.id, jonas.id, mia.id], recipients: [lisa.key, jonas.key, mia.key, noah.key]),
        ]
        model.saveNow()
        model.rebuildWatch()
    }

    /// Opens a screen for screenshots: -screen chat|group|feed|nearby|settings|spoken|code
    static func openScreen(_ model: AppModel) {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-screen"), i + 1 < args.count else { return }
        let screen = args[i + 1]
        let lisa = model.db.conversations.first { $0.kind == .direct }?.id
        let group = model.db.conversations.first { $0.kind == .group }?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model.nearbyCount = 3 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            switch screen {
            case "chat": model.openConversationRequest = lisa
            case "group": model.openConversationRequest = group
            case "feed": model.selectedTab = .feed
            case "nearby": model.selectedTab = .nearby
            case "settings": model.selectedTab = .settings
            default: break
            }
        }
    }

    enum Scene { case sunset, lake }

    static func scene(_ kind: Scene) -> Data {
        let size = CGSize(width: 1200, height: 900)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let colors: [UIColor] = kind == .sunset
                ? [UIColor(red: 0.98, green: 0.55, blue: 0.33, alpha: 1), UIColor(red: 0.99, green: 0.78, blue: 0.47, alpha: 1), UIColor(red: 0.98, green: 0.88, blue: 0.70, alpha: 1)]
                : [UIColor(red: 0.42, green: 0.69, blue: 0.93, alpha: 1), UIColor(red: 0.67, green: 0.85, blue: 0.97, alpha: 1), UIColor(red: 0.90, green: 0.96, blue: 0.99, alpha: 1)]
            let gradient = CGGradient(colorsSpace: space, colors: colors.map(\.cgColor) as CFArray, locations: [0, 0.6, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height * 0.7), options: [.drawsAfterEndLocation])
            // Sun
            let sun = kind == .sunset ? UIColor(red: 1, green: 0.93, blue: 0.75, alpha: 1) : UIColor(white: 1, alpha: 0.9)
            sun.setFill()
            cg.fillEllipse(in: CGRect(x: kind == .sunset ? 700 : 220, y: kind == .sunset ? 330 : 140, width: 180, height: 180))
            // Mountains
            func ridge(_ points: [CGPoint], _ color: UIColor) {
                color.setFill()
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: size.height))
                for p in points { path.addLine(to: p) }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.close()
                path.fill()
            }
            if kind == .sunset {
                ridge([CGPoint(x: 0, y: 560), CGPoint(x: 260, y: 430), CGPoint(x: 520, y: 540), CGPoint(x: 800, y: 420), CGPoint(x: 1200, y: 560)], UIColor(red: 0.78, green: 0.38, blue: 0.36, alpha: 1))
                ridge([CGPoint(x: 0, y: 690), CGPoint(x: 340, y: 590), CGPoint(x: 700, y: 680), CGPoint(x: 1000, y: 600), CGPoint(x: 1200, y: 650)], UIColor(red: 0.48, green: 0.24, blue: 0.33, alpha: 1))
                ridge([CGPoint(x: 0, y: 800), CGPoint(x: 600, y: 760), CGPoint(x: 1200, y: 810)], UIColor(red: 0.25, green: 0.14, blue: 0.24, alpha: 1))
            } else {
                ridge([CGPoint(x: 0, y: 470), CGPoint(x: 300, y: 300), CGPoint(x: 560, y: 450), CGPoint(x: 860, y: 260), CGPoint(x: 1200, y: 470)], UIColor(red: 0.35, green: 0.50, blue: 0.62, alpha: 1))
                ridge([CGPoint(x: 0, y: 540), CGPoint(x: 1200, y: 540)], UIColor(red: 0.20, green: 0.45, blue: 0.40, alpha: 1))
                UIColor(red: 0.30, green: 0.62, blue: 0.80, alpha: 1).setFill()
                cg.fill(CGRect(x: 0, y: 560, width: size.width, height: 340))
                UIColor(white: 1, alpha: 0.35).setFill()
                for i in 0..<14 { cg.fill(CGRect(x: CGFloat(80 + i * 75), y: CGFloat(600 + (i % 4) * 60), width: 90, height: 4)) }
            }
        }
        return image.jpegData(compressionQuality: 0.8)!
    }
}
#endif
