import SwiftUI

struct ChatInfoView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let conversationID: String
    @State private var showSpokenKey = false
    @State private var showVerify = false
    @State private var showAddMembers = false
    @State private var reportTarget: ReportTarget?
    @State private var confirm: Confirm?
    @State private var nickname = ""
    @State private var groupName = ""

    enum Confirm: Identifiable {
        case block, delete, leave, clear, removeKey
        var id: Self { self }
    }

    private var conversation: Conversation? { model.conversation(conversationID) }
    private var contact: Contact? { conversation?.contactID.flatMap { model.contact($0) } }

    var body: some View {
        Form {
            headerSection
            securitySection
            settingsSection
            if conversation?.kind == .group { membersSection }
            actionsSection
        }
        .navigationTitle(conversation?.kind == .group ? "Group Info" : "Contact Info")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showSpokenKey) { SpokenKeyView(conversationID: conversationID) }
        .sheet(isPresented: $showVerify) { if let contact { VerifyView(contactID: contact.id) } }
        .sheet(isPresented: $showAddMembers) { AddMembersView(conversationID: conversationID) }
        .sheet(item: $reportTarget) { ReportView(target: $0) }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible, presenting: confirm) { c in
            switch c {
            case .block: Button("Block", role: .destructive) { if let contact { model.block(contact.id) } }
            case .delete:
                Button("Delete", role: .destructive) {
                    if let contact { model.deleteContact(contact.id) } else { model.deleteConversation(conversationID) }
                    dismiss()
                }
            case .leave: Button("Leave Group", role: .destructive) { model.leaveGroup(conversationID) }
            case .clear: Button("Clear History", role: .destructive) { model.clearHistory(conversationID) }
            case .removeKey: Button("Turn Off Spoken Key", role: .destructive) { model.removeSpokenKey(for: conversationID) }
            }
        }
        .onAppear {
            nickname = contact?.nickname ?? ""
            groupName = conversation?.group?.name ?? ""
        }
    }

    private var confirmTitle: String {
        switch confirm {
        case .block: return String(localized: "Block this contact? You won't receive their messages or posts.")
        case .delete: return String(localized: "Delete this contact and all messages on this iPhone?")
        case .leave: return String(localized: "Leave this group?")
        case .clear: return String(localized: "Delete all messages in this chat on this iPhone?")
        case .removeKey: return String(localized: "Turn off the spoken key? New messages will use one layer of encryption.")
        case nil: return ""
        }
    }

    // MARK: Sections

    private var headerSection: some View {
        Section {
            VStack(spacing: 10) {
                if conversation?.kind == .group {
                    GroupAvatar(members: conversation?.group?.members ?? [], size: 88)
                } else {
                    Avatar(name: contact?.displayName ?? "?", key: contact?.key, size: 88)
                }
                Text(conversation.map { model.title(for: $0) } ?? "")
                    .font(.title2.weight(.semibold))
                if let contact, contact.nickname != nil, contact.nickname != "" {
                    Text("Calls themselves \(contact.name)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder private var securitySection: some View {
        Section {
            if let contact {
                Button { showVerify = true } label: {
                    HStack {
                        Label { Text("Safety Number") } icon: { Image(systemName: contact.verified ? "checkmark.seal.fill" : "seal") }
                        Spacer()
                        Text(contact.verified ? "Verified" : "Not Verified")
                            .foregroundStyle(contact.verified ? Color.brand : .secondary)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.primary)
            }
            Button {
                showSpokenKey = true
            } label: {
                HStack {
                    Label("Spoken Key", systemImage: "key.horizontal")
                    Spacer()
                    Text(spokenStatus).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.primary)
            if conversation?.spokenKeyEnabled == true {
                Button("Turn Off Spoken Key", role: .destructive) { confirm = .removeKey }
            }
        } header: {
            Text("Encryption")
        } footer: {
            Text("A spoken key is a phrase you agree on out loud. Voce adds a second layer of encryption that only that phrase can open.")
        }
    }

    private var spokenStatus: String {
        guard let conversation, conversation.spokenKeyEnabled else { return String(localized: "Off") }
        return conversation.spokenKeyConfirmed ? String(localized: "On · Confirmed") : String(localized: "On")
    }

    @ViewBuilder private var settingsSection: some View {
        Section {
            if let contact {
                TextField("Nickname", text: $nickname)
                    .onSubmit { model.updateContact(contact.id) { $0.nickname = nickname.isEmpty ? nil : nickname } }
                    .submitLabel(.done)
            }
            if let conversation, conversation.kind == .group, !conversation.left {
                TextField("Group Name", text: $groupName)
                    .onSubmit { model.updateGroup(conversationID, name: groupName) }
                    .submitLabel(.done)
            }
            Picker(selection: Binding(get: { DisappearingOption(conversation?.disappearAfter) }, set: { model.setDisappearing($0.seconds, in: conversationID) })) {
                ForEach(DisappearingOption.allCases) { Text($0.title).tag($0) }
            } label: {
                Label("Disappearing Messages", systemImage: "timer")
            }
            Toggle(isOn: Binding(get: { conversation?.muted ?? false }, set: { v in model.updateConversation(conversationID) { $0.muted = v } })) {
                Label("Mute", systemImage: "bell.slash")
            }
        } footer: {
            Text("Disappearing messages are deleted on both phones after the chosen time.")
        }
    }

    private var membersSection: some View {
        Section {
            ForEach(conversation?.group?.members ?? [], id: \.key) { m in
                HStack(spacing: 12) {
                    Avatar(name: m.name, key: m.key, size: 32)
                    Text(m.key == model.myKey ? String(localized: "You") : model.name(for: m.key))
                    Spacer()
                    if m.key == conversation?.group?.creator {
                        Text("Creator").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    if conversation?.group?.creator == model.myKey, m.key != model.myKey {
                        Button("Remove", role: .destructive) { model.updateGroup(conversationID, remove: m.key) }
                    }
                }
            }
            if conversation?.left == false {
                Button { showAddMembers = true } label: { Label("Add Members", systemImage: "person.badge.plus") }
            }
        } header: {
            Text("\(conversation?.group?.members.count ?? 0) Members")
        }
    }

    private var actionsSection: some View {
        Section {
            Button("Clear History", role: .destructive) { confirm = .clear }
            if let contact {
                if contact.blocked {
                    Button("Unblock") { model.unblock(contact.id) }
                } else {
                    Button("Block \(contact.displayName)", role: .destructive) { confirm = .block }
                }
                Button("Report \(contact.displayName)", role: .destructive) { reportTarget = .contact(contact) }
                Button("Delete Contact", role: .destructive) { confirm = .delete }
            } else if conversation?.left == false {
                Button("Leave Group", role: .destructive) { confirm = .leave }
            } else {
                Button("Delete Group", role: .destructive) { confirm = .delete }
            }
        }
    }
}

struct AddMembersView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let conversationID: String
    @State private var selected: Set<String> = []

    var body: some View {
        NavigationStack {
            let existing = Set(model.conversation(conversationID)?.group?.members.map(\.key) ?? [])
            let candidates = model.acceptedContacts.filter { !existing.contains($0.key) }
            List {
                if candidates.isEmpty {
                    Text("All your contacts are already in this group.").foregroundStyle(.secondary)
                }
                ForEach(candidates) { c in
                    Button {
                        if selected.contains(c.id) { selected.remove(c.id) } else { selected.insert(c.id) }
                    } label: {
                        HStack {
                            Avatar(name: c.displayName, key: c.key, size: 32)
                            Text(c.displayName).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: selected.contains(c.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(c.id) ? Color.brand : Color(.systemGray3))
                        }
                    }
                }
            }
            .navigationTitle("Add Members")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        model.updateGroup(conversationID, add: model.acceptedContacts.filter { selected.contains($0.id) })
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
    }
}

// MARK: - Spoken key

struct SpokenKeyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let conversationID: String
    @State private var phrase = ""
    @State private var reveal = false
    @State private var working = false

    private var strength: VoceCrypto.Strength { VoceCrypto.strength(of: phrase) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 40))
                            .foregroundStyle(.tint)
                        Text("Agree on a phrase out loud")
                            .font(.title3.weight(.semibold))
                        Text("Say it in person or on a phone call. Never send it as a message. You both enter the same phrase on your own iPhone. Capital letters and extra spaces don't matter.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    HStack {
                        Group {
                            if reveal {
                                TextField("Spoken phrase", text: $phrase, axis: .vertical)
                            } else {
                                SecureField("Spoken phrase", text: $phrase)
                            }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        Button { reveal.toggle() } label: {
                            Image(systemName: reveal ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text(reveal ? "Hide phrase" : "Show phrase"))
                    }
                    StrengthMeter(strength: strength)
                    Button {
                        phrase = Wordlist.suggestion()
                        reveal = true
                    } label: {
                        Label("Suggest a Phrase", systemImage: "wand.and.stars")
                    }
                } footer: {
                    Text("At least \(VoceCrypto.spokenKeyMinimumLength) characters. Four or more words are best.")
                }
                Section {
                    Label("Your phrase never leaves this iPhone. Voce stores only the derived key, in the Keychain.", systemImage: "lock.iphone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Spoken Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .disabled(strength == .tooShort)
                    }
                }
            }
            .interactiveDismissDisabled(working)
        }
    }

    private func save() {
        working = true
        Task {
            await model.setSpokenKey(phrase, for: conversationID)
            working = false
            dismiss()
        }
    }
}

struct StrengthMeter: View {
    let strength: VoceCrypto.Strength

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0..<3) { i in
                    Capsule()
                        .fill(i < level ? color : Color(.systemGray5))
                        .frame(height: 5)
                }
            }
            Text(label).font(.footnote.weight(.medium)).foregroundStyle(color)
                .frame(width: 84, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Strength: \(label)"))
    }

    private var level: Int {
        switch strength {
        case .tooShort: return 0
        case .weak: return 1
        case .good: return 2
        case .strong: return 3
        }
    }

    private var color: Color {
        switch strength {
        case .tooShort: return .secondary
        case .weak: return .orange
        case .good: return .yellow
        case .strong: return .green
        }
    }

    private var label: String {
        switch strength {
        case .tooShort: return String(localized: "Too short")
        case .weak: return String(localized: "Weak")
        case .good: return String(localized: "Good")
        case .strong: return String(localized: "Strong")
        }
    }
}
