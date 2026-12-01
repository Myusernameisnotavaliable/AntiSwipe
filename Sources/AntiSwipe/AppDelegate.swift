import AppKit
import SwiftUI

/// Owns the status item, the settings window and the controller.
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let controller = AntiSwipeController()
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
        NSApp.setActivationPolicy(.accessory)
        setUpStatusItem()

        // Open the window on the first launch so the permission can be granted.
        if !controller.hasInputMonitoringPermission {
            DispatchQueue.main.async { [weak self] in self?.openSettings() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let image = NSImage(systemSymbolName: "hand.raised.slash", accessibilityDescription: "AntiSwipe") {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "AS"
        }

        let menu = NSMenu()
        let closeItem = NSMenuItem(title: "Close My Apps Now", action: #selector(closeAppsNow), keyEquivalent: "")
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        let quitItem = NSMenuItem(title: "Quit AntiSwipe", action: #selector(quit), keyEquivalent: "q")
        [closeItem, settingsItem, quitItem].forEach { $0.target = self }

        menu.addItem(closeItem)
        menu.addItem(.separator())
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    @objc private func closeAppsNow() {
        controller.triggerClose(interactive: true)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(controller: controller))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 700),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            window.title = "AntiSwipe"
            window.contentViewController = hosting
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }

        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Listening for a new shortcut needs the window in front, so closing it cancels.
    func windowWillClose(_ notification: Notification) {
        controller.cancelRecordingShortcut()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
