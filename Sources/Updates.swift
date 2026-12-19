import Sparkle
import SwiftUI

/// Looks for a newer version of Frame Drop, and only when asked. The settings are in scripts/build.sh.
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController?

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    }

    func check() {
        CommandLog.shared.note("Asks GitHub for the newest version of Frame Drop",
                               detail: controller?.updater.feedURL?.absoluteString ?? "")
        controller?.checkForUpdates(nil)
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

    var body: some View {
        // Without this, the version is shown twice, like "1.1 (1.1)".
        Button("About Frame Drop") { NSApplication.shared.orderFrontStandardAboutPanel(options: [.version: ""]) }
        Button("Check for Updates…") { updates.check() }
            .disabled(queue.isSending)  // updating reopens the app
    }
}
