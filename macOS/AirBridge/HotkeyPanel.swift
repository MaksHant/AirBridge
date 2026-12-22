import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI

/// A floating AirBridge panel you summon with a keyboard shortcut, so the app is reachable even when its menu bar
/// icon is hidden — which happens when an app with a long menu (Android Studio, IntelliJ) is frontmost on a notched
/// or narrow screen and macOS clips the status icons. It shows the same panel as the menu bar (`MenuView`), near the
/// top-right of the screen the pointer is on, and closes on Esc or when you click away.
///
/// The shortcut is a Carbon hot key (`RegisterEventHotKey`), which needs no Accessibility or Input Monitoring grant.
@MainActor final class HotkeyPanel: NSObject, NSWindowDelegate {
    static let shared = HotkeyPanel()

    static let enabledKey = "PanelHotkeyEnabled"
    static let keyCodeKey = "PanelHotkeyKeyCode"
    static let modsKey = "PanelHotkeyCarbonMods"

    /// Default: ⌃⌥⌘A.
    static let defaultKeyCode = UInt32(kVK_ANSI_A)
    static let defaultMods = UInt32(controlKey | optionKey | cmdKey)

    private var panel: NSPanel?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var escMonitor: Any?

    var enabled: Bool {
        if UserDefaults.standard.object(forKey: Self.enabledKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: Self.enabledKey)
    }
    var keyCode: UInt32 {
        let v = UInt32(UserDefaults.standard.integer(forKey: Self.keyCodeKey))
        return UserDefaults.standard.object(forKey: Self.keyCodeKey) == nil ? Self.defaultKeyCode : v
    }
    var carbonMods: UInt32 {
        let v = UInt32(UserDefaults.standard.integer(forKey: Self.modsKey))
        return UserDefaults.standard.object(forKey: Self.modsKey) == nil ? Self.defaultMods : v
    }

    // MARK: hot key

    func start() {
        registerHotKey()
        // The "send the selection" shortcut lives next to this one and is started with it.
        SendHotkey.shared.start()
    }

    /// Re-read the shortcut from settings and (re)install it. Call after the user changes it.
    func reload() { registerHotKey() }

    private func registerHotKey() {
        unregisterHotKey()
        guard enabled else { return }

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData else { return noErr }
            let me = Unmanaged<HotkeyPanel>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { me.toggle() }
            return noErr
        }, 1, &eventType, selfPtr, &handlerRef)

        let id = EventHotKeyID(signature: OSType(0x41425247 /* "ABRG" */), id: 1)
        RegisterEventHotKey(keyCode, carbonMods, id, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    private func unregisterHotKey() {
        if let h = hotKeyRef { UnregisterEventHotKey(h); hotKeyRef = nil }
        if let h = handlerRef { RemoveEventHandler(h); handlerRef = nil }
    }

    // MARK: panel

    func toggle() {
        if let p = panel, p.isVisible { hide() } else { show() }
    }

    func show() {
        let p = panel ?? makePanel()
        panel = p
        // Size to the panel's current content (like the menu bar popover sizing on open).
        p.contentView?.layoutSubtreeIfNeeded()
        let fit = p.contentView?.fittingSize ?? NSSize(width: 320, height: 480)
        p.setContentSize(NSSize(width: 320, height: min(max(fit.height, 220), 760)))
        position(p)
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            if e.keyCode == UInt16(kVK_Escape) { self?.hide(); return nil }
            return e
        }
    }

    func hide() {
        panel?.orderOut(nil)
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
    }

    private func makePanel() -> NSPanel {
        let host = NSHostingView(rootView: LanguageRoot { MenuView(model: .shared) })
        host.translatesAutoresizingMaskIntoConstraints = false

        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.wantsLayer = true
        container.layer?.cornerRadius = 12
        container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        container.addSubview(blur)
        container.addSubview(host)
        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            blur.topAnchor.constraint(equalTo: container.topAnchor),
            blur.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 420),
                        styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        p.isMovableByWindowBackground = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.contentView = container
        p.delegate = self
        return p
    }

    /// Top-right of the screen the pointer is on, just under the menu bar — where people look for the icon.
    private func position(_ p: NSPanel) {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let vf = screen?.visibleFrame else { return }
        let size = p.frame.size
        let x = vf.maxX - size.width - 8
        let y = vf.maxY - size.height - 8
        p.setFrameOrigin(NSPoint(x: max(vf.minX + 8, x), y: y))
    }

    // Click away → close, like the menu bar popover.
    func windowDidResignKey(_ notification: Notification) { hide() }

    // MARK: shortcut display / change

    static func save(keyCode: UInt32, carbonMods: UInt32) {
        UserDefaults.standard.set(Int(keyCode), forKey: keyCodeKey)
        UserDefaults.standard.set(Int(carbonMods), forKey: modsKey)
    }

    var shortcutString: String { Self.shortcutString(keyCode: keyCode, carbonMods: carbonMods) }

    static func shortcutString(keyCode: UInt32, carbonMods: UInt32) -> String {
        var s = ""
        if carbonMods & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonMods & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonMods & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonMods & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyLabel(keyCode)
    }

    /// US-layout key names for the common keys people choose for a shortcut.
    static func keyLabel(_ code: UInt32) -> String {
        let map: [UInt32: String] = [
            0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",
            16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",25:"9",26:"7",28:"8",29:"0",31:"O",32:"U",
            34:"I",35:"P",37:"L",38:"J",40:"K",45:"N",46:"M",49:tr("Space"),36:tr("Return"),48:"Tab",53:"Esc",
            43:",",47:".",44:"/",41:";",39:"'",33:"[",30:"]",42:"\\",50:"`",27:"-",24:"=",
        ]
        return map[code] ?? "key \(code)"
    }
}

