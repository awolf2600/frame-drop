import AppKit

/// Frame Drop › About Frame Drop: the standard panel, with a few details and a link to the source.
enum About {
    static let repo = URL(string: "https://github.com/awolf2600/frame-drop")!

    @MainActor static func show() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .version: "",  // without this, the version is shown twice, like "1.4 (1.4)"
            .credits: credits,
        ])
    }

    static var credits: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.paragraphSpacing = 6
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style,
        ]
        let text = NSMutableAttributedString()
        func add(_ line: String, link: URL? = nil) {
            var attributes = base
            if let link { attributes[.link] = link }
            text.append(NSAttributedString(string: (text.length > 0 ? "\n" : "") + line, attributes: attributes))
        }
        add("Sends files to a Steam Frame over USB-C.")
        add("github.com/awolf2600/frame-drop", link: repo)
        add("Free and open source under the MIT license. Updates by Sparkle.")
        add("Not made or endorsed by Valve.")
        return text
    }
}
