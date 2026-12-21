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
        UserDefaults.standard.register(defaults: [TransferQueue.resumeKey: true])
        queue.resumesFiles = { UserDefaults.standard.bool(forKey: TransferQueue.resumeKey) }
        queue.unfinishedFile = URL.applicationSupportDirectory.appendingPathComponent("Frame Drop/Unfinished sends.json")
        link.onChange = { [queue, unowned link] ready in
            if ready {
                queue.headset = link.headset?.hostKey
                queue.searchRoot = link.home.isEmpty ? nil : link.home
            }
            queue.online = ready
        }
        queue.onIdle = { [link] in Task { await link.refresh() } }
        pairing.onPaired = { [link] in link.reconnect() }
        // An original may have been moved in Finder while Frame Drop was in the background.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [queue] _ in
            MainActor.assumeIsolated { queue.checkOriginals() }
        }
        pairing.onPresentedChange = { [link] in link.isPairing = $0 }
        link.start()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var finderService: FinderService?

    /// Before launch finishes, in case Frame Drop was opened to send something from Finder.
    func applicationWillFinishLaunching(_ notification: Notification) {
        let service = FinderService(requests: AppModel.shared.requests)
        NSApp.servicesProvider = service
        finderService = service
        FinderMenu.setUpIfNeeded()
    }

    /// Closing the window quits, but not while files are waiting. The window asks first, so this only
    /// matters if it was closed some other way: Frame Drop then keeps going, and the Dock icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !QuitCheck.isNeeded }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard QuitCheck.isNeeded else { return .terminateNow }
        guard !QuitCheck.isAsking else { return .terminateCancel }  // the window is already asking
        if let window = MainWindowGuard.window, window.attachedSheet == nil {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            QuitCheck.ask(on: window) { NSApp.reply(toApplicationShouldTerminate: $0) }
            return .terminateLater
        }
        return QuitCheck.askNow() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.queue.stopAll()
        AppModel.shared.ssh.cleanUp()
    }
}

/// Asks before quitting while files are still waiting to be sent.
@MainActor
enum QuitCheck {
    private static var isConfirmed = false
    private(set) static var isAsking = false
    static var isNeeded: Bool { !isConfirmed && AppModel.shared.queue.isBusy }

    /// On the window, so Keep Sending leaves everything as it was.
    static func ask(on window: NSWindow, then done: @escaping (_ quit: Bool) -> Void) {
        isAsking = true
        alert().beginSheetModal(for: window) { response in
            isAsking = false
            done(answer(response))
        }
    }

    static func askNow() -> Bool { answer(alert().runModal()) }

    private static func answer(_ response: NSApplication.ModalResponse) -> Bool {
        isConfirmed = response == .alertSecondButtonReturn
        return isConfirmed
    }

    private static func alert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Files are still waiting to be sent"
        alert.informativeText = "If you quit now, they won't finish copying to your Steam Frame."
        alert.addButton(withTitle: "Keep Sending")
        alert.addButton(withTitle: "Quit Anyway")
        return alert
    }
}

/// Closing the main window quits Frame Drop, so while files are waiting it asks first, and Keep Sending
/// leaves the window open. SwiftUI can't stop a window closing on macOS 14, so this sits in front of
/// SwiftUI's own window delegate and passes everything else on to it.
final class MainWindowGuard: NSObject, NSWindowDelegate {
    private(set) static weak var window: NSWindow?
    private static var installed: MainWindowGuard?
    private nonisolated(unsafe) let original: NSObjectProtocol?

    private init(original: NSObjectProtocol?) { self.original = original }

    @MainActor static func install(on window: NSWindow) {
        guard !(window.delegate is MainWindowGuard) else { return }
        let guarding = MainWindowGuard(original: window.delegate)
        window.delegate = guarding
        installed = guarding
        self.window = window
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }
    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : nil
    }

    func windowShouldClose(_ window: NSWindow) -> Bool {
        if let original = original as? NSWindowDelegate, original.windowShouldClose?(window) == false { return false }
        guard QuitCheck.isNeeded else { return true }
        if !QuitCheck.isAsking {
            QuitCheck.ask(on: window) { quit in if quit { NSApp.terminate(nil) } }
        }
        return false
    }
}

/// Puts `MainWindowGuard` on the window this is shown in.
struct MainWindowHook: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Hook() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class Hook: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { MainWindowGuard.install(on: window) }
        }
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
                .background(MainWindowHook())
        }
        .defaultSize(width: 440, height: 520)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) { AboutMenu(updates: AppModel.shared.updates) }
            CommandGroup(replacing: .appSettings) { SettingsMenu() }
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

        Window("Settings", id: "settings") { SettingsView().tint(.blue) }
            .windowResizability(.contentSize)
            .defaultPosition(.center)
            .commandsRemoved()  // opened from Frame Drop › Settings…

        Window("Frame Drop Help", id: "help") { HelpView().tint(.blue) }
            .windowResizability(.contentSize)
            .defaultPosition(.center)
            .commandsRemoved()
    }
}
