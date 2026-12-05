import Foundation
import SwiftUI
import AppKit
import Carbon.HIToolbox

// MARK: - Diagnostics

/// A few lines in ~/Library/Logs/AntiSwipe.log about whether macOS let AntiSwipe
/// block the swipes. They say nothing about what you do: no key, no page, no
/// gesture of yours is written down.
enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/AntiSwipe.log")

    static func write(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        guard let data = "\(stamp) \(line)\n".data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}

// MARK: - The system's page swipe switch

/// The one setting that actually decides whether a two-finger page swipe starts.
///
/// Every browser that tracks the swipe asks AppKit for it through
/// `+[NSEvent isSwipeTrackingFromScrollEventsEnabled]`, and AppKit answers from
/// this single global preference — the same one the Trackpad pane writes when
/// "Swipe between pages" is turned off. Filtering scroll events alone cannot
/// stop a swipe, because the browser begins the gesture from the very first
/// sideways scroll it gets; with this off it never begins one.
enum PageSwipe {
    static let key = "AppleEnableSwipeNavigateWithScrolls"
    private static let global = kCFPreferencesAnyApplication as String

    /// What the setting was before AntiSwipe turned it off, so it goes back
    /// exactly as it was: on, off, or never set at all.
    private static let original = "pageSwipe.original.v1"
    private static let locked = "pageSwipe.locked.v1"

    /// nil when the key is not set, which macOS reads as on.
    static func current() -> Bool? {
        let domain = global as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue(key as CFString, domain) else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    /// What macOS itself reports. Only ever used for the log: a running app can
    /// hold the old answer in a cache of its own, so the stored value above is
    /// what decides whether the lock is in place.
    static var reportedByAppKit: Bool { NSEvent.isSwipeTrackingFromScrollEventsEnabled }

    /// Tells every running app that the setting changed. Without this an app
    /// keeps the value it read at its launch and the swipe goes on: measured on
    /// this Mac, a process only saw the change once this was posted.
    private static func announce() {
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name("AppleEnableSwipeNavigateWithScrollsDidChangeNotification"),
            object: nil, userInfo: nil, deliverImmediately: true)
    }

    static func lock() {
        let d = UserDefaults.standard
        if !d.bool(forKey: locked) {
            d.set(describe(current()), forKey: original)
            d.set(true, forKey: locked)
        }
        write(false)
        announce()
    }

    static func restore() {
        let d = UserDefaults.standard
        guard d.bool(forKey: locked) else { return }
        switch d.string(forKey: original) ?? "unset" {
        case "on": write(true)
        case "off": write(false)
        default: erase()
        }
        announce()
        d.set(false, forKey: locked)
    }

    /// A lock must not outlive the app: a crash would otherwise leave the whole
    /// Mac unable to swipe until someone found the Trackpad pane again.
    static func restoreIfLeftLocked() {
        if UserDefaults.standard.bool(forKey: locked) { restore() }
    }

    private static func describe(_ value: Bool?) -> String {
        guard let value = value else { return "unset" }
        return value ? "on" : "off"
    }

    private static func write(_ on: Bool) {
        CFPreferencesSetAppValue(key as CFString, on as CFNumber, global as CFString)
        CFPreferencesAppSynchronize(global as CFString)
    }

    private static func erase() {
        CFPreferencesSetAppValue(key as CFString, nil, global as CFString)
        CFPreferencesAppSynchronize(global as CFString)
    }
}

// MARK: - The swipes between screens

/// The gestures that carry you to another desktop, another full-screen app, or
/// Mission Control: sideways with three or four fingers, and up with three or
/// four.
///
/// They belong to the trackpad, and the Trackpad pane changes them through
/// `MTTGestureBackEnd` in PreferencePanesSupport. That class is private, but it is
/// exactly what System Settings calls, and the driver applies what it sets at once
/// — measured on this Mac, the live gesture went from on to off and back with the
/// process already gone, and no permission was needed. The preferences are written
/// too, so the choice survives a restart of the trackpad driver.
enum SpaceSwipe {
    private enum Finger { case three, four }

