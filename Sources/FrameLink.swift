import Foundation
import IOKit

/// Finds the Frame on the USB bus and works out its address on the cable's network.
enum FrameUSB {
    static let valveVendorID = 0x28de

    enum Presence: Equatable {
        case absent
        case noNetwork
        case network(interface: String, localAddress: String, firstHost: String)
    }

    /// What the Mac knows about one of its USB-C ports, whether or not the thing plugged into it is talking.
    struct Port: Equatable {
        var name: String
        /// A new one each time something is plugged in. Nil when the port is empty.
        var connection: String?
        /// How it's connected: "CC" is only the plug being detected. Data adds "USB2" and so on.
        var transports: [String]
        var isCharger: Bool
        var isQuiet: Bool { connection != nil && transports.allSatisfy { $0 == "CC" } }
    }

    static func ports() -> [Port] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleHPMInterface"), &iterator)
                == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [Port] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let port = port(service), port.name.hasPrefix("Port-USB-C") { found.append(port) }
        }
        return found.sorted { $0.name < $1.name }
    }

    private static func port(_ service: io_registry_entry_t) -> Port? {
        func property(_ key: String, of entry: io_registry_entry_t) -> Any? {
            IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        var name = [CChar](repeating: 0, count: 128), location = name
        guard IORegistryEntryGetName(service, &name) == KERN_SUCCESS else { return nil }
        let hasLocation = IORegistryEntryGetLocationInPlane(service, kIOServicePlane, &location) == KERN_SUCCESS
        let isConnected = property("ConnectionActive", of: service) as? Bool ?? false
        var isCharger = false
        var children: io_iterator_t = 0
        if IORegistryEntryGetChildIterator(service, kIOServicePlane, &children) == KERN_SUCCESS {
            while case let child = IOIteratorNext(children), child != 0 {
                // "Power In" says it's inactive even while charging, but only a charger has power sources under it.
                var source: io_registry_entry_t = 0
                if property("FeatureTypeDescription", of: child) as? String == "Power In",
                   IORegistryEntryGetChildEntry(child, kIOServicePlane, &source) == KERN_SUCCESS {
                    isCharger = true
                    IOObjectRelease(source)
                }
                IOObjectRelease(child)
            }
            IOObjectRelease(children)
        }
        return Port(name: String(cString: name) + (hasLocation ? "@" + String(cString: location) : ""),
                    connection: isConnected ? property("ConnectionUUID", of: service) as? String ?? "unknown" : nil,
                    transports: property("TransportsActive", of: service) as? [String] ?? [], isCharger: isCharger)
    }

    /// The plug-in that a USB device belongs to, as `Port.connection`.
    static func connection(vendorID: Int = valveVendorID, named name: String = "Steam Frame") -> String? {
        guard let path = device(vendorID: vendorID, named: name)?.portPath else { return nil }
        let service = IORegistryEntryFromPath(kIOMainPortDefault, path)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return port(service)?.connection
    }

    static func presence() -> Presence {
        guard let found = device(vendorID: valveVendorID) else { return .absent }
        guard let name = found.interface, let net = ipv4(of: name) else { return .noNetwork }
        return .network(interface: name, localAddress: net.address, firstHost: net.firstHost)
    }

    /// Prefers a device that has a network interface, since other Valve USB devices share the vendor ID.
    static func device(vendorID: Int, named name: String = "Steam Frame") -> (product: String, interface: String?, portPath: String?)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator)
                == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var fallback: (String, String?, String?)?
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard property("idVendor") as? Int == vendorID else { continue }
            let product = property("USB Product Name") as? String ?? ""
            let bsdName = IORegistryEntrySearchCFProperty(
                device, kIOServicePlane, "BSD Name" as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively)) as? String
            let portPath = IORegistryEntrySearchCFProperty(
                device, kIOServicePlane, "UsbIOPort" as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? String
            if let bsdName, bsdName.hasPrefix("en") { return (product, bsdName, portPath) }
            if product.localizedCaseInsensitiveContains(name) { fallback = (product, nil, portPath) }
        }
        return fallback
    }

    static func ipv4(of interface: String) -> (address: String, firstHost: String)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        func number(_ pointer: UnsafeMutablePointer<sockaddr>) -> UInt32 {
            pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
        }
        func dotted(_ n: UInt32) -> String { "\(n >> 24).\(n >> 16 & 255).\(n >> 8 & 255).\(n & 255)" }
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let item = entry?.pointee, String(cString: item.ifa_name) == interface,
                  let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  let mask = item.ifa_netmask else { continue }
            let ip = number(address)
            if ip >> 16 == 0xA9FE { continue }  // 169.254.x.x: no address from the Frame yet
            return (dotted(ip), dotted((ip & number(mask)) + 1))
        }
        return nil
    }

    /// The Frame hands out the cable's addresses itself, so it is the DHCP server.
    static func frameAddress(interface: String, fallback: String) async -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/ipconfig")
        process.arguments = ["getoption", interface, "server_identifier"]
        let answer = await run(process, "Asks macOS for the headset's address on the cable").output.trimmingCharacters(in: .whitespacesAndNewlines)
        var parsed = in_addr()
        return inet_pton(AF_INET, answer, &parsed) == 1 ? answer : fallback
    }
}

