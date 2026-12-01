import AppKit

// AntiSwipe lives in the menu bar. main.swift starts it, AppDelegate does the rest.
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()
