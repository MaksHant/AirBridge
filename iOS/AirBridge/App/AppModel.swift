import SwiftUI
import Observation

/// Everything the screens show. Updated on the main actor by the network half (`onMain`).
@MainActor @Observable final class AppModel {
    static let shared = AppModel()

    // Devices
    var devices: [DeviceRow] = []
    var hosts: [HostRow] = []
    var readyPeers: [PeerInfo] = []
    var batteries: [String: BatteryLevel] = [:]
    var staleOffer: StaleOffer?

    // Pairing: the 6 digits to compare (§3.3, mode `confirm`).
    var prompt: PairPrompt?

    /// A widget or control asked for the trackpad of a device (or the first computer that connects).
    enum RemoteRequest: Equatable { case first, device(String) }
    var openRemote: RemoteRequest?
    /// The computer this iPhone's screen is showing on.
    var sharingScreenTo: String?

    // Transfers
    var transfers: [TransferStatus] = []
    var received: [ReceivedFile] = []

    // Notifications and calls (§13)
    var notifs: [String: RemoteNotif] = [:]
    var order: [String: [String]] = [:]
    var icons: [String: UIImage] = [:]
    var calls: [String: RemoteCall] = [:]
    /// Sources that already got our `notif_sub` this session.
    var subscribed: Set<String> = []

    // A short message at the bottom of the screen.
    var toast: String?
    private var toastWork: DispatchWorkItem?

    // Double-tap to send: the last time the Send Clipboard action ran, what it said, and whether the shortcut (not the bare
    // action) ran it. The guide can't ask iOS whether Back Tap is on; a run is the proof.
    var sendRun: SendRun? = SendRun.load()

    func noteSendRun(viaShortcut: Bool, result: String, ok: Bool) {
        let run = SendRun(at: Date(), viaShortcut: viaShortcut, result: result, ok: ok)
        sendRun = run
        run.save()
    }

    var deviceName: String = Identity.name
    var setupDone: Bool = UserDefaults.standard.bool(forKey: "SetupDone")

    func finishSetup() {
        setupDone = true
        UserDefaults.standard.set(true, forKey: "SetupDone")
    }

    func rename(_ name: String) {
        PeerManager.shared.rename(to: name)
        deviceName = Identity.name
    }

    // MARK: From the network half

    func applyNetwork(devices: [DeviceRow], hosts: [HostRow]) {
        self.devices = devices
        self.hosts = hosts
        let connected = Set(devices.filter(\.connected).map(\.id))
        batteries = batteries.filter { connected.contains($0.key) }
        Surfaces.update()
        #if DEBUG
        // Test hook: launch with `-AirBridgeDebugPair "<device name>"` to start pairing with it as soon as it is seen.
        if let target = UserDefaults.standard.string(forKey: "AirBridgeDebugPair"), !debugPairStarted,
           let h = hosts.first(where: { $0.name == target }) {
            debugPairStarted = true
            PeerManager.shared.pairConfirm(hostId: h.id)
        }
        // Test hooks: `-AirBridgeDebugSendText "<text>"` / `-AirBridgeDebugSendFile <path>` send once something is connected.
        if !debugSendDone, let first = devices.first(where: \.connected) {
            debugSendDone = true
            if let text = UserDefaults.standard.string(forKey: "AirBridgeDebugSendText") {
                ClipboardSync.shared.send(text: text, manual: true)
            }
            if let path = UserDefaults.standard.string(forKey: "AirBridgeDebugSendFile") {
                let staged = Outbox.stage([URL(fileURLWithPath: path)])
                PeerManager.shared.sendFiles(staged.files, to: first.id, cleanup: staged.cleanup)
            }
        }
        #endif
    }

    #if DEBUG
    private var debugPairStarted = false
    private var debugSendDone = false
    #endif

