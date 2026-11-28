import SwiftUI
import StoreKit

@main
struct VoceApp: App {
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Notifier.shared.configure()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Color.brand)
                .onOpenURL { url in
                    if let card = ContactCard(url: url) { model.pendingCard = card }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.sceneBecameActive()
            case .background: model.sceneEnteredBackground()
            default: break
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        ZStack {
            if model.hasIdentity {
                MainTabView()
                    .transition(.opacity)
            } else {
                OnboardingView()
                    .transition(.opacity)
            }
            if model.isLocked && model.hasIdentity {
                LockView()
                    .transition(.opacity)
                    .zIndex(2)
            } else if scenePhase != .active && model.hasIdentity {
                PrivacyCover()
                    .zIndex(1)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.hasIdentity)
        .animation(.easeInOut(duration: 0.2), value: model.isLocked)
        .overlay(alignment: .top) {
            if let toast = model.toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.1), radius: 12, y: 4)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: model.toast)
        .onChange(of: model.reviewToken) { _, _ in
            requestReview()
        }
        .sheet(item: $model.pendingCard) { card in
            AddContactConfirmView(card: card, verifiedInPerson: false)
        }
    }
}

extension ContactCard: Identifiable {}

struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.selectedTab) {
            ChatListView()
                .tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right.fill") }
                .badge(model.totalUnread)
                .tag(AppTab.chats)
            FeedView()
                .tabItem { Label("Feed", systemImage: "square.stack.fill") }
                .tag(AppTab.feed)
            NearbyView()
                .tabItem { Label("Nearby", systemImage: "dot.radiowaves.left.and.right") }
                .tag(AppTab.nearby)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                .tag(AppTab.settings)
        }
    }
}

struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            Image(systemName: "lock.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}

struct LockView: View {
    @Environment(AppModel.self) private var model
    @State private var trying = false

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 20) {
                Spacer()
                AppGlyph(size: 84)
                Text("Voce is locked")
                    .font(.title2.weight(.semibold))
                Text("Your chats stay private until you unlock.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    unlock()
                } label: {
                    Label(String(localized: "Unlock with \(AppLock.biometryName)"), systemImage: "faceid")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal, 32)
                .padding(.bottom, 24)
            }
        }
        .task { unlock() }
    }

    private func unlock() {
        guard !trying else { return }
        trying = true
        Task {
            if await AppLock.authenticate() { model.isLocked = false }
            trying = false
        }
    }
}