    private struct Setting {
        let domain: String
        let key: String
        let finger: Finger
        let vertical: Bool

        /// The Trackpad pane's selector for this one gesture.
        var selector: String {
            "set\(finger == .three ? "Three" : "Four")Finger\(vertical ? "Vert" : "Horiz")Swipe:"
        }
        var slot: String { domain + "|" + key }
    }

    private static let trackpad = "com.apple.AppleMultitouchTrackpad"
    private static let bluetooth = "com.apple.driver.AppleBluetoothMultitouch.trackpad"

    private static let settings: [Setting] = [
        Setting(domain: trackpad, key: "TrackpadThreeFingerHorizSwipeGesture", finger: .three, vertical: false),
        Setting(domain: trackpad, key: "TrackpadFourFingerHorizSwipeGesture", finger: .four, vertical: false),
        Setting(domain: trackpad, key: "TrackpadThreeFingerVertSwipeGesture", finger: .three, vertical: true),
        Setting(domain: trackpad, key: "TrackpadFourFingerVertSwipeGesture", finger: .four, vertical: true),
        Setting(domain: bluetooth, key: "TrackpadThreeFingerHorizSwipeGesture", finger: .three, vertical: false),
        Setting(domain: bluetooth, key: "TrackpadFourFingerHorizSwipeGesture", finger: .four, vertical: false),
        Setting(domain: bluetooth, key: "TrackpadThreeFingerVertSwipeGesture", finger: .three, vertical: true),
        Setting(domain: bluetooth, key: "TrackpadFourFingerVertSwipeGesture", finger: .four, vertical: true)
    ]

    /// What each gesture was before AntiSwipe turned it off, so it goes back as it
    /// was. A number per key: 0 is off.
    private static let originalKey = "spaceSwipe.original.v3"
    private static let lockedKey = "spaceSwipe.locked.v3"

    /// The sideways gestures as the preferences hold them, for the panel.
    static func current() -> Int? { read(settings[0]) }

    /// False when the live call could not be made, which the panel says rather
    /// than claiming the swipes stopped.
    private(set) static var appliedLive = true

    static func lock() {
        let d = UserDefaults.standard
        if !d.bool(forKey: lockedKey) {
            var saved: [String: Int] = [:]
            for setting in settings {
                if let value = read(setting) { saved[setting.slot] = value }
            }
            d.set(saved, forKey: originalKey)
            d.set(true, forKey: lockedKey)
        }
        apply({ _ in 0 })
    }

    static func restore() {
        let d = UserDefaults.standard
        guard d.bool(forKey: lockedKey) else { return }
        let saved = d.dictionary(forKey: originalKey) as? [String: Int] ?? [:]
        apply({ saved[$0.slot] ?? 2 })
        d.set(false, forKey: lockedKey)
    }

    /// A lock must not outlive the app: a crash would otherwise leave the Mac
    /// unable to change desktops even after AntiSwipe is gone.
    static func restoreIfLeftLocked() {
        if UserDefaults.standard.bool(forKey: lockedKey) { restore() }
    }

    /// Writes every gesture, then moves the live ones. One call at a time, so a
    /// single missing selector cannot take the others down with it.
    private static func apply(_ value: (Setting) -> Int) {
        var live = true
        let backend = self.backend()
        for setting in settings {
            let wanted = value(setting)
            write(setting, wanted)
            if let backend = backend { send(backend, setting.selector, wanted) }
            else { live = false }
        }
        appliedLive = live
        for name in ["3FHorizSwipeDidChangeNotification", "4FHorizSwipeDidChangeNotification",
                     "3FVertSwipeDidChangeNotification", "4FVertSwipeDidChangeNotification"] {
            DistributedNotificationCenter.default().postNotificationName(
                NSNotification.Name(name), object: nil, userInfo: nil, deliverImmediately: true)
        }
    }

    // MARK: The Trackpad pane's own back end

    private static var loadedFramework = false
    private static var backEnd: AnyObject??

