import SwiftUI

struct MessageRow: View {
    @Environment(AppModel.self) private var model
    let message: Message
    let conversation: Conversation?
    let isLastMine: Bool
    let showsSender: Bool
    let onReply: () -> Void
    let onReport: () -> Void
    let onImage: (String) -> Void
    let onUnlock: () -> Void

    private static let reactions = ["❤️", "👍", "😂", "😮", "😢", "🙏"]

    var body: some View {
        if message.kind == .system {
            Text(message.text ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: message.isMine ? .trailing : .leading, spacing: 2) {
                if showsSender {
                    Text(model.name(for: message.senderKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 4)
                }
                HStack {
                    if message.isMine { Spacer(minLength: 56) }
                    bubble
                        .overlay(alignment: message.isMine ? .bottomLeading : .bottomTrailing) { reactionBadge }
                        .padding(.bottom, message.reactions.isEmpty ? 0 : 14)
                        .contextMenu { menu }
                    if !message.isMine { Spacer(minLength: 56) }
                }
                if isLastMine {
                    statusLine
                }
            }
        }
    }

    // MARK: Bubble

    @ViewBuilder private var bubble: some View {
        if message.locked != nil {
            Button(action: onUnlock) {
                Label("Locked with spoken key", systemImage: "lock.fill")
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color(.secondarySystemBackground), in: BubbleShape(mine: false))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Enter the spoken key to read this message"))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if let replyID = message.replyTo, let quoted = model.messages(in: message.conversationID).first(where: { $0.id == replyID }) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.name(for: quoted.senderKey)).font(.caption.weight(.semibold))
                        Text(quoted.text ?? (quoted.kind == .image ? String(localized: "Photo") : String(localized: "Voice message")))
                            .font(.caption)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((message.isMine ? Color.white : Color.primary).opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                content
            }
            .padding(message.kind == .image ? 4 : 0)
            .padding(.horizontal, message.kind == .image ? 0 : 14)
            .padding(.vertical, message.kind == .image ? 0 : 9)
            .foregroundStyle(message.isMine ? Color.white : Color.primary)
            .background(message.isMine ? Color.brand : Color(.secondarySystemBackground), in: BubbleShape(mine: message.isMine))
        }
    }

    @ViewBuilder private var content: some View {
        switch message.kind {
        case .text:
            Text(ContentFilter.shared.clean(message.text ?? ""))
                .font(.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .image:
            if let name = message.attachment {
                ChatImage(name: name, incoming: !message.isMine, onTap: { onImage(name) })
            }
        case .voice:
            if let name = message.attachment {
                VoiceBubble(name: name, duration: message.duration ?? 0, mine: message.isMine)
            }
        case .system:
            EmptyView()
        }
    }

    @ViewBuilder private var reactionBadge: some View {
        if !message.reactions.isEmpty {
            HStack(spacing: 1) {
                ForEach(Array(Set(message.reactions.values)).sorted(), id: \.self) { Text($0).font(.system(size: 13)) }
                if message.reactions.count > 1 {
                    Text("\(message.reactions.count)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color(.systemBackground), in: Capsule())
            .overlay(Capsule().strokeBorder(Color(.systemGray5)))
            .offset(x: message.isMine ? -8 : 8, y: 14)
            .accessibilityLabel(Text("Reactions: \(message.reactions.values.joined(separator: " "))"))
        }
    }

    private var statusLine: some View {
        HStack(spacing: 4) {
            if message.usedSpokenKey {
                Image(systemName: "key.horizontal.fill").font(.system(size: 9))
            }
            if let expires = message.expiresAt {
                Image(systemName: "timer").font(.system(size: 9))
                Text(expires, style: .relative)
            }
            Text(statusText)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.top, 1)
    }

    private var statusText: String {
        switch message.status {
        case .waiting: return String(localized: "Waiting for a device nearby")
        case .sent: return String(localized: "On its way")
        case .delivered: return String(localized: "Delivered")
        case .read: return String(localized: "Read")
        }
    }

    // MARK: Menu

    @ViewBuilder private var menu: some View {
        if message.locked == nil {
            Menu {
                ForEach(MessageRow.reactions, id: \.self) { e in
                    Button(e) { model.react(e, to: message.id, in: message.conversationID) }
                }
            } label: {
                Label("React", systemImage: "face.smiling")
            }
            Button { onReply() } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
            if let text = message.text, !text.isEmpty {
                Button { UIPasteboard.general.string = text } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
        }
        Button { onReportIfNeeded() } label: { Label("Report", systemImage: "exclamationmark.bubble") }
            .disabled(message.isMine)
        Button(role: .destructive) {
            model.deleteMessage(message.id, in: message.conversationID)
        } label: {
            Label("Delete for Me", systemImage: "trash")
        }
    }

    private func onReportIfNeeded() { if !message.isMine { onReport() } }
}

struct BubbleShape: Shape {
    let mine: Bool
    func path(in rect: CGRect) -> Path {
        Path(roundedRect: rect, cornerRadius: 18, style: .continuous)
    }
}

// MARK: - Image

struct ChatImage: View {
    @Environment(AppModel.self) private var model
    let name: String
    let incoming: Bool
    var fullWidth = false
    let onTap: () -> Void
    @State private var sensitive = false
    @State private var revealed = false

    @ViewBuilder private func imageView(_ image: UIImage) -> some View {
        let ratio = min(1.4, max(0.6, image.size.height / max(image.size.width, 1)))
        if fullWidth {
            Color.clear
                .aspectRatio(1 / ratio, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .overlay { Image(uiImage: image).resizable().scaledToFill() }
                .clipped()
        } else {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 230, height: 230 * ratio)
                .clipped()
        }
    }

    var body: some View {
        let url = model.mediaFile(name)
        Group {
            if let image = UIImage(contentsOfFile: url.path) {
                imageView(image)
                    .blur(radius: sensitive && !revealed ? 30 : 0)
                    .overlay {
                        if sensitive && !revealed {
                            VStack(spacing: 6) {
                                Image(systemName: "eye.slash.fill").font(.title2)
                                Text("This may be sensitive").font(.footnote.weight(.semibold))
                                Button("Show") { revealed = true }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .foregroundStyle(.white)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .onTapGesture { if !sensitive || revealed { onTap() } }
                    .accessibilityLabel(Text("Photo"))
                    .accessibilityAddTraits(.isButton)
            } else {
                Label("Photo unavailable", systemImage: "photo").padding()
            }
        }
        .task {
            if incoming { sensitive = await SensitiveContent.isSensitive(url) }
        }
    }
}

// MARK: - Voice

struct VoiceBubble: View {
    @Environment(AppModel.self) private var model
    let name: String
    let duration: Double
    let mine: Bool
    private let player = VoicePlayer.shared

    private var playing: Bool { player.playingFile == name }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                player.toggle(name, url: model.mediaFile(name))
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(playing ? "Pause" : "Play"))
            Waveform(seed: name, progress: playing ? player.progress : 0, mine: mine)
                .frame(width: 120, height: 26)
            Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                .font(.caption.monospacedDigit())
                .opacity(0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Voice message"))
    }
}

struct Waveform: View {
    let seed: String
    let progress: Double
    let mine: Bool

    var body: some View {
        let bars = Waveform.levels(seed)
        GeometryReader { geo in
            HStack(alignment: .center, spacing: 2) {
                ForEach(bars.indices, id: \.self) { i in
                    Capsule()
                        .fill(Double(i) / Double(bars.count) <= progress && progress > 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.4)))
                        .frame(width: max(1.5, (geo.size.width - CGFloat(bars.count) * 2) / CGFloat(bars.count)), height: max(3, geo.size.height * bars[i]))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    static func levels(_ seed: String) -> [CGFloat] {
        var h: UInt64 = 1469598103934665603
        for b in seed.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return (0..<28).map { i in
            h = h &* 6364136223846793005 &+ 1442695040888963407
            let v = CGFloat((h >> 33) % 100) / 100
            let envelope = sin(CGFloat(i) / 27 * .pi) * 0.5 + 0.5
            return 0.25 + 0.75 * v * envelope
        }
    }
}
