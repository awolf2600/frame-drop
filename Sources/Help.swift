import SwiftUI

/// Replaces the standard Help › Frame Drop Help, which would only say there's no help.
struct HelpMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Frame Drop Help") { openWindow(id: "help") }
            .keyboardShortcut("?", modifiers: .command)
    }
}

/// Points people to GitHub to report problems and suggest features.
struct HelpView: View {
    static let issues = URL(string: "https://github.com/awolf2600/frame-drop/issues")!
    static let guide = URL(string: "https://github.com/awolf2600/frame-drop#readme")!

    /// Worth including in a report, like "Frame Drop 1.4, macOS 27.0.1".
    static let versions: String = {
        let app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "Frame Drop \(app), macOS \(os.majorVersion).\(os.minorVersion)" + (os.patchVersion > 0 ? ".\(os.patchVersion)" : "")
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().frame(width: 56, height: 56).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text("Found a bug, or have an idea?").font(.headline)
                Text("Open an issue on GitHub to report a problem or suggest a feature.")
                VStack(alignment: .leading, spacing: 2) {
                    Text("For a problem, say what you did and what happened, and include your versions:")
                    Text(Self.versions).textSelection(.enabled)
                }
                .foregroundStyle(.secondary)
                Button("Open an Issue on GitHub") { NSWorkspace.shared.open(Self.issues) }
                    .keyboardShortcut(.defaultAction)
                    .padding(.top, 2)
                Divider().padding(.vertical, 4)
                Link("Setup steps and how Frame Drop works", destination: Self.guide)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