    func notice(_ text: String) {
        toast = text
        toastWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func showPairPrompt(_ p: PairPrompt) { prompt = p }

    func endPairPrompt(_ id: String) {
        if prompt?.id == id { prompt = nil }
    }

    // MARK: Transfers

    func updateTransfer(_ s: TransferStatus) {
        if let i = transfers.firstIndex(where: { $0.id == s.id }) { transfers[i] = s } else { transfers.insert(s, at: 0) }
        if transfers.count > 30 { transfers.removeLast(transfers.count - 30) }
    }

    func clearFinishedTransfers() {
        transfers.removeAll { if case .active = $0.phase { return false }; if case .waiting = $0.phase { return false }; return true }
    }

    func noteReceived(_ urls: [URL], from peer: String) {
        let items = urls.map { ReceivedFile(url: $0, from: peer, at: Date()) }
        received.insert(contentsOf: items, at: 0)
    }

    func loadReceived() {
        let dir = TransferService.destination
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        received = urls.compactMap { u -> ReceivedFile? in
            let v = try? u.resourceValues(forKeys: Set(keys))
            guard v?.isRegularFile == true else { return nil }
            return ReceivedFile(url: u, from: nil, at: v?.contentModificationDate ?? .distantPast)
        }.sorted { $0.at > $1.at }
    }

    // MARK: Notifications

    func removeNotifs(of peerId: String) {
        for (id, n) in notifs where n.peerId == peerId { notifs[id] = nil; LocalAlerts.remove(id: "n-\(id)") }
        order[peerId] = nil
    }

    /// Notifications of one device in its own order (top first), unknown ones newest first.
    func notifList(for peerId: String) -> [RemoteNotif] {
        let mine = notifs.values.filter { $0.peerId == peerId }
        let rank = Dictionary((order[peerId] ?? []).enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return mine.sorted { a, b in
            switch (rank[a.key], rank[b.key]) {
            case let (x?, y?): return x < y
            case (nil, _?): return true
            case (_?, nil): return false
            default: return a.ts > b.ts
            }
        }
    }

    var unreadCount: Int { notifs.values.filter { !$0.isStatus }.count }
}

struct ReceivedFile: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    let from: String?
    let at: Date
}

struct SendRun: Codable, Equatable {
    let at: Date
    let viaShortcut: Bool
    let result: String
    let ok: Bool

    static func load() -> SendRun? {
        UserDefaults.standard.data(forKey: "SendClipboardLastRun").flatMap { try? JSONDecoder().decode(SendRun.self, from: $0) }
    }

    func save() {
        if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "SendClipboardLastRun") }
    }
}

/// "Connect through my server": while the switch is on, this iPhone asks the relay where its paired devices are
/// (`/v1/find`) and dials into their rooms - every 20 seconds, and straight away when the app comes to the screen.
/// A device that announces itself on this Wi-Fi is left to the local network instead.
///
/// Unlike the Mac and the Android phones, the iPhone never announces itself: iOS has no server role (it cannot hold
/// a pipe open for someone else to dial into), so the computers and phones are the ones on the relay, and the iPhone
/// is always the one that dials.
@MainActor final class RelayAuto {
    static let shared = RelayAuto()
    private var timer: Timer?
    private var busy = false

    var isOn: Bool { Relay.on }

    func setOn(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Relay.onKey)
        if on { start() } else { stop() }
    }

    func start() {
        guard isOn else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            Task { @MainActor in await RelayAuto.shared.tick() }
        }
        Task { await tick() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() async {
        guard isOn, !busy else { return }
        busy = true
        defer { busy = false }
        for p in PeerStore.shared.all() {
            if PeerManager.shared.hasReady(p.id) { continue }
            // Announces itself on this Wi-Fi right now: the local network is the road to take, not the server.
            if PeerManager.shared.isSeen(p.id) { continue }
            if let room = try? await Relay.find(id: p.id) {
                PeerManager.shared.joinRelay(room, peerId: p.id)
            }
        }
    }
}
