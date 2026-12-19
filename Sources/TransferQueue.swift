import Foundation

/// One dropped file or folder.
@MainActor
final class Transfer: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case queued, checking, sending, done, stopped, skipped
        /// Something with this name is already there. `canReplace` is false for a file landing on a folder.
        case conflict(canReplace: Bool)
        case failed(String)
        case deleting
        /// The copy on the Frame was deleted from here, or turned out to be gone by then.
        case deleted(alreadyGone: Bool)
    }

    let id = UUID()
    let source: URL
    let name: String
    let isFolder: Bool
    let destination: String
    /// Files dropped together share a number, and later drops have higher ones.
    let drop: Int
    @Published fileprivate(set) var phase = Phase.queued { didSet { onPhaseChange?() } }
    fileprivate var onPhaseChange: (() -> Void)?
    @Published fileprivate(set) var sent: Int64 = 0
    @Published fileprivate(set) var total: Int64 = 0
    @Published fileprivate(set) var bytesPerSecond = 0.0
    /// The name to use on the Frame, once we know it won't overwrite anything by surprise.
    fileprivate(set) var remoteName: String?
    /// The headset that name was checked on.
    fileprivate var headset: String?
    /// It went into a folder that was already on the Frame, which may hold other things.
    fileprivate(set) var wasMerged = false
    /// Why the copy on the Frame couldn't be deleted.
    @Published fileprivate(set) var deleteProblem: String?
    /// The user chose Replace for a single file, so send it even if the two copies look identical.
    fileprivate var alwaysSend = false
    /// An earlier attempt may have delivered part of this already.
    fileprivate var isRepeat = false
    /// How much of `total` the Frame already had, for a finished transfer.
    fileprivate(set) var alreadyThere: Int64 = 0
    private var samples: [(time: Date, bytes: Int64)] = []

    init(source: URL, destination: String, drop: Int) {
        self.drop = drop
        self.source = source.resolvingSymlinksInPath()
        self.name = source.lastPathComponent
        self.destination = destination
        self.isFolder = (try? self.source.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }

    var isActive: Bool { phase == .checking || phase == .sending }
    var isFinished: Bool {
        switch phase {
        case .done, .stopped, .skipped, .failed, .deleted: true
        default: false
        }
    }
    fileprivate var isClearable: Bool {
        switch phase {
        case .done, .stopped, .skipped, .deleted: true
        default: false
        }
    }
    var secondsLeft: Double? {
        bytesPerSecond > 0 && total > sent ? Double(total - sent) / bytesPerSecond : nil
    }

    fileprivate func record(bytes: Int64) {
        let now = Date()
        sent = total > 0 ? min(bytes, total) : bytes
        samples.append((now, bytes))
        samples.removeAll { now.timeIntervalSince($0.time) > 4 }
        if let first = samples.first, now.timeIntervalSince(first.time) >= 0.5 {
            bytesPerSecond = Double(bytes - first.bytes) / now.timeIntervalSince(first.time)
        }
    }

    fileprivate func resetProgress() {
        sent = 0
        bytesPerSecond = 0
        samples = []
    }
}

/// Reads `rsync --progress` output and keeps a running byte count.
struct ProgressParser {
    private var buffer = Data()
    private var finishedFiles: Int64 = 0
    private var currentFile: Int64 = 0
    var bytes: Int64 { finishedFiles + currentFile }

    mutating func feed(_ chunk: Data) {
        buffer.append(chunk)
        while let end = buffer.firstIndex(where: { $0 == 10 || $0 == 13 }) {
            read(buffer[buffer.startIndex..<end], complete: true)
            buffer = Data(buffer[buffer.index(after: end)...])
        }
        read(buffer, complete: false)
    }

    // Example: "       40992768  65%   38.90MB/s   00:00:00", plus " (xfer#1, to-check=1/5)" when a file ends.
    private mutating func read(_ line: Data, complete: Bool) {
        let text = String(decoding: line, as: UTF8.self)
        guard let match = text.firstMatch(of: #/^ +(\d+) +\d+% +[\d.]+[kKMGT]?B/s +[\d:]+/#),
              let count = Int64(match.1) else { return }
        if complete && text.contains("(xfer#") {
            finishedFiles += count
            currentFile = 0
        } else {
            currentFile = count
        }
    }
}

/// Sends transfers one at a time, since they all share one cable.
@MainActor
final class TransferQueue: ObservableObject {
    /// In the order they will be sent.
    @Published private(set) var items: [Transfer] = []
    @Published private(set) var latestDrop = 0
    /// For showing in a list: the latest drop on top, with the files in each drop still in order.
    var newestFirst: [Transfer] {
        Dictionary(grouping: items, by: \.drop).sorted { $0.key > $1.key }.flatMap(\.value)
    }
    /// True from the moment a dropped file is picked up until nothing is left to send.
    @Published private(set) var isSending = false
    var onIdle: (() -> Void)?
    /// True while the Frame is connected. Losing it puts the current item back in line.
    var online = false {
        didSet {
            guard online != oldValue else { return }
            if online { pump() } else { interrupted = true; isSending = false; process?.terminate() }
        }
    }
    /// Which headset is connected. Names are checked, and copies deleted, only on the one they belong to.
    var headset: String?
    var extraArguments: [String] = []
    /// Asked when a transfer fails, in case the cable came out before `online` caught up.
    var isUnplugged: () -> Bool = { FrameUSB.presence() == .absent }

