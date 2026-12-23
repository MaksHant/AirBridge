import SwiftUI

/// One setting: an icon tile, a title (and optional hint), and a soft switch whose knob springs across and
/// shows a tick when on. Calm colours, playful motion; the whole row is the click target.
struct SettingToggleRow: View {
    let icon: String
    let title: String
    var hint: String? = nil
    @Binding var isOn: Bool
    var enabled: Bool = true
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.62)) { isOn.toggle() }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(isOn ? 0.14 : 0.07))
                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(isOn ? .primary : .secondary)
                        .symbolEffect(.bounce, value: isOn)
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout).foregroundStyle(.primary).lineLimit(2)
                    if let hint { Text(hint).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 8)
                SoftSwitch(isOn: isOn)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? tr("On") : tr("Off"))
        .accessibilityAddTraits(.isButton)
    }
}

/// The switch itself: graphite track when off, near-white when on, knob with a small tick.
struct SoftSwitch: View {
    let isOn: Bool
    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? Color.primary.opacity(0.85) : Color.primary.opacity(0.14))
            Circle()
                .fill(isOn ? Color(nsColor: .windowBackgroundColor) : Color.white)
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                .overlay(
                    Image(systemName: "checkmark")
                        .font(.system(size: 7.5, weight: .heavy))
                        .foregroundStyle(Color.primary.opacity(0.85))
                        .opacity(isOn ? 1 : 0)
                        .scaleEffect(isOn ? 1 : 0.4)
                )
                .padding(2)
        }
        .frame(width: 34, height: 20)
    }
}

/// A small pill button for secondary tools (Displays, Clipboard filters…).
struct ToolPill: View {
    let title: String
    let icon: String
    @State private var hovering = false
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(title)
        }
            .font(.caption)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.primary.opacity(hovering ? 0.10 : 0.05)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
            .contentShape(Capsule())
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }
}

/// A setting that opens something: icon tile, title and hint, and a small labelled button on the right.
struct SettingActionRow: View {
    let icon: String
    let title: String
    var hint: String? = nil
    let action: String
    let perform: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07))
                    Image(systemName: icon).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout).foregroundStyle(.primary).lineLimit(2)
                    if let hint { Text(hint).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 8)
                Text(action).font(.caption.weight(.medium))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.1)))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hovering ? 0.06 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .accessibilityLabel(title)
    }
}

/// The tabs of Settings.
enum SettingsTab: String, CaseIterable {
    case general, computers, phone, screenTime
    var title: String {
        switch self {
        case .general: tr("General")
        case .computers: tr("Computers")
        case .phone: tr("Phone")
        case .screenTime: tr("Screen time")
        }
    }
}