/// "Send the selection": a second global shortcut that works in any app - Telegram included, where the context
/// menu is the app's own and cannot be extended.
///
/// How it gets the selection: first the focused element is asked for its selected text over Accessibility (no copy
/// at all); if the app does not offer it, ⌘C is pressed for it (up to three tries, a little apart - some apps are
/// slow to answer). Then the connected devices are offered: one - it goes there at once, several - a list.
/// When it cannot work it says why (an alert), instead of staying silent.
///
/// Default ⌃⌥C: two modifiers, nothing macOS already uses. Changeable in Settings (see [SendHotkeyRow]).
@MainActor final class SendHotkey: NSObject {
    static let shared = SendHotkey()

    static let enabledKey = "SendHotkeyEnabled"
    static let keyCodeKey = "SendHotkeyKeyCode"
    static let modsKey = "SendHotkeyCarbonMods"
    /// Default: ⌃⌥C.
    static let defaultKeyCode = UInt32(kVK_ANSI_C)
    static let defaultMods = UInt32(controlKey | optionKey)

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    var enabled: Bool {
        if UserDefaults.standard.object(forKey: Self.enabledKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: Self.enabledKey)
    }
    var keyCode: UInt32 {
        UserDefaults.standard.object(forKey: Self.keyCodeKey) == nil ? Self.defaultKeyCode : UInt32(UserDefaults.standard.integer(forKey: Self.keyCodeKey))
    }
    var carbonMods: UInt32 {
        UserDefaults.standard.object(forKey: Self.modsKey) == nil ? Self.defaultMods : UInt32(UserDefaults.standard.integer(forKey: Self.modsKey))
    }
    var shortcutString: String { HotkeyPanel.shortcutString(keyCode: keyCode, carbonMods: carbonMods) }

    static func save(keyCode: UInt32, carbonMods: UInt32) {
        UserDefaults.standard.set(Int(keyCode), forKey: keyCodeKey)
        UserDefaults.standard.set(Int(carbonMods), forKey: modsKey)
    }

    func start() { register() }
    func reload() { register() }

