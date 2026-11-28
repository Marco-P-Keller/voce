import SwiftUI

struct NearbyView: View {
    @Environment(AppModel.self) private var model
    @State private var showAdd = false
    @State private var showInvite = false
    @State private var showHow = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 14) {
                        PulseView(active: model.nearbyCount > 0)
                            .frame(width: 200, height: 200)
                        Text(headline)
                            .font(.title2.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .contentTransition(.numericText())
                        Text(model.nearbyCount > 0 ? "Messages are passed along while Voce is open." : "Keep Voce open. When another iPhone with Voce comes close, messages are exchanged automatically.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }

                Section {
                    Button { showAdd = true } label: {
                        Label("Add Contact", systemImage: "qrcode.viewfinder")
                    }
                    Button { showInvite = true } label: {
                        Label("Invite Friends to Voce", systemImage: "square.and.arrow.up")
                    }
                }

                Section {
                    statRow("Waiting to be delivered", value: "\(pendingOwn)", symbol: "tray.and.arrow.up")
                    statRow("Carried for others", value: "\(model.relay.storedForOthersCount)", symbol: "shippingbox")
                    statRow("Helped deliver", value: "\(model.relay.relayedCount)", symbol: "arrow.triangle.branch")
                    statRow("Storage used", value: ByteCountFormatter.string(fromByteCount: Int64(model.relay.storedForOthersBytes), countStyle: .file), symbol: "internaldrive")
                } header: {
                    Text("Mesh")
                } footer: {
                    Text(model.relayAllowed ? "Your iPhone carries sealed messages for others. It can't read them, and they are deleted once delivered or after 14 days." : "Carrying messages for others is turned off. You can change this in Settings.")
                }
                .id(model.meshVersion)

                Section {
                    Button { showHow = true } label: {
                        Label("How Voce Works", systemImage: "questionmark.circle")
                    }
                }
            }
            .navigationTitle("Nearby")
            .sheet(isPresented: $showAdd) { AddContactView() }
            .sheet(isPresented: $showInvite) { InviteView() }
            .sheet(isPresented: $showHow) { HowItWorksView() }
        }
    }

    private var pendingOwn: Int { model.db.pendingAcks.count }

    private var headline: String {
        switch model.nearbyCount {
        case 0: return String(localized: "No one nearby yet")
        case 1: return String(localized: "1 device nearby")
        default: return String(localized: "\(model.nearbyCount) devices nearby")
        }
    }

    private func statRow(_ title: LocalizedStringKey, value: String, symbol: String) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

struct InviteView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Spacer()
                QRCodeView(text: Links.appStore.absoluteString)
                    .frame(width: 220, height: 220)
                    .padding(18)
                    .background(.white, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: .black.opacity(0.08), radius: 20, y: 8)
                Text("Scan to get Voce")
                    .font(.title2.weight(.semibold))
                Text("Friends can scan this with the iPhone camera to open Voce in the App Store. Voce is free.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
                ShareLink(item: Links.appStore, message: Text("Let's chat on Voce. It works without internet, no phone number needed.")) {
                    Label("Share Link", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
            .navigationTitle("Invite Friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct HowItWorksView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    FeatureRow(symbol: "qrcode", title: "1. Add friends in person", text: "Scan each other's Voce code. Your identity is a cryptographic key created on your iPhone. No phone number, no email, no account.")
                    FeatureRow(symbol: "lock.fill", title: "2. Everything is encrypted", text: "Each message is encrypted on your iPhone for one recipient (X25519, ChaCha20-Poly1305). With a spoken key, it is sealed a second time with a key made from your phrase (Argon2id).")
                    FeatureRow(symbol: "dot.radiowaves.left.and.right", title: "3. Phones pass it along", text: "Voce connects to iPhones nearby over Bluetooth and Wi‑Fi. If your friend isn't in range, other Voce users carry the sealed message until it reaches them, like a relay race.")
                    FeatureRow(symbol: "eye.slash", title: "4. Relays see nothing", text: "Carriers only see an anonymous mailbox number that changes every day. They can't tell who wrote the message or who it's for.")
                    FeatureRow(symbol: "checkmark.circle", title: "5. Delivered, then deleted", text: "When the message arrives, your friend's iPhone sends a receipt and every carrier deletes its copy. Undelivered messages expire after 14 days.")
                    FeatureRow(symbol: "hand.raised", title: "Fair to the network", text: "Every message includes a small proof of work and a size limit, which keeps spam out of the mesh.")
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Good to know").font(.headline)
                        Text("Voce exchanges messages while the app is open on at least one of the phones. iOS pauses apps in the background, so leave Voce open when you're waiting for a message. Voce does not use the internet or any server.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(24)
            }
            .navigationTitle("How Voce Works")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
