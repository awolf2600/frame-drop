import Foundation

/// A headset this Mac can sign in to, recognized by its SSH host key.
struct Headset: Equatable {
    /// Key type and key, like "ssh-ed25519 AAAA…".
    var hostKey: String
    var user = "steamos"
}

/// Where usb2frame keeps its key, the headsets that accepted it, and unfinished sends.
enum AppFolder {
    static let url = prepare(in: URL.applicationSupportDirectory)

    /// Versions before the rename kept everything in "Frame Drop", so that folder is moved the first time.
    /// If it can't be moved, it's used where it is, so pairing isn't lost.
    static func prepare(in support: URL) -> URL {
        let folder = support.appendingPathComponent("usb2frame"), old = support.appendingPathComponent("Frame Drop")
        let files = FileManager.default
        guard !files.fileExists(atPath: folder.path), files.fileExists(atPath: old.path) else { return folder }
        do {
            try files.moveItem(at: old, to: folder)
            appLog.notice("Moved the Frame Drop folder to usb2frame")
            return folder
        } catch {
            appLog.error("Couldn't move the Frame Drop folder: \(error.localizedDescription, privacy: .public)")
            return old
        }
    }
}

/// usb2frame's own key and the headsets that accepted it. Everything is in one folder, and ~/.ssh is never read or changed.
struct HeadsetStore {
    var folder = AppFolder.url

    var keyFile: URL { folder.appendingPathComponent("id_rsa") }
    /// One line per paired headset: "frame-drop <key type> <key> <user>". The marker is from before the rename,
    /// and stays so headsets paired by earlier versions are still known.
    private var listFile: URL { folder.appendingPathComponent("headsets") }

    var paired: [Headset] {
        let text = (try? String(contentsOf: listFile, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ")
            guard parts.count == 4, parts[0] == "frame-drop", Self.isPlainName(parts[3]) else { return nil }
            return Headset(hostKey: "\(parts[1]) \(parts[2])", user: String(parts[3]))
        }
    }

    var isEmpty: Bool { paired.isEmpty }

    func headset(hostKey: String) -> Headset? { paired.first { $0.hostKey == hostKey } }

    @MainActor
    func add(_ headset: Headset) throws { try save(paired.filter { $0.hostKey != headset.hostKey } + [headset]) }
    @MainActor
    func remove(_ headset: Headset) throws { try save(paired.filter { $0.hostKey != headset.hostKey }) }

    @MainActor
    private func save(_ list: [Headset]) throws {
        try makeFolder()
        let text = list.map { "frame-drop \($0.hostKey) \($0.user)\n" }.joined()
        try text.write(to: listFile, atomically: true, encoding: .utf8)
        CommandLog.shared.note("Saves the list of paired headsets", detail: "\(listFile.path)\n\n\(text)")
    }

    private func makeFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    /// The public half of usb2frame's key, like "ssh-rsa AAAA…". Makes the key the first time.
    /// It has to be RSA, the only kind the headset's pairing service takes.
    func publicKey(comment: String) async throws -> String {
        let publicFile = keyFile.appendingPathExtension("pub")
        if !FileManager.default.fileExists(atPath: keyFile.path) {
            try makeFolder()
            try? FileManager.default.removeItem(at: publicFile)
            let keygen = Process()
            keygen.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            keygen.arguments = ["-q", "-t", "rsa", "-b", "3072", "-N", "", "-C", comment, "-f", keyFile.path]
            let result = await run(keygen, "Makes usb2frame's own key")
            guard result.status == 0 else { throw PairingError(result.errors) }
        }
        let parts = try String(contentsOf: publicFile, encoding: .utf8).split(separator: " ")
        guard parts.count >= 2, parts[0] == "ssh-rsa" else { throw PairingError("usb2frame's key file is damaged.") }
        return "\(parts[0]) \(parts[1])"
    }

    /// A name that's safe to put in a settings file.
    static func isPlainName(_ name: some StringProtocol) -> Bool {
        String(name).wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9._-]{0,63}/#) != nil
    }
}

struct PairingError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message.trimmingCharacters(in: .whitespacesAndNewlines) }
    var errorDescription: String? { message }
}

/// Where to reach a headset. The ports only differ in tests.
struct HeadsetAddress: Equatable {
    var host: String
    var sshPort = 22
    var pairingPort = 32000

    enum Answer: Equatable {
        case hostKey(String)
        /// Nothing answered. Holds what ssh-keyscan said, if anything.
        case silent(String)
    }

    /// Asks the headset for its host key. It's only used to tell headsets apart; signing in checks it again.
    func askHostKey() async -> Answer {
        let scan = Process()
        scan.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keyscan")
        scan.arguments = ["-T", "4", "-t", "ed25519", "-p", String(sshPort), host]
        let result = await run(scan, "Asks which headset this is")
        for line in result.output.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ")
            if parts.count >= 3 { return .hostKey("\(parts[1]) \(parts[2])") }
        }
        return .silent(result.errors)
    }
}