struct RemoteFolder: Hashable, Identifiable {
    var path: String
    var freeBytes: Int64
    var id: String { path }
}

struct Battery: Equatable {
    var percent: Int
    /// Flow into the battery in microamps. Negative means it's being used up.
    var current: Int

    /// The Frame's own labels disagree ("Full", "Not charging", "discharging"), so go by the flow.
    /// Plugged in and idle, it sits within a few milliamps of zero.
    var isDropping: Bool { current < -100_000 }
    var isLow: Bool { percent < 20 && isDropping }

    /// Reads a line like "BATTERY<tab>99<tab>-1875".
    init?(line: some StringProtocol) {
        let parts = line.split(separator: "\t")
        guard parts.count == 3, parts[0] == "BATTERY", let percent = Int(parts[1]), 0...100 ~= percent,
              let current = Int(parts[2]) else { return nil }
        self.percent = percent
        self.current = current
    }
}

/// Watches for the Frame and keeps a working SSH connection while it's plugged in.
@MainActor
final class FrameLink: ObservableObject {
    enum State: Equatable {
        case unplugged, waitingForNetwork, connecting, ready
        /// Something is on the cable but isn't talking. `isFrame` when it's the same plug-in the headset was using.
        case quiet(isFrame: Bool)
        /// It's plugged in, but this Mac has no way to sign in to it yet.
        case needsPairing
        case failed(String)

        /// For the Mac's log. Leaves out error text, which can include file paths and addresses.
        var name: String {
            switch self {
            case .unplugged: "unplugged"
            case .waitingForNetwork: "waiting for network"
            case .connecting: "connecting"
            case .ready: "ready"
            case .quiet(let isFrame): isFrame ? "asleep or off" : "something plugged in, not responding"
            case .needsPairing: "needs pairing"
            case .failed: "failed"
            }
        }
    }

    @Published private(set) var state = State.unplugged {
        didSet {
            guard state != oldValue else { return }
            appLog.notice("Link: \(self.state.name, privacy: .public)")
            onChange?(state == .ready)
        }
    }
    @Published private(set) var home = ""
    @Published private(set) var folders: [RemoteFolder] = []
    @Published private(set) var battery: Battery?
    /// Nil while there's no headset network to reach it on.
    @Published private(set) var address: HeadsetAddress?
    /// The one that's signed in.
    @Published private(set) var headset: Headset?
    /// Holds off automatic tries while the pairing sheet is open.
    var isPairing = false
    var onChange: ((Bool) -> Void)?

    let ssh: SSH
    private let store: HeadsetStore
    private var timer: Timer?
    private var presence = FrameUSB.Presence.absent
    private var attempt = 0
    private var retryAt = Date.distantPast
    private var lastRead = Date.distantPast
    private var isRefreshing = false
    private var ports: [FrameUSB.Port] = []
    private var portsChangedAt = Date()
    private var presenceChangedAt = Date()
    private var lastCheck = Date.distantPast
    /// The plug-in the headset was last seen on.
    private var frameConnection: String?

    init(ssh: SSH, store: HeadsetStore = HeadsetStore()) {
        self.ssh = ssh
        self.store = store
        // The headset can fall asleep without leaving the USB bus.
        ssh.onConnectionLost = { [weak self] in
            guard let self, self.state == .ready else { return }
            self.fail("The headset stopped answering. Check that it's awake. Trying again…")
        }
    }

