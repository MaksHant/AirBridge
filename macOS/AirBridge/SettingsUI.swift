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

/// The tabs of the menu's Settings.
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

/// Three-way tab switch in the style of "Ring on this Mac": the highlight slides between the tabs.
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
    /// True when the relay answers its health check.
    func self_check() async -> Bool { false }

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

/// Settings: the address of the relay, a button to check it, and the way in.
struct RelaySettingsSection: View {
    @AppStorage(Relay.addressKey) private var address = ""
    @State private var state: String?
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07))
                    Image(systemName: "globe").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tr("Relay server")).font(.callout)
                    Text(tr("Two devices on different networks")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
            }
            TextField(tr("https://relay.example.com"), text: $address)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            HStack(spacing: 6) {
                Button(checking ? tr("Checking…") : tr("Check")) { check() }
                    .disabled(checking || address.trimmingCharacters(in: .whitespaces).isEmpty)
                    .controlSize(.small)
                Button(tr("Over the internet…")) { RelayFlow.shared.show() }
                    .controlSize(.small)
                Spacer(minLength: 4)
                if let state { Text(state).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func check() {
        checking = true
        state = nil
        Task {
            let ok = await Relay.reachable()
            checking = false
            state = ok ? tr("The relay answers") : tr("No answer from the relay")
        }
    }
}

/// One dialog: room name, PIN, and two ways in. Creating a room makes us the host (we listen);
/// joining makes us the client (we dial) and then the 6 digits are confirmed as usual.
@MainActor
final class RelayFlow {
    static let shared = RelayFlow()

    func show() {
        let alert = NSAlert()
        alert.messageText = tr("Connect over the internet")
        alert.informativeText = tr("Create a room, or join one with its name and PIN.")

        let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 58))
        let nameField = NSTextField(frame: NSRect(x: 0, y: 32, width: 280, height: 22))
        nameField.placeholderString = tr("Room name")
        let pinField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 22))
        pinField.placeholderString = tr("6-digit PIN")
        box.addSubview(nameField)
        box.addSubview(pinField)
        alert.accessoryView = box
        alert.addButton(withTitle: tr("Create room"))
        alert.addButton(withTitle: tr("Join"))
        alert.addButton(withTitle: tr("Cancel"))

        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        let creating = answer == .alertFirstButtonReturn
        let joining = answer == .alertSecondButtonReturn
        guard creating || joining else { return }

        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = pinField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { note(tr("Enter a room name")); return }
        guard pin.count == 6 else { note(tr("The PIN is 6 digits")); return }

        Task {
            do {
                if creating {
                    let room = try await Relay.createRoom(name: name, pin: pin)
                    PeerManager.shared.acceptRelay(room)
                    note(tr("Room {0} is open. Its PIN is {1} — enter the same on the other device.", name, pin))
                } else {
                    let room = try await Relay.joinRoom(name: name, pin: pin)
                    PeerManager.shared.joinRelay(room)
                    note(tr("Connecting… both devices should show the same 6 digits."))
                }
            } catch {
                note(error.localizedDescription)
            }
        }
    }

    private func note(_ text: String) {
        let a = NSAlert()
        a.messageText = text
        a.addButton(withTitle: tr("OK"))
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

// MARK: - The simple mode: one switch, no rooms

/// While the switch is on, this Mac tells the relay it is online (so its paired devices can reach it)
/// and looks for the paired devices itself. Nothing here runs when the switch is off.
@MainActor
final class RelayAuto {
    static let shared = RelayAuto()
    private var timer: Timer?
    private var busy = false
    private var hosting = false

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
    }

    private func tick() async {
        guard isOn, !busy else { return }
        busy = true
        defer { busy = false }

        if !hosting, let room = try? await Relay.here(id: Identity.id) {
            PeerManager.shared.acceptRelay(room)
            hosting = true
        }

        // Only the device with the smaller id dials, so two devices never dial each other at once.
        for p in PeerStore.shared.all() where p.id < Identity.id {
            if PeerManager.shared.hasReady(p.id) { continue }
            if let room = try? await Relay.find(id: p.id) {
                PeerManager.shared.joinRelay(room)
            }
        }
    }
}

/// Settings: server address, its key, and the one switch that turns all of it on.
struct RelaySettingsSection: View {
    @AppStorage(Relay.addressKey) private var address = ""
    @AppStorage(Relay.keyKey) private var key = ""
    @AppStorage(Relay.onKey) private var on = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            SettingToggleRow(icon: "globe", title: tr("Connect through my server"),
                             hint: tr("For when the devices are not on the same Wi-Fi"), isOn: $on)
                .onChange(of: on) { _, v in RelayAuto.shared.setOn(v) }
            TextField(tr("https://relay.example.com"), text: $address)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            SecureField(tr("Server key"), text: $key)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize(horizontal: false, vertical: true)
    }
}