    private static func backend() -> AnyObject? {
        if let cached = backEnd { return cached }
        var object: AnyObject?
        if !loadedFramework {
            loadedFramework = true
            Bundle(path: "/System/Library/PrivateFrameworks/PreferencePanesSupport.framework")?.load()
        }
        if let cls = NSClassFromString("MTTGestureBackEnd"),
           let method = class_getClassMethod(cls, NSSelectorFromString("sharedInstance")) {
            typealias Factory = @convention(c) (AnyClass, Selector) -> AnyObject
            object = unsafeBitCast(method_getImplementation(method), to: Factory.self)(
                cls, NSSelectorFromString("sharedInstance"))
        }
        backEnd = .some(object)
        return object
    }

    /// The pane's setters take a plain 64-bit integer, not an object.
    private static func send(_ backend: AnyObject, _ name: String, _ value: Int) {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type(of: backend), selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Int) -> Void
        unsafeBitCast(method_getImplementation(method), to: Setter.self)(backend, selector, value)
    }

    // MARK: The stored side

    private static func read(_ setting: Setting) -> Int? {
        let domain = setting.domain as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue(setting.key as CFString, domain) else { return nil }
        return (value as? NSNumber)?.intValue
    }

    private static func write(_ setting: Setting, _ value: Int) {
        let domain = setting.domain as CFString
        CFPreferencesSetAppValue(setting.key as CFString, value as CFNumber, domain)
        CFPreferencesAppSynchronize(domain)
    }
}

// MARK: - Mission Control (F3 and Control-Up)

/// F3, and Control with the up arrow, are one of macOS's own shortcuts, decided by
/// a hot key the window server owns. `CGSSetSymbolicHotKeyEnabled` is what turns
/// it off, live, with no permission — measured here: the shortcut went from on to
/// off and back while every other shortcut stayed exactly as it was. The setting
/// is written down as well, so it stays off after a restart.
enum MissionControl {
    private static let hotKey = 32
    private static let domain = "com.apple.symbolichotkeys" as CFString
    private static let dictionary = "AppleSymbolicHotKeys"
    private static let originalKey = "missionControl.original.v1"
    private static let lockedKey = "missionControl.locked.v1"

    private typealias IsEnabled = @convention(c) (Int32) -> UInt8
    private typealias SetEnabled = @convention(c) (Int32, UInt8) -> Void

    private static var looked = false
    private static var read: IsEnabled?
    private static var write: SetEnabled?

    private static func load() {
        guard !looked else { return }
        looked = true
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
                                 RTLD_NOW) else { return }
        if let symbol = dlsym(handle, "CGSIsSymbolicHotKeyEnabled") {
            read = unsafeBitCast(symbol, to: IsEnabled.self)
        }
        if let symbol = dlsym(handle, "CGSSetSymbolicHotKeyEnabled") {
            write = unsafeBitCast(symbol, to: SetEnabled.self)
        }
    }

    /// True when this Mac lets the shortcut be changed at all.
    static var available: Bool { load(); return write != nil }

    static var isOn: Bool { load(); return (read?(Int32(hotKey)) ?? 1) != 0 }

    static func lock() {
        let d = UserDefaults.standard
        if !d.bool(forKey: lockedKey) {
            let existing = (CFPreferencesCopyAppValue(dictionary as CFString, domain) as? [String: Any])?["32"]
            let state = (existing as? [String: Any])?["enabled"] as? NSNumber
            d.set(state == nil ? "unset" : (state!.boolValue ? "on" : "off"), forKey: originalKey)
            d.set(true, forKey: lockedKey)
        }
        turnOff()
    }

    static func restore() {
        let d = UserDefaults.standard
        guard d.bool(forKey: lockedKey) else { return }
        switch d.string(forKey: originalKey) ?? "unset" {
        case "on": store(true); turn(true)
        case "off": store(false); turn(false)
        default: store(nil); turn(true)
        }
        d.set(false, forKey: lockedKey)
    }

    /// A lock must not outlive the app.
    static func restoreIfLeftLocked() {
        if UserDefaults.standard.bool(forKey: lockedKey) { restore() }
    }

    private static func turnOff() {
        store(false)
        turn(false)
    }

    @discardableResult
    private static func turn(_ on: Bool) -> Bool {
        load()
        guard let write = write else { return false }
        write(Int32(hotKey), on ? 1 : 0)
        return true
    }

    /// nil takes our entry away again rather than writing it.
    private static func store(_ on: Bool?) {
        var dict = (CFPreferencesCopyAppValue(dictionary as CFString, domain) as? [String: Any]) ?? [:]
        if let on = on {
            var entry = (dict["32"] as? [String: Any]) ?? [:]
            entry["enabled"] = on
            dict["32"] = entry
        } else {
            var entry = dict["32"] as? [String: Any]
            entry?.removeValue(forKey: "enabled")
            if let entry = entry, !entry.isEmpty { dict["32"] = entry } else { dict.removeValue(forKey: "32") }
        }
        CFPreferencesSetAppValue(dictionary as CFString,
                                 dict.isEmpty ? nil : (dict as CFDictionary), domain)
        CFPreferencesAppSynchronize(domain)
    }
}