    private func register() {
        if let h = hotKeyRef { UnregisterEventHotKey(h); hotKeyRef = nil }
        if let h = handlerRef { RemoveEventHandler(h); handlerRef = nil }
        guard enabled else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let me = Unmanaged<SendHotkey>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { me.fire() }
            return noErr
        }, 1, &eventType, selfPtr, &handlerRef)
        let id = EventHotKeyID(signature: OSType(0x41425253 /* "ABRS" */), id: 2)
        let status = RegisterEventHotKey(keyCode, carbonMods, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr { NSLog("[AirBridge] send hotkey not registered: %d (комбинация занята другим приложением?)", status) }
    }

    private func fire() {
        guard AXIsProcessTrusted() else {
            alert("Нужен «Универсальный доступ»",
                  "Чтобы прочитать выделенное или нажать ⌘C за вас, AirBridge нужен доступ: Системные настройки → Конфиденциальность и безопасность → Универсальный доступ → включить AirBridge, затем перезапустить его.")
            return
        }
        // 1. The focused element's own selected text, when the app exposes it: nothing is copied at all.
        if let text = Self.selectedText(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            NSLog("[AirBridge] send hotkey: selection taken from Accessibility (%d chars)", text.count)
            send(text: text.trimmingCharacters(in: .whitespacesAndNewlines))
            return
        }
        // 2. Otherwise ⌘C, with a couple of retries: some apps put it on the pasteboard a moment later.
        copyViaCommandC(attempt: 0, before: NSPasteboard.general.changeCount)
    }

    private func copyViaCommandC(attempt: Int, before: Int) {
        let pb = NSPasteboard.general
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if pb.changeCount == before, attempt < 2 {
                self.copyViaCommandC(attempt: attempt + 1, before: before)
                return
            }
            guard pb.changeCount != before else {
                self.alert("Ничего не отправлено",
                           "В активном приложении ничего не выделено, или оно не отдаёт копию по ⌘C. Выдели текст и нажми ещё раз.")
                return
            }
            let png = pb.data(forType: .png) ?? pb.data(forType: .tiff).flatMap { ClipSend.png(from: $0) }
            let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            let text = pb.string(forType: .string)
            NSLog("[AirBridge] send hotkey: ⌘C landeed after %d retries", attempt)
            if let png {
                ClipSend.pick(cap: "clip_media") { id in ClipSend.image(png, to: id) }
            } else if !urls.isEmpty {
                ClipSend.pick(cap: "xfer") { id in PeerManager.shared.sendFiles(urls, to: id, cleanup: nil) }
            } else if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
                ClipSend.pick(cap: "clip") { id in ClipSend.text(clean, to: id) }
            } else {
                self.alert("Ничего не отправлено", "В буфере после ⌘C нет ни текста, ни картинки, ни файлов.")
            }
        }
    }

    private func send(text: String) {
        ClipSend.pick(cap: "clip") { id in ClipSend.text(text, to: id) }
    }

    /// The text selected in the focused field of whatever app is in front, if it exposes it (Accessibility).
    private static func selectedText() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: "Открыть Универсальный доступ")
        a.addButton(withTitle: "Закрыть")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Settings › "send the selection with a shortcut": on/off and the combination itself, recorded by pressing it.
struct SendHotkeyRow: View {
    @AppStorage(SendHotkey.enabledKey) private var enabled = true
    @State private var recording = false
    @State private var monitor: Any?
    @State private var shown = SendHotkey.shared.shortcutString

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            Toggle("Отправлять выделенное по клавише", isOn: $enabled)
                .onChange(of: enabled) { _, _ in SendHotkey.shared.reload() }
            if enabled {
                HStack {
                    Text("Клавиши").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(recording ? "Нажмите клавиши…" : shown) { startRecording() }
                        .controlSize(.small)
                        .monospaced()
                }
                Text("Работает в любом приложении: берёт выделенное (текст, картинку или файлы) и отправляет на выбранное устройство.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == UInt16(kVK_Escape) { stopRecording(); return nil }
            var m: UInt32 = 0
            if e.modifierFlags.contains(.command) { m |= UInt32(cmdKey) }
            if e.modifierFlags.contains(.option) { m |= UInt32(optionKey) }
            if e.modifierFlags.contains(.control) { m |= UInt32(controlKey) }
            if e.modifierFlags.contains(.shift) { m |= UInt32(shiftKey) }
            guard m != 0 else { return nil } // at least one modifier, or it would fire while typing
            SendHotkey.save(keyCode: UInt32(e.keyCode), carbonMods: m)
            SendHotkey.shared.reload()
            shown = SendHotkey.shared.shortcutString
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}

/// Settings control: turn the shortcut on/off and change it by pressing a new combination.
struct HotkeySettingsRow: View {
    @AppStorage(HotkeyPanel.enabledKey) private var enabled = true
    @State private var recording = false
    @State private var monitor: Any?
    @State private var shown = HotkeyPanel.shared.shortcutString

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.xs) {
            Toggle(tr("Open with a keyboard shortcut"), isOn: $enabled)
                .onChange(of: enabled) { _, _ in HotkeyPanel.shared.reload() }
            if enabled {
                HStack {
                    Text(tr("Shortcut")).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(recording ? tr("Press keys…") : shown) { startRecording() }
                        .controlSize(.small)
                        .monospaced()
                }
                Text(tr("Opens the AirBridge panel anywhere — even when the menu bar icon is hidden behind another app's menus."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == UInt16(kVK_Escape) { stopRecording(); return nil }
            var m: UInt32 = 0
            if e.modifierFlags.contains(.command) { m |= UInt32(cmdKey) }
            if e.modifierFlags.contains(.option) { m |= UInt32(optionKey) }
            if e.modifierFlags.contains(.control) { m |= UInt32(controlKey) }
            if e.modifierFlags.contains(.shift) { m |= UInt32(shiftKey) }
            guard m != 0 else { return nil } // need at least one modifier, or it would fire while typing
            HotkeyPanel.save(keyCode: UInt32(e.keyCode), carbonMods: m)
            HotkeyPanel.shared.reload()
            shown = HotkeyPanel.shortcutString(keyCode: UInt32(e.keyCode), carbonMods: m)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }
}
