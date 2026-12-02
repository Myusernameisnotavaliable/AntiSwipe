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

    /// What the setting was before AntiSwipe turned it off, so it goes back
    /// exactly as it was: on, off, or never set at all.
    private static let original = "pageSwipe.original.v1"
    private static let locked = "pageSwipe.locked.v1"

    /// nil when the key is not set, which macOS reads as on.
    static func current() -> Bool? {
        guard let out = run("/usr/bin/defaults", ["read", "-g", key]) else { return nil }
        return out.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    /// What macOS itself reports. Only ever used for the log: a running app can
    /// hold the old answer in a cache of its own, so the stored value above is
    /// what decides whether the lock is in place.
    static var reportedByAppKit: Bool { NSEvent.isSwipeTrackingFromScrollEventsEnabled }

    static func lock() {
        let d = UserDefaults.standard
        if !d.bool(forKey: locked) {
            d.set(describe(current()), forKey: original)
            d.set(true, forKey: locked)
        }
        write(false)
    }

    static func restore() {
        let d = UserDefaults.standard
        guard d.bool(forKey: locked) else { return }
        switch d.string(forKey: original) ?? "unset" {
        case "on": write(true)
        case "off": write(false)
        default: _ = run("/usr/bin/defaults", ["delete", "-g", key])
        }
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
        _ = run("/usr/bin/defaults", ["write", "-g", key, "-bool", on ? "true" : "false"])
    }

    private static func run(_ tool: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Space swipe (three and four finger)

/// The swipe that carries you to another desktop or full-screen app.
///
/// macOS keeps that gesture's switch in the trackpad's own preferences, and the
/// live copy of them is a property on the HID service the trackpad publishes —
/// the same property the Trackpad pane writes. Writing it here therefore takes
/// effect at once, with no logout and no reboot, and reading it back says
/// whether it worked. Writing the preference file alone does nothing: the
/// driver only reads that when it loads, which is why it has to be this one.
///
/// The HID functions below are not in the SDK's headers, so they are looked up
/// at run time. Seeing the trackpad's services needs Input Monitoring access,
/// which the panel asks for; without it this reports false and the app carries
/// on with the page-swipe lock, which needs no access at all.
enum TrackpadSwipe {
    private static let three = "TrackpadThreeFingerHorizSwipeGesture"
    private static let four = "TrackpadFourFingerHorizSwipeGesture"
    private static let prefsKey = "MultitouchPreferences"

    /// What the trackpad had before AntiSwipe changed it, so it goes back as it was.
    private static let originalKey = "trackpadSwipe.original.v1"
    private static let lockedKey = "trackpadSwipe.locked.v1"

    private typealias CreateClient = @convention(c) (CFAllocator?) -> IOHIDEventSystemClient?
    private typealias CopyServices = @convention(c) (IOHIDEventSystemClient) -> Unmanaged<CFArray>?
    private typealias CopyProperty = @convention(c) (IOHIDServiceClient, CFString) -> Unmanaged<CFTypeRef>?
    private typealias SetProperty = @convention(c) (IOHIDServiceClient, CFString, CFTypeRef?) -> Void

    private struct HID {
        let create: CreateClient
        let copyServices: CopyServices
        let copyProperty: CopyProperty
        let setProperty: SetProperty
    }

    private static let hid: HID? = {
        let path = "/System/Library/Frameworks/IOKit.framework/IOKit"
        guard let handle = dlopen(path, RTLD_NOW) else { return nil }
        func look<T>(_ name: String, _ type: T.Type) -> T? {
            guard let symbol = dlsym(handle, name) else { return nil }
            return unsafeBitCast(symbol, to: T.self)
        }
        guard let create = look("IOHIDEventSystemClientCreate", CreateClient.self),
              let services = look("IOHIDEventSystemClientCopyServices", CopyServices.self),
              let copy = look("IOHIDServiceClientCopyProperty", CopyProperty.self),
              let set = look("IOHIDServiceClientSetProperty", SetProperty.self) else { return nil }
        return HID(create: create, copyServices: services, copyProperty: copy, setProperty: set)
    }()

    /// The trackpad's HID service: the one carrying the multitouch preferences.
    private static func trackpad(_ hid: HID) -> IOHIDServiceClient? {
        guard let client = hid.create(kCFAllocatorDefault),
              let raw = hid.copyServices(client) else { return nil }
        let services = raw.takeRetainedValue()
        for i in 0..<CFArrayGetCount(services) {
            let service = unsafeBitCast(CFArrayGetValueAtIndex(services, i), to: IOHIDServiceClient.self)
            if hid.copyProperty(service, prefsKey as CFString) != nil { return service }
        }
        return nil
    }

    private static func preferences(_ hid: HID, _ service: IOHIDServiceClient) -> [String: Any] {
        hid.copyProperty(service, prefsKey as CFString)?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    /// The switch as macOS holds it now: 0 is off, anything else is on. nil when
    /// the trackpad can't be reached, which means nothing is known either way.
    static func state() -> Bool? {
        guard let hid = hid, let service = trackpad(hid) else { return nil }
        let prefs = preferences(hid, service)
        guard let value = prefs[three] as? Int else { return nil }
        return value != 0
    }

    /// Turns the gesture off and reports whether the trackpad took it.
    @discardableResult
    static func lock() -> Bool {
        let d = UserDefaults.standard
        guard let hid = hid, let service = trackpad(hid) else { return false }
        var prefs = preferences(hid, service)
        if !d.bool(forKey: lockedKey) {
            d.set(prefs[three] as? Int ?? 2, forKey: originalKey + ".three")
            d.set(prefs[four] as? Int ?? 2, forKey: originalKey + ".four")
            d.set(true, forKey: lockedKey)
        }
        prefs[three] = 0
        prefs[four] = 0
        hid.setProperty(service, prefsKey as CFString, prefs as CFDictionary)
        return state() == false
    }

    static func restore() {
        let d = UserDefaults.standard
        guard d.bool(forKey: lockedKey) else { return }
        guard let hid = hid, let service = trackpad(hid) else { return }
        var prefs = preferences(hid, service)
        prefs[three] = d.integer(forKey: originalKey + ".three")
        prefs[four] = d.integer(forKey: originalKey + ".four")
        hid.setProperty(service, prefsKey as CFString, prefs as CFDictionary)
        d.set(false, forKey: lockedKey)
    }

    /// A lock must not outlive the app: a crash would otherwise leave the Mac
    /// unable to switch spaces until someone found the Trackpad pane.
    static func restoreIfLeftLocked() {
        if UserDefaults.standard.bool(forKey: lockedKey) { restore() }
    }
}

// MARK: - Scroll filter (event tap)

/// A second layer: with this running, even an app that starts a swipe on its own
/// never sees sideways movement, and a three-finger swipe gesture is swallowed.
/// It needs Accessibility (and Input Monitoring) access; without it AntiSwipe
/// still blocks page swipes through the system switch above.
final class SwipeBlocker {
    static let shared = SwipeBlocker()
    fileprivate var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var watchdog: Timer?

    /// A three-finger swipe arrives as a swipe gesture event; Core Graphics has
    /// no public `CGEventType` case for it, only the raw number 31.
    private static let swipe: UInt32 = 31

    /// The full set first, then scroll wheel alone: if macOS refuses a bit it
    /// drops it from the mask, so try the narrower tap as a fallback.
    private static let masks: [CGEventMask] = [
        (1 << CGEventType.scrollWheel.rawValue) | (1 << swipe),
        (1 << CGEventType.scrollWheel.rawValue)
    ]

    /// How many swipe gestures have been swallowed, for the log line only.
    static var blocked = 0

    var running: Bool {
        guard let tap = tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    /// Returns false when macOS won't let the app see scroll events at all.
    @discardableResult
    func start() -> Bool {
        if let t = tap {
            if CGEvent.tapIsEnabled(tap: t) { return true }
            stop() // a disabled tap never comes back usefully; make a new one
        }
        for mask in SwipeBlocker.masks {
            guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                            place: .headInsertEventTap,
                                            options: .defaultTap,
                                            eventsOfInterest: mask,
                                            callback: swipeTapCallback,
                                            userInfo: nil) else { continue }
            let s = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), s, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
            guard CGEvent.tapIsEnabled(tap: t) else {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes)
                continue
            }
            tap = t
            source = s
            watch()
            Log.write("filter on")
            return true
        }
        Log.write("no filter tap: accessibility \(AXIsProcessTrusted()), input monitoring \(CGPreflightListenEventAccess())")
        return false
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        watchdog?.invalidate()
        watchdog = nil
        tap = nil
        source = nil
    }

    /// macOS switches taps off now and then (heavy input, slow handlers), and a
    /// switched-off tap blocks nothing while still looking fine.
    private func watch() {
        guard watchdog == nil else { return }
        watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self = self, let t = self.tap else { return }
            if !CGEvent.tapIsEnabled(tap: t) { CGEvent.tapEnable(tap: t, enable: true) }
        }
    }

    /// The fields a trackpad reports sideways movement in. The last two are the
    /// raw and accelerated deltas, which a swipe-tracking browser reads too.
    private static let horizontal: [CGEventField] = [
        .scrollWheelEventDeltaAxis2,
        .scrollWheelEventPointDeltaAxis2,
        .scrollWheelEventFixedPtDeltaAxis2,
        .scrollWheelEventRawDeltaAxis2,
        .scrollWheelEventAcceleratedDeltaAxis2
    ]

    /// Blanks the sideways part of a scroll and leaves the rest of it whole.
    /// Dropping the event instead would cut the gesture's phase stream in half,
    /// which can leave an app waiting for an ending that never arrives.
    static func blankSideways(_ event: CGEvent) {
        for field in horizontal { event.setDoubleValueField(field, value: 0) }
    }
}