// MARK: - Key filter (event tap)

/// Swallows the Mission Control key, which is what F3 sends, before any app sees
/// it. This key cannot be turned off through a preference: the keyboard sends its
/// whole function row in one vendor-defined report, so there is no per-key usage
/// to remap, and macOS opens Mission Control from the key it decodes. An event
/// tap is the only place an app can drop it, which is why it needs
/// Accessibility. Nothing else here asks for a permission.
final class KeyFilter {
    static let shared = KeyFilter()
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var watchdog: Timer?

    /// Returns false when macOS won't let the app see key events.
    @discardableResult
    func start() -> Bool {
        if let t = tap {
            if CGEvent.tapIsEnabled(tap: t) { return true }
            stop()
        }
        // A system-defined event has no CGEventType case of its own; it is
        // NX_SYSDEFINED, number 14.
        let mask: CGEventMask = (1 << 14) | (1 << CGEventType.keyDown.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                        place: .headInsertEventTap,
                                        options: .defaultTap,
                                        eventsOfInterest: mask,
                                        callback: keyTapCallback,
                                        userInfo: nil) else { return false }
        let s = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), s, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        guard CGEvent.tapIsEnabled(tap: t) else {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes)
            return false
        }
        tap = t
        source = s
        watch()
        return true
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        watchdog?.invalidate()
        watchdog = nil
        tap = nil
        source = nil
    }

    /// What the keyboard sends for the Mission Control key, once it has been
    /// taught: "subtype,data1". Nothing guesses at the number, because the
    /// keyboard's own report decides it and differs between keyboards.
    private static let matchKey = "f3Key.match.v1"
    private static let teachKey = "f3Key.teach.v1"
    private static let heardKey = "f3Key.heard.v1"

    static var learned: (Int, Int)? {
        guard let text = UserDefaults.standard.string(forKey: matchKey) else { return nil }
        let parts = text.split(separator: ",")
        guard parts.count == 2, let a = Int(parts[0]), let b = Int(parts[1]) else { return nil }
        return (a, b)
    }

    static var teaching: Bool { UserDefaults.standard.bool(forKey: teachKey) }

    /// How many times the taught key has been dropped, so the log says whether
    /// the drop happens at all when the key is pressed.
    private static var dropped = 0

    fileprivate static func noteDrop() {
        dropped += 1
        if dropped == 1 || dropped % 10 == 0 { Log.write("dropped the taught key, \(dropped) times") }
    }

    /// Whether anything came in while it was listening, so the panel can say so.
    static var heard: Bool { UserDefaults.standard.bool(forKey: heardKey) }

    /// Listens for the next system key and remembers it: the one AntiSwipe
    /// should drop, pressed once while nothing else is.
    static func teach() {
        let d = UserDefaults.standard
        d.set(true, forKey: teachKey)
        d.set(false, forKey: heardKey)
        d.removeObject(forKey: matchKey)
        Log.write("teaching: waiting for one system key")
    }

    /// Returns true when this key is the one being learned.
    fileprivate static func learns(_ subtype: Int, _ data: Int) -> Bool {
        let d = UserDefaults.standard
        guard d.bool(forKey: teachKey) else { return false }
        d.set("\(subtype),\(data)", forKey: matchKey)
        d.set(true, forKey: heardKey)
        d.set(false, forKey: teachKey)
        Log.write("learned system key \(subtype), data1 \(data)")
        return true
    }

    /// macOS switches a tap off now and then; put it back so F3 stays blocked.
    private func watch() {
        guard watchdog == nil else { return }
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self = self, let t = self.tap else { return }
            if !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true) }
        }
    }
}

