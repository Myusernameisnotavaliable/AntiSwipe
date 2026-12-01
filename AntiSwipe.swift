import SwiftUI
import AppKit
import Carbon.HIToolbox

// MARK: - Swipe blocker (event tap)

/// Zeroes horizontal scrolling and drops swipe events system-wide, so
/// two-finger back/forward swipes can't navigate away from the page.
final class SwipeBlocker {
    static let shared = SwipeBlocker()
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?

    /// Returns false when Accessibility permission is missing.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let mask: CGEventMask = (1 << CGEventType.scrollWheel.rawValue) | (1 << 31) // 31 = swipe
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                        place: .headInsertEventTap,
                                        options: .defaultTap,
                                        eventsOfInterest: mask,
                                        callback: swipeTapCallback,
                                        userInfo: nil) else { return false }
        let s = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), s, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        tap = t
        source = s
        return true
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil
        source = nil
    }
}

private func swipeTapCallback(_ proxy: CGEventTapProxy,
                              _ type: CGEventType,
                              _ event: CGEvent,
                              _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    // macOS disables slow/idle taps; turn it back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = SwipeBlocker.shared.tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    if type == .scrollWheel {
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: 0)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: 0)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0)
        return Unmanaged.passUnretained(event)
    }
    if type.rawValue == 31 { return nil } // swallow swipe gesture events
    return Unmanaged.passUnretained(event)
}

// MARK: - Global hotkey (Carbon, needs no permission)

final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onPress: (() -> Void)?

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData = userData else { return noErr }
            Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue().onPress?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> OSStatus {
        unregister()
        let id = EventHotKeyID(signature: OSType(0x41535750), id: 1) // "ASWP"
        return RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
    }
}

// MARK: - Model

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String
}

final class Model: ObservableObject {
    static let shared = Model()

    @Published var enabled = false
    @Published var recording = false
    @Published var needsPermission = false
    @Published var error: String?
    @Published var shortcut: Shortcut? {
        didSet { save(); registerHotKey() }
    }

    private let hotKey = HotKey()
    private var monitor: Any?
    private let key = "shortcut.v1"

    private static let names: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let s = try? JSONDecoder().decode(Shortcut.self, from: d) {
            shortcut = s
        } else {
            // Default: ⌃⌥⌘L
            shortcut = Shortcut(keyCode: 37,
                                modifiers: UInt32(cmdKey | optionKey | controlKey),
                                label: "⌃⌥⌘L")
        }
        hotKey.onPress = { [weak self] in self?.setEnabled(!(self?.enabled ?? false)) }
        registerHotKey()
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.cancelRecording()
        }
    }

    private func save() {
        if let s = shortcut, let d = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(d, forKey: key)
        }
    }

    private func registerHotKey() {
        guard let s = shortcut else { return }
        let status = hotKey.register(keyCode: s.keyCode, modifiers: s.modifiers)
        error = status == noErr ? nil : "macOS won't allow that shortcut. Pick another."
    }

    func setEnabled(_ on: Bool) {
        if on {
            if SwipeBlocker.shared.start() {
                enabled = true
                needsPermission = false
            } else {
                enabled = false
                needsPermission = true
                let opts = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
            }
        } else {
            SwipeBlocker.shared.stop()
            enabled = false
        }
    }

    // MARK: Recording

    func startRecording() {
        guard !recording else { return }
        recording = true
        hotKey.unregister() // so the old combo can be re-recorded
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self = self else { return e }
            if e.keyCode == 53 { self.cancelRecording(); return nil } // esc
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let mods = Model.carbon(flags)
            if mods == 0 { NSSound.beep(); return nil } // need ⌘ ⌃ ⌥ or ⇧
            self.finishRecording(Shortcut(keyCode: UInt32(e.keyCode),
                                          modifiers: mods,
                                          label: Model.label(e, flags)))
            return nil
        }
    }

    func cancelRecording() {
        guard recording else { return }
        stopMonitor()
        registerHotKey()
    }

    private func finishRecording(_ s: Shortcut) {
        stopMonitor()
        shortcut = s // didSet saves and registers
    }

    private func stopMonitor() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        recording = false
    }

    private static func carbon(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    private static func label(_ e: NSEvent, _ f: NSEvent.ModifierFlags) -> String {
        var s = ""
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option) { s += "⌥" }
        if f.contains(.shift) { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        s += names[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "?").uppercased()
        return s
    }
}

// MARK: - UI

@main
struct AntiSwipeApp: App {
    @StateObject private var model = Model.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView().environmentObject(model)
        } label: {
            Image(systemName: model.enabled ? "lock.fill" : "lock.open")
        }
        .menuBarExtraStyle(.window)
    }
}

struct PanelView: View {
    @EnvironmentObject var m: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("‹").opacity(0.4)
                Capsule().frame(width: 3, height: 16)
                Text("›").opacity(0.4)
                Text("AntiSwipe").font(.headline).padding(.leading, 4)
            }
            .font(.system(size: 18, weight: .semibold))

            Toggle(isOn: Binding(get: { m.enabled }, set: { m.setEnabled($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.enabled ? "Locked in" : "Off").font(.headline)
                    Text(m.enabled ? "Back and forward swipes are blocked"
                                   : "Swipes work normally")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            HStack {
                Text("Shortcut").foregroundStyle(.secondary)
                Spacer()
                Button(m.recording ? "Press keys… (esc cancels)" : (m.shortcut?.label ?? "Record")) {
                    m.recording ? m.cancelRecording() : m.startRecording()
                }
            }

            if let e = m.error {
                Text(e).font(.caption).foregroundStyle(.red)
            }

            if m.needsPermission {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AntiSwipe needs Accessibility access. Turn it on, then flip the switch again.")
                        .font(.caption)
                    Button("Open Accessibility settings") {
                        NSWorkspace.shared.open(URL(string:
                            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
                .padding(8)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()
            Button("Quit AntiSwipe") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(16)
        .frame(width: 280)
        .background(Color.black)
        .preferredColorScheme(.dark)
    }
}
