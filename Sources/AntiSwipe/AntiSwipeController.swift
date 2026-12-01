import AppKit
import Carbon.HIToolbox
import Combine
import CoreGraphics

/// Closes the apps the user picks whenever they press their own shortcut.
///
/// The controller owns the keyboard monitors (global while another app is in front,
/// local while this app is), the user's choices, and their saving in UserDefaults.
final class AntiSwipeController: ObservableObject {

    // MARK: - Types

    struct InstalledApplication: Identifiable, Hashable {
        let name: String
        let bundleIdentifier: String
        var id: String { bundleIdentifier }
    }

    struct Shortcut: Equatable {
        var keyCode: UInt16
        var modifiers: NSEvent.ModifierFlags

        /// The modifiers a shortcut may use. Anything else (caps lock, fn, …) is ignored.
        static let usableModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

        static let defaultValue = Shortcut(keyCode: UInt16(kVK_ANSI_K), modifiers: [.command, .option])

        init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
            self.keyCode = keyCode
            self.modifiers = modifiers.intersection(Shortcut.usableModifiers)
        }

        /// A shortcut that a key press can actually produce: a key with a modifier,
        /// or a function key on its own. A bare letter would close apps as it is typed.
        var isUsable: Bool {
            !modifiers.isEmpty || KeyNames.isFunctionKey(keyCode)
        }

        /// Builds a shortcut from a key press, or nil when the press cannot be used.
        /// A key without a modifier is refused unless it is a function key, so that
        /// typing a normal key anywhere never closes the user's apps.
        static func from(event: NSEvent) -> Shortcut? {
            let candidate = Shortcut(keyCode: event.keyCode, modifiers: event.modifierFlags)
            return candidate.isUsable ? candidate : nil
        }

