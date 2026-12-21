import AppKit

/// Lets the menu bar open something in the main window.
@MainActor
final class WindowRequests: ObservableObject {
    @Published var isNamingFolder = false
    /// From Finder's Send to Steam Frame, until the window sends them.
    @Published var filesFromFinder: [URL] = []
    /// Right after Frame Drop opens, the headset may still be on its way to connecting.
    let opened = Date()
}

enum HeadsetPower: CaseIterable {
    case sleep, restart, shutDown

    /// None of these needs a password. The headset allows them for its own user.
    var script: String {
        switch self {
        case .sleep: """
            s="$HOME/.steam/steam/steamrtarm64/steam"
            [ -x "$s" ] || exit 3
            timeout 10 "$s" -ifrunning steam://shortpowerpress
            """
        case .restart: Self.helper("reboot")
        case .shutDown: Self.helper("poweroff")
        }
    }

    private static func helper(_ name: String) -> String {
        "h=/usr/bin/steamos-polkit-helpers/steamos-\(name)-now; [ -x \"$h\" ] || exit 3; \"$h\""
    }

    var purpose: String {
        switch self {
        case .sleep: "Puts the headset to sleep, the way its power button does"
        case .restart: "Restarts the headset"
        case .shutDown: "Shuts down the headset"
        }
    }

    /// What went wrong, if anything.
    static func problem(status: Int32, errors: String) -> String? {
        switch status {
        // 255 is a lost connection. The headset often goes away before it can answer.
        case 0, 255: nil
        case 3: "This version of SteamOS doesn't have the command Frame Drop uses for this. Use the power button on the headset instead."
        default: SSH.explain(errors)
        }
    }
}

struct FolderProblem: Error, Equatable { let message: String }

extension FrameLink {
    func power(_ action: HeadsetPower) async -> String? {
        guard state == .ready else { return "Connect the headset first." }
        let result = await ssh.command(action.script, action.purpose)
        return HeadsetPower.problem(status: result.status, errors: result.errors)
    }

    /// Makes a folder inside `parent`, and returns its full path.
    func makeFolder(_ typed: String, in parent: String) async -> Result<String, FolderProblem> {
        func problem(_ message: String) -> Result<String, FolderProblem> { .failure(FolderProblem(message: message)) }
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.contains("/") else { return problem("A folder name can't have a slash in it.") }
        guard !["", ".", ".."].contains(name), name.rangeOfCharacter(from: .controlCharacters) == nil else {
            return problem("That name can't be used for a folder.")
        }
        let result = await ssh.command("""
            cd \(shellQuote(parent)) || exit 3
            t=\(shellQuote("./" + name))
            if [ -e "$t" ] || [ -L "$t" ]; then exit 4; fi
            mkdir "$t"
            """, "Makes the folder \(name)")
        switch result.status {
        case 0: return .success((parent == "/" ? "" : parent) + "/" + name)
        case 3: return problem("The folder it would go in isn't on the Frame right now.")
        case 4: return problem("There's already something called “\(name)” there.")
        case 255: return problem(SSH.explain(result.errors))
        default:
            let reason = result.errors.split(separator: "\n").last?.components(separatedBy: ": ").last ?? ""
            return problem("The Frame couldn't make this folder." + (reason.isEmpty ? "" : " It said: \(reason)"))
        }
    }
}

extension SSH {
    /// Opens the Mac's Terminal, signed in to the headset.
    @MainActor
    func openTerminal() -> Bool {
        do {
            let file = URL(fileURLWithPath: try writeTerminalScript())
            CommandLog.shared.note("Opens Terminal, signed in to the headset", detail: terminalCommand)
            return NSWorkspace.shared.open(file)
        } catch {
            return false
        }
    }
}
