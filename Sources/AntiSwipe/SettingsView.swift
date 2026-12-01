import SwiftUI

/// Holds only what the user typed into the search field. It is a plain
/// ObservableObject rather than @State because @State needs full Xcode's macros.
final class AppSearchText: ObservableObject {
    @Published var text = ""
}

/// The settings window: record a shortcut, choose the apps it closes, adjust how.
struct SettingsView: View {
    @ObservedObject var controller: AntiSwipeController
    @StateObject private var search = AppSearchText()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if !controller.hasInputMonitoringPermission {
                permissionBanner
            }
            shortcutSection
            Divider()
            appsSection
            Divider()
            behaviourSection
            footer
        }
        .padding(20)
        .frame(minWidth: 540, minHeight: 660, alignment: .topLeading)
        .onAppear {
            controller.refreshPermission()
            controller.refreshInstalledApplications()
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("AntiSwipe")
                .font(.title2)
                .bold()
            Text("Press your shortcut and AntiSwipe closes the apps you chose, so they are gone before you swipe to them.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Input Monitoring is not allowed yet", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text("macOS only passes your shortcut to AntiSwipe while another app is in front if Input Monitoring is allowed. Until then the shortcut works only in this window. If it still does nothing after allowing it, quit and reopen AntiSwipe.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Ask macOS") { controller.requestInputMonitoringPermission() }
                Button("Open System Settings") { controller.openInputMonitoringSettings() }
                Button("Check Again") { controller.refreshPermission() }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }

    private var shortcutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Keyboard shortcut")
                .font(.headline)
            HStack(spacing: 10) {
                Text(controller.isRecordingShortcut ? "Press the keys…" : controller.shortcut.displayString)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .frame(minWidth: 140, alignment: .leading)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
                if controller.isRecordingShortcut {
                    Button("Cancel") { controller.cancelRecordingShortcut() }
                } else {
                    Button("Record…") { controller.beginRecordingShortcut() }
                    Button("Default") { controller.shortcut = .defaultValue }
                }
                Spacer()
            }
            Text(controller.recordingHint
                ?? "Hold ⌘, ⌥, ⌃ or ⇧ with a key, or use a function key such as F6. Press Escape while recording to keep the old shortcut.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Apps to close")
                    .font(.headline)
                Spacer()
                Text(selectionSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            TextField("Search apps", text: $search.text)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(filteredApplications) { app in
                        Toggle(isOn: selectionBinding(for: app.bundleIdentifier)) {
                            HStack(spacing: 6) {
                                Text(app.name)
                                Text(app.bundleIdentifier)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    if filteredApplications.isEmpty {
                        Text("No apps match your search.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 240)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
        }
    }

    private var behaviourSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Behaviour")
                .font(.headline)
            Toggle("Ask before closing the apps", isOn: $controller.confirmBeforeClosing)
            Toggle("Force quit, skipping save prompts", isOn: $controller.forceQuit)
            if controller.forceQuit {
                Text("Force quitting an app can lose unsaved work.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Close My Apps Now") { controller.triggerClose(interactive: true) }
                Spacer()
            }
        }
    }

    private var footer: some View {
        Text(controller.statusMessage ?? "Ready.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Helpers

    private var filteredApplications: [AntiSwipeController.InstalledApplication] {
        let term = search.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return controller.installedApplications }
        return controller.installedApplications.filter { app in
            app.name.localizedCaseInsensitiveContains(term)
                || app.bundleIdentifier.localizedCaseInsensitiveContains(term)
        }
    }

    private var selectionSummary: String {
        let count = controller.selectedBundleIdentifiers.count
        return count == 1 ? "1 app selected" : "\(count) apps selected"
    }

    private func selectionBinding(for identifier: String) -> Binding<Bool> {
        Binding(
            get: { controller.selectedBundleIdentifiers.contains(identifier) },
            set: { isSelected in controller.setSelected(isSelected, for: identifier) }
        )
    }
}
