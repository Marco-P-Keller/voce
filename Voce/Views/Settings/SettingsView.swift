import SwiftUI
import StoreKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var showCode = false
    @State private var showBackup = false
    @State private var showHow = false
    @State private var confirmDeleteAll = false
    @State private var confirmClearRelay = false
    @State private var name = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Avatar(name: model.myName, key: model.myKey, size: 60)
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Your name", text: $name)
                                .font(.title3.weight(.semibold))
                                .submitLabel(.done)
                                .onSubmit { model.rename(name) }
                            Text("Only visible to your contacts")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    Button { showCode = true } label: { Label("My Voce Code", systemImage: "qrcode") }
                }

                Section("Privacy") {
                    if AppLock.isAvailable {
                        Toggle(isOn: Binding(get: { model.db.settings.appLock }, set: { v in setAppLock(v) })) {
                            Label(String(localized: "Lock with \(AppLock.biometryName)"), systemImage: "faceid")
                        }
                    }
                    Toggle(isOn: $model.db.settings.readReceipts) { Label("Read Receipts", systemImage: "checkmark.message") }
                    Toggle(isOn: $model.db.settings.notificationPreviews) { Label("Show Previews in Notifications", systemImage: "bell.badge") }
                    Picker(selection: Binding(get: { DisappearingOption(model.db.settings.defaultDisappearing) }, set: { model.db.settings.defaultDisappearing = $0.seconds })) {
                        ForEach(DisappearingOption.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Default Timer for New Chats", systemImage: "timer")
                    }
                    NavigationLink { BlockedView() } label: { Label("Blocked Contacts", systemImage: "hand.raised") }
                }

                Section {
                    Toggle(isOn: $model.db.settings.filterOffensive) { Label("Hide Offensive Words", systemImage: "text.badge.xmark") }
                    NavigationLink { BlockedWordsView() } label: { Label("Blocked Words", systemImage: "list.bullet") }
                } header: {
                    Text("Safety")
                } footer: {
                    Text(SensitiveContent.isActive ? "Sensitive Content Warnings are on: photos that may contain nudity are blurred." : "Turn on Sensitive Content Warning in the iOS Settings app under Privacy & Security to blur photos that may contain nudity.")
                }

                Section {
                    Toggle(isOn: $model.db.settings.relayEnabled) { Label("Carry Messages for Others", systemImage: "arrow.triangle.branch") }
                    if model.db.settings.relayEnabled {
                        Toggle(isOn: $model.db.settings.relayOnlyWhileCharging) { Label("Only While Charging", systemImage: "bolt.batteryblock") }
                        Picker(selection: Binding(get: { model.db.settings.relayStorageMB }, set: { model.setRelayStorage($0) })) {
                            Text("25 MB").tag(25)
                            Text("50 MB").tag(50)
                            Text("100 MB").tag(100)
                            Text("250 MB").tag(250)
                        } label: {
                            Label("Storage Limit", systemImage: "internaldrive")
                        }
                    }
                    Button("Delete Carried Messages", role: .destructive) { confirmClearRelay = true }
                } header: {
                    Text("Mesh Network")
                } footer: {
                    Text("Voce works because phones help each other. Carried messages are encrypted. Your iPhone can't read them.")
                }

                Section {
                    Button { showBackup = true } label: { Label("Encrypted Backup", systemImage: "externaldrive.badge.icloud") }
                    Button(role: .destructive) { confirmDeleteAll = true } label: { Label("Delete Identity and All Data", systemImage: "trash") }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Your identity and messages exist only on this iPhone. Make an encrypted backup if you want to move to a new iPhone.")
                }

                Section("About") {
                    Button { showHow = true } label: { Label("How Voce Works", systemImage: "questionmark.circle") }
                    Button { openURL(Links.writeReview) } label: { Label("Rate Voce", systemImage: "star") }
                    ShareLink(item: Links.appStore, message: Text("Let's chat on Voce. It works without internet.")) {
                        Label("Share Voce", systemImage: "square.and.arrow.up")
                    }
                    Link(destination: Links.support) { Label("Help & Support", systemImage: "lifepreserver") }
                    Link(destination: Links.privacy) { Label("Privacy Policy", systemImage: "hand.raised.square") }
                    Link(destination: Links.sourceCode) { Label("Source Code", systemImage: "chevron.left.forwardslash.chevron.right") }
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(version).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .onAppear { name = model.myName }
            .onChange(of: model.db.settings) { _, _ in model.save() }
            .sheet(isPresented: $showCode) {
                NavigationStack {
                    MyCodeContent()
                        .navigationTitle("My Voce Code")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showCode = false } } }
                }
            }
            .sheet(isPresented: $showBackup) { BackupView() }
            .sheet(isPresented: $showHow) { HowItWorksView() }
            .confirmationDialog("Delete your identity, contacts, messages and posts from this iPhone? This can't be undone.", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Delete Everything", role: .destructive) { model.deleteEverything() }
            }
            .confirmationDialog("Delete all messages this iPhone is carrying for others?", isPresented: $confirmClearRelay, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    model.relay.clearOthers()
                    model.meshVersion += 1
                }
            }
        }
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(v) (\(b))"
    }

    private func setAppLock(_ on: Bool) {
        Task {
            if await AppLock.authenticate() {
                model.db.settings.appLock = on
                model.save()
            }
        }
    }
}

