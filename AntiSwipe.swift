import Foundation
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

    var running: Bool { tap != nil }

    /// How far a scroll event moves sideways, on any of its three fields.
    static func sideways(_ event: CGEvent) -> Double {
        abs(Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)))
            + abs(Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)))
            + abs(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2))
    }

    /// How far it moves up or down: a scroll mostly this way is left alone.
    static func upright(_ event: CGEvent) -> Double {
        abs(Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)))
            + abs(Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)))
            + abs(event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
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
    switch type.rawValue {
    case CGEventType.scrollWheel.rawValue:
        // Sideways is the swipe itself, so a sideways-dominant scroll is dropped
        // whole; a vertical scroll keeps going, with its sideways part zeroed.
        if SwipeBlocker.sideways(event) > SwipeBlocker.upright(event) { return nil }
        event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: 0)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: 0)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0)
        return Unmanaged.passUnretained(event)
    case 31:
        return nil // a page swipe gesture
    default:
        return Unmanaged.passUnretained(event)
    }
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
    @Published var trusted = AXIsProcessTrusted()
    @Published var error: String?
    @Published var shortcut: Shortcut? {
        didSet { save(); registerHotKey() }
    }

    private let hotKey = HotKey()
    private var monitor: Any?
    private var permissionTimer: Timer?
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
        // Look for a newer version a few seconds after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Updater.shared.check() }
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
        guard on else {
            SwipeBlocker.shared.stop()
            enabled = false
            needsPermission = false
            stopWatchingPermission()
            return
        }
        trusted = AXIsProcessTrusted()
        if trusted, SwipeBlocker.shared.start() {
            enabled = true
            needsPermission = false
            stopWatchingPermission()
        } else {
            // Without Accessibility the tap is made but never sees a swipe, so ask,
            // and lock in by itself the moment the permission is allowed.
            enabled = false
            needsPermission = true
            let opts = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            watchPermission()
        }
    }

    /// Called when the panel opens: macOS may have allowed it since the last look.
    func refreshPermission() {
        trusted = AXIsProcessTrusted()
    }

    /// macOS applies Accessibility to a running app, so keep looking while it is off.
    private func watchPermission() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.trusted = AXIsProcessTrusted()
            guard self.trusted, !self.enabled else { return }
            self.setEnabled(true)
        }
    }

    private func stopWatchingPermission() {
        permissionTimer?.invalidate()
        permissionTimer = nil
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

// MARK: - Updates

struct Update: Decodable {
    var version: String
    var zip: String
    var notes: String?
}

/// Asks the repository for the newest version and, when it is newer than this copy,
/// downloads it, swaps it in and reopens the app, so an install stays current
/// without downloading the zip by hand.
final class Updater: ObservableObject {
    static let shared = Updater()

    /// `build.sh` writes this file into site/ on every build.
    static let feed = URL(string: "https://raw.githubusercontent.com/Myusernameisnotavaliable/AntiSwipe/main/site/version.json")!

    @Published private(set) var latest: Update?
    @Published private(set) var checking = false
    @Published private(set) var busy = false
    @Published private(set) var message: String?

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var isNewer: Bool {
        guard let latest = latest else { return false }
        return Updater.isNewer(latest.version, than: version)
    }

    func check() {
        guard !checking else { return }
        checking = true
        var request = URLRequest(url: Updater.feed)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let update = data.flatMap { try? JSONDecoder().decode(Update.self, from: $0) }
            DispatchQueue.main.async {
                self.checking = false
                if let update = update {
                    self.latest = update
                    self.message = self.isNewer ? "AntiSwipe \(update.version) is out."
                                                : "AntiSwipe is up to date."
                } else {
                    self.message = "Couldn't reach the update server."
                }
            }
        }.resume()
    }

    func install(_ update: Update) {
        guard let url = URL(string: update.zip), !busy else { return }
        busy = true
        message = "Downloading AntiSwipe \(update.version)…"
        URLSession.shared.downloadTask(with: url) { file, _, _ in
            // The system removes this file the moment this returns, so unpack it now.
            guard let file = file, let folder = Updater.unpack(file, update.version) else {
                DispatchQueue.main.async {
                    self.busy = false
                    self.message = "Couldn't download the update."
                }
                return
            }
            DispatchQueue.main.async { self.swap(in: folder) }
        }.resume()
    }

    /// The unpacked update, or nil when it will not unpack or holds no app.
    private static func unpack(_ zip: URL, _ version: String) -> URL? {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("AntiSwipe \(version)")
        try? fm.removeItem(at: folder)
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let copy = folder.appendingPathComponent("AntiSwipe.zip")
        guard (try? fm.copyItem(at: zip, to: copy)) != nil,
              run("/usr/bin/ditto", ["-x", "-k", copy.path, folder.path]) else { return nil }
        try? fm.removeItem(at: copy)
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.first(where: { $0.hasSuffix(".app") })
            .map { folder.appendingPathComponent($0) }
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// The app cannot replace itself while it runs, so a script does it afterwards.
    private func swap(in folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        guard let name = names.first(where: { $0.hasSuffix(".app") }) else {
            busy = false
            message = "The update holds no app."
            return
        }
        let old = Bundle.main.bundlePath
        let script = folder.appendingPathComponent("update.sh")
        let body = """
        #!/bin/bash
        # Waits for the old AntiSwipe to quit, then puts the new copy in its place.
        pid="$1"; old="$2"; new="$3"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        sleep 0.5
        rm -rf "$old.old"
        if mv "$old" "$old.old" && ditto "$new" "$old"; then
          rm -rf "$old.old"
        elif [ -e "$old.old" ]; then
          rm -rf "$old"
          mv "$old.old" "$old"
        fi
        xattr -dr com.apple.quarantine "$old" 2>/dev/null
        rm -rf "$(dirname "$new")"
        open "$old"
        """
        guard (try? body.write(to: script, atomically: true, encoding: .utf8)) != nil else {
            busy = false
            message = "Couldn't write the update script."
            return
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path,
                             String(ProcessInfo.processInfo.processIdentifier),
                             old,
                             folder.appendingPathComponent(name).path]
        guard (try? process.run()) != nil else {
            busy = false
            message = "Couldn't start the update."
            return
        }
        NSApplication.shared.terminate(nil)
    }

    private static func isNewer(_ version: String, than current: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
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
    @ObservedObject private var updater = Updater.shared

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
                    Text(m.enabled ? "Left and right swipes are blocked"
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

            if updater.isNewer, let update = updater.latest {
                Button(updater.busy ? "Updating…" : "Update to \(update.version)") {
                    updater.install(update)
                }
                .disabled(updater.busy)
            }

            if let message = updater.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }

            if m.needsPermission || !m.trusted {
                VStack(alignment: .leading, spacing: 6) {
                    Text("macOS isn't letting AntiSwipe block swipes. Turn AntiSwipe on under Privacy & Security → Accessibility; it locks in by itself once you do.")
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
            Button(updater.checking ? "Checking…" : "Check for Updates") { updater.check() }
                .disabled(updater.checking || updater.busy)
            Button("Quit AntiSwipe") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(16)
        .frame(width: 280)
        .background(Color.black)
        .preferredColorScheme(.dark)
        .onAppear { m.refreshPermission() }
    }
}
