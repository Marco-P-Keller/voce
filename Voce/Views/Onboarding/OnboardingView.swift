import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var step = 0
    @State private var name = ""
    @State private var showRestore = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case 0: welcome
                case 1: nameStep
                default: nearbyStep
                }
            }
            .animation(.easeInOut, value: step)
            .sheet(isPresented: $showRestore) { RestoreView() }
        }
    }

    // MARK: Welcome

    private var welcome: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 36) {
                    VStack(spacing: 16) {
                        AppGlyph(size: 96)
                            .padding(.top, 56)
                        Text("Welcome to Voce")
                            .font(.largeTitle.bold())
                            .multilineTextAlignment(.center)
                        Text("Messages that travel from phone to phone.")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 26) {
                        FeatureRow(symbol: "antenna.radiowaves.left.and.right.slash", title: "No internet needed", text: "Chat over Bluetooth and Wi‑Fi at festivals, on planes, in the mountains or when the network is down.")
                        FeatureRow(symbol: "person.crop.circle.badge.xmark", title: "No phone number, no account", text: "No sign-up and no servers. Your identity is a key that lives only on this iPhone.")
                        FeatureRow(symbol: "lock.shield", title: "End-to-end encrypted", text: "Phones that pass your messages along can't read them. Not even we can.")
                        FeatureRow(symbol: "waveform.and.mic", title: "Spoken keys", text: "Agree on a secret phrase out loud for a second layer of encryption.")
                    }
                    .padding(.horizontal, 8)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            VStack(spacing: 12) {
                PrimaryButton(title: "Get Started") { step = 1 }
                Button("Restore from Backup") { showRestore = true }
                    .font(.subheadline)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
    }

    // MARK: Name

    private var nameStep: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 14) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(.tint)
                        .padding(.top, 48)
                    Text("What should friends call you?")
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                    Text("Your name is only shared with people you add. You can change it later.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    TextField("Your name", text: $name)
                        .textContentType(.givenName)
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 14)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .focused($nameFocused)
                        .submitLabel(.continue)
                        .onSubmit(next)
                        .padding(.top, 20)
                }
                .padding(.horizontal, 28)
            }
            PrimaryButton(title: "Continue", disabled: trimmed.isEmpty, action: next)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
        .onAppear { nameFocused = true }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back") { step = 0 }
            }
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func next() {
        guard !trimmed.isEmpty else { return }
        nameFocused = false
        step = 2
    }

    // MARK: Nearby permission

    private var nearbyStep: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 28) {
                    PulseView(active: true)
                        .frame(width: 220, height: 220)
                        .padding(.top, 24)
                    VStack(spacing: 12) {
                        Text("Find devices nearby")
                            .font(.title.bold())
                        Text("Voce connects to other iPhones running Voce over Bluetooth and Wi‑Fi, without internet. iOS will ask for permission to find devices on your local network.")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        FeatureRow(symbol: "eye.slash", title: "Anonymous to others", text: "Nearby devices only see a random ID that changes every time you open Voce.")
                        FeatureRow(symbol: "arrow.triangle.branch", title: "Helping each other", text: "Your iPhone carries sealed messages for others while Voce is open. You can turn this off.")
                    }
                }
                .padding(.horizontal, 28)
            }
            PrimaryButton(title: "Continue") {
                model.createIdentity(name: trimmed)
                Task { await Notifier.shared.requestPermission() }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back") { step = 1 }
            }
        }
    }
}

// MARK: - Restore

struct RestoreView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var fileData: Data?
    @State private var fileName = ""
    @State private var password = ""
    @State private var importing = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        importing = true
                    } label: {
                        Label(fileData == nil ? String(localized: "Choose Backup File") : fileName, systemImage: "doc")
                    }
                } footer: {
                    Text("Pick a .voce file you exported from Settings → Encrypted Backup.")
                }
                if fileData != nil {
                    Section("Backup Password") {
                        SecureField("Password", text: $password)
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Restore")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else {
                        Button("Restore") { restore() }.disabled(fileData == nil || password.isEmpty)
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .item]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                fileData = try? Data(contentsOf: url)
                fileName = url.lastPathComponent
            }
        }
    }

    private func restore() {
        guard let fileData else { return }
        working = true
        error = nil
        let pw = password
        Task {
            do {
                let contents = try await Task.detached { try Backup.open(fileData, password: pw) }.value
                try Backup.restore(contents, into: model)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
