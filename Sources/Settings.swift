import SwiftUI

/// Frame Drop › Settings…
struct SettingsMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") { openWindow(id: "settings") }
            .keyboardShortcut(",", modifiers: .command)
    }
}

struct SettingsView: View {
    @AppStorage(TransferQueue.resumeKey) private var resumes = true
    @AppStorage(Updates.checkAtLaunchKey) private var checksAtLaunch = false
    /// Kept by macOS, so it's read each time the window opens in case it was changed in System Settings.
    @State private var inFinder = FinderMenu.isOn

    var body: some View {
        Form {
            Toggle("Resume interrupted sends", isOn: $resumes)
            Toggle("Show Send to Steam Frame in Finder", isOn: $inFinder)
            Toggle("Check for updates when Frame Drop opens", isOn: $checksAtLaunch)
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { inFinder = FinderMenu.isOn }
        .onChange(of: inFinder) { _, on in
            if on != FinderMenu.isOn { FinderMenu.set(on) }
        }
    }
}