struct BlockedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let blocked = model.db.contacts.filter(\.blocked)
        List {
            if blocked.isEmpty {
                Text("No blocked contacts.").foregroundStyle(.secondary)
            }
            ForEach(blocked) { c in
                HStack {
                    Avatar(name: c.displayName, key: c.key, size: 32)
                    Text(c.displayName)
                    Spacer()
                    Button("Unblock") { model.unblock(c.id) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { model.deleteContact(c.id) }
                }
            }
        }
        .navigationTitle("Blocked Contacts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BlockedWordsView: View {
    @Environment(AppModel.self) private var model
    @State private var word = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Add a word", text: $word)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(add)
                    Button("Add", action: add).disabled(word.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text("Words on this list are hidden in messages and posts on this iPhone.")
            }
            Section {
                ForEach(model.db.settings.customBlockedWords, id: \.self) { Text($0) }
                    .onDelete { model.db.settings.customBlockedWords.remove(atOffsets: $0); model.save() }
            }
        }
        .navigationTitle("Blocked Words")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        let w = word.trimmingCharacters(in: .whitespaces).lowercased()
        guard !w.isEmpty, !model.db.settings.customBlockedWords.contains(w) else { return }
        model.db.settings.customBlockedWords.append(w)
        model.save()
        word = ""
    }
}

struct BackupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var includeMedia = true
    @State private var working = false
    @State private var fileURL: URL?

    private var valid: Bool { password.count >= Backup.minimumPasswordLength && password == confirmPassword }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("A backup contains your identity key, contacts, chats and posts, encrypted with a password you choose. Save it in Files or on your Mac. Without the password, no one can open it, not even us.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Section {
                    SecureField("Password", text: $password)
                    SecureField("Repeat Password", text: $confirmPassword)
                    Toggle("Include Photos and Voice Messages", isOn: $includeMedia)
                } footer: {
                    Text("At least \(Backup.minimumPasswordLength) characters. If you forget it, the backup can't be restored.")
                }
                Section {
                    if let fileURL {
                        ShareLink(item: fileURL) { Label("Save Backup File", systemImage: "square.and.arrow.down") }
                    } else {
                        Button {
                            create()
                        } label: {
                            HStack {
                                Text("Create Backup")
                                if working { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(!valid || working)
                    }
                }
            }
            .navigationTitle("Encrypted Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { cleanup(); dismiss() } } }
        }
    }

    private func create() {
        guard let contents = Backup.makeContents(model: model, includeMedia: includeMedia) else { return }
        working = true
        let pw = password
        Task {
            let data = try? await Task.detached { try Backup.seal(contents, password: pw) }.value
            if let data {
                let name = "Voce-Backup-\(Date().formatted(.iso8601.year().month().day())).voce"
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try? data.write(to: url, options: [.atomic, .completeFileProtection])
                fileURL = url
            }
            working = false
        }
    }

    private func cleanup() {
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }
}
