import SwiftUI
import PhotosUI

struct ChatView: View {
    @Environment(AppModel.self) private var model
    let conversationID: String
    @State private var draft = ""
    @State private var replyTo: Message?
    @State private var photoItem: PhotosPickerItem?
    @State private var recorder = VoiceRecorder()
    @State private var showInfo = false
    @State private var showSpokenKey = false
    @State private var reportTarget: ReportTarget?
    @State private var viewerImage: String?
    @State private var sendingPhoto = false
    @FocusState private var composerFocused: Bool

    private var conversation: Conversation? { model.conversation(conversationID) }
    private var contact: Contact? { conversation?.contactID.flatMap { model.contact($0) } }
    private var messages: [Message] { model.messages(in: conversationID) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        header
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, m in
                            if showsDate(at: index) {
                                Text(m.sentAt.formatted(.dateTime.weekday(.wide).day().month().hour().minute()))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 14)
                                    .padding(.bottom, 6)
                            }
                            MessageRow(message: m, conversation: conversation, isLastMine: isLastMine(index), showsSender: showsSender(at: index), onReply: { replyTo = m; composerFocused = true }, onReport: { reportTarget = .message(m) }, onImage: { viewerImage = $0 }, onUnlock: { showSpokenKey = true })
                                .id(m.id)
                                .padding(.top, groupedWithPrevious(index) ? 0 : 6)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
                .defaultScrollAnchor(.bottom)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            if let contact, contact.state == .incoming, !contact.blocked {
                requestBar(contact)
            } else if conversation?.left == true {
                Text("You're no longer in this group.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.bar)
            } else {
                composer
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Button { showInfo = true } label: { titleView }
                    .buttonStyle(.plain)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showInfo = true } label: { titleAvatar }
                    .accessibilityLabel(Text("Chat Info"))
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .navigationDestination(isPresented: $showInfo) { ChatInfoView(conversationID: conversationID) }
        .sheet(isPresented: $showSpokenKey) { SpokenKeyView(conversationID: conversationID) }
        .sheet(item: $reportTarget) { ReportView(target: $0) }
        .fullScreenCover(item: Binding(get: { viewerImage.map { ImageRef(name: $0) } }, set: { viewerImage = $0?.name })) { ref in
            ImageViewer(url: model.mediaFile(ref.name))
        }
        .onAppear {
            model.activeConversationID = conversationID
            model.markRead(conversationID)
        }
        .onDisappear {
            if model.activeConversationID == conversationID { model.activeConversationID = nil }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            sendingPhoto = true
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let jpeg = ImageTools.prepare(data) {
                    model.sendImage(jpeg, caption: nil, in: conversationID)
                }
                photoItem = nil
                sendingPhoto = false
            }
        }
    }

    // MARK: Title

    private var titleView: some View {
        VStack(spacing: 1) {
            HStack(spacing: 4) {
                Text(conversation.map { model.title(for: $0) } ?? "")
                    .font(.headline)
                    .lineLimit(1)
                if contact?.verified == true {
                    Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(.tint)
                }
            }
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Shows chat info"))
    }

    @ViewBuilder private var titleAvatar: some View {
        if let conversation, conversation.kind == .group {
            GroupAvatar(members: conversation.group?.members ?? [], size: 32)
        } else {
            Avatar(name: contact?.displayName ?? "?", key: contact?.key, size: 32)
        }
    }

    private var subtitle: String {
        guard let conversation else { return "" }
        var parts: [String] = []
        if conversation.kind == .group {
            let n = conversation.group?.members.count ?? 0
            parts.append(String(localized: "\(n) members"))
        }
        if conversation.spokenKeyEnabled { parts.append(String(localized: "Spoken key")) }
        if conversation.disappearAfter != nil { parts.append(DisappearingOption(conversation.disappearAfter).title) }
        if parts.isEmpty { parts.append(String(localized: "End-to-end encrypted")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: conversation?.spokenKeyEnabled == true ? "key.horizontal.fill" : "lock.fill")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(conversation?.spokenKeyEnabled == true ? "Messages are end-to-end encrypted and sealed again with your spoken key." : "Messages are end-to-end encrypted. Phones that carry them can't read them.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            let locked = model.lockedCount(in: conversationID)
            if locked > 0 {
                Button {
                    showSpokenKey = true
                } label: {
                    Label(String(localized: "\(locked) locked messages · Enter spoken key"), systemImage: "lock.open")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
    }

    // MARK: Grouping

    private func showsDate(at index: Int) -> Bool {
        guard index > 0 else { return true }
        return messages[index].sentAt.timeIntervalSince(messages[index - 1].sentAt) > 3600
    }

    private func groupedWithPrevious(_ index: Int) -> Bool {
        guard index > 0 else { return false }
        let a = messages[index - 1], b = messages[index]
        return a.senderKey == b.senderKey && a.kind != .system && b.kind != .system && b.sentAt.timeIntervalSince(a.sentAt) < 300
    }

    private func showsSender(at index: Int) -> Bool {
        guard conversation?.kind == .group, !messages[index].isMine, messages[index].kind != .system else { return false }
        return !groupedWithPrevious(index)
    }

    private func isLastMine(_ index: Int) -> Bool {
        guard messages[index].isMine, messages[index].kind != .system else { return false }
        return !messages[(index + 1)...].contains { $0.isMine && $0.kind != .system }
    }

    // MARK: Request

    private func requestBar(_ c: Contact) -> some View {
        VStack(spacing: 10) {
            Text("\(c.name) wants to chat with you.")
                .font(.subheadline.weight(.semibold))
            Text("Only accept people you know. They won't see that you've read their messages until you accept.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(role: .destructive) {
                    model.block(c.id)
                } label: {
                    Text("Block").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button {
                    model.acceptRequest(c.id)
                } label: {
                    Text("Accept").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            Button("Report") { reportTarget = .contact(c) }
                .font(.footnote)
        }
        .padding()
        .background(.bar)
    }

    // MARK: Composer

    private var composer: some View {
        VStack(spacing: 0) {
            if let replyTo {
                HStack {
                    Rectangle().fill(Color.brand).frame(width: 3).clipShape(Capsule())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replying to \(model.name(for: replyTo.senderKey))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tint)
                        Text(replyTo.text ?? (replyTo.kind == .image ? String(localized: "Photo") : String(localized: "Voice message")))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        self.replyTo = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(Text("Cancel Reply"))
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .frame(height: 44)
            }
            HStack(alignment: .bottom, spacing: 10) {
                if recorder.isRecording {
                    recordingBar
                } else {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Group {
                            if sendingPhoto { ProgressView() } else { Image(systemName: "photo.on.rectangle.angled") }
                        }
                        .font(.system(size: 20, weight: .medium))
                        .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel(Text("Send Photo"))
                    TextField("Message", text: $draft, axis: .vertical)
                        .lineLimit(1...6)
                        .focused($composerFocused)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color(.systemGray4), lineWidth: 1)
                        }
                    if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            Task { _ = await recorder.start() }
                        } label: {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 20, weight: .medium))
                                .frame(width: 36, height: 36)
                        }
                        .accessibilityLabel(Text("Record Voice Message"))
                    } else {
                        Button(action: send) {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 32))
                                .frame(width: 36, height: 36)
                        }
                        .accessibilityLabel(Text("Send"))
                        .keyboardShortcut(.return, modifiers: .command)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private var recordingBar: some View {
        HStack(spacing: 12) {
            Button {
                recorder.cancel()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 20))
                    .foregroundStyle(.red)
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(Text("Discard Recording"))
            Circle().fill(.red).frame(width: 10, height: 10)
                .opacity(Int(recorder.elapsed * 2) % 2 == 0 ? 1 : 0.3)
            Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
                .font(.body.monospacedDigit())
            GeometryReader { geo in
                Capsule().fill(Color(.systemGray5))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.brand.opacity(0.6))
                            .frame(width: max(8, geo.size.width * CGFloat(recorder.level)))
                    }
            }
            .frame(height: 6)
            Button {
                if let (data, duration) = recorder.stop() {
                    model.sendVoice(data, duration: duration, in: conversationID)
                }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(Text("Send Voice Message"))
        }
        .frame(minHeight: 36)
    }

    private func send() {
        model.sendText(draft, in: conversationID, replyTo: replyTo?.id)
        draft = ""
        replyTo = nil
    }
}

struct ImageRef: Identifiable {
    let name: String
    var id: String { name }
}

enum ReportTarget: Identifiable {
    case message(Message)
    case contact(Contact)
    case post(Post)

    var id: String {
        switch self {
        case .message(let m): return "m" + m.id
        case .contact(let c): return "c" + c.id
        case .post(let p): return "p" + p.id
        }
    }
}

// MARK: - Image viewer

struct ImageViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .gesture(MagnificationGesture().onChanged { scale = max(1, $0) }.onEnded { _ in withAnimation { scale = 1 } })
                        .accessibilityLabel(Text("Photo"))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let image = UIImage(contentsOfFile: url.path) {
                        ShareLink(item: Image(uiImage: image), preview: SharePreview(Text("Photo"), image: Image(uiImage: image)))
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .preferredColorScheme(.dark)
        }
    }
}