        var displayString: String {
            var text = ""
            if modifiers.contains(.control) { text += "⌃" }
            if modifiers.contains(.option) { text += "⌥" }
            if modifiers.contains(.shift) { text += "⇧" }
            if modifiers.contains(.command) { text += "⌘" }
            return text + KeyNames.name(for: keyCode)
        }
    }

    // MARK: - Choices the user makes, saved as they change

    @Published var selectedBundleIdentifiers: Set<String> = [] {        didSet {
            guard !isLoading, selectedBundleIdentifiers != oldValue else { return }
            defaults.set(selectedBundleIdentifiers.sorted(), forKey: Keys.apps)
        }
    }

    @Published var shortcut: Shortcut = .defaultValue {
        didSet {
            guard !isLoading, shortcut != oldValue else { return }
            defaults.set(Int(shortcut.keyCode), forKey: Keys.keyCode)
            defaults.set(Int(shortcut.modifiers.rawValue), forKey: Keys.modifiers)
            // Reinstalling removes the monitor that may be running right now, so let
            // the current key event finish first.
            DispatchQueue.main.async { [weak self] in self?.installMonitors() }
        }
    }

    @Published var confirmBeforeClosing: Bool = true {
        didSet {
            guard !isLoading, confirmBeforeClosing != oldValue else { return }
            defaults.set(confirmBeforeClosing, forKey: Keys.confirm)
        }
    }

    @Published var forceQuit: Bool = false {
        didSet {
            guard !isLoading, forceQuit != oldValue else { return }
            defaults.set(forceQuit, forKey: Keys.forceQuit)
        }
    }

    // MARK: - State the settings window reads

    @Published private(set) var installedApplications: [InstalledApplication] = []
    @Published private(set) var isRecordingShortcut = false
    @Published private(set) var recordingHint: String?
    @Published private(set) var statusMessage: String?
    @Published private(set) var hasInputMonitoringPermission = false

    // MARK: - Private state

    private enum Keys {
        static let apps = "AntiSwipe.selectedBundleIdentifiers"
        static let keyCode = "AntiSwipe.shortcutKeyCode"
        static let modifiers = "AntiSwipe.shortcutModifiers"
        static let confirm = "AntiSwipe.confirmBeforeClosing"
        static let forceQuit = "AntiSwipe.forceQuit"
    }

    private let defaults = UserDefaults.standard
    private var isLoading = true
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isClosing = false
    private var lastTriggerTime = Date.distantPast
    /// Ignored repeats of one press, and a double press, so apps are closed once.
    private let triggerCooldown: TimeInterval = 0.4

    init() {}

    /// Call once from the app delegate, after init.
    func start() {
        load()
        isLoading = false
        refreshInstalledApplications()
        refreshPermission()
    }

    deinit {
        removeMonitors()
    }

    // MARK: - Loading and saving

    private func load() {
        isLoading = true
        if let saved = defaults.array(forKey: Keys.apps) as? [String] {
            selectedBundleIdentifiers = Set(saved)
        }
        if let keyCode = defaults.object(forKey: Keys.keyCode) as? Int {
            let rawModifiers = defaults.object(forKey: Keys.modifiers) as? Int ?? 0
            let saved = Shortcut(
                keyCode: UInt16(clamping: keyCode),
                modifiers: NSEvent.ModifierFlags(rawValue: UInt(clamping: rawModifiers))
            )
            shortcut = saved.isUsable ? saved : .defaultValue
        }
        if let saved = defaults.object(forKey: Keys.confirm) as? Bool {
            confirmBeforeClosing = saved
        }
        if let saved = defaults.object(forKey: Keys.forceQuit) as? Bool {
            forceQuit = saved
        }
        isLoading = false
    }

    // MARK: - Recording the shortcut

    /// Adds or removes an app, assigning the set so the choice is saved and the
    /// settings window redraws. Mutating the set in place would skip both.
    func setSelected(_ isSelected: Bool, for bundleIdentifier: String) {
        var updated = selectedBundleIdentifiers
        if isSelected {
            updated.insert(bundleIdentifier)
        } else {
            updated.remove(bundleIdentifier)
        }
        guard updated != selectedBundleIdentifiers else { return }
        selectedBundleIdentifiers = updated
    }

    func beginRecordingShortcut() {
        refreshPermission()
        isRecordingShortcut = true
        recordingHint = "Press the keys you want to use…"
    }

    func cancelRecordingShortcut() {
        guard isRecordingShortcut else { return }
        isRecordingShortcut = false
        recordingHint = "Recording cancelled. Your shortcut was not changed."
    }

    private func finishRecording(hint: String) {
        isRecordingShortcut = false
        recordingHint = hint
    }

    // MARK: - Monitors

    private func installMonitors() {
        removeMonitors()

        // Works while this app is frontmost, and needs no permission.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event) ? nil : event
        }

        // Works while another app is frontmost, which needs Input Monitoring.
        guard hasInputMonitoringPermission else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            _ = self?.handle(event)
        }
    }

    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }

    /// Returns true when the press was meant for AntiSwipe and was consumed.
    private func handle(_ event: NSEvent) -> Bool {
        if isRecordingShortcut {
            return captureShortcut(from: event)
        }

        guard !event.isARepeat else { return false }
        guard event.keyCode == shortcut.keyCode else { return false }
        let pressed = event.modifierFlags.intersection(Shortcut.usableModifiers)
        guard pressed == shortcut.modifiers else { return false }

        let now = Date()
        guard now.timeIntervalSince(lastTriggerTime) >= triggerCooldown else { return true }
        lastTriggerTime = now

        // Closing an app (or showing the confirmation) may open a modal alert, so run
        // it once this key event has been dispatched.
        DispatchQueue.main.async { [weak self] in self?.triggerClose() }
        return true
    }

    private func captureShortcut(from event: NSEvent) -> Bool {
        if event.keyCode == UInt16(kVK_Escape) {
            finishRecording(hint: "Recording cancelled. Your shortcut was not changed.")
            return true
        }
        guard let captured = Shortcut.from(event: event) else {
            recordingHint = "Add ⌘, ⌥, ⌃ or ⇧, or press a function key such as F6."
            return true
        }
        shortcut = captured
        finishRecording(hint: "Shortcut set to \(captured.displayString).")
        return true
    }

    // MARK: - Permission

    static var inputMonitoringGranted: Bool {
        CGPreflightListenEventAccess()
    }

    /// Re-reads the permission and installs or removes the global monitor.
    func refreshPermission() {
        hasInputMonitoringPermission = Self.inputMonitoringGranted
        installMonitors()
    }

    /// Asks macOS for Input Monitoring, which shows its prompt once.
    func requestInputMonitoringPermission() {
        CGRequestListenEventAccess()
        refreshPermission()
    }

    func openInputMonitoringSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Closing apps

    /// The chosen apps that are open right now, without this app itself.
    func runningSelectedApplications() -> [NSRunningApplication] {
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        let ownBundleIdentifier = Bundle.main.bundleIdentifier

        return NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != ownProcessID else { return false }
            if let ownBundleIdentifier, app.bundleIdentifier == ownBundleIdentifier { return false }
            guard app.activationPolicy != .prohibited else { return false }
            guard let identifier = app.bundleIdentifier else { return false }
            return selectedBundleIdentifiers.contains(identifier)
        }
    }

    /// Closes the chosen running apps, asking first when the user asked to be asked.
    /// - Parameter interactive: true when the user picked the menu item, which also
    ///   reports that there is nothing to close.
    func triggerClose(interactive: Bool = false) {
        guard !isClosing else { return }
        isClosing = true
        defer { isClosing = false }

        let targets = runningSelectedApplications()
        guard !targets.isEmpty else {
            statusMessage = selectedBundleIdentifiers.isEmpty
                ? "No apps chosen yet. Pick the ones you want closed."
                : "None of the apps you chose are open right now."
            if interactive || selectedBundleIdentifiers.isEmpty {
                presentAlert(title: "Nothing to close", message: statusMessage ?? "")
            }
            return
        }

        let pairs = targets.map { app in
            (app: app, name: app.localizedName ?? app.bundleIdentifier ?? "An app")
        }

        if confirmBeforeClosing, !askToClose(names: pairs.map(\.name)) {
            statusMessage = "Cancelled. Nothing was closed."
            return
        }

        var refused: [String] = []
        for pair in pairs {
            let accepted = forceQuit ? pair.app.forceTerminate() : pair.app.terminate()
            if !accepted { refused.append(pair.name) }
        }

        let closedCount = pairs.count - refused.count
        if refused.isEmpty {
            statusMessage = closedCount == 1
                ? "Closed \(pairs[0].name)."
                : "Closed \(closedCount) apps."
        } else if closedCount == 0 {
            statusMessage = "macOS refused to close " + refused.joined(separator: ", ") + "."
        } else {
            statusMessage = "Closed \(closedCount) of \(pairs.count) apps. macOS refused "
                + refused.joined(separator: ", ") + "."
        }
    }

    private func askToClose(names: [String]) -> Bool {
        activateApp()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = names.count == 1 ? "Close \(names[0])?" : "Close these \(names.count) apps?"
        alert.informativeText = names.joined(separator: ", ") + "\n\n" + (forceQuit
            ? "They will be force quit, so unsaved work is lost."
            : "Apps with unsaved changes may ask you to save them.")
        alert.addButton(withTitle: names.count == 1 ? "Close App" : "Close Apps")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func presentAlert(title: String, message: String) {
        activateApp()
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Installed apps

    func refreshInstalledApplications() {
        installedApplications = Self.availableApplications()
    }

    /// Every app in the Applications folders, plus every app running now, by name.
    /// This reads bundle metadata only, never personal files.
    static func availableApplications() -> [InstalledApplication] {
        var found: [String: String] = [:]

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folders = [
            "/Applications",
            "/System/Applications",
            // Safari lives here on macOS 12 and later.
            "/System/Cryptexes/App/System/Applications",
            "\(home)/Applications"
        ]
        for folder in folders {
            scan(folder, depth: 1, into: &found)
        }

        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let identifier = app.bundleIdentifier,
                  let name = app.localizedName,
                  found[identifier] == nil else { continue }
            found[identifier] = name
        }

        return found
            .map { InstalledApplication(name: $0.value, bundleIdentifier: $0.key) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func scan(_ folder: String, depth: Int, into found: inout [String: String]) {
        for url in contents(of: folder) {
            if url.pathExtension == "app" {
                if let entry = application(at: url), found[entry.identifier] == nil {
                    found[entry.identifier] = entry.name
                }
            } else if depth > 0, isDirectory(url) {
                scan(url.path, depth: depth - 1, into: &found)
            }
        }
    }

    private static func contents(of folder: String) -> [URL] {
        let url = URL(fileURLWithPath: folder)
        return (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private static func application(at url: URL) -> (identifier: String, name: String)? {
        guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return nil }
        let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
        guard let name = [displayName, bundleName]
            .compactMap({ $0 })
            .first(where: { !$0.isEmpty }) else { return nil }
        return (identifier, name)
    }
}