private func keyTapCallback(_ proxy: CGEventTapProxy,
                            _ type: CGEventType,
                            _ event: CGEvent,
                            _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = KeyFilter.shared.tap { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    let native = NSEvent(cgEvent: event)
    if type == .keyDown {
        // F3 as a standard function key: learned the same way, and the only
        // key press this ever drops.
        let code = native.map { Int($0.keyCode) } ?? -1
        if KeyFilter.learns(code, -1) { return Unmanaged.passUnretained(event) }
        if let learned = KeyFilter.learned, learned.1 == -1, learned.0 == code {
            KeyFilter.noteDrop()
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
    guard type.rawValue == 14, let native = native else { return Unmanaged.passUnretained(event) }
    let subtype = Int(native.subtype.rawValue)
    let data = native.data1
    if KeyFilter.learns(subtype, data) { return Unmanaged.passUnretained(event) }
    if let learned = KeyFilter.learned, learned == (subtype, data) {
        KeyFilter.noteDrop()
        return nil
    }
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
    @Published var error: String?
    @Published var shortcut: Shortcut? {
        didSet { save(); registerHotKey() }
    }

    private let hotKey = HotKey()
    private var monitor: Any?
    private var keepLockedTimer: Timer?
    private let key = "shortcut.v1"
    private let enabledKey = "enabled.v1"
    private var stopSources: [DispatchSourceSignal] = []
    private var teachTimer: Timer?
    @Published var keyFilterOn = false
    @Published var teaching = false

    private static let names: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    init() {
        // Flags left by earlier versions, which kept a second set of them.
        for stale in ["spaceSwipe.locked.v1", "trackpadSwipe.locked.v1"] {
            UserDefaults.standard.removeObject(forKey: stale)
        }
        // The switch decides what is switched off, and it stays where it was left
        // — including while the app isn't running, which is the point: a lock that
        // lapsed the moment AntiSwipe quit would not be a lock. Only turning the
        // switch off puts the Mac's own settings back.
        if !UserDefaults.standard.bool(forKey: enabledKey) {
            PageSwipe.restoreIfLeftLocked()
            SpaceSwipe.restoreIfLeftLocked()
            MissionControl.restoreIfLeftLocked()
        }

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
        Log.write("launch: page swipe \(PageSwipe.current().map { $0 ? "on" : "off" } ?? "unset"), space swipe \(SpaceSwipe.current().map(String.init) ?? "unset")")
        catchStops()
        // Come back on after a relaunch: the switch stays where you left it.
        if UserDefaults.standard.bool(forKey: enabledKey) { setEnabled(true) }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.cancelRecording()
        }
        // Look for a newer version a few seconds after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Updater.shared.check() }
    }

    /// A plain kill runs no quit handler, so the signals that can be caught are
    /// turned into a clean exit, which lets macOS release the tap.
    private func catchStops() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { exit(0) }
            source.resume()
            stopSources.append(source)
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
        guard on else {
            release()
            return
        }

        // The lock itself: with this off, no browser starts a page swipe.
        PageSwipe.lock()
        // The gestures between screens, and the shortcut that opens Mission
        // Control, changed live the way System Settings changes them.
        SpaceSwipe.lock()
        MissionControl.lock()
        keyFilterOn = KeyFilter.shared.start()
        guard PageSwipe.current() == false else {
            release()
            error = "macOS wouldn't let AntiSwipe turn off Swipe between pages."
            Log.write("lock refused: the setting is still \(PageSwipe.current().map { $0 ? "on" : "off" } ?? "unset")")
            return
        }
        enabled = true
        if !SpaceSwipe.appliedLive {
            error = "The swipe settings were written, but macOS would not apply them until the next login."
        } else if !keyFilterOn {
            error = "F3 is not blocked: AntiSwipe needs Accessibility for that key."
            let opts = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        } else {
            error = nil
        }
        UserDefaults.standard.set(true, forKey: enabledKey)

        keepLocked()
        Log.write("locked, space swipe \(SpaceSwipe.current().map(String.init) ?? "unset"), mission control \(MissionControl.isOn ? "on" : "off"), key filter \(keyFilterOn), applied live \(SpaceSwipe.appliedLive)")
    }

    /// Puts the Mac's own settings back as they were. Only the switch calls this;
    /// quitting deliberately does not.
    private func release() {
        keepLockedTimer?.invalidate()
        keepLockedTimer = nil
        PageSwipe.restore()
        SpaceSwipe.restore()
        MissionControl.restore()
        KeyFilter.shared.stop()
        keyFilterOn = false
        enabled = false
        UserDefaults.standard.set(false, forKey: enabledKey)
        Log.write("unlocked, the setting is back to \(PageSwipe.current().map { $0 ? "on" : "off" } ?? "unset")")
    }

    /// macOS may have turned the setting back on (the Trackpad pane, a settings
    /// sync), and then swipes would come back with the switch still on.
    private func keepLocked() {
        guard keepLockedTimer == nil else { return }
        keepLockedTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self = self, self.enabled else { return }
            if PageSwipe.current() != false {
                PageSwipe.lock()
                Log.write("the setting was back on, locked again")
            }
            if SpaceSwipe.current() != 0 {
                SpaceSwipe.lock()
                Log.write("the space swipe setting was back on, locked again")
            }
            if MissionControl.isOn {
                MissionControl.lock()
                Log.write("Mission Control was back on, locked again")
            }
            if !keyFilterOn {
                let started = KeyFilter.shared.start()
                if started { keyFilterOn = true; Log.write("the key filter started") }
            }
        }
    }

    /// Listens for the one key to drop: the keyboard's own report decides what
    /// the Mission Control key sends, so it is learned rather than guessed at.
    func teachF3() {
        guard enabled, keyFilterOn else { return }
        KeyFilter.teach()
        teaching = true
        teachTimer?.invalidate()
        teachTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            guard KeyFilter.learned != nil || !KeyFilter.teaching else { return }
            self.teaching = false
            self.teachTimer?.invalidate()
            self.teachTimer = nil
            self.error = KeyFilter.learned == nil
                ? "No key arrived: your keyboard's F3 does not reach AntiSwipe."
                : nil
        }
    }

    /// Called when the panel opens: macOS may have allowed something since the
    /// last look, and a switch flipped elsewhere shows up here.
    func refresh() {
        guard enabled else { return }
        if PageSwipe.current() != false { PageSwipe.lock() }
        if SpaceSwipe.current() != 0 { SpaceSwipe.lock() }
        if MissionControl.isOn { MissionControl.lock() }
        if !keyFilterOn { keyFilterOn = KeyFilter.shared.start() }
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
        // -noqtn keeps the download's quarantine off the app inside.
        guard (try? fm.copyItem(at: zip, to: copy)) != nil,
              run("/usr/bin/ditto", ["-x", "-k", "--noqtn", copy.path, folder.path]) else { return nil }
        try? fm.removeItem(at: copy)
        return app(in: folder) == nil ? nil : folder
    }

    /// The app inside an unpacked update, wherever the zip put it: some zips
    /// wrap it in a folder, and macOS adds `._` copies beside it.
    private static func app(in folder: URL) -> URL? {
        let fm = FileManager.default
        guard let walk = fm.enumerator(at: folder, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in walk {
            guard url.pathExtension == "app", !url.lastPathComponent.hasPrefix("._") else { continue }
            let contents = url.appendingPathComponent("Contents")
            if fm.fileExists(atPath: contents.appendingPathComponent("Info.plist").path),
               fm.fileExists(atPath: contents.appendingPathComponent("MacOS").path) { return url }
        }
        return nil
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
        guard let new = Updater.app(in: folder) else {
            busy = false
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            message = "The update holds no app: \(names.prefix(4).joined(separator: ", "))."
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
                             new.path]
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

/// The panel. On macOS 26 and later it is Liquid Glass: the blocks of the panel
/// sit on panes of glass and the buttons are glass too. The type checker reads
/// the whole file whatever the system, so the glass itself lives only behind
/// `if #available` in a helper that takes the content it wraps.
struct PanelView: View {
    @EnvironmentObject var m: Model
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 12) { sections }
            } else {
                sections
            }
        }
        .frame(width: 300)
        .padding(14)
        .preferredColorScheme(.dark)
        .onAppear { m.refresh() }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            glassCard {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: Binding(get: { m.enabled }, set: { m.setEnabled($0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.enabled ? "Locked in" : "Off").font(.headline)
                            Text(m.enabled ? "Page swipes are blocked in windows you open from now on"
                                           : "Swipes work normally")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)

                    HStack {
                        Text("Shortcut").foregroundStyle(.secondary)
                        Spacer()
                        glassButton(m.recording ? "Press keys… (esc cancels)" : (m.shortcut?.label ?? "Record")) {
                            m.recording ? m.cancelRecording() : m.startRecording()
                        }
                    }

                    if m.enabled {
                        VStack(alignment: .leading, spacing: 5) {
                            lockedRow("Page swipes", "two fingers, back and forward")
                            lockedRow("Desktops", "three or four fingers, sideways")
                            lockedRow("Mission Control", "swipe up, F3, or ⌃↑")
                        }
                        .padding(.top, 2)
                        if m.keyFilterOn {
                            Text(m.teaching
                                 ? "Press the Mission Control key once now."
                                 : (KeyFilter.learned != nil || KeyFilter.heard
                                    ? "F3 is taught: press it and AntiSwipe drops it."
                                    : "Press Teach F3, then press that key once, so AntiSwipe learns it."))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if KeyFilter.learned == nil && !KeyFilter.teaching {
                                glassButton("Teach F3") { m.teachF3() }
                            }
                        }

                        if !m.keyFilterOn {
                            Text("F3 needs Accessibility: the keyboard sends its whole function row as one report, so only an event filter can drop that key. Grant it, then press the switch again. Each update loses it, because the app has no signing certificate.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    if let e = m.error {
                        Text(e).font(.caption).foregroundStyle(.red)
                    }
                }
            }

            if updater.isNewer, let update = updater.latest {
                glassButton(updater.busy ? "Updating…" : "Update to \(update.version)") {
                    updater.install(update)
                }
                .disabled(updater.busy)
            }

            if let message = updater.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                glassButton(updater.checking ? "Checking…" : "Check for Updates") { updater.check() }
                    .disabled(updater.checking || updater.busy)
                Spacer()
                glassButton("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
    }

    private func lockedRow(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 7) {
            Circle().fill(Color.green).frame(width: 5, height: 5)
            Text(title).font(.caption).fontWeight(.medium)
            Text(detail).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("‹").opacity(0.35)
            Capsule().frame(width: 3, height: 16)
            Text("›").opacity(0.35)
            VStack(alignment: .leading, spacing: 0) {
                Text("AntiSwipe").font(.system(size: 17, weight: .semibold))
                Text("Version \(updater.version)").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.leading, 4)
            Spacer()
            Button {
                m.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .opacity(0.55)
        }
    }

    /// A block of the panel: a pane of Liquid Glass on macOS 26, a quiet fill
    /// before that.
    @ViewBuilder
    private func glassCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if #available(macOS 26.0, *) {
            content()
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
        } else {
            content()
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Color.white.opacity(0.09)))
        }
    }

    /// Glass buttons on macOS 26, ordinary ones before that.
    @ViewBuilder
    private func glassButton(_ title: String, action: @escaping () -> Void) -> some View {
        if #available(macOS 26.0, *) {
            Button(title, action: action).buttonStyle(.glass)
        } else {
            Button(title, action: action).buttonStyle(.bordered)
        }
    }
}