private func swipeTapCallback(_ proxy: CGEventTapProxy,
                              _ type: CGEventType,
                              _ event: CGEvent,
                              _ refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    // macOS disables slow/idle taps; turn it back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = SwipeBlocker.shared.tap { CGEvent.tapEnable(tap: t, enable: true) }
        Log.write("filter switched off by macOS, back on")
        return Unmanaged.passUnretained(event)
    }
    switch type.rawValue {
    case CGEventType.scrollWheel.rawValue:
        SwipeBlocker.blankSideways(event)
        return Unmanaged.passUnretained(event)
    case 31:
        SwipeBlocker.blocked += 1
        if SwipeBlocker.blocked % 50 == 1 { Log.write("swipe gesture swallowed") }
        return nil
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
    @Published var needsAccessibility = false
    @Published var needsInputMonitoring = false
    @Published var filterOn = false
    @Published var spaceSwipeOff = false
    @Published var error: String?
    @Published var shortcut: Shortcut? {
        didSet { save(); registerHotKey() }
    }

    private let hotKey = HotKey()
    private var monitor: Any?
    private var permissionTimer: Timer?
    private var keepLockedTimer: Timer?
    private let key = "shortcut.v1"
    private let enabledKey = "enabled.v1"

    private static let names: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    init() {
        // A lock can't outlive the app: if the last run never got to unlock (a
        // crash, a forced quit), the Mac's swipes are still off. Put them back.
        PageSwipe.restoreIfLeftLocked()
        // And give them back on the way out, however the app ends.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.release()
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
        Log.write("launch: accessibility \(AXIsProcessTrusted()), input monitoring \(CGPreflightListenEventAccess()), page swipe \(PageSwipe.current().map { $0 ? "on" : "off" } ?? "unset")")
        if UserDefaults.standard.bool(forKey: enabledKey) {
            // Come back on after a relaunch, once the menu bar is up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.setEnabled(true)
            }
        }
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
            release()
            return
        }

        // The lock itself: with this off, no browser starts a page swipe.
        PageSwipe.lock()
        // And the swipe between desktops and full-screen apps, on the
        // trackpad's own preferences, which macOS applies at once.
        spaceSwipeOff = TrackpadSwipe.lock()
        guard PageSwipe.current() == false || spaceSwipeOff else {
            enabled = false
            error = "macOS wouldn't let AntiSwipe turn off Swipe between pages."
            Log.write("lock refused: the setting is still \(PageSwipe.current().map { $0 ? "on" : "off" } ?? "unset")")
            return
        }
        enabled = true
        error = nil
        UserDefaults.standard.set(true, forKey: enabledKey)

        // The second layer, which also stops sideways scrolling in apps and
        // three-finger swipe gestures. It needs permissions; without them the
        // lock above still holds, so this only ever adds to it.
        startFilter()
        watchPermissions()
        keepLocked()
        Log.write("locked, filter \(filterOn), space swipe off \(spaceSwipeOff)")
    }

    /// Switches everything off and puts the Mac's own settings back as they were.
    private func release() {
        keepLockedTimer?.invalidate()
        keepLockedTimer = nil
        permissionTimer?.invalidate()
        permissionTimer = nil
        PageSwipe.restore()
        TrackpadSwipe.restore()
        SwipeBlocker.shared.stop()
        enabled = false
        filterOn = false
        spaceSwipeOff = false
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
            if TrackpadSwipe.state() != false {
                self.spaceSwipeOff = TrackpadSwipe.lock()
                Log.write("the space swipe was back on, locked again")
            }
            if !self.filterOn { self.startFilter() }
        }
    }

    private func startFilter() {
        guard SwipeBlocker.shared.start() else {
            filterOn = false
            needsAccessibility = !AXIsProcessTrusted()
            needsInputMonitoring = !CGPreflightListenEventAccess()
            return
        }
        filterOn = true
        needsAccessibility = false
        needsInputMonitoring = false
    }

    /// Called when the panel opens: macOS may have allowed something since the
    /// last look, and a switch flipped elsewhere shows up here.
    func refresh() {
        needsAccessibility = !AXIsProcessTrusted()
        needsInputMonitoring = !CGPreflightListenEventAccess()
        guard enabled else { return }
        if PageSwipe.current() != false { PageSwipe.lock() }
        spaceSwipeOff = TrackpadSwipe.state() == false || TrackpadSwipe.lock()
        if !filterOn { startFilter() }
    }

    /// Accessibility and Input Monitoring are applied to a running app, so keep
    /// looking while the filter is off and add it the moment they are granted.
    private func watchPermissions() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self = self, self.enabled, !self.filterOn else { return }
            self.startFilter()
        }
    }

    /// Asks for whichever permission is missing, so the second layer can start.
    func askForAccess() {
        needsAccessibility = !AXIsProcessTrusted()
        needsInputMonitoring = !CGPreflightListenEventAccess()
        if needsAccessibility {
            let opts = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
        if needsInputMonitoring { _ = CGRequestListenEventAccess() }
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

/// Opens one pane of Privacy & Security in System Settings.
private func openPrivacy(_ pane: String) {
    let specific = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    if !NSWorkspace.shared.open(specific) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security")!)
    }
}

/// On some macOS versions a granted permission only reaches a running app after
/// a relaunch, so offer the restart instead of asking for one.
private func relaunch() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-n", Bundle.main.bundleURL.path]
    guard (try? p.run()) != nil else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApplication.shared.terminate(nil) }
}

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
                            Text(m.enabled ? "Page and space swipes are blocked" : "Swipes work normally")
                                .font(.caption).foregroundStyle(.secondary)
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

                    if m.enabled, !m.spaceSwipeOff {
                        Text("macOS wouldn't let AntiSwipe turn off the swipe between desktops. Turn on Input Monitoring for AntiSwipe, then press the switch again.")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        glassButton("Open Input Monitoring settings") { openPrivacy("Privacy_ListenEvent") }
                    }

                    if let e = m.error {
                        Text(e).font(.caption).foregroundStyle(.red)
                    }
                }
            }

            if m.enabled, m.needsAccessibility || m.needsInputMonitoring {
                glassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(m.filterOn
                             ? "Page swipes are blocked."
                             : "Page swipes are blocked. Turning on Accessibility and Input Monitoring also stops sideways scrolling and three-finger swipes.")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                        if m.needsAccessibility {
                            glassButton("Open Accessibility settings") { openPrivacy("Privacy_Accessibility") }
                        }
                        if m.needsInputMonitoring {
                            glassButton("Open Input Monitoring settings") { openPrivacy("Privacy_ListenEvent") }
                        }
                        HStack {
                            glassButton("Ask again") { m.askForAccess() }
                            glassButton("Restart AntiSwipe") { relaunch() }
                        }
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

    private var header: some View {
        HStack(spacing: 8) {
            Text("‹").opacity(0.35)
            Capsule().frame(width: 3, height: 16)
            Text("›").opacity(0.35)
            Text("AntiSwipe").font(.system(size: 17, weight: .semibold)).padding(.leading, 4)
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
