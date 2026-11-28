import Foundation
import MultipeerConnectivity

/// Finds nearby phones running Voce over Bluetooth and Wi‑Fi (Multipeer Connectivity)
/// and exchanges frames with them. Peers are identified by a random name that changes
/// every time the app starts, so nearby devices can't recognise you.
@MainActor
final class MeshService: NSObject {
    static let serviceType = "voce-mesh"
    private static let maxPeers = 7

    private var myPeer: MCPeerID
    private var session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser
    private var browser: MCNearbyServiceBrowser
    private(set) var isRunning = false

    var onFrame: ((Frame, MCPeerID) -> Void)?
    var onPeerConnected: ((MCPeerID) -> Void)?
    var onPeersChanged: ((Int) -> Void)?

    var connectedPeers: [MCPeerID] { session.connectedPeers }

    override init() {
        let peer = MCPeerID(displayName: MeshService.randomName())
        myPeer = peer
        session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        advertiser = MCNearbyServiceAdvertiser(peer: peer, discoveryInfo: ["v": "1"], serviceType: MeshService.serviceType)
        browser = MCNearbyServiceBrowser(peer: peer, serviceType: MeshService.serviceType)
        super.init()
        session.delegate = self
        advertiser.delegate = self
        browser.delegate = self
    }

    private static func randomName() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<12).map { _ in chars.randomElement()! })
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        advertiser.stopAdvertisingPeer()
        browser.stopBrowsingForPeers()
        session.disconnect()
        onPeersChanged?(0)
    }

    /// Restart with a fresh random identity (used after the app returns from background).
    func restart() {
        stop()
        let peer = MCPeerID(displayName: MeshService.randomName())
        myPeer = peer
        session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        advertiser = MCNearbyServiceAdvertiser(peer: peer, discoveryInfo: ["v": "1"], serviceType: MeshService.serviceType)
        browser = MCNearbyServiceBrowser(peer: peer, serviceType: MeshService.serviceType)
        session.delegate = self
        advertiser.delegate = self
        browser.delegate = self
        start()
    }

    func send(_ frame: Frame, to peers: [MCPeerID]) {
        let targets = peers.filter { session.connectedPeers.contains($0) }
        guard !targets.isEmpty, let data = frame.encoded() else { return }
        try? session.send(data, toPeers: targets, with: .reliable)
    }

    func broadcast(_ frame: Frame, except: MCPeerID? = nil) {
        send(frame, to: session.connectedPeers.filter { $0 != except })
    }
}

extension MeshService: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        Task { @MainActor in
            guard session === self.session else { return }
            if state == .connected { self.onPeerConnected?(peerID) }
            self.onPeersChanged?(session.connectedPeers.count)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard data.count <= 2 * 1024 * 1024, let frame = Frame.decode(data) else { return }
        Task { @MainActor in
            guard session === self.session else { return }
            self.onFrame?(frame, peerID)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension MeshService: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let handler = invitationHandler
        Task { @MainActor in
            let accept = self.session.connectedPeers.count < MeshService.maxPeers
            handler(accept, accept ? self.session : nil)
        }
    }
}

extension MeshService: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            guard browser === self.browser else { return }
            // Only one side invites, to avoid duplicate connections.
            guard self.myPeer.displayName < peerID.displayName else { return }
            guard self.session.connectedPeers.count < MeshService.maxPeers, !self.session.connectedPeers.contains(peerID) else { return }
            browser.invitePeer(peerID, to: self.session, withContext: nil, timeout: 20)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}