    private let ssh: SSH
    private var current: Transfer?
    private var process: Process?
    private var interrupted = false
    private var activity: NSObjectProtocol?

    init(ssh: SSH) { self.ssh = ssh }

    var isBusy: Bool { current != nil || items.contains { $0.phase == .queued } }

    func add(_ urls: [URL], to destination: String) {
        let drop = latestDrop + 1
        let new = urls.filter(\.isFileURL).map { Transfer(source: $0, destination: destination, drop: drop) }
        guard !new.isEmpty else { return }
        for item in new { item.onPhaseChange = { [weak self] in self?.objectWillChange.send() } }
        items += new
        latestDrop = drop
        pump()
    }

    func replaceExisting(_ item: Transfer) {
        guard case .conflict(canReplace: true) = item.phase else { return }
        item.remoteName = item.name
        item.alwaysSend = !item.isFolder
        item.wasMerged = item.isFolder
        item.phase = .queued
        pump()
    }

    /// Leaves the copy on the Frame alone.
    func skip(_ item: Transfer) {
        guard case .conflict = item.phase else { return }
        item.phase = .skipped
    }

    func keepBoth(_ item: Transfer) {
        guard case .conflict = item.phase else { return }
        item.phase = .checking
        Task {
            let file = item.name as NSString
            let ext = item.isFolder ? "" : file.pathExtension
            let stem = ext.isEmpty ? item.name : file.deletingPathExtension
            let names = (2...99).map { ext.isEmpty ? "\(stem) \($0)" : "\(stem) \($0).\(ext)" }
            let script = "cd \(shellQuote(item.destination)) || exit 1; for n in \(names.map(shellQuote).joined(separator: " ")); "
                + "do [ -e \"./$n\" ] || [ -L \"./$n\" ] || { printf %s \"$n\"; exit 0; }; done; exit 1"
            let result = await ssh.command(script, "Finds a free name for \(item.name)")
            guard item.phase == .checking else { return }
            if result.status == 0 {
                item.remoteName = result.output
                item.phase = .queued
            } else {
                item.phase = .failed(SSH.explain(result.errors))
            }
            pump()
        }
    }

    func stop(_ item: Transfer) {
        item.phase = .stopped
        if item === current { process?.terminate() }
    }

    func retry(_ item: Transfer) {
        guard item.isFinished else { return }
        item.resetProgress()
        if item.phase != .skipped { item.isRepeat = true }
        item.phase = .queued
        pump()
    }

    /// Only for a copy this transfer made by itself, on the headset it went to.
    func canDelete(_ item: Transfer) -> Bool {
        guard online, item.phase == .done, !item.wasMerged, item.headset == headset, let name = item.remoteName else { return false }
        // Not while something else is on its way to the same place.
        guard !items.contains(where: { $0.isActive && $0.destination == item.destination && ($0.remoteName ?? $0.name) == name }) else { return false }
        return !["", ".", ".."].contains(name) && !name.contains("/")
    }

    /// Deletes the copy on the Frame for good. The original on the Mac isn't touched.
    func delete(_ item: Transfer) {
        guard canDelete(item), let name = item.remoteName else { return }
        item.deleteProblem = nil
        item.phase = .deleting
        Task {
            // Stops if a different kind of thing has taken the name since.
            let result = await ssh.command("""
                cd \(shellQuote(item.destination)) || exit 3
                t=\(shellQuote("./" + name))
                [ -e "$t" ] || [ -L "$t" ] || exit 4
                [ \(item.isFolder ? "-d" : "-f") "$t" ] && [ ! -L "$t" ] || exit 5
                rm \(item.isFolder ? "-rf" : "-f") "$t" && [ ! -e "$t" ]
                """, "Deletes \(name) from the headset")
            switch result.status {
            case 0, 4:
                // The same file may be listed more than once.
                for other in items where other !== item && other.phase == .done && other.headset == item.headset
                    && other.destination == item.destination && other.remoteName == name {
                    other.phase = .deleted(alreadyGone: false)
                }
                item.phase = .deleted(alreadyGone: result.status == 4)
                if !isBusy { onIdle?() }
            case 3: deletingFailed(item, "That folder isn't on the Frame right now.")
            case 5: deletingFailed(item, "Something else on the Frame has this name now.")
            case 255: deletingFailed(item, SSH.explain(result.errors))
            default: deletingFailed(item, result.errors.split(separator: "\n").last.map(String.init) ?? "Something went wrong.")
            }
        }
    }