    func start() {
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Looks every 1.5 seconds, or every quarter second while something is happening on the cable: something was
    /// just plugged in or out, or the headset just turned up on USB and its network is starting. Otherwise up to
    /// 1.5 seconds of each step of plugging in would go by before Frame Drop noticed it.
    private func tick() {
        let now = Date()
        let isBusy = now.timeIntervalSince(portsChangedAt) < 10 || now.timeIntervalSince(presenceChangedAt) < 20
        if isBusy || now.timeIntervalSince(lastCheck) >= 1.5 { check() }
    }

    func check() {
        lastCheck = Date()
        let now = FrameUSB.presence()
        let changed = now != presence
        if changed { presenceChangedAt = Date() }
        presence = now
        checkPorts()
        switch now {
        case .absent:
            let resting = Self.resting(ports: ports, frameConnection: frameConnection,
                                       settled: Date().timeIntervalSince(portsChangedAt) > 8)
            if changed || state != resting { drop(to: resting) }
        case .noNetwork:
            if changed { drop(to: .waitingForNetwork) }
        case let .network(interface, _, firstHost):
            var shouldRetry = false
            if isWaitingToRetry, !isPairing { shouldRetry = Date() >= retryAt }
            if changed || shouldRetry { connect(interface: interface, firstHost: firstHost) }
            if state == .ready, Date().timeIntervalSince(lastRead) > 60 { Task { await refresh() } }
        }
    }

    private func checkPorts() {
        let now = FrameUSB.ports()
        if now != ports {
            ports = now
            portsChangedAt = Date()
            let summary = now.map { port in
                "\(port.name) " + (port.connection == nil ? "empty" : port.transports.joined(separator: "+"))
                    + (port.isCharger ? " charger" : "")
            }
            appLog.notice("Ports: \(summary.joined(separator: ", "), privacy: .public)")
        }
        if presence != .absent, let connection = FrameUSB.connection() { frameConnection = connection }
    }

    /// What to show when the headset isn't on USB. A new plug-in gets a few seconds to start talking first.
    nonisolated static func resting(ports: [FrameUSB.Port], frameConnection: String?, settled: Bool) -> State {
        let quiet = ports.filter(\.isQuiet)
        // The port's own maker ID (SOPVID) is no help: it can be left over from the last thing plugged in.
        if quiet.contains(where: { $0.connection == frameConnection }) { return .quiet(isFrame: true) }
        return settled && quiet.contains { !$0.isCharger } ? .quiet(isFrame: false) : .unplugged
    }

    private var isWaitingToRetry: Bool {
        if case .failed = state { return true }
        return state == .needsPairing
    }

    /// Signs in again, for when a headset was just paired or unpaired.
    func reconnect() {
        guard case let .network(interface, _, firstHost) = presence else { return }
        drop(to: .connecting)
        connect(interface: interface, firstHost: firstHost)
    }

    /// Takes Frame Drop's key off the connected headset and forgets it. Returns what went wrong, if anything.
    func unpair() async -> String? {
        guard state == .ready, let headset else { return "Connect the headset first." }
        do {
            let result = await ssh.command(Pairing.removalScript(key: try await store.publicKey(comment: "frame-drop")),
                                           "Takes Frame Drop's key off the headset")
            guard result.status == 0 || result.status == 4 else { return SSH.explain(result.errors) }
            try store.remove(headset)
        } catch {
            return error.localizedDescription
        }
        reconnect()
        return nil
    }

    private func drop(to newState: State) {
        attempt += 1
        ssh.closeSharedConnection()
        address = nil
        headset = nil
        state = newState
    }

    private func connect(interface: String, firstHost: String) {
        attempt += 1
        let thisAttempt = attempt
        // Keep showing the last error while quietly retrying.
        if isWaitingToRetry { retryAt = .distantFuture } else { state = .connecting }
        Task {
            let found = HeadsetAddress(host: await FrameUSB.frameAddress(interface: interface, fallback: firstHost))
            guard thisAttempt == attempt else { return }
            address = found
            let answer = await found.askHostKey()
            guard thisAttempt == attempt else { return }
            let next = Self.plan(for: answer, store: store)
            guard case .signIn(let known) = next else {
                if case .giveUp(let message) = next { return fail(message) }
                return needsPairing()
            }
            do { try ssh.configure(address: found, headset: known, store: store) } catch { return fail(error.localizedDescription) }
            let result = await ssh.command(Self.readStatus, Self.statusPurpose)
            guard thisAttempt == attempt else { return }
            guard result.status == 0, read(result.output) else {
                appLog.error("Sign-in failed (\(result.status)): \(result.errors, privacy: .private)")
                // Paired before, but the headset was reset or the key was removed from it.
                if result.errors.lowercased().contains("permission denied (") { return needsPairing() }
                return fail(SSH.explain(result.errors))
            }
            headset = known
            ssh.openSharedConnection()
            state = .ready
        }
    }

    enum Plan: Equatable {
        case signIn(Headset), pair
        case giveUp(String)
    }

    /// What to do about the headset that's plugged in, going by the host key it answered with.
    nonisolated static func plan(for answer: HeadsetAddress.Answer, store: HeadsetStore) -> Plan {
        switch answer {
        case .hostKey(let key):
            return store.headset(hostKey: key).map(Plan.signIn) ?? .pair
        case .silent(let errors):
            if errors.lowercased().contains("no route to host") { return .giveUp(SSH.explain(errors)) }
            // SSH is off on a headset that has never been paired.
            return store.isEmpty ? .pair
                : .giveUp("The headset isn't answering. Check that it's awake and Developer Mode is on. If it's a new headset, choose Headset › Pair Headset.")
        }
    }

    private func needsPairing() {
        retryAt = Date().addingTimeInterval(10)
        state = .needsPairing
    }

    private func fail(_ message: String) {
        retryAt = Date().addingTimeInterval(5)
        state = .failed(message)
    }

    /// Updates the folder list, free space and battery.
    func refresh() async {
        guard state == .ready, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let result = await ssh.command(Self.readStatus, Self.statusPurpose)
        if result.status == 0 { _ = read(result.output) }
    }

    /// Expands `~` and checks that a typed folder exists and is writable. Returns its full path.
    func validate(folder: String) async -> String? {
        var path = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "~" || path.hasPrefix("~/") { path = home + path.dropFirst() }
        if !path.hasPrefix("/") { path = home + "/" + path }
        let result = await ssh.command("cd \(shellQuote(path)) && [ -w . ] && pwd", "Checks the folder you typed")
        let full = result.output.trimmingCharacters(in: .newlines)
        return result.status == 0 && !full.isEmpty ? full : nil
    }

    private func read(_ output: String) -> Bool {
        lastRead = Date()
        var found: [RemoteFolder] = []
        var newBattery: Battery?
        for line in output.split(separator: "\n") {
            if let reading = Battery(line: line) { newBattery = reading; continue }
            let parts = line.split(separator: "\t", maxSplits: 2).map(String.init)
            if parts.count == 2, parts[0] == "HOME" { home = parts[1] }
            if parts.count == 3, parts[0] == "DIR", !found.contains(where: { $0.path == parts[2] }) {
                found.append(RemoteFolder(path: parts[2], freeBytes: (Int64(parts[1]) ?? 0) * 1024))
            }
        }
        guard !found.isEmpty else { return false }
        if found != folders { folders = found }
        if newBattery != battery { battery = newBattery }
        return true
    }

    private static let statusPurpose = "Reads the headset's folders, free space and battery"

    /// Lists the home folder, the folders in it, and any SD card, with free space in KB. Then reads the
    /// headset's own battery, skipping ones marked "Device", which belong to accessories.
    private static let readStatus = #"""
        show() { [ -d "$1" ] && [ -w "$1" ] && printf 'DIR\t%s\t%s\n' "$(df -Pk "$1" | awk 'END{print $4}')" "$1"; }
        printf 'HOME\t%s\n' "$HOME"
        for d in "$HOME"/*/; do show "${d%/}"; done
        show "$HOME"
        findmnt -rno TARGET 2>/dev/null | while read -r t; do
          case "$t" in /run/media/*) show "$(printf '%b' "$t")";; esac
        done
        for p in /sys/class/power_supply/*; do
          [ "$(cat "$p/type" 2>/dev/null)" = Battery ] && [ "$(cat "$p/scope" 2>/dev/null)" != Device ] || continue
          printf 'BATTERY\t%s\t%s\n' "$(cat "$p/capacity" 2>/dev/null)" "$(cat "$p/current_now" 2>/dev/null || echo 0)"
          break
        done
        exit 0
        """#
}
