import SwiftUI
import AVFoundation
import MessageUI

// MARK: - Add contact (my code + scanner)

struct AddContactView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var scanned: ContactCard?
    @State private var cameraDenied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mode", selection: $mode) {
                    Text("My Code").tag(0)
                    Text("Scan").tag(1)
                }
                .pickerStyle(.segmented)
                .padding()
                if mode == 0 {
                    MyCodeContent()
                } else {
                    scanner
                }
            }
            .navigationTitle("Add Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $scanned) { card in
                AddContactConfirmView(card: card, verifiedInPerson: true) { dismiss() }
            }
        }
    }

    @ViewBuilder private var scanner: some View {
        if cameraDenied {
            ContentUnavailableView {
                Label("Camera Access Needed", systemImage: "camera")
            } description: {
                Text("Allow camera access in Settings to scan a Voce code.")
            } actions: {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        } else {
            VStack(spacing: 18) {
                QRScannerView { code in
                    if scanned == nil, let card = ContactCard(scanned: code) {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        scanned = card
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 1)
                }
                .aspectRatio(1, contentMode: .fit)
                .padding(.horizontal, 28)
                Text("Point the camera at your friend's Voce code.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
            .task {
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .notDetermined: cameraDenied = !(await AVCaptureDevice.requestAccess(for: .video))
                case .authorized: cameraDenied = false
                default: cameraDenied = true
                }
            }
        }
    }
}

struct MyCodeContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 14) {
                    QRCodeView(text: model.myCard.url.absoluteString)
                        .frame(width: 240, height: 240)
                        .padding(18)
                        .background(.white, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .shadow(color: .black.opacity(0.08), radius: 20, y: 8)
                    Text(model.myName)
                        .font(.title2.weight(.semibold))
                    Text("Let your friend scan this code with Voce. You'll be connected the moment your phones are near each other.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                .padding(.top, 12)
                ShareLink(item: model.myCard.url, subject: Text("Add me on Voce"), message: Text("Add me on Voce. Open this link on your iPhone after installing Voce: \(Links.appStore.absoluteString)")) {
                    Label("Share My Link", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                Text("Adding someone in person is the most secure way. If you share a link, compare safety numbers later.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .padding(.bottom, 24)
        }
    }
}

struct AddContactConfirmView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let card: ContactCard
    let verifiedInPerson: Bool
    var completion: (() -> Void)?

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                Avatar(name: card.name, key: card.key, size: 96)
                Text(card.name).font(.title.weight(.semibold))
                if card.key == model.myKey {
                    Text("This is your own code.").foregroundStyle(.secondary)
                } else if model.contact(key: card.key) != nil {
                    Text("Already in your contacts.").foregroundStyle(.secondary)
                } else {
                    Text(verifiedInPerson ? "You scanned this code in person, so the contact is marked as verified." : "You opened a link. Compare safety numbers when you meet to verify this contact.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                Spacer()
                PrimaryButton(title: model.contact(key: card.key) != nil ? "Open Chat" : "Add Contact", disabled: card.key == model.myKey) {
                    let result = model.addContact(card, verifiedInPerson: verifiedInPerson)
                    switch result {
                    case .added(let c), .alreadyKnown(let c):
                        model.selectedTab = .chats
                        model.openConversationRequest = Conversation.directID(c.id)
                        model.showToast(String(localized: "\(c.displayName) added"))
                    case .isMe: break
                    }
                    dismiss()
                    completion?()
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - QR scanner

struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController()
        c.onCode = onCode
        return c
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        private let session = AVCaptureSession()
        private var preview: AVCaptureVideoPreviewLayer?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            view.layer.addSublayer(layer)
            preview = layer
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { if !s.isRunning { s.startRunning() } }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { if s.isRunning { s.stopRunning() } }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
            for case let obj as AVMetadataMachineReadableCodeObject in metadataObjects {
                if let s = obj.stringValue { onCode?(s) }
            }
        }
    }
}

// MARK: - Verify safety number

struct VerifyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let contactID: String
    @State private var scanning = false
    @State private var result: Bool?

    var body: some View {
        NavigationStack {
            if let c = model.contact(contactID) {
                let number = VoceCrypto.safetyNumber(model.myKey, c.key)
                ScrollView {
                    VStack(spacing: 22) {
                        Text("Compare these numbers with \(c.displayName). If they match on both iPhones, no one has swapped your keys.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 14) {
                            ForEach(0..<12) { i in
                                let start = number.index(number.startIndex, offsetBy: i * 5)
                                let end = number.index(start, offsetBy: 5)
                                Text(number[start..<end])
                                    .font(.system(.title3, design: .monospaced).weight(.medium))
                            }
                        }
                        .padding(20)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityLabel(Text("Safety number \(number)"))

                        if scanning {
                            QRScannerView { code in
                                guard let card = ContactCard(scanned: code) else { return }
                                scanning = false
                                result = card.key == c.key
                                if card.key == c.key {
                                    model.markVerified(c.id, true)
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                } else {
                                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                                }
                            }
                            .frame(height: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        if let result {
                            Label(result ? "Keys match. \(c.displayName) is verified." : "This code belongs to someone else.", systemImage: result ? "checkmark.seal.fill" : "xmark.octagon.fill")
                                .foregroundStyle(result ? Color.brand : .red)
                                .font(.headline)
                        }
                        VStack(spacing: 12) {
                            Button {
                                scanning.toggle()
                            } label: {
                                Label("Scan Their Code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            if c.verified {
                                Button("Clear Verification", role: .destructive) { model.markVerified(c.id, false) }
                            } else {
                                PrimaryButton(title: "Mark as Verified") {
                                    model.markVerified(c.id, true)
                                    dismiss()
                                }
                            }
                        }
                    }
                    .padding()
                }
                .navigationTitle("Safety Number")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            }
        }
    }
}

// MARK: - Report

/// Reporting: the person chooses a reason; Voce blocks and/or removes the content on this iPhone
/// and, if they want, sends a report by email to the developer. Because Voce has no servers,
/// nothing is uploaded automatically.
struct ReportView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let target: ReportTarget
    @State private var reason = ReportReason.harassment
    @State private var alsoBlock = true
    @State private var includeContent = true
    @State private var showMail = false

    enum ReportReason: String, CaseIterable, Identifiable {
        case spam, harassment, hate, sexual, violence, other
        var id: Self { self }
        var title: String {
            switch self {
            case .spam: return String(localized: "Spam or scam")
            case .harassment: return String(localized: "Harassment or bullying")
            case .hate: return String(localized: "Hate speech")
            case .sexual: return String(localized: "Sexual or explicit content")
            case .violence: return String(localized: "Violence or threats")
            case .other: return String(localized: "Something else")
            }
        }
    }

    private var contactID: String? {
        switch target {
        case .contact(let c): return c.id
        case .message(let m): return m.senderKey.map { Contact.id(for: $0) }
        case .post(let p): return p.authorKey.map { Contact.id(for: $0) }
        }
    }

    private var reportedText: String {
        switch target {
        case .contact(let c): return String(localized: "Contact: \(c.name)")
        case .message(let m): return m.text ?? (m.kind == .image ? "[photo]" : "[voice message]")
        case .post(let p): return p.text
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Why are you reporting this?") {
                    Picker("Reason", selection: $reason) {
                        ForEach(ReportReason.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    if contactID != nil {
                        Toggle("Block this person", isOn: $alsoBlock)
                    }
                    Toggle("Include the reported text", isOn: $includeContent)
                } footer: {
                    Text("Voce has no servers, so we can't see your chats. Your report is sent by email to the Voce team, and the content is removed from this iPhone. If someone is in danger, contact local emergency services.")
                }
            }
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Report") { submit() } }
            }
            .sheet(isPresented: $showMail, onDismiss: finish) {
                MailView(to: Links.supportEmail, subject: "Voce report: \(reason.rawValue)", body: mailBody)
            }
        }
    }

    private var mailBody: String {
        var s = "Reason: \(reason.title)\n"
        if includeContent { s += "\nReported content:\n\(reportedText)\n" }
        if let contactID { s += "\nReported key ID: \(contactID)\n" }
        s += "\nApp version: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"
        return s
    }

    private func submit() {
        if MFMailComposeViewController.canSendMail() {
            showMail = true
        } else {
            var c = URLComponents()
            c.scheme = "mailto"
            c.path = Links.supportEmail
            c.queryItems = [URLQueryItem(name: "subject", value: "Voce report: \(reason.rawValue)"), URLQueryItem(name: "body", value: mailBody)]
            if let url = c.url { UIApplication.shared.open(url) }
            finish()
        }
    }

    private func finish() {
        switch target {
        case .message(let m): model.deleteMessage(m.id, in: m.conversationID)
        case .post(let p): model.deletePost(p.id)
        case .contact: break
        }
        if alsoBlock, let contactID { model.block(contactID) }
        model.showToast(String(localized: "Thanks for reporting"))
        dismiss()
    }
}

struct MailView: UIViewControllerRepresentable {
    let to: String
    let subject: String
    let body: String
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let vc = MFMailComposeViewController()
        vc.setToRecipients([to])
        vc.setSubject(subject)
        vc.setMessageBody(body, isHTML: false)
        vc.mailComposeDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            dismiss()
        }
    }
}
