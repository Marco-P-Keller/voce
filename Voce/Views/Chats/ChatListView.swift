import SwiftUI

struct ChatListView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [String] = []
    @State private var search = ""
    @State private var showNew = false
    @State private var showAdd = false
    @State private var confirmDelete: Conversation?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.db.conversations.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle("Chats")
            .navigationDestination(for: String.self) { id in
                ChatView(conversationID: id)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showNew = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel(Text("New Chat"))
                }
            }
            .sheet(isPresented: $showNew) {
                NewChatView { id in
                    showNew = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { path = [id] }
                }
            }
            .sheet(isPresented: $showAdd) { AddContactView() }
            .onChange(of: model.openConversationRequest) { _, id in
                guard let id else { return }
                path = [id]
                model.openConversationRequest = nil
            }
            .confirmationDialog("Delete this chat?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible, presenting: confirmDelete) { conv in
                Button("Delete Chat", role: .destructive) { model.deleteConversation(conv.id) }
            } message: { _ in
                Text("Messages are deleted from this iPhone only.")
            }
        }
    }

    private var filtered: [Conversation] {
        let all = model.sortedConversations
        guard !search.isEmpty else { return all }
        return all.filter { conv in
            model.title(for: conv).localizedCaseInsensitiveContains(search)
                || model.messages(in: conv.id).contains { $0.text?.localizedCaseInsensitiveContains(search) == true }
        }
    }

    private var list: some View {
        List {
            Section {
                MeshStatusLabel()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 4, trailing: 20))
            }
            ForEach(filtered) { conv in
                NavigationLink(value: conv.id) {
                    ConversationRow(conversation: conv)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { confirmDelete = conv } label: { Label("Delete", systemImage: "trash") }
                    Button {
                        model.updateConversation(conv.id) { $0.muted.toggle() }
                    } label: {
                        Label(conv.muted ? "Unmute" : "Mute", systemImage: conv.muted ? "bell" : "bell.slash")
                    }
                    .tint(.indigo)
                }
                .swipeActions(edge: .leading) {
                    Button {
                        model.updateConversation(conv.id) { $0.pinned.toggle() }
                    } label: {
                        Label(conv.pinned ? "Unpin" : "Pin", systemImage: conv.pinned ? "pin.slash" : "pin")
                    }
                    .tint(.orange)
                    if conv.unread > 0 {
                        Button {
                            model.markRead(conv.id)
                        } label: {
                            Label("Read", systemImage: "envelope.open")
                        }
                        .tint(Color.brand)
                    }
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $search, prompt: Text("Search"))
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Chats Yet", systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text("Add a friend by scanning their Voce code. You need to be together the first time.")
        } actions: {
            Button {
                showAdd = true
            } label: {
                Text("Add Contact").padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
            ShareLink(item: Links.appStore, message: Text("Let's chat on Voce. It works without internet.")) {
                Text("Invite Friends")
            }
        }
    }
}

struct ConversationRow: View {
    @Environment(AppModel.self) private var model
    let conversation: Conversation

    var body: some View {
        let last = model.messages(in: conversation.id).last
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.title(for: conversation))
                        .font(.headline)
                        .lineLimit(1)
                    if conversation.spokenKeyEnabled {
                        Image(systemName: "key.horizontal.fill")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .accessibilityLabel(Text("Spoken key"))
                    }
                    if conversation.muted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text((last?.receivedAt ?? last?.sentAt ?? conversation.lastActivity).chatListStamp)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                HStack(alignment: .top) {
                    Text(preview(last))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if conversation.unread > 0 {
                        Text("\(conversation.unread)")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(conversation.muted ? Color(.systemGray3) : Color.brand, in: Capsule())
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var avatar: some View {
        if conversation.kind == .group {
            GroupAvatar(members: conversation.group?.members ?? [], size: 52)
        } else {
            let c = conversation.contactID.flatMap { model.contact($0) }
            Avatar(name: c?.displayName ?? "?", key: c?.key, size: 52)
                .overlay(alignment: .bottomTrailing) {
                    if c?.verified == true {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 16))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.brand)
                            .background(Circle().fill(Color(.systemBackground)).padding(1))
                            .offset(x: 2, y: 2)
                    }
                }
        }
    }

    private func preview(_ m: Message?) -> String {
        if conversation.kind == .direct, let cid = conversation.contactID, model.contact(cid)?.state == .incoming {
            return String(localized: "Message request")
        }
        guard let m else { return String(localized: "No messages yet") }
        if m.locked != nil { return String(localized: "🔒 Locked with spoken key") }
        let prefix = conversation.kind == .group && !m.isMine && m.kind != .system ? model.name(for: m.senderKey) + ": " : ""
        switch m.kind {
        case .image: return prefix + String(localized: "📷 Photo")
        case .voice: return prefix + String(localized: "🎙 Voice message")
        case .system: return m.text ?? ""
        case .text: return prefix + ContentFilter.shared.clean(m.text ?? "")
        }
    }
}

// MARK: - New chat

struct NewChatView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let open: (String) -> Void
    @State private var showGroup = false
    @State private var showAdd = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showAdd = true } label: {
                        Label("Add Contact", systemImage: "qrcode.viewfinder")
                    }
                    Button { showGroup = true } label: {
                        Label("New Group", systemImage: "person.3")
                    }
                    .disabled(model.acceptedContacts.isEmpty)
                }
                if !model.acceptedContacts.isEmpty {
                    Section("Contacts") {
                        ForEach(model.acceptedContacts) { c in
                            Button {
                                let conv = model.ensureDirectConversation(c.id)
                                open(conv.id)
                            } label: {
                                HStack(spacing: 12) {
                                    Avatar(name: c.displayName, key: c.key, size: 36)
                                    Text(c.displayName).foregroundStyle(.primary)
                                    if c.verified {
                                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.tint).font(.footnote)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("New Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(isPresented: $showAdd) { AddContactView() }
            .navigationDestination(isPresented: $showGroup) {
                NewGroupView { id in open(id) }
            }
        }
    }
}

struct NewGroupView: View {
    @Environment(AppModel.self) private var model
    let created: (String) -> Void
    @State private var name = ""
    @State private var selected: Set<String> = []

    var body: some View {
        Form {
            Section {
                TextField("Group Name", text: $name)
            }
            Section {
                ForEach(model.acceptedContacts) { c in
                    Button {
                        if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Avatar(name: c.displayName, key: c.key, size: 32)
                            Text(c.displayName).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: selected.contains(c.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selected.contains(c.id) ? Color.brand : Color(.systemGray3))
                        }
                    }
                }
            } header: {
                Text("Members")
            } footer: {
                Text("Group messages are encrypted separately for every member.")
            }
        }
        .navigationTitle("New Group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    let members = model.acceptedContacts.filter { selected.contains($0.id) }
                    let id = model.createGroup(name: name, members: members)
                    created(id)
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || selected.isEmpty)
            }
        }
    }
}