    private func deletingFailed(_ item: Transfer, _ problem: String) {
        item.deleteProblem = problem
        item.phase = .done
    }

    func remove(_ item: Transfer) {
        if item.isActive { stop(item) }
        items.removeAll { $0 === item }
    }

    var canClear: Bool { items.contains(where: \.isClearable) }
    func clearFinished() { items.removeAll(where: \.isClearable) }

    func stopAll() { process?.terminate() }

    private func pump() {
        guard online, current == nil else { return }
        guard let next = items.first(where: { $0.phase == .queued }) else {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            isSending = false
            onIdle?()
            return
        }
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Sending files to the Steam Frame")
        }
        current = next
        isSending = true
        interrupted = false
        next.phase = .checking
        Task {
            await send(next)
            current = nil
            process = nil
            pump()
        }
    }

    private func send(_ item: Transfer) async {
        item.resetProgress()
        let source = item.source
        guard FileManager.default.fileExists(atPath: source.path) else {
            item.phase = .failed("This item is no longer on your Mac.")
            return
        }
        item.total = await Task.detached { Self.size(of: source) }.value
        guard item.phase == .checking else { return }

        if item.headset != headset {
            // A different headset was plugged in, so nothing decided for the last one counts.
            item.headset = headset
            item.remoteName = nil
            item.alwaysSend = false
            item.wasMerged = false
            item.isRepeat = false
        }
        if item.remoteName == nil {
            let target = shellQuote(item.destination + "/" + item.name)
            let result = await ssh.command("""
                cd \(shellQuote(item.destination)) || exit 3
                df -Pk . | awk 'END{print $4}'
                if [ -d \(target) ]; then echo folder; elif [ -e \(target) ] || [ -L \(target) ]; then echo file; else echo none; fi
                """, "Checks for room, and for a copy of \(item.name) already there")
            guard item.phase == .checking else { return }
            let lines = result.output.split(separator: "\n")
            guard result.status == 0, lines.count == 2 else {
                item.phase = interrupted ? .queued
                    : .failed(result.status == 3 ? "That folder isn't on the Frame anymore." : SSH.explain(result.errors))
                return
            }
            guard lines[1] == "none" else {
                item.phase = .conflict(canReplace: item.isFolder || lines[1] == "file")
                return
            }
            if let free = Int64(lines[0]), item.total > free * 1024 {
                item.phase = .failed("Not enough room. This needs \(item.total.formatted(.byteCount(style: .file))) and the Frame has \((free * 1024).formatted(.byteCount(style: .file))) free.")
                return
            }
            item.remoteName = item.name
        }
        guard !interrupted else { item.phase = .queued; return }

        // A trailing slash on both sides copies the folder's contents into a folder of that name.
        let slash = item.isFolder ? "/" : ""
        let target = item.destination + "/" + (item.remoteName ?? item.name) + slash
        let rsync = Process()
        rsync.executableURL = URL(fileURLWithPath: "/usr/bin/rsync")
        rsync.arguments = ["-rlptW", "--progress", "--exclude", ".DS_Store"]
            + (item.alwaysSend ? ["--ignore-times"] : []) + extraArguments
            + ["-e", "\(ssh.executable) -F \(ssh.configPath)", source.path + slash, "\(SSH.host):\(shellQuote(target))"]
        process = rsync
        item.phase = .sending
        item.record(bytes: 0)  // starts the clock for the speed readout

        let parser = LockedParser()
        let result = await run(rsync, "Sends \(item.name)") { chunk in
            let bytes = parser.feed(chunk)
            Task { @MainActor in if item.phase == .sending { item.record(bytes: bytes) } }
        }
        guard item.phase == .sending else { return }  // stopped by the user
        if result.status == 0 {
            // rsync leaves out files whose size and date already match, which is what Merge should do.
            item.alreadyThere = item.isRepeat ? 0 : max(0, item.total - parser.bytes)
            item.sent = item.total
            item.phase = .done
        } else if interrupted || isUnplugged() {
            // Unplugged part-way. rsync skips whatever already arrived when it starts again.
            item.phase = .queued
            item.isRepeat = true
            item.resetProgress()
        } else {
            item.phase = .failed(SSH.explain(result.errors))
        }
    }

    nonisolated static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        func size(_ file: URL) -> Int64 {
            let values = try? file.resourceValues(forKeys: keys)
            return values?.isRegularFile == true ? Int64(values?.fileSize ?? 0) : 0
        }
        var total = size(url)
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL {
            if file.lastPathComponent != ".DS_Store" { total += size(file) }
        }
        return total
    }
}

private final class LockedParser: @unchecked Sendable {
    private let lock = NSLock()
    private var parser = ProgressParser()
    var bytes: Int64 { lock.withLock { parser.bytes } }
    func feed(_ chunk: Data) -> Int64 { lock.withLock { parser.feed(chunk); return parser.bytes } }
}
