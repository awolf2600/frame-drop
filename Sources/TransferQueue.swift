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
    /// Part of this, from a try that didn't finish, is waiting on the Frame to be picked up.
    fileprivate var foundPartial = false
    /// How much of a single file arrived on an earlier try. rsync skips that part almost at once,
    /// so it doesn't count toward the speed.
    @Published fileprivate(set) var resumeFrom: Int64 = 0
    /// rsync was started for this and hasn't finished, so part of it may be waiting on the Frame.
    fileprivate var mayHavePartial = false
    /// The Frame went away while this was being sent. It carries on once the Frame is back.
    @Published fileprivate(set) var wasCutOff = false
    /// Found on the Frame when it connected: part of a send that didn't finish before usb2frame was last closed.
    @Published fileprivate(set) var unfinished: Unfinished?
    struct Unfinished: Equatable {
        /// How much of it is on the Frame.
        var onFrame: Int64
        /// False for a part usb2frame has no record of, so it doesn't know where the original is.
        var knowsOriginal: Bool
    }
    /// rsync went quiet for so long that it was stopped, and how many times that has happened.
    fileprivate var didStall = false
    fileprivate var stalls = 0
    private var samples: [(time: Date, bytes: Int64)] = []

    init(source: URL, destination: String, drop: Int, isFolder: Bool? = nil) {
        self.drop = drop
        self.source = source.resolvingSymlinksInPath()
        self.name = source.lastPathComponent
        self.destination = destination
        self.isFolder = isFolder ?? (try? self.source.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
    }

    var isActive: Bool { phase == .checking || phase == .sending }
    /// Cut off part-way and waiting for the Frame to come back.
    var isPaused: Bool { phase == .queued && wasCutOff }
    /// An unfinished send from before can carry on only if its original is still where it was.
    var canResume: Bool { unfinished?.knowsOriginal == true && !originalIsMissing }
    /// The original was moved or deleted after this was found. Checked when usb2frame comes to the front, and on Resume.
    @Published fileprivate(set) var originalIsMissing = false
    var isFinished: Bool {
        switch phase {
        case .done, .stopped, .skipped, .failed, .deleted: true
        default: false
        }
    }
    fileprivate var isClearable: Bool {
        guard unfinished == nil else { return false }  // waits for Resume or Delete from Frame
        return switch phase {
        case .done, .stopped, .skipped, .deleted: true
        default: false
        }
    }
    /// Going over what arrived on an earlier try, before sending the rest.
    var isPickingUp: Bool { phase == .sending && resumeFrom > 0 && sent <= resumeFrom }
    var secondsLeft: Double? {
        bytesPerSecond > 0 && total > sent ? Double(total - sent) / bytesPerSecond : nil
    }

    fileprivate func record(bytes: Int64) {
        let now = Date()
        sent = total > 0 ? min(bytes, total) : bytes
        // Measured from the first progress past the part that arrived before. Counting from where rsync
        // started would add that part to the speed and make the time left far too short at first.
        guard bytes > resumeFrom else {
            samples = []
            bytesPerSecond = 0
            return
        }
        samples.append((now, bytes))
        samples.removeAll { now.timeIntervalSince($0.time) > 4 }
        // rsync reports about once a second, so this waits for two reports rather than guessing from one.
        if let first = samples.first, now.timeIntervalSince(first.time) >= 0.9 {
            bytesPerSecond = Double(bytes - first.bytes) / now.timeIntervalSince(first.time)
        }
    }

    fileprivate func resetProgress() {
        sent = 0
        resumeFrom = 0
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

/// What's needed to find and pick up a send after usb2frame is reopened. Kept while part of it may be on the Frame.
struct UnfinishedSend: Codable, Equatable {
    var source: String
    var destination: String
    /// Its name on the Frame.
    var name: String
    var isFolder: Bool
    var headset: String
    var total: Int64
    var alwaysSend: Bool
    var wasMerged: Bool
}

/// A partial copy to delete from the Frame between sends.
private struct Cleanup {
    var destination: String
    var name: String
    var isFolder: Bool
    var headset: String?
    /// Delete the whole folder, not just its partial folders. Only for a folder this send made.
    var wholeFolder = false
}

/// Sends transfers one at a time, since they all share one cable.
@MainActor
final class TransferQueue: ObservableObject {
    /// rsync keeps a file that didn't finish in this hidden folder, next to where it was going,
    /// so the next try picks up where it stopped. rsync removes it once the file is complete.
    /// Named before the rename, and kept so parts left by earlier versions can still be picked up.
    nonisolated static let partialFolder = ".frame-drop-partial"
    /// On unless it's turned off in Settings.
    nonisolated static let resumeKey = "ResumeInterruptedFiles"
    /// Run on the Frame first. When the cable comes out, rsync on the Frame doesn't learn that its Mac is gone,
    /// and holds on to what it received until it's stopped. Stopping it puts that in the partial folder.
    /// One stuck writing to the dead connection can ignore being asked, so it's made to stop after 3 seconds.
    /// Only run when nothing is being sent. The ^ keeps the script, which starts with sh, from matching itself.
    nonisolated static let stopLeftoverCopies = """
        p='^rsync --server.*[.]frame-drop-partial'
        if pkill -f "$p" 2>/dev/null; then
          for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do pgrep -f "$p" >/dev/null || break; sleep 0.2; done
          if pkill -KILL -f "$p" 2>/dev/null; then sleep 0.5; fi
        fi
        """
    /// Prints how much of a file is waiting in the partial folder, or 1 if any part of a folder is.
    nonisolated static func partialCheck(_ name: String, isFolder: Bool) -> String {
        let partial = shellQuote("./\(partialFolder)/\(name)"), folder = shellQuote("./" + name)
        return isFolder
            ? "if [ -d \(folder) ] && [ -n \"$(find \(folder) -type d -name \(partialFolder) -print 2>/dev/null | head -n 1)\" ]; then echo 1; else echo 0; fi"
            : "if [ -f \(partial) ]; then wc -c < \(partial) | tr -d ' '; else echo 0; fi"
    }

    /// In the order they will be sent.
    @Published private(set) var items: [Transfer] = []
    @Published private(set) var latestDrop = 0
    /// For showing in a list: the latest drop on top, with the files in each drop still in order.
    var newestFirst: [Transfer] {
        Dictionary(grouping: items, by: \.drop).sorted { $0.key > $1.key }.flatMap(\.value)
    }
    /// True from the moment a dropped file is picked up until nothing is left to send.
    @Published private(set) var isSending = false
    /// Something was cut off part-way and is waiting for the Frame to come back.
    @Published private(set) var isPaused = false
    var onIdle: (() -> Void)?
    /// True while the Frame is connected. Losing it puts the current item back in line.
    var online = false {
        didSet {
            guard online != oldValue else { return }
            guard !online else {
                lookForUnfinished()
                return pump()  // waits for the look to finish
            }
            interrupted = true
            isSending = false
            // Shown at once. rsync can take a while to notice the connection is gone.
            if let current, current.isActive { cutOff(current) }
            stopProcess()
        }
    }
    /// Which headset is connected. Names are checked, and copies deleted, only on the one they belong to.
    var headset: String?
    var extraArguments: [String] = []
    /// Whether to keep the part of a file that arrived, so the next try sends only the rest.
    var resumesFiles: () -> Bool = { true }
    /// Where unfinished sends are remembered between launches. Nil keeps nothing.
    var unfinishedFile: URL? {
        didSet {
            stored = unfinishedFile.flatMap { try? Data(contentsOf: $0) }
                .flatMap { try? JSONDecoder().decode([UnfinishedSend].self, from: $0) } ?? []
        }
    }
    /// Where on the Frame to look for partial copies usb2frame has no record of, usually its home folder.
    var searchRoot: String?
    /// Asked when a transfer fails, in case the cable came out before `online` caught up.
    var isUnplugged: () -> Bool = { FrameUSB.presence() == .absent }

    private let ssh: SSH
    private var current: Transfer?
    private var process: Process?
    private var interrupted = false
    private var activity: NSObjectProtocol?
    /// Partial copies of things taken off the list, to delete from the Frame between sends.
    private var cleanups: [Cleanup] = []
    private var cleaning: Cleanup?
    /// Deleted in this launch, so a look for unfinished sends that overlapped doesn't bring them back.
    private var cleaned: [Cleanup] = []
    private var isCleaning: Bool { cleaning != nil }
    /// Unfinished sends saved by an earlier launch that aren't back on the list yet.
    private var stored: [UnfinishedSend] = []
    private var isLooking = false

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
        item.wasCutOff = false
        if item === current { stopProcess() }
        refreshPaused()
    }

    func retry(_ item: Transfer) {
        guard item.isFinished else { return }
        item.resetProgress()
        item.stalls = 0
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
        forget([item])
        refreshPaused()
    }

    var canClear: Bool { items.contains(where: \.isClearable) }
    func clearFinished() {
        let cleared = items.filter(\.isClearable)
        items.removeAll(where: \.isClearable)
        forget(cleared)
    }

    /// Nothing will pick up these partial copies now, so they'd only take up room.
    private func forget(_ removed: [Transfer]) {
        for item in removed where item.mayHavePartial {
            guard let name = item.remoteName, !["", ".", ".."].contains(name), !name.contains("/") else { continue }
            cleanups.append(Cleanup(destination: item.destination, name: name, isFolder: item.isFolder, headset: item.headset))
            item.mayHavePartial = false
        }
        saveUnfinished()
        pump()
    }

    /// Picks up an unfinished send from before where it left off.
    /// False if its original isn't where it was anymore, and the row then offers Find Original instead.
    @discardableResult
    func resume(_ item: Transfer) -> Bool {
        guard item.phase == .stopped, item.unfinished != nil else { return false }
        checkOriginals([item])
        guard item.canResume else { return false }
        item.unfinished = nil
        retry(item)
        return true
    }

    /// Notices unfinished sends whose original was moved or deleted, or put back.
    func checkOriginals(_ only: [Transfer]? = nil) {
        for item in only ?? items where item.unfinished?.knowsOriginal == true {
            let missing = !FileManager.default.fileExists(atPath: item.source.path)
            if item.originalIsMissing != missing { item.originalIsMissing = missing }
        }
    }

    /// Points an unfinished send from before at its original on this Mac, and picks it up from there.
    /// Only takes something with the same name, so a wrong pick can't end up under the name on the Frame.
    @discardableResult
    func locate(_ item: Transfer, at url: URL) -> Bool {
        guard let unfinished = item.unfinished, item.phase == .stopped, let index = items.firstIndex(where: { $0 === item }),
              [item.name, item.remoteName].contains(url.lastPathComponent) else { return false }
        let found = Transfer(source: url, destination: item.destination, drop: item.drop)
        guard found.isFolder == item.isFolder else { return false }
        found.remoteName = item.remoteName
        found.alwaysSend = item.alwaysSend
        found.wasMerged = item.wasMerged
        found.headset = item.headset
        found.total = item.total
        found.isRepeat = true
        found.mayHavePartial = true
        found.unfinished = Transfer.Unfinished(onFrame: unfinished.onFrame, knowsOriginal: true)
        found.phase = .stopped
        found.onPhaseChange = { [weak self] in self?.objectWillChange.send() }
        items[index] = found
        resume(found)
        return true
    }

    /// Deletes what an unfinished send from before left on the Frame, and takes it off the list.
    /// A folder the send made goes completely, finished files and all; in a folder it merged into,
    /// only the unfinished parts go.
    func discard(_ item: Transfer) {
        guard item.unfinished != nil, item.phase == .stopped else { return }
        items.removeAll { $0 === item }
        if let name = item.remoteName, !["", ".", ".."].contains(name), !name.contains("/") {
            cleanups.append(Cleanup(destination: item.destination, name: name, isFolder: item.isFolder,
                                    headset: item.headset, wholeFolder: item.isFolder && !item.wasMerged))
        }
        item.mayHavePartial = false
        saveUnfinished()
        refreshPaused()
        pump()
    }

    /// Writes down the sends that may have part of themselves on the Frame, along with ones saved
    /// earlier that haven't been looked for yet, so they can be found again after usb2frame is reopened.
    private func saveUnfinished() {
        guard let unfinishedFile else { return }
        let listed = items.compactMap { item -> UnfinishedSend? in
            guard item.mayHavePartial, item.unfinished?.knowsOriginal != false,
                  let name = item.remoteName, let headset = item.headset else { return nil }
            return UnfinishedSend(source: item.source.path, destination: item.destination, name: name, isFolder: item.isFolder,
                                  headset: headset, total: item.total, alwaysSend: item.alwaysSend, wasMerged: item.wasMerged)
        }
        do {
            try FileManager.default.createDirectory(at: unfinishedFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(stored + listed).write(to: unfinishedFile, options: .atomic)
        } catch {
            appLog.error("Couldn't save unfinished sends: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Once the Frame is connected, brings back sends that didn't finish before usb2frame was last closed,
    /// and any other partial copy left on the Frame, so they can be resumed or deleted.
    private func lookForUnfinished() {
        guard online, let headset, !isLooking else { return }
        let records = stored.filter { $0.headset == headset }
        guard !records.isEmpty || searchRoot != nil else { return }
        isLooking = true
        let folder = Self.partialFolder
        // If usb2frame was quit part-way and opened again straight away, rsync on the Frame may still be holding
        // what it received. Stopping it puts that in the partial folder. Nothing is sent until the look is done.
        var script = current == nil ? Self.stopLeftoverCopies + "\n" : ""
        for (index, record) in records.enumerated() {
            if record.isFolder {
                // A folder this send made is unfinished while it's there, even if it was cut off between files.
                // One it merged into can only be told apart by a partial folder, and its size isn't this send's.
                let path = shellQuote(record.destination + "/" + record.name)
                script += record.wasMerged
                    ? "[ -d \(path) ] && [ ! -L \(path) ] && [ -n \"$(find \(path) -type d -name \(folder) -print 2>/dev/null | head -n 1)\" ] && printf 'R\\t\(index)\\t0\\n'\n"
                    : "[ -d \(path) ] && [ ! -L \(path) ] && printf 'R\\t\(index)\\t%s\\n' \"$(( $(du -sk \(path) | cut -f1) * 1024 ))\"\n"
            } else {
                let path = shellQuote(record.destination + "/" + folder + "/" + record.name)
                script += "[ -f \(path) ] && printf 'R\\t\(index)\\t%s\\n' \"$(wc -c < \(path) | tr -d ' ')\"\n"
            }
        }
        if let root = searchRoot {
            // Hidden folders like .local and .steam are left out, apart from a partial folder right in the root.
            // Anything changed in the last minute may still be arriving from somewhere, so it's left alone.
            let quoted = shellQuote(root)
            // At most 10 seconds, so it can't hold up sending. The Frame has timeout. Without it, the find just runs.
            script += "t=; command -v timeout >/dev/null && t='timeout 10'\n"
            script += "$t find \(quoted) -maxdepth 5 \\( -type d -path \(shellQuote(root + "/.*")) ! -path \(shellQuote(root + "/" + folder)) -prune \\) "
                + "-o \\( -type f -path '*/\(folder)/*' -mmin +1 -exec sh -c 'for f; do printf \"S\\t%s\\t%s\\n\" \"$(wc -c < \"$f\" | tr -d \" \")\" \"$f\"; done' sh {} + \\) 2>/dev/null\n"
        }
        script += "exit 0"
        Task {
            defer {
                isLooking = false
                pump()
            }
            let result = await ssh.command(script, "Looks for sends that didn't finish before usb2frame was last closed")
            guard result.status == 0, online, self.headset == headset else { return }
            var found: [Int: Int64] = [:], loose: [(path: String, bytes: Int64)] = []
            for line in result.output.split(separator: "\n") {
                let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 3 else { continue }
                if parts[0] == "R", let index = Int(parts[1]), let bytes = Int64(parts[2]) { found[index] = bytes }
                if parts[0] == "S", let bytes = Int64(parts[1]) { loose.append((parts[2], bytes)) }
            }
            bringBack(records, found: found, loose: loose, headset: headset)
        }
    }

    private func bringBack(_ records: [UnfinishedSend], found: [Int: Int64], loose: [(path: String, bytes: Int64)], headset: String) {
        // Whatever is listed, or about to be deleted, isn't brought back.
        func covers(destination: String, name: String, isFolder: Bool, path: String) -> Bool {
            isFolder ? path.hasPrefix(destination + "/" + name + "/")
                : path == destination + "/" + Self.partialFolder + "/" + name
        }
        func isHandled(_ path: String) -> Bool {
            items.contains { covers(destination: $0.destination, name: $0.remoteName ?? $0.name, isFolder: $0.isFolder, path: path) }
                || (cleanups + cleaned + [cleaning].compactMap { $0 }).contains { covers(destination: $0.destination, name: $0.name, isFolder: $0.isFolder, path: path) }
        }
        let drop = latestDrop + 1
        var back: [Transfer] = []
        for (index, record) in records.enumerated() {
            let path = record.isFolder ? record.destination + "/" + record.name + "/"
                : record.destination + "/" + Self.partialFolder + "/" + record.name
            guard let bytes = found[index], !isHandled(path) else { continue }
            let item = Transfer(source: URL(fileURLWithPath: record.source), destination: record.destination, drop: drop, isFolder: record.isFolder)
            item.remoteName = record.name
            item.alwaysSend = record.alwaysSend
            item.wasMerged = record.wasMerged
            item.total = record.total
            item.unfinished = Transfer.Unfinished(onFrame: bytes, knowsOriginal: true)
            back.append(item)
        }
        for part in loose where !isHandled(part.path) && !back.contains(where: {
            covers(destination: $0.destination, name: $0.remoteName ?? $0.name, isFolder: $0.isFolder, path: part.path)
        }) {
            let pieces = part.path.split(separator: "/", omittingEmptySubsequences: false)
            guard pieces.count > 2, pieces[pieces.count - 2] == Self.partialFolder else { continue }
            let name = String(pieces[pieces.count - 1])
            // Nothing on this Mac to send it from, so a path that can't exist stands in.
            let item = Transfer(source: URL(fileURLWithPath: "/dev/null").appendingPathComponent(name),
                                destination: pieces.dropLast(2).joined(separator: "/"), drop: drop, isFolder: false)
            item.remoteName = name
            item.total = part.bytes
            item.unfinished = Transfer.Unfinished(onFrame: part.bytes, knowsOriginal: false)
            back.append(item)
        }
        // Records for this headset are now either back on the list or no longer on the Frame.
        stored.removeAll { $0.headset == headset && records.contains($0) }
        for item in back {
            item.headset = headset
            item.isRepeat = true
            item.mayHavePartial = true
            item.phase = .stopped
            item.onPhaseChange = { [weak self] in self?.objectWillChange.send() }
        }
        checkOriginals(back)
        if !back.isEmpty {
            appLog.notice("Found \(back.count) unfinished \(back.count == 1 ? "send" : "sends") on the Frame")
            items += back
            latestDrop = drop
        }
        saveUnfinished()
    }

    private func clean(_ cleanup: Cleanup) async {
        let partial = shellQuote("./\(Self.partialFolder)/\(cleanup.name)"), folder = shellQuote("./" + cleanup.name)
        let delete = cleanup.wholeFolder
            ? "[ -d \(folder) ] && [ ! -L \(folder) ] && rm -rf \(folder)"
            : cleanup.isFolder
                ? "[ -d \(folder) ] && find \(folder) -type d -name \(Self.partialFolder) -prune -exec rm -rf {} +"
                : "rm -f \(partial); rmdir ./\(Self.partialFolder) 2>/dev/null"
        _ = await ssh.command("""
            cd \(shellQuote(cleanup.destination)) 2>/dev/null || exit 0
            \(Self.stopLeftoverCopies)
            \(delete)
            exit 0
            """, cleanup.wholeFolder ? "Deletes the unfinished folder \(cleanup.name)" : "Deletes the part of \(cleanup.name) that was sent before it was stopped")
    }

    func stopAll() { stopProcess() }

    /// Stops rsync and the ssh it started. ssh first, since rsync waits on it and ssh can hang on a dead connection.
    private func stopProcess() {
        guard let process, process.isRunning else { return }
        let children = Process()
        children.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        children.arguments = ["-TERM", "-P", String(process.processIdentifier)]
        try? children.run()
        process.terminate()
    }

    /// Back in line, to pick up where it stopped once the Frame is back.
    private func cutOff(_ item: Transfer) {
        item.phase = .queued
        item.isRepeat = true
        item.wasCutOff = true
        item.resetProgress()
        refreshPaused()
    }

    private func refreshPaused() {
        let paused = items.contains(where: \.isPaused)
        if paused != isPaused { isPaused = paused }
    }

    private func pump() {
        guard online, current == nil, !isCleaning, !isLooking else { return }
        if let index = cleanups.firstIndex(where: { $0.headset == headset }) {
            let cleanup = cleanups.remove(at: index)
            cleaning = cleanup
            Task {
                await clean(cleanup)
                cleaned.append(cleanup)
                cleaning = nil
                pump()
            }
            return
        }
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
        next.wasCutOff = false
        refreshPaused()
        Task {
            await send(next)
            current = nil
            process = nil
            pump()
        }
    }

    private func send(_ item: Transfer) async {
        item.resetProgress()
        item.foundPartial = false
        let resumes = resumesFiles()
        let source = item.source
        guard FileManager.default.fileExists(atPath: source.path) else {
            item.phase = .failed("The original isn't where it was.")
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
            item.mayHavePartial = false
        }
        var partial: Int64 = 0
        if item.remoteName == nil {
            let target = shellQuote(item.destination + "/" + item.name)
            let result = await ssh.command("""
                cd \(shellQuote(item.destination)) || exit 3
                \(Self.stopLeftoverCopies)
                df -Pk . | awk 'END{print $4}'
                if [ -d \(target) ]; then echo folder; elif [ -e \(target) ] || [ -L \(target) ]; then echo file; else echo none; fi
                \(Self.partialCheck(item.name, isFolder: item.isFolder))
                """, "Checks for room, for a copy of \(item.name) already there, and for part of one from an earlier try")
            guard item.phase == .checking else { return }
            let lines = result.output.split(separator: "\n")
            guard result.status == 0, lines.count == 3 else {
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
            partial = Int64(lines[2]) ?? 0
        } else if let name = item.remoteName {
            // Sent before, or the user chose what to do about a name that's taken.
            let result = await ssh.command("""
                cd \(shellQuote(item.destination)) || exit 3
                \(Self.stopLeftoverCopies)
                \(Self.partialCheck(name, isFolder: item.isFolder))
                """, "Looks for part of \(name) from an earlier try")
            guard item.phase == .checking else { return }
            guard result.status == 0 else {
                item.phase = interrupted ? .queued
                    : .failed(result.status == 3 ? "That folder isn't on the Frame anymore." : SSH.explain(result.errors))
                return
            }
            partial = Int64(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        }
        guard !interrupted else { item.phase = .queued; return }
        if !resumes && partial > 0, let name = item.remoteName {
            // Left from when picking up was on. Nothing will use it now, so it goes once this send is done.
            cleanups.append(Cleanup(destination: item.destination, name: name, isFolder: item.isFolder, headset: item.headset))
            partial = 0
        }
        item.foundPartial = partial > 0
        item.resumeFrom = item.isFolder ? 0 : partial
        let name = item.remoteName ?? item.name
        // A single file picks up by adding the rest to the part that arrived, which is light work for the Frame.
        // In a folder, rsync finds the part in the partial folder itself and rebuilds the file from it.
        let appends = item.foundPartial && !item.isFolder
        let partialPath = "\(Self.partialFolder)/\(name)"

        // A trailing slash on both sides copies the folder's contents into a folder of that name.
        let slash = item.isFolder ? "/" : ""
        let target = item.destination + "/" + (appends ? partialPath : name) + slash
        let rsync = Process()
        rsync.executableURL = URL(fileURLWithPath: "/usr/bin/rsync")
        // -W sends whole files, which is quickest over a cable. Without it, rsync reuses what's in the partial folder.
        // --partial keeps what's added if this is cut off too. Without it, macOS's rsync deletes the file.
        let options = appends ? ["-rlpt", "--progress", "--append", "--partial"]
            : [item.foundPartial ? "-rlpt" : "-rlptW", "--progress"] + (resumes ? ["--partial-dir=\(Self.partialFolder)"] : [])
        rsync.arguments = options + ["--exclude", ".DS_Store"]
            + (item.alwaysSend && !appends ? ["--ignore-times"] : []) + extraArguments
            + ["-e", "\(ssh.executable) -F \(ssh.configPath)", source.path + slash, "\(SSH.host):\(shellQuote(target))"]
        process = rsync
        item.phase = .sending
        item.mayHavePartial = resumes
        item.didStall = false
        saveUnfinished()
        item.record(bytes: 0)  // starts the clock for the speed readout
        if appends { appLog.notice("Picking up a file \(partial) bytes in") }

        let parser = LockedParser()
        let watch = watchForStall(item, parser)
        let result = await run(rsync, "Sends \(item.name)") { chunk in
            let bytes = parser.feed(chunk)
            Task { @MainActor in if item.phase == .sending { item.record(bytes: bytes) } }
        }
        watch.cancel()
        guard item.phase == .sending else { return }  // stopped by the user, or cut off
        if result.status == 0, appends {
            let moved = await ssh.command("""
                cd \(shellQuote(item.destination)) || exit 3
                mv -f \(shellQuote("./" + partialPath)) \(shellQuote("./" + name)) || exit 4
                rmdir ./\(Self.partialFolder) 2>/dev/null
                exit 0
                """, "Puts the finished \(name) in place")
            guard item.phase == .sending else { return }
            guard moved.status == 0 else {
                if interrupted || isUnplugged() { return cutOff(item) }
                appLog.error("Couldn't move a picked-up file into place: \(moved.status)")
                item.phase = .failed(moved.status == 3 ? "That folder isn't on the Frame anymore." : SSH.explain(moved.errors))
                return
            }
        }
        if result.status == 0 {
            item.mayHavePartial = false
            item.stalls = 0
            saveUnfinished()
            // rsync leaves out files whose size and date already match, which is what Merge should do.
            item.alreadyThere = item.isRepeat ? 0 : max(0, item.total - parser.bytes)
            item.sent = item.total
            item.phase = .done
        } else if interrupted || isUnplugged() {
            // Unplugged part-way. Next time rsync skips the files that arrived and picks up the one that didn't finish.
            cutOff(item)
        } else if item.didStall {
            item.stalls += 1
            appLog.error("Sending stalled (\(item.stalls) times)")
            if item.stalls == 1 {
                // Once more from where it got to, in case something on the Frame was stuck.
                item.phase = .queued
                item.isRepeat = true
                item.resetProgress()
            } else {
                item.phase = .failed("The Frame stopped taking data. Try again, and if it keeps happening, restart the headset.")
            }
        } else {
            appLog.error("Sending failed (\(result.status)): \(result.errors, privacy: .private)")
            item.phase = .failed(SSH.explain(result.errors))
        }
    }

    /// Stops rsync if nothing has arrived for a while, short of the end. rsync prints progress every second or so
    /// while data moves, but rebuilding a big file in a folder from its partial copy can take a while on the Frame.
    private func watchForStall(_ item: Transfer, _ parser: LockedParser) -> Task<Void, Never> {
        let limit: TimeInterval = item.isFolder && item.foundPartial ? max(90, stallLimit) : stallLimit
        return Task { [weak self] in
            var last = (bytes: Int64(-1), time: Date())
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, item.phase == .sending else { return }
                let bytes = parser.bytes
                if bytes != last.bytes || bytes >= item.total {
                    last = (bytes, Date())
                } else if Date().timeIntervalSince(last.time) >= limit {
                    appLog.error("Nothing arrived for \(Int(limit)) s, at \(bytes) of \(item.total) bytes")
                    item.didStall = true
                    stopProcess()
                    return
                }
            }
        }
    }
    /// How long rsync can go without progress before it's stopped and tried again.
    var stallLimit: TimeInterval = 30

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
