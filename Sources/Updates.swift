import Sparkle
import SwiftUI

/// Looks for a newer version of Frame Drop when asked, and each time it opens if that's turned on.
/// Sparkle's own schedule is off. The settings are in scripts/build.sh.
@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    /// Off unless it's turned on in the updates window.
    nonisolated static let checkAtLaunchKey = "CheckForUpdatesAtLaunch"

    enum Status: Equatable {
        /// Nothing has been asked since Frame Drop opened.
        case notChecked
        case checking
        case upToDate
        case available(version: String)
        case failed
    }

    @Published private(set) var status = Status.notChecked
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    private var controller: SPUStandardUpdaterController?

    init(checkAtLaunch: Bool = UserDefaults.standard.bool(forKey: Updates.checkAtLaunchKey)) {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        // Sparkle asks for this to come right after starting. It only speaks up if there's a newer version
        // that the person hasn't chosen to skip.
        if checkAtLaunch, let updater = controller?.updater {
            CommandLog.shared.note("Asks GitHub for the newest version of Frame Drop, as it does each time it opens",
                                   detail: updater.feedURL?.absoluteString ?? "")
            status = .checking
            updater.checkForUpdatesInBackground()
        }
    }

    /// For the updates window: finds out whether there's a newer version, without Sparkle's own windows.
    func check() {
        guard let updater = controller?.updater else { return status = .failed }
        if updater.sessionInProgress { return }  // its answer will show here too
        guard updater.canCheckForUpdates else { return status = .failed }  // Sparkle didn't start
        CommandLog.shared.note("Asks GitHub for the newest version of Frame Drop", detail: updater.feedURL?.absoluteString ?? "")
        status = .checking
        updater.checkForUpdateInformation()
    }

    /// Hands over to Sparkle's own window, which shows what's new, downloads the update and reopens the app.
    func install() {
        controller?.checkForUpdates(nil)
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in
            CommandLog.shared.note("Finds Frame Drop \(version)")
            status = .available(version: version)
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in
            CommandLog.shared.note("Finds that Frame Drop is up to date")
            status = .upToDate
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        let error = error as NSError?
        // These two only mean there was nothing new, or the person canceled.
        let quiet = [SUError.noUpdateError, .installationCanceledError].map { Int($0.rawValue) }
        guard let error, !quiet.contains(error.code) else { return }
        let message = error.localizedDescription
        Task { @MainActor in
            CommandLog.shared.note("Couldn't find out whether there's a newer version", detail: message)
            if status == .checking { status = .failed }
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        let version = item.displayVersionString, address = request.url?.absoluteString ?? ""
        Task { @MainActor in CommandLog.shared.note("Downloads Frame Drop \(version)", detail: address) }
    }
}

/// The top of the Frame Drop menu.
struct AboutMenu: View {
    let updates: Updates
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Without this, the version is shown twice, like "1.1 (1.1)".
        Button("About Frame Drop") { NSApplication.shared.orderFrontStandardAboutPanel(options: [.version: ""]) }
        Button("Check for Updates…") {
            updates.check()
            openWindow(id: "updates")
        }
    }
}

/// Opens from Frame Drop › Check for Updates…, which starts a check each time.
struct UpdatesView: View {
    @ObservedObject var updates: Updates
    @ObservedObject var queue: TransferQueue
    @AppStorage(Updates.checkAtLaunchKey) private var checksAtLaunch = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Frame Drop \(updates.version)").font(.headline)
                    status
                }
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
            }
            Divider()
            Toggle("Check for updates when Frame Drop opens", isOn: $checksAtLaunch)
        }
        .padding(20)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var status: some View {
        switch updates.status {
        case .notChecked:
            Button("Check Now") { updates.check() }
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking for updates…").foregroundStyle(.secondary)
            }
        case .upToDate:
            Text("You have the newest version.").foregroundStyle(.secondary)
        case .available(let version):
            Text("Frame Drop \(version) is available.")
            Button("Update…") { updates.install() }
                .disabled(queue.isSending)  // updating reopens the app
            if queue.isSending {
                Text("You can update once your files finish sending.").font(.caption).foregroundStyle(.secondary)
            }
        case .failed:
            Text("Couldn't check for updates. Check your internet connection and try again.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Try Again") { updates.check() }
        }
    }
}
