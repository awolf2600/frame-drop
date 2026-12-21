import AppKit

/// Whether Finder's right-click menu offers Send to Steam Frame. Off at first. macOS keeps this with its other
/// Services settings (System Settings › Keyboard › Keyboard Shortcuts › Services), so it's read and written there.
enum FinderMenu {
    private static let domain = "pbs" as CFString, statusKey = "NSServicesStatus" as CFString
    /// "<app> - <menu title> - <message>", as in the NSServices entry in scripts/build.sh.
    private static var entry: String { "\(Bundle.main.bundleIdentifier ?? "local.frame-drop") - Send to Steam Frame - sendToFrame" }

    private static var status: [String: Any] {
        CFPreferencesCopyAppValue(statusKey, domain) as? [String: Any] ?? [:]
    }

    static var isOn: Bool {
        ((status[entry] as? [String: Any])?["enabled_context_menu"] as? Bool) ?? false
    }

    static func set(_ on: Bool) {
        var all = status
        all[entry] = ["enabled_context_menu": on, "enabled_services_menu": on,
                      "presentation_modes": ["ContextMenu": on, "ServicesMenu": on]]
        CFPreferencesSetAppValue(statusKey, all as CFDictionary, domain)
        CFPreferencesAppSynchronize(domain)
        NSUpdateDynamicServices()
        appLog.notice("Send to Steam Frame in Finder: \(on ? "on" : "off", privacy: .public)")
    }

    /// The first time Frame Drop opens, macOS hasn't been told either way.
    static func setUpIfNeeded() {
        if status[entry] == nil { set(false) }
    }
}

/// Finder's right-click › Send to Steam Frame, listed under NSServices in scripts/build.sh.
/// The files go to the main window, which sends them where a drop would go.
@MainActor
final class FinderService: NSObject {
    private let requests: WindowRequests

    init(requests: WindowRequests) { self.requests = requests }

    @objc func sendToFrame(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        appLog.notice("Send to Steam Frame from Finder: \(urls.count, privacy: .public) items")
        guard !urls.isEmpty else {
            error.pointee = "There was nothing to send."
            return
        }
        requests.filesFromFinder += urls
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.title == "Frame Drop" }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            // Opened just to run this, macOS skips the usual window. Clicking the Dock icon would bring it back,
            // so send Frame Drop the same request.
            let me = NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier)
            let reopen = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                                                targetDescriptor: me, returnID: AEReturnID(kAutoGenerateReturnID),
                                                transactionID: AETransactionID(kAnyTransactionID))
            _ = try? reopen.sendEvent(options: [.noReply], timeout: 2)
        }
    }
}
