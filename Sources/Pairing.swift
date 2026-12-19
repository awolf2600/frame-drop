import Foundation

/// Gets Frame Drop's key onto a headset, using the pairing service Valve includes with Developer Mode.
/// The headset asks the person wearing it to approve, so no password is needed.
@MainActor
final class Pairing: ObservableObject {
    enum Stage: Equatable {
        case developerMode, pairNewHost, approve, finishing, done
        /// A prompt from another request is still open in the headset, which only shows one at a time.
        /// Canceling on the Mac doesn't close it, and neither does the headset's own 30-second limit.
        case earlierPrompt
        case failed(String)
    }

    @Published var isPresented = false {
        didSet {
            if !isPresented { cancel() }
            onPresentedChange?(isPresented)
        }
    }
    @Published private(set) var stage = Stage.developerMode
    /// What the headset shows when it asks for approval.
    let name: String
    var onPaired: (() -> Void)?
    var onPresentedChange: ((Bool) -> Void)?

    private let store: HeadsetStore
    private let sshExecutable: String
    private var task: Task<Void, Never>?
    private var request: Process?

    init(store: HeadsetStore = HeadsetStore(), sshExecutable: String = "/usr/bin/ssh", macName: String? = nil) {
        self.store = store
        self.sshExecutable = sshExecutable
        let mac = (macName ?? ProcessInfo.processInfo.hostName).split(separator: ".").first.map(String.init) ?? ""
        let plain = mac.replacing(#/[^A-Za-z0-9_-]+/#, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        name = "frame-drop@" + (plain.isEmpty ? "Mac" : plain)
    }

    /// `address` is asked for again at each step, and is nil while the cable is out.
    func start(address: @escaping () -> HeadsetAddress?) {
        cancel()
        stage = .developerMode
        isPresented = true
        task = Task {
            do {
                try await pair(address)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { stage = .failed(error.localizedDescription) }
            }
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        request?.terminate()
        request = nil
    }

    private func pair(_ currentAddress: () -> HeadsetAddress?) async throws {
        func address() throws -> HeadsetAddress {
            try Task.checkCancellation()
            guard let address = currentAddress() else { throw PairingError("The headset was unplugged.") }
            return address
        }
        let key = try await store.publicKey(comment: name)

        // The service only runs while Developer Mode is on.
        var user: String?
        while user == nil {
            let reply = await send(to: try address(), "/properties.json", "Looks for the headset's pairing service", timeout: 5)
            if reply.status == 200 { user = Self.login(from: reply.body) } else { try await Task.sleep(for: .seconds(2)) }
        }

        // It turns requests down until "Pair new host" is open, then holds them while the prompt is showing.
        stage = .pairNewHost
        while true {
            let prompt = Task {
                try await Task.sleep(for: .seconds(1.5))
                stage = .approve
            }
            let reply = await send(to: try address(), "/register", "Asks the headset to accept this Mac",
                                   body: "\(key) \(name) \(Self.phrase)\n", timeout: 90)
            prompt.cancel()
            try Task.checkCancellation()
            if reply.status == 200 { break }
            let message = Self.errorMessage(from: reply.body)
            guard let status = reply.status else {
                throw PairingError(stage == .approve ? "The request wasn't answered in time." : "The headset stopped answering.")
            }
            switch status == 403 ? message.lowercased() : "" {
            case let text where text.contains("pairing mode"): stage = .pairNewHost
            case let text where text.contains("one pairing prompt"): stage = .earlierPrompt
            case let text where text.contains("timeout"): throw PairingError("The request wasn't answered in time.")
            default: throw PairingError("The headset didn't accept the request" + (message.isEmpty ? "." : ": \(message)"))
            }
            try await Task.sleep(for: .seconds(2))
        }

        // Approving also turns on SSH, which can take a moment.
        stage = .finishing
        var hostKey: String?
        for _ in 0..<15 where hostKey == nil {
            if case .hostKey(let found) = try await address().askHostKey() { hostKey = found } else { try await Task.sleep(for: .seconds(1)) }
        }
        guard let hostKey else { throw PairingError("The headset accepted, but its SSH service isn't answering.") }

        let headset = Headset(hostKey: hostKey, user: user ?? "steamos")
        let ssh = SSH(executable: sshExecutable, label: "pairing")
        defer { ssh.cleanUp() }
        try ssh.configure(address: try address(), headset: headset, store: store)
        let check = await ssh.command("true", "Checks that the new pairing works")
        try Task.checkCancellation()
        guard check.status == 0 else { throw PairingError("The headset accepted, but signing in didn't work. \(SSH.explain(check.errors))") }
        try store.add(headset)
        stage = .done
        onPaired?()
    }

    /// Uses curl so the request shows up in the Commands window like everything else.
    private func send(to address: HeadsetAddress, _ path: String, _ purpose: String, body: String? = nil,
                      timeout: Int) async -> (status: Int?, body: String) {
        let curl = Process()
        curl.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        curl.arguments = ["-q", "-sS", "--noproxy", "*", "--max-time", String(timeout), "--max-filesize", "65536", "-w", "\\n%{http_code}"]
            + (body.map { ["-H", "Content-Type: text/plain", "--data-binary", $0] } ?? [])
            + ["http://\(address.host):\(address.pairingPort)\(path)"]
        request = curl
        let result = await run(curl, purpose)
        request = nil
        let lines = result.output.split(separator: "\n", omittingEmptySubsequences: false)
        let status = result.status == 0 ? lines.last.flatMap { Int($0) } : nil
        return (status, lines.dropLast().joined(separator: "\n"))
    }

    /// The account to sign in to. "root" means the headset has several, so use the normal one.
    nonisolated static func login(from properties: String) -> String {
        let json = try? JSONSerialization.jsonObject(with: Data(properties.utf8)) as? [String: Any]
        guard let login = json?["login"] as? String, HeadsetStore.isPlainName(login), login != "root" else { return "steamos" }
        return login
    }

    nonisolated static func errorMessage(from body: String) -> String {
        let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        return String((json?["error"] as? String ?? body).trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
    }

    /// Takes a public key back off the headset. Ends with code 4 if it wasn't there.
    nonisolated static func removalScript(key: String) -> String {
        """
        f="$HOME/.ssh/authorized_keys"; k=\(shellQuote(key))
        grep -qF "$k" "$f" 2>/dev/null || exit 4
        t=$(mktemp) || exit 1
        grep -vF "$k" "$f" > "$t"
        [ $? -le 1 ] && cat "$t" > "$f"; s=$?
        rm -f "$t"; exit $s
        """
    }

    /// Fixed text that Valve's own tool sends with every request. It isn't a secret.
    private static let phrase = "900b919520e4cf601998a71eec318fec"
}