/// Tab switch: the highlight slides between the tabs.
struct SettingsTabs: View {
    @Binding var selection: String
    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases, id: \.rawValue) { t in
                let on = selection == t.rawValue
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78)) { selection = t.rawValue }
                } label: {
                    Text(t.title)
                        .font(.caption.weight(on ? .semibold : .regular))
                        .foregroundStyle(on ? Color(nsColor: .windowBackgroundColor) : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if on { Capsule().fill(Color.primary.opacity(0.85)).matchedGeometryEffect(id: "tab", in: pill) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
}

/// Settings: which corner of the screen the transfer cards use (also in a card's own menu: press and hold).
struct TransferCornerRow: View {
    @AppStorage(DropSettings.cornerKey) private var corner = HUDCorner.topRight.rawValue

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07))
                Image(systemName: "rectangle.inset.topright.filled").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
            }
            .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(tr("Transfer cards")).font(.callout)
                Text(tr("Swipe one away to keep it in the menu bar")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Picker(tr("Transfer cards"), selection: $corner) {
                ForEach(HUDCorner.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .onChange(of: corner) { TransferHUD.shared.move(to: HUDCorner(rawValue: corner) ?? .topRight) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

// MARK: - Relay: the setting, and the "over the internet" flow

extension Relay {
    static func reachable() async -> Bool {
        let raw = address.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !raw.isEmpty, let url = URL(string: raw + "/v1/health") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (_, response) = try? await URLSession.shared.data(for: req),
              let code = (response as? HTTPURLResponse)?.statusCode else { return false }
        return code == 200
    }
}

// MARK: - The simple mode: one switch, no rooms

/// While the switch is on, this Mac tells the relay it is online (so its paired devices can reach it) and looks
/// for the paired devices it is the one to dial. Nothing here runs when the switch is off.
@MainActor
final class RelayAuto {
    static let shared = RelayAuto()
    private var timer: Timer?
    private var busy = false
    private var hosting = false
    /// Since when a device waits for the server, so the phone has a moment to find this Mac on the local network
    /// first (it sweeps the addresses of this network by itself).
    private var waitingSince: [String: Date] = [:]
    private var soon = false

    var isOn: Bool { UserDefaults.standard.bool(forKey: Relay.onKey) }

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
        hosting = false
        waitingSince = [:]
    }

    private func tick() async {
        guard isOn, !busy else { return }
        busy = true
        defer { busy = false }

        // A pipe that died (the relay restarted, the network changed) is no pipe at all: announce again.
        if hosting && !PeerManager.shared.relayHostAlive() { hosting = false }

        if !hosting {
            do {
                let room = try await Relay.here(id: Identity.id)
                PeerManager.shared.acceptRelay(room)
                hosting = true
                NSLog("AirBridge.Relay: on the relay, waiting for my devices")
            } catch {
                NSLog("AirBridge.Relay: failed: %@", error.localizedDescription)
            }
        }

        // Only the device with the smaller id dials, so two devices never dial each other through the relay at
        // once. The peer is known, so the key we share authenticates the session: no digits to compare.
        for p in PeerStore.shared.all() where p.id < Identity.id {
            if PeerManager.shared.hasReady(p.id) { waitingSince[p.id] = nil; continue }
            // Announces itself on this Wi-Fi right now: the local network is the road to take, not the server.
            if AppModel.shared.hosts.contains(where: { $0.id == p.id }) { waitingSince[p.id] = nil; continue }
            // A phone on the same network finds this Mac by itself (it sweeps the addresses while no relay session
            // is up), so the server is only used when it stays silent for a few seconds.
            let since = waitingSince[p.id] ?? Date()
            waitingSince[p.id] = since
            if Date().timeIntervalSince(since) < 5 { lookAgainSoon(); continue }
            if let room = try? await Relay.find(id: p.id) {
                PeerManager.shared.joinRelay(room, peerId: p.id)
            }
        }
    }

    /// Look again in a few seconds instead of waiting for the 20 s timer (the local network gets its chance first).
    private func lookAgainSoon() {
        guard !soon else { return }
        soon = true
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            soon = false
            await tick()
        }
    }
}

/// Settings › "my server": its address, its key and the switch. Few lines, because the rest is automatic.
struct RelaySettingsSection: View {
    @AppStorage(Relay.addressKey) private var address = ""
    @AppStorage(Relay.keyKey) private var key = ""
    @AppStorage(Relay.onKey) private var on = false
    @AppStorage(ClipboardSync.autoSendKey) private var clipAuto = true

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            SettingToggleRow(icon: "globe", title: "Соединяться через мой сервер",
                             hint: "Когда устройства не в одной сети Wi-Fi", isOn: $on)
                .onChange(of: on) { _, v in RelayAuto.shared.setOn(v) }
            TextField("https://relay.example.com", text: $address)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            SecureField("Ключ сервера", text: $key)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            Divider().padding(.vertical, Theme.xs)
            SettingToggleRow(icon: "doc.on.clipboard", title: "Буфер обмена: отправлять скопированное само",
                             hint: "Включено — всё скопированное здесь уходит на устройства", isOn: $clipAuto)
            SettingActionRow(icon: "paperplane", title: "Отправить буфер сейчас",
                             hint: "Что сейчас в буфере — на подключённые устройства", action: "Отправить") {
                let sent = ClipboardSync.shared.sendCurrent()
                AppModel.shared.notice(sent ? "Буфер отправлен" : "В буфере нечего отправить")
            }
            Divider().padding(.vertical, Theme.xs)
            SendHotkeyRow()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Settings as a window of its own

/// All of AirBridge's settings in one window, in four tabs: the panel in the menu bar keeps only the things
/// one reaches for every day (devices, transfers, mirroring, the QR code).
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @AppStorage("MenuSettingsTab") private var settingsTab = SettingsTab.general.rawValue
    @AppStorage(DropSettings.dockEnabledKey) private var dockEnabled = true
    @AppStorage(DropSettings.autoHideKey) private var autoHideCards = true
    @AppStorage(Updater.checkKey) private var updateCheck = true
    @AppStorage(PhoneNotifSettings.showNotifsKey) private var showPhoneNotifs = true
    @AppStorage(MacNotifSource.shareKey) private var shareMacNotifs = true
    @AppStorage(PhoneNotifSettings.showCallsKey) private var showPhoneCalls = true
    @AppStorage(PhoneNotifSettings.soundsKey) private var phoneSounds = true
    @AppStorage(DevicePowerSources.showKey) private var showPhoneBattery = true
    @AppStorage(ScreenTimeHub.trackKey) private var trackScreenTime = true
    @AppStorage("castCaptureKeyboard") private var castCapture = true
    @AppStorage("castKeyStyle") private var castKeyStyle = "home"

    var body: some View {
        let tab = SettingsTab(rawValue: settingsTab) ?? .general
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SettingsTabs(selection: $settingsTab)
                    .padding(.bottom, Theme.xs)
                switch tab {
                case .general:
                    dropSettingsSection
                    RelaySettingsSection()
                    if !model.screenCaptureAllowed {
                        Button { model.requestScreenCapture() } label: {
                            Label(tr("Let phones show this Mac's screen…"), systemImage: "rectangle.on.rectangle")
                        }
                    }
                    Divider().padding(.vertical, Theme.xs)
                    HotkeySettingsRow()
                case .computers: castKeyboardSection
                case .phone: phoneSettingsSection
                case .screenTime: screenTimeSettingsSection
                }
            }
            .buttonStyle(MenuRowButtonStyle())
            .padding(Theme.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 460, height: 560)
    }

    private var dropSettingsSection: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            SettingToggleRow(icon: "tray.and.arrow.down", title: tr("Drop dock"),
                             hint: tr("Drag files to the menu bar icon to send them"), isOn: $dockEnabled)
            SettingToggleRow(icon: "clock.arrow.circlepath", title: tr("Tidy up finished transfers"),
                             hint: tr("Hide their cards after 5 seconds"), isOn: $autoHideCards)
                .onChange(of: autoHideCards) { TransferHUD.shared.settingsChanged() }
            TransferCornerRow()
            SettingToggleRow(icon: "arrow.down.circle", title: tr("Tell me about new versions"),
                             hint: tr("Looks when AirBridge starts. Nothing about you or this Mac is sent"), isOn: $updateCheck)
                .onChange(of: updateCheck) { updateCheck ? Updater.shared.look() : Updater.shared.later() }
            SettingToggleRow(icon: "power", title: tr("Open at login"), hint: tr("Phones reconnect and screen time counts from the start"),
                             isOn: Binding(get: { LoginItem.isOn }, set: { LoginItem.set($0) }))
            LanguageRow()
            SettingActionRow(icon: "keyboard", title: tr("Tips and shortcuts"), hint: tr("What AirBridge can do, and the keys for it"),
                             action: tr("Open")) { TipsWindow.shared.show() }
            SettingActionRow(icon: "checklist", title: tr("Set up AirBridge"), hint: tr("Permissions, widgets and pairing, step by step"),
                             action: tr("Open")) { SetupGuideWindow.shared.show() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Theme.xs)
    }

    private var castKeyboardSection: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            SettingToggleRow(icon: "keyboard", title: tr("Capture keyboard in full screen"),
                             hint: tr("⌘Tab, ⌘Space and every shortcut go to the computer you're controlling"), isOn: $castCapture)
            SettingToggleRow(icon: "command", title: tr("Shortcuts like this Mac"),
                             hint: tr("⌘C copies on Windows and Linux too; off: keys as printed"),
                             isOn: Binding(get: { castKeyStyle == "home" }, set: { castKeyStyle = $0 ? "home" : "printed" }))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Theme.xs)
    }

    private var phoneSettingsSection: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            SettingToggleRow(icon: "bell.badge", title: tr("Phone notifications"), hint: tr("Show them on this Mac"), isOn: $showPhoneNotifs)
            SettingToggleRow(icon: "bell.and.waves.left.and.right", title: tr("This Mac's notifications"),
                             hint: MacNotifSource.readable ? tr("Show them on your other computers") : tr("Show them on your other computers (needs Full Disk Access)"),
                             isOn: $shareMacNotifs)
                .onChange(of: shareMacNotifs) { _, _ in MacNotifSource.shared.settingsChanged() }
            SettingToggleRow(icon: "phone", title: tr("Phone calls"), hint: tr("See and answer calls here"), isOn: $showPhoneCalls)
            RingModeSetting().disabled(!showPhoneCalls).opacity(showPhoneCalls ? 1 : 0.45)
            SettingToggleRow(icon: "speaker.wave.2", title: tr("Sounds"), hint: tr("Play a sound for phone notifications"),
                             isOn: $phoneSounds, enabled: showPhoneNotifs || showPhoneCalls)
            SettingToggleRow(icon: "battery.75percent", title: tr("Phone battery"), hint: tr("List it in the Batteries widget"),
                             isOn: $showPhoneBattery)
                .onChange(of: showPhoneBattery) { _, _ in DevicePowerSources.shared.refresh() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Theme.xs)
    }

    private var screenTimeSettingsSection: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            SettingToggleRow(icon: "hourglass", title: tr("This Mac's screen time"), hint: tr("Count it for the AirBridge widget"),
                             isOn: $trackScreenTime)
                .onChange(of: trackScreenTime) { _, _ in LocalScreenTime.shared.settingChanged() }
            SettingActionRow(icon: "clock.arrow.circlepath", title: tr("This Mac's past screen time"),
                             hint: LocalScreenTime.shared.historyAvailable ? tr("Read from macOS's own records") : tr("Needs Full Disk Access to fill in the whole day"),
                             action: LocalScreenTime.shared.historyAvailable ? tr("On") : tr("Turn on")) {
                if !LocalScreenTime.shared.historyAvailable,
                   let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                    NSWorkspace.shared.open(url)
                }
                LocalScreenTime.shared.refreshHistory(force: true)
            }
            SettingActionRow(icon: "chart.bar.xaxis", title: tr("Screen Time"), hint: tr("Every device, day by day"), action: tr("Open")) {
                ScreenTimeWindow.shared.show()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Theme.xs)
    }
}

/// The window that holds [SettingsView]: opened by the button in the menu bar panel. One window, brought forward
/// every time.
@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        AppWindows.closeMenuPanel()
        if window == nil {
            let host = NSHostingView(rootView: LanguageRoot { SettingsView(model: .shared) })
            host.sizingOptions = []
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = tr("Settings")
            w.isReleasedWhenClosed = false
            w.contentView = host
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}
