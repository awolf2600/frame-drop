import Sparkle
import SwiftUI

/// Looks for a newer version of Frame Drop when asked, and each time it opens if that's turned on.
/// Sparkle's own schedule is off. The settings are in scripts/build.sh.
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate {
    /// Off unless it's turned on in the Frame Drop menu.
    nonisolated static let checkAtLaunchKey = "CheckForUpdatesAtLaunch"
    private var controller: SPUStandardUpdaterController?

    init(checkAtLaunch: Bool = UserDefaults.standard.bool(forKey: Updates.checkAtLaunchKey)) {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        // Sparkle asks for this to come right after starting. It only speaks up if there's a newer version
        // that the person hasn't chosen to skip.
        if checkAtLaunch, let updater = controller?.updater {
            CommandLog.shared.note("Asks GitHub for the newest version of Frame Drop, as it does each time it opens",
                                   detail: updater.feedURL?.absoluteString ?? "")
            updater.checkForUpdatesInBackground()
        }
    }

    func check() {
        CommandLog.shared.note("Asks GitHub for the newest version of Frame Drop",
                               detail: controller?.updater.feedURL?.absoluteString ?? "")
        controller?.checkForUpdates(nil)
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in CommandLog.shared.note("Finds Frame Drop \(version)") }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in CommandLog.shared.note("Finds that Frame Drop is up to date") }
    }

    nonisolated func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        let version = item.displayVersionString, address = request.url?.absoluteString ?? ""
        Task { @MainActor in CommandLog.shared.note("Downloads Frame Drop \(version)", detail: address) }
    }
}

/// The top of the Frame Drop menu.
struct AboutMenu: View {
    @ObservedObject var queue: TransferQueue
    let updates: Updates
    @AppStorage(Updates.checkAtLaunchKey) private var checksAtLaunch = false

    var body: some View {
        // Without this, the version is shown twice, like "1.1 (1.1)".
        Button("About Frame Drop") { NSApplication.shared.orderFrontStandardAboutPanel(options: [.version: ""]) }
        Button("Check for Updates…") { updates.check() }
            .disabled(queue.isSending)  // updating reopens the app
        Toggle("Check for Updates When Frame Drop Opens", isOn: $checksAtLaunch)
    }
}
