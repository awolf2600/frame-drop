import SwiftUI

@MainActor
final class AppModel {
    static let shared = AppModel()
    let ssh = SSH()
    let link: FrameLink
    let queue: TransferQueue
    let pairing = Pairing()
    let requests = WindowRequests()
    let updates = Updates()

    private init() {
        link = FrameLink(ssh: ssh)
        queue = TransferQueue(ssh: ssh)
        link.onChange = { [queue, unowned link] ready in
            if ready { queue.headset = link.headset?.hostKey }
            queue.online = ready
        }
        queue.onIdle = { [link] in Task { await link.refresh() } }
        pairing.onPaired = { [link] in link.reconnect() }
        pairing.onPresentedChange = { [link] in link.isPairing = $0 }
        link.start()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard AppModel.shared.queue.isBusy else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Files are still waiting to be sent"
        alert.informativeText = "If you quit now, they won't finish copying to your Steam Frame."
        alert.addButton(withTitle: "Keep Sending")
        alert.addButton(withTitle: "Quit Anyway")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.queue.stopAll()
        AppModel.shared.ssh.cleanUp()
    }
}

@main
struct FrameDropApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Frame Drop", id: "main") {
            ContentView(link: AppModel.shared.link, queue: AppModel.shared.queue, pairing: AppModel.shared.pairing,
                        requests: AppModel.shared.requests)
                .tint(.blue)
        }
        .defaultSize(width: 440, height: 520)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) { AboutMenu(updates: AppModel.shared.updates) }
            CommandMenu("Headset") {
                HeadsetMenu(link: AppModel.shared.link, queue: AppModel.shared.queue, pairing: AppModel.shared.pairing,
                            requests: AppModel.shared.requests)
            }
            CommandGroup(replacing: .help) { HelpMenu() }
        }

        Window("Commands", id: "commands") { CommandsView(log: .shared).tint(.blue) }
            .defaultSize(width: 720, height: 460)

        Window("Updates", id: "updates") { UpdatesView(updates: AppModel.shared.updates, queue: AppModel.shared.queue).tint(.blue) }
            .windowResizability(.contentSize)
            .defaultPosition(.center)
            .commandsRemoved()  // opened from Check for Updates…, not the Window menu

        Window("Frame Drop Help", id: "help") { HelpView().tint(.blue) }
            .windowResizability(.contentSize)
            .defaultPosition(.center)
            .commandsRemoved()
    }
}
