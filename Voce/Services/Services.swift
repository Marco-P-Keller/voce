import Foundation
import UserNotifications
import UIKit
import LocalAuthentication
import CryptoKit

// MARK: - Local notifications

/// Voce has no server, so there is no push. Notifications are local and only appear
/// while the app is open or was just closed.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()

    func configure() {
        UNUserNotificationCenter.current().delegate = self
    }

    func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    func notify(title: String, body: String, conversationID: String, model: AppModel) {
        if let conv = model.conversation(conversationID), conv.muted { return }
        if model.activeConversationID == conversationID, UIApplication.shared.applicationState == .active { return }
        let content = UNMutableNotificationContent()
        if model.db.settings.notificationPreviews {
            content.title = title
            content.body = body
        } else {
            content.title = "Voce"
            content.body = String(localized: "New message")
        }
        content.sound = .default
        content.threadIdentifier = conversationID
        content.userInfo = ["conversation": conversationID]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let id = response.notification.request.content.userInfo["conversation"] as? String
        await MainActor.run {
            if let id {
                AppModel.shared.selectedTab = .chats
                AppModel.shared.openConversationRequest = id
            }
        }
    }
}

// MARK: - App Store rating moments

/// Asks for a rating with Apple's own review prompt, right after something good happened:
/// a first message arrived, a contact was verified, a spoken key worked.
/// iOS decides whether the prompt is actually shown and limits it to three times a year.
@MainActor
final class ReviewMoments {
    static let shared = ReviewMoments()

    enum Moment: String { case firstDelivered, firstReceived, verified, spokenKey, firstPost, chatty }

    private let defaults = UserDefaults.standard
    private let minimumGap: TimeInterval = 4 * 86_400

    func record(_ moment: Moment, model: AppModel) {
        let key = "voce.review.\(moment.rawValue)"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        let last = defaults.double(forKey: "voce.review.last")
        guard Date().timeIntervalSince1970 - last > minimumGap else { return }
        // Wait a moment so the prompt doesn't interrupt what the person is doing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                guard UIApplication.shared.applicationState == .active, !model.isLocked else { return }
                self.defaults.set(Date().timeIntervalSince1970, forKey: "voce.review.last")
                model.reviewToken += 1
            }
        }
    }
}

// MARK: - Content filter

/// On-device filter that masks offensive words in messages and posts.
@MainActor
final class ContentFilter {
    static let shared = ContentFilter()

    private let builtIn: Set<String> = [
        "fuck", "fucking", "motherfucker", "shit", "bitch", "cunt", "asshole", "bastard", "dick", "pussy", "whore", "slut", "fag", "faggot", "retard", "nigger", "nigga",
        "fick", "ficken", "scheisse", "scheiße", "hure", "fotze", "wichser", "arschloch", "missgeburt", "spast", "schlampe", "hurensohn", "schwuchtel"
    ]

    var enabled: Bool { AppModel.shared.db.settings.filterOffensive }
    var custom: [String] { AppModel.shared.db.settings.customBlockedWords }

    func clean(_ text: String) -> String {
        guard enabled || !custom.isEmpty else { return text }
        var words = Set(custom.map { $0.lowercased() })
        if enabled { words.formUnion(builtIn) }
        guard !words.isEmpty else { return text }
        var result = ""
        var current = ""
        func flush() {
            if !current.isEmpty {
                result += words.contains(current.lowercased()) ? String(repeating: "•", count: current.count) : current
                current = ""
            }
        }
        for ch in text {
            if ch.isLetter || ch.isNumber { current.append(ch) } else { flush(); result.append(ch) }
        }
        flush()
        return result
    }
}

// MARK: - App lock

enum AppLock {
    static var biometryName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return String(localized: "Passcode")
        }
    }

    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    static func authenticate() async -> Bool {
        let ctx = LAContext()
        ctx.localizedCancelTitle = String(localized: "Cancel")
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Unlock your chats"))) ?? false
    }
}

// MARK: - Images

