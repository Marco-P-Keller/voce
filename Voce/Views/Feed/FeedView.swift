import SwiftUI
import PhotosUI

struct FeedView: View {
    @Environment(AppModel.self) private var model
    @State private var composing = false
    @State private var reportTarget: ReportTarget?
    @State private var viewerImage: String?

    var body: some View {
        NavigationStack {
            Group {
                if model.visiblePosts.isEmpty {
                    ContentUnavailableView {
                        Label("Your Private Feed", systemImage: "square.stack")
                    } description: {
                        Text("Share moments with your contacts only. Posts travel like messages and are encrypted for each friend.")
                    } actions: {
                        Button {
                            composing = true
                        } label: {
                            Text("New Post").padding(.horizontal, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.acceptedContacts.isEmpty)
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(model.visiblePosts) { post in
                                PostCard(post: post, onReport: { reportTarget = .post(post) }, onImage: { viewerImage = $0 })
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }
                    .background(Color(.systemGroupedBackground))
                }
            }
            .navigationTitle("Feed")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { composing = true } label: { Image(systemName: "plus") }
                        .disabled(model.acceptedContacts.isEmpty)
                        .accessibilityLabel(Text("New Post"))
                }
            }
            .sheet(isPresented: $composing) { ComposePostView() }
            .sheet(item: $reportTarget) { ReportView(target: $0) }
            .fullScreenCover(item: Binding(get: { viewerImage.map { ImageRef(name: $0) } }, set: { viewerImage = $0?.name })) { ref in
                ImageViewer(url: model.mediaFile(ref.name))
            }
        }
    }
}

struct PostCard: View {
    @Environment(AppModel.self) private var model
    let post: Post
    let onReport: () -> Void
    let onImage: (String) -> Void
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Avatar(name: model.name(for: post.authorKey), key: post.authorKey ?? model.myKey, size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.name(for: post.authorKey)).font(.subheadline.weight(.semibold))
                    Text(post.createdAt, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    if post.isMine {
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Post", systemImage: "trash") }
                    } else {
                        Button { reply() } label: { Label("Reply Privately", systemImage: "bubble.left") }
                        Button { model.deletePost(post.id) } label: { Label("Hide Post", systemImage: "eye.slash") }
                        Button(role: .destructive) { onReport() } label: { Label("Report", systemImage: "exclamationmark.bubble") }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("More"))
            }
            if !post.text.isEmpty {
                Text(ContentFilter.shared.clean(post.text))
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let image = post.image {
                ChatImage(name: image, incoming: !post.isMine, fullWidth: true, onTap: { onImage(image) })
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: 18) {
                if post.isMine {
                    Label("\(post.likes.count)", systemImage: post.likes.isEmpty ? "heart" : "heart.fill")
                        .foregroundStyle(post.likes.isEmpty ? Color.secondary : Color.pink)
                        .accessibilityLabel(Text("\(post.likes.count) likes"))
                    Spacer()
                    Label("\(post.recipients.count)", systemImage: "person.2")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Shared with \(post.recipients.count) people"))
                } else {
                    Button {
                        model.toggleLike(post.id)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Label(post.likedByMe ? "Liked" : "Like", systemImage: post.likedByMe ? "heart.fill" : "heart")
                            .foregroundStyle(post.likedByMe ? Color.pink : Color.secondary)
                    }
                    Button(action: reply) {
                        Label("Reply", systemImage: "bubble.left")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .font(.subheadline.weight(.medium))
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .confirmationDialog("Delete this post for everyone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Post", role: .destructive) { model.deletePost(post.id) }
        }
    }

    private func reply() {
        guard let author = post.authorKey, let c = model.contact(key: author) else { return }
        let conv = model.ensureDirectConversation(c.id)
        model.selectedTab = .chats
        model.openConversationRequest = conv.id
    }
}

struct ComposePostView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var item: PhotosPickerItem?
    @State private var image: Data?
    @State private var audience: String = "all"
    @FocusState private var focused: Bool

    private var groups: [Conversation] { model.db.conversations.filter { $0.kind == .group && !$0.left } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What's happening?", text: $text, axis: .vertical)
                        .lineLimit(4...12)
                        .focused($focused)
                    if let image, let ui = UIImage(data: image) {
                        Image(uiImage: ui)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                Button { self.image = nil; item = nil } label: {
                                    Image(systemName: "xmark.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.5))
                                }
                                .padding(6)
                                .accessibilityLabel(Text("Remove Photo"))
                            }
                    }
                    PhotosPicker(selection: $item, matching: .images) {
                        Label(image == nil ? "Add Photo" : "Change Photo", systemImage: "photo")
                    }
                }
                Section {
                    Picker("Share With", selection: $audience) {
                        Text("All Contacts").tag("all")
                        ForEach(groups) { g in Text(model.title(for: g)).tag(g.id) }
                    }
                } footer: {
                    Text("Only the people you choose can decrypt this post. It reaches them when your phones meet, directly or through others.")
                }
            }
            .navigationTitle("New Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") {
                        model.createPost(text: text, image: image, audienceGroup: audience == "all" ? nil : audience)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && image == nil)
                }
            }
            .onChange(of: item) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) { image = ImageTools.prepare(data) }
                }
            }
            .onAppear { focused = true }
        }
    }
}