enum ImageTools {
    /// Scales a photo down and compresses it so it fits into one mesh envelope.
    static func prepare(_ data: Data, maxBytes: Int = 190 * 1024) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        var side: CGFloat = 1600
        while side >= 480 {
            let scaled = resize(image, maxSide: side)
            var quality: CGFloat = 0.8
            while quality >= 0.35 {
                if let jpeg = scaled.jpegData(compressionQuality: quality), jpeg.count <= maxBytes { return jpeg }
                quality -= 0.1
            }
            side *= 0.75
        }
        return nil
    }

    private static func resize(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

// MARK: - Encrypted backup

/// A backup file is encrypted with a key derived from the backup password (Argon2id + ChaCha20-Poly1305).
/// Without the password, the file is useless.
enum Backup {
    struct Contents: Codable {
        var version = 1
        var privateKey: Data
        var database: Database
        var media: [String: Data]
        var spokenKeys: [String: Data]
    }

    enum BackupError: LocalizedError {
        case wrongPassword, damaged
        var errorDescription: String? {
            switch self {
            case .wrongPassword: return String(localized: "The password is wrong or the file is damaged.")
            case .damaged: return String(localized: "This file is not a Voce backup.")
            }
        }
    }

    private static let magic = Data("VOCEBK1".utf8)
    static let minimumPasswordLength = 10

    @MainActor
    static func makeContents(model: AppModel, includeMedia: Bool) -> Contents? {
        guard let key = model.privateKey else { return nil }
        var media: [String: Data] = [:]
        if includeMedia {
            let names = model.db.messages.values.flatMap { $0.compactMap(\.attachment) } + model.db.posts.compactMap(\.image)
            for n in names { media[n] = try? Data(contentsOf: model.mediaFile(n)) }
        }
        var spoken: [String: Data] = [:]
        for conv in model.db.conversations where conv.spokenKeyEnabled {
            spoken[conv.spokenKeychainAccount] = Keychain.get(conv.spokenKeychainAccount)
        }
        return Contents(privateKey: key.rawRepresentation, database: model.db, media: media, spokenKeys: spoken)
    }

    static func seal(_ contents: Contents, password: String) throws -> Data {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        let plain = try e.encode(contents)
        let salt = VoceCrypto.randomBytes(16)
        let tag = Argon2id.hash(password: Array(password.utf8), salt: [UInt8](salt), parameters: .backup)
        let sealed = try ChaChaPoly.seal(plain, using: SymmetricKey(data: tag)).combined
        return magic + salt + sealed
    }

    static func open(_ file: Data, password: String) throws -> Contents {
        guard file.count > magic.count + 16 + 28, file.prefix(magic.count) == magic else { throw BackupError.damaged }
        let salt = file.dropFirst(magic.count).prefix(16)
        let sealed = file.dropFirst(magic.count + 16)
        let tag = Argon2id.hash(password: Array(password.utf8), salt: [UInt8](salt), parameters: .backup)
        guard let box = try? ChaChaPoly.SealedBox(combined: sealed), let plain = try? ChaChaPoly.open(box, using: SymmetricKey(data: tag)) else {
            throw BackupError.wrongPassword
        }
        guard let contents = try? PropertyListDecoder().decode(Contents.self, from: plain) else { throw BackupError.damaged }
        return contents
    }

    @MainActor
    static func restore(_ contents: Contents, into model: AppModel) throws {
        guard let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: contents.privateKey) else { throw BackupError.damaged }
        for (name, data) in contents.media {
            try? data.write(to: model.mediaFile(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        model.installRestored(privateKey: key, database: contents.database, spoken: contents.spokenKeys)
    }
}

// MARK: - Links

enum Links {
    static let appStoreID = "6840432164"
    static let supportEmail = "marco.p.keller@gmail.com"
    static let website = URL(string: "https://marco-p-keller.github.io/voce/")!
    static let privacy = URL(string: "https://marco-p-keller.github.io/voce/privacy.html")!
    static let support = URL(string: "https://marco-p-keller.github.io/voce/support.html")!
    static let sourceCode = URL(string: "https://github.com/Marco-P-Keller/voce")!
    static var appStore: URL { URL(string: "https://apps.apple.com/app/id\(appStoreID)")! }
    static var writeReview: URL { URL(string: "https://apps.apple.com/app/id\(appStoreID)?action=write-review")! }
}
