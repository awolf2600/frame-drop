// Runs the real transfer code against folders on this Mac, with Tests/fake-ssh in place of ssh.
// Usage: scripts/test.sh, or scripts/test.sh --live to use a plugged-in Steam Frame
import Foundation

let root = URL(fileURLWithPath: NSTemporaryDirectory() + "framedrop-tests-\(getpid())")
let source = root.appendingPathComponent("mac side"), remote = root.appendingPathComponent("frame's side")
let files = FileManager.default
var failures = 0

func expect(_ ok: Bool, _ what: String) {
    print(ok ? "  ok    " : "  FAIL  ", what)
    if !ok { failures += 1 }
}
func make(_ path: String, bytes: Int) -> URL {
    let url = source.appendingPathComponent(path)
    try! files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var data = Data(count: bytes)
    if bytes > 0 { data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, bytes) } }
    try! data.write(to: url)
    return url
}
func there(_ path: String) -> URL { remote.appendingPathComponent(path) }
func same(_ a: URL, _ b: URL) -> Bool { (try? Data(contentsOf: a)) == (try? Data(contentsOf: b)) && files.fileExists(atPath: b.path) }

@MainActor func wait(_ seconds: Double = 20, until done: () -> Bool) async {
    let end = Date().addingTimeInterval(seconds)
    while !done() && Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
}
@MainActor func makeQueue(limit: Int? = nil) -> TransferQueue {
    let queue = TransferQueue(ssh: SSH(executable: CommandLine.arguments[1]))
    queue.isUnplugged = { false }
    if let limit { queue.extraArguments = ["--bwlimit=\(limit)"] }
    queue.online = true
    return queue
}

@MainActor func tests() async {
    try! files.createDirectory(at: remote, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }

    print("Folder with awkward names")
    let odd = make("My $(touch hacked) Folder/it's a \"test\".bin", bytes: 300_000)
    let deep = make("My $(touch hacked) Folder/sub dir/ünï `x` & ;.txt", bytes: 10)
    _ = make("My $(touch hacked) Folder/.DS_Store", bytes: 50)
    let folder = odd.deletingLastPathComponent()
    var queue = makeQueue()
    queue.add([folder], to: remote.path)
    await wait { queue.items[0].isFinished }
    expect(queue.items[0].phase == .done, "finishes: \(queue.items[0].phase)")
    expect(same(odd, there("My $(touch hacked) Folder/it's a \"test\".bin")), "file arrives intact")
    expect(same(deep, there("My $(touch hacked) Folder/sub dir/ünï `x` & ;.txt")), "nested file arrives intact")
    expect(!files.fileExists(atPath: there("My $(touch hacked) Folder/.DS_Store").path), ".DS_Store is left out")
    expect(queue.items[0].total == 300_010, "size is right: \(queue.items[0].total)")

    print("Name already taken")
    let first = make("save.tar.gz", bytes: 1000)
    try! Data("old".utf8).write(to: there("save.tar.gz"))
    queue.add([first, folder], to: remote.path)
    await wait { queue.items[2].phase == .conflict(canReplace: true) }
    expect(queue.items[1].phase == .conflict(canReplace: true), "file asks first")
    expect(queue.items[2].phase == .conflict(canReplace: true), "folder asks first")
    expect((try? String(contentsOf: there("save.tar.gz"), encoding: .utf8)) == "old", "existing file untouched")
    queue.keepBoth(queue.items[1])
    queue.replaceExisting(queue.items[2])
    await wait { queue.items[1].isFinished && queue.items[2].isFinished }
    expect(same(first, there("save.tar 2.gz")), "keep both uses a new name")
    expect((try? String(contentsOf: there("save.tar.gz"), encoding: .utf8)) == "old", "keep both leaves the old file")
    expect(queue.items[2].phase == .done, "merge finishes")
    expect(queue.items[2].alreadyThere == 300_010, "merge reports unchanged files as already there: \(queue.items[2].alreadyThere)")
    queue.add([first], to: remote.path)
    await wait { queue.items[3].phase == .conflict(canReplace: true) }
    queue.replaceExisting(queue.items[3])
    await wait { queue.items[3].isFinished }
    expect(same(first, there("save.tar.gz")), "replace overwrites")
    let date = try! files.attributesOfItem(atPath: first.path)[.modificationDate]!
    try! Data(count: 1000).write(to: there("save.tar.gz"))
    try! files.setAttributes([.modificationDate: date], ofItemAtPath: there("save.tar.gz").path)
    let again = TransferQueue(ssh: SSH(executable: CommandLine.arguments[1]))
    again.online = true
    again.add([first], to: remote.path)
    await wait { again.items[0].phase == .conflict(canReplace: true) }
    again.replaceExisting(again.items[0])
    await wait { again.items[0].isFinished }
    expect(same(first, there("save.tar.gz")), "replace sends even when size and date match")
    expect(again.items[0].alreadyThere == 0, "and reports it as sent")
    try! files.createDirectory(at: there("clash"), withIntermediateDirectories: true)
    queue.add([make("clash", bytes: 5)], to: remote.path)
    await wait { queue.items[4].phase == .conflict(canReplace: false) }
    expect(queue.items[4].phase == .conflict(canReplace: false), "a file can't replace a folder")

    print("Skipping")
    let skipper = TransferQueue(ssh: SSH(executable: CommandLine.arguments[1]))
    skipper.online = true
    try! Data("old".utf8).write(to: there("save.tar.gz"))
    skipper.add([first], to: remote.path)
    await wait { skipper.items[0].phase == .conflict(canReplace: true) }
    expect(!skipper.canClear, "a question isn't cleared as finished")
    skipper.skip(skipper.items[0])
    expect(skipper.items.count == 1 && skipper.items[0].phase == .skipped, "stays in the list as skipped")
    expect((try? String(contentsOf: there("save.tar.gz"), encoding: .utf8)) == "old", "existing file untouched")
    expect(skipper.canClear, "can be cleared")
    skipper.retry(skipper.items[0])
    await wait { skipper.items[0].phase == .conflict(canReplace: true) }
    expect(skipper.items[0].phase == .conflict(canReplace: true), "trying again asks again")
    skipper.skip(skipper.items[0])
    skipper.clearFinished()
    expect(skipper.items.isEmpty, "clearing removes it")

    print("Deleting")
    let bin = TransferQueue(ssh: SSH(executable: CommandLine.arguments[1])), box = remote.appendingPathComponent("it's $(a) box")
    try! files.createDirectory(at: box, withIntermediateDirectories: true)
    bin.isUnplugged = { false }
    bin.headset = "A"
    bin.online = true
    func inBox(_ name: String) -> Bool { (try? files.attributesOfItem(atPath: box.appendingPathComponent(name).path)) != nil }
    func sent(_ url: URL, answer: ((Transfer) -> Void)? = nil) async -> Transfer {
        bin.add([url], to: box.path)
        let item = bin.items.last!
        if let answer {
            await wait { if case .conflict = item.phase { return true }; return false }
            answer(item)
        }
        await wait { item.isFinished }
        return item
    }
    func deleted(_ item: Transfer) async -> Transfer.Phase {
        bin.delete(item)
        await wait { item.phase != .deleting }
        return item.phase
    }
    let plain = make("-rf $(touch hacked) it's.txt", bytes: 100), other = make("other.txt", bytes: 100)
    let keep = await sent(other), one = await sent(plain)
    expect(bin.canDelete(one), "offered for a sent file")
    let renamed = await sent(plain) { bin.keepBoth($0) }
    expect(await deleted(renamed) == .deleted(alreadyGone: false) && !inBox(renamed.remoteName!) && inBox(plain.lastPathComponent), "deletes the renamed copy, not the one before it")
    let replacement = await sent(plain) { bin.replaceExisting($0) }
    expect(await deleted(replacement) == .deleted(alreadyGone: false) && !inBox(plain.lastPathComponent), "deletes a file with an awkward name")
    expect(one.phase == .deleted(alreadyGone: false), "an earlier entry for the same file says so too")
    expect(inBox("other.txt") && keep.phase == .done && files.fileExists(atPath: plain.path), "leaves other files and the original alone")
    expect(!bin.canDelete(one), "can't be deleted twice")

    let tree = make("tree/sub/a.txt", bytes: 10).deletingLastPathComponent().deletingLastPathComponent()
    let whole = await sent(tree)
    try! Data("save".utf8).write(to: box.appendingPathComponent("tree/save.dat"))
    let merged = await sent(tree) { bin.replaceExisting($0) }
    expect(merged.phase == .done && merged.wasMerged && !bin.canDelete(merged), "not offered for a folder that was merged")
    bin.delete(merged)
    expect(merged.phase == .done && inBox("tree/save.dat"), "and does nothing if asked anyway")
    expect(await deleted(whole) == .deleted(alreadyGone: false) && !inBox("tree"), "deletes a whole folder it made")

    try! files.removeItem(at: box.appendingPathComponent("other.txt"))
    try! files.createDirectory(at: box.appendingPathComponent("other.txt/inside"), withIntermediateDirectories: true)
    expect(await deleted(keep) == .done && keep.deleteProblem != nil && inBox("other.txt/inside"), "leaves a folder that took a file's name: \(keep.deleteProblem ?? "")")
    let linked = await sent(tree), precious = make("precious/file.txt", bytes: 10)
    try! files.removeItem(at: box.appendingPathComponent("tree"))
    try! files.createSymbolicLink(at: box.appendingPathComponent("tree"), withDestinationURL: precious.deletingLastPathComponent())
    expect(await deleted(linked) == .done && files.fileExists(atPath: precious.path), "doesn't follow a link that took a folder's name")
    try! files.removeItem(at: box.appendingPathComponent("tree"))
    expect(await deleted(linked) == .deleted(alreadyGone: true), "says so when it was already gone")

    let last = await sent(plain)
    bin.headset = "B"
    expect(!bin.canDelete(last), "not offered while another headset is connected")
    bin.headset = "A"
    bin.online = false
    expect(!bin.canDelete(last), "not offered while disconnected")
    bin.online = true
    try! files.moveItem(at: box, to: remote.appendingPathComponent("moved"))
    expect(await deleted(last) == .done && last.deleteProblem != nil, "a missing folder isn't reported as deleted: \(last.deleteProblem ?? "")")
    try! files.moveItem(at: remote.appendingPathComponent("moved"), to: box)
    expect(await deleted(last) == .deleted(alreadyGone: false) && last.deleteProblem == nil, "works on a second try")
    expect(bin.canClear, "deleted ones can be cleared")

    _ = await sent(plain)
    bin.add([plain], to: box.path)
    let asked = bin.items.last!
    await wait { asked.phase == .conflict(canReplace: true) }
    bin.headset = "B"  // the cable was moved to another headset before the question was answered
    bin.replaceExisting(asked)
    await wait { if case .conflict = asked.phase { return true }; return asked.isFinished }
    expect(asked.phase == .conflict(canReplace: true), "an answer for one headset isn't used on another")

    print("New folder")
    let maker = FrameLink(ssh: SSH(executable: CommandLine.arguments[1]), store: HeadsetStore(folder: root.appendingPathComponent("unused store")))
    func message(_ result: Result<String, FolderProblem>) -> String? { if case .failure(let problem) = result { return problem.message }; return nil }
    let wanted = "it's $(touch hacked) & \"new\"", made = await maker.makeFolder("  \(wanted) ", in: remote.path)
    var isFolder: ObjCBool = false
    expect(made == .success(remote.path + "/" + wanted) && files.fileExists(atPath: there(wanted).path, isDirectory: &isFolder) && isFolder.boolValue, "makes one with an awkward name")
    expect(await maker.makeFolder("-p", in: remote.path) == .success(remote.path + "/-p") && files.fileExists(atPath: there("-p").path), "a name can look like an option")
    let again2 = message(await maker.makeFolder(wanted, in: remote.path))
    expect(again2?.contains("already") == true, "says when the name is taken: \(again2 ?? "")")
    for bad in ["../outside", "a/b", "..", ".", " ", "a\nb"] { expect(message(await maker.makeFolder(bad, in: remote.path)) != nil, "refuses \(bad.debugDescription)") }
    expect(!files.fileExists(atPath: root.appendingPathComponent("outside").path), "nothing was made outside the folder")
    let long = message(await maker.makeFolder(String(repeating: "x", count: 300), in: remote.path))
    expect(long?.contains("too long") == true, "passes on the reason: \(long ?? "")")
    expect(message(await maker.makeFolder("x", in: remote.path + "/missing")) != nil, "says when the folder it goes in is missing")

    print("Terminal and power")
    let opener = SSH(executable: CommandLine.arguments[1], label: "it's a test")
    let scriptPath = try! opener.writeTerminalScript(), shell = Process()
    shell.executableURL = URL(fileURLWithPath: scriptPath)
    let opened = await run(shell, "test")
    expect(opened.status == 0, "the Terminal file runs: \(opened.status) \(opened.errors)")
    opener.cleanUp()
    expect(!files.fileExists(atPath: scriptPath), "and is cleaned up")
    expect(await maker.power(.shutDown) == "Connect the headset first.", "power needs a connected headset")
    expect(HeadsetPower.problem(status: 0, errors: "") == nil && HeadsetPower.problem(status: 255, errors: "Broken pipe") == nil, "the connection ending is expected")
    expect(HeadsetPower.problem(status: 3, errors: "") != nil && HeadsetPower.problem(status: 127, errors: "Not authorized") == "Not authorized", "real problems are shown")

    print("List order")
    let listed = TransferQueue(ssh: SSH(executable: CommandLine.arguments[1]))  // stays offline, so nothing is sent
    for names in [["a", "b"], ["c"], ["d", "e"]] {
        listed.add(names.map { source.appendingPathComponent($0) }, to: remote.path)
    }
    expect(listed.newestFirst.map(\.name) == ["d", "e", "c", "a", "b"], "latest drop on top: \(listed.newestFirst.map(\.name))")
    expect(listed.items.map(\.name) == ["a", "b", "c", "d", "e"], "still sent in the order they were dropped")
    listed.add([], to: remote.path)
    expect(listed.latestDrop == 3, "an empty drop changes nothing")

    print("Stopping part-way")
    let big = make("big.bin", bytes: 40_000_000)
    queue = makeQueue(limit: 10_000)
    queue.add([big], to: remote.path)
    await wait { queue.items[0].sent > 5_000_000 }
    expect(queue.items[0].phase == .sending && queue.items[0].sent > 5_000_000, "progress moves: \(queue.items[0].sent) bytes")
    expect(queue.items[0].bytesPerSecond > 1_000_000, "speed shows: \(Int(queue.items[0].bytesPerSecond / 1e6)) MB/s")
    expect(queue.isSending, "counts as sending")
    expect(!queue.canClear, "nothing to clear yet")
    queue.stop(queue.items[0])
    await wait { !queue.isBusy }
    expect(queue.items[0].phase == .stopped, "stops")
    await wait { !queue.isSending }
    expect(!queue.isSending, "no longer counts as sending")
    expect(queue.canClear, "can be cleared once stopped")
    expect(!files.fileExists(atPath: there("big.bin").path), "no half-finished file under the real name")

    print("Cable pulled, then plugged back in")
    let small = make("Pair/a.bin", bytes: 2_000_000), second = make("Pair/b.bin", bytes: 30_000_000)
    queue.add([small.deletingLastPathComponent()], to: remote.path)
    await wait { queue.items[1].sent > 10_000_000 }
    queue.online = false
    await wait { queue.items[1].phase == .queued }
    expect(queue.items[1].phase == .queued, "goes back to waiting")
    queue.extraArguments = []
    queue.online = true
    await wait { queue.items[1].isFinished }
    expect(queue.items[1].phase == .done, "finishes without asking about its own folder: \(queue.items[1].phase)")
    expect(same(small, there("Pair/a.bin")) && same(second, there("Pair/b.bin")), "both files arrive intact")

    print("Problems")
    let huge = source.appendingPathComponent("huge.img")
    files.createFile(atPath: huge.path, contents: nil)
    truncate(huge.path, 900_000_000_000_000)
    queue.add([huge, source.appendingPathComponent("missing.txt")], to: remote.path)
    queue.add([first], to: remote.path + "/nowhere")
    await wait { queue.items[4].isFinished }
    for (index, word) in [(2, "Not enough room"), (3, "no longer on your Mac"), (4, "isn't on the Frame")] {
        if case .failed(let message) = queue.items[index].phase {
            expect(message.contains(word), message)
        } else { expect(false, "item \(index) should fail: \(queue.items[index].phase)") }
    }

    print("Icon motion")
    let t0 = Date()
    func step(_ motion: DropIcon.Motion, hover: Bool, send: Bool, at time: Double) -> DropIcon.Motion {
        let now = t0.addingTimeInterval(time), next = motion.updated(isHovering: hover, isSending: send, now: now)
        let jump = abs(next.pose(at: now).arrowOffset - motion.pose(at: now).arrowOffset)
        expect(jump < 1, "arrow doesn't jump at \(time) s (\(String(format: "%.2f", jump)))")
        return next
    }
    var motion = step(.still, hover: true, send: false, at: 0)
    expect(abs(motion.pose(at: t0.addingTimeInterval(0.4)).arrowOffset + 60) < 0.01, "bobs while hovering")
    motion = step(motion, hover: false, send: false, at: 0.3)  // let go
    motion = step(motion, hover: false, send: true, at: 0.35)  // picked up
    motion = step(motion, hover: false, send: false, at: 0.5)  // a tiny file, already sent
    let end = motion.end!.timeIntervalSince(t0)
    expect(end > 0.9 && end < 2, "a short transfer still plays the whole drop (until \(String(format: "%.2f", end)) s)")
    motion = step(motion, hover: false, send: true, at: 1.0)   // another file
    if case .sending = motion {} else { expect(false, "carries on for the next file") }
    motion = step(motion, hover: false, send: false, at: 4.0).afterEnd
    expect(motion.pose(at: motion.end!) == .still && motion.afterEnd == .still, "comes to rest as the still icon")

    let poses = (0...1000).map { DropIcon.Pose(loopProgress: Double($0) / 1000) }
    expect(DropIcon.Pose.still.squint == 0 && poses[0].squint == 0 && poses[1000].squint == 0, "eyes are open at rest and between arrows")
    expect(poses[530...630].allSatisfy { $0.squint == 1 } && poses.allSatisfy { 0...1 ~= $0.squint }, "squints as the arrow goes in")
    expect(zip(poses, poses.dropFirst()).allSatisfy { abs($0.squint - $1.squint) < 0.03 }, "closes and opens smoothly")
    expect((0...20).allSatisfy { DropIcon.Motion.hovering(since: t0).pose(at: t0.addingTimeInterval(Double($0) / 10)).squint == 0 }, "doesn't squint while a file is only held over it")

    print("Window growth")
    let screen = NSRect(x: 0, y: 50, width: 1500, height: 900)
    let middle = NSRect(x: 100, y: 400, width: 440, height: 500), low = NSRect(x: 100, y: 100, width: 440, height: 500)
    let grown = WindowFitter.place(middle, height: 700, lift: 0, screen: screen)
    expect(grown.frame == NSRect(x: 100, y: 200, width: 440, height: 700) && grown.lift == 0, "grows downward, top edge stays put")
    let lifted = WindowFitter.place(low, height: 700, lift: 0, screen: screen)
    expect(lifted.frame.minY == 50 && lifted.lift == 150, "moves up when there's no room below")
    expect(WindowFitter.place(lifted.frame, height: 500, lift: lifted.lift, screen: screen).frame == low, "goes back to where it was")
    expect(WindowFitter.place(middle, height: 2000, lift: 0, screen: screen).frame == NSRect(x: 100, y: 50, width: 440, height: 900), "never taller than the screen")

    print("Battery")
    let idle = Battery(line: "BATTERY\t99\t-1875"), lowDropping = Battery(line: "BATTERY\t14\t-900000")
    expect(idle?.percent == 99 && idle?.isDropping == false, "reads the level, and idle on the cable isn't dropping")
    expect(lowDropping?.isLow == true, "warns when low and dropping")
    expect(Battery(line: "BATTERY\t14\t1200000")?.isLow == false, "no warning when low but charging")
    expect(Battery(line: "BATTERY\t60\t-900000")?.isLow == false, "no warning when dropping but not low")
    expect(Battery(line: "BATTERY\t\t") == nil && Battery(line: "DIR\t5\t/home") == nil, "ignores a missing reading")

    print("Asleep or off")
    func port(_ connection: String?, _ transports: [String], charger: Bool = false) -> FrameUSB.Port {
        FrameUSB.Port(name: "Port-USB-C@1", connection: connection, transports: transports, isCharger: charger)
    }
    func resting(_ ports: [FrameUSB.Port], frame: String? = "A", settled: Bool = true) -> FrameLink.State {
        FrameLink.resting(ports: ports, frameConnection: frame, settled: settled)
    }
    expect(resting([port("A", ["CC"])]) == .quiet(isFrame: true), "same plug-in, gone quiet: asleep or off")
    expect(resting([port("A", ["CC"])], settled: false) == .quiet(isFrame: true), "says so right away")
    expect(resting([port(nil, [])]) == .unplugged, "cable pulled: not connected")
    expect(resting([port("B", ["CC"])]) == .quiet(isFrame: false), "a new quiet plug-in might be the headset")
    expect(resting([port("B", ["CC"])], settled: false) == .unplugged, "gives a new plug-in time to start")
    expect(resting([port("B", ["CC"], charger: true)]) == .unplugged, "ignores a charger")
    expect(resting([port("B", ["CC", "USB2"]), port("C", ["CC", "DisplayPort"])]) == .unplugged, "ignores other devices and displays")
    expect(resting([port("B", ["CC"])], frame: nil) == .quiet(isFrame: false), "works before the headset has been seen")
    let ports = FrameUSB.ports()
    expect(!ports.isEmpty, "reads this Mac's ports: " + ports.map { "\($0.name) \($0.connection == nil ? "empty" : $0.transports.joined(separator: "+"))\($0.isCharger ? " charger" : "")" }.joined(separator: ", "))

    print("Command list")
    let log = CommandLog()
    let sample = Process()
    sample.executableURL = URL(fileURLWithPath: "/bin/echo")
    sample.arguments = ["-n", "it's here", "a/b.txt"]
    let echo = log.begin("test", sample)
    expect(log.entries[0].command == #"/bin/echo -n 'it'\''s here' a/b.txt"#, "shows the exact command, quoted for Terminal")
    expect(log.entries[0].state == .running, "lists it while it runs")
    log.finish(echo, status: 0, output: "hi\n")
    log.finish(log.begin("test", sample), status: 0)
    expect(log.entries.count == 1 && log.entries[0].count == 2, "repeats share one entry")
    log.finish(log.begin("test", sample), status: 1)
    log.finish(log.begin("test", sample), status: 0)
    expect(log.entries.count == 3 && log.entries[1].state != log.entries[2].state, "a failed one stays listed")
    for n in 0..<600 { log.note("note \(n)") }
    expect(log.entries.count == 500 && log.entries.last?.purpose == "note 599", "keeps the latest 500")

    print("USB lookup")
    expect(FrameUSB.device(vendorID: 0x1234567) == nil, "unknown vendor isn't found")
    print("        Frame right now:", FrameUSB.presence())
}

/// Sends to a temporary folder on a plugged-in Frame, compares checksums, then deletes the folder.
@MainActor func liveTests() async {
    defer { try? files.removeItem(at: root) }
    let ssh = SSH(), link = FrameLink(ssh: ssh), queue = TransferQueue(ssh: ssh)
    defer { ssh.cleanUp() }
    link.onChange = { ready in
        if ready { queue.headset = link.headset?.hostKey }
        queue.online = ready
    }
    link.start()
    await wait { if case .failed = link.state { return true }; return link.state == .ready }
    expect(link.state == .ready, "connects: \(link.state)")
    guard link.state == .ready else { return }
    for folder in link.folders { print("        \(folder.path)  \(folder.freeBytes / 1_000_000_000) GB free") }
    expect(link.folders.contains { $0.path == link.home + "/Downloads" }, "lists Downloads")
    expect(link.battery != nil, "reads the battery: \(link.battery.map { "\($0.percent)%, \($0.current / 1000) mA" } ?? "nothing")")
    let downloads = await link.validate(folder: "~/Downloads"), missing = await link.validate(folder: "~/no such folder")
    expect(downloads == link.home + "/Downloads" && missing == nil, "checks typed folders")

    // Only looks. Nothing here puts the headset to sleep or turns it off.
    let power = await ssh.command("""
        s="$HOME/.steam/steam/steamrtarm64/steam"; [ -x "$s" ] && ! ldd "$s" | grep -q "not found" && kill -0 "$(cat "$HOME/.steam/steam.pid")" && echo sleep
        for n in reboot poweroff; do
          [ -x /usr/bin/steamos-polkit-helpers/steamos-$n-now ] && pkcheck --process $$ --action-id org.valve.policykit.steamos.pkexec.run-steamos-polkit-helpers-steamos-$n-now && echo $n
        done
        """, "test")
    expect(power.output == "sleep\nreboot\npoweroff\n", "sleep, restart and shut down are available: \(power.output.split(separator: "\n")) \(power.errors)")

    let temp = await ssh.command("mktemp -d \"$HOME/Downloads/frame drop test.XXXXXX\"", "test").output.trimmingCharacters(in: .newlines)
    guard temp.hasPrefix(link.home + "/Downloads/frame drop test.") else { return expect(false, "makes a temporary folder") }

    let made = await link.makeFolder("it's a $(x) folder ü", in: temp)
    let seen = await ssh.command("cd \(shellQuote(temp)) && ls -A && rmdir ./*", "test")
    expect(made == .success(temp + "/it's a $(x) folder ü") && seen.status == 0 && seen.output == "it's a $(x) folder ü\n", "makes a folder")
    let terminal = Process()
    terminal.executableURL = URL(fileURLWithPath: "/bin/sh")
    terminal.arguments = ["-c", "echo 'echo signed in to $(uname -m); exit 7' | " + shellQuote(try! ssh.writeTerminalScript())]
    let session = await run(terminal, "test")
    expect(session.status == 7 && session.output.contains("signed in to aarch64"), "the Terminal file signs in: \(session.status)")

    let big = make("big file.bin", bytes: 400_000_000)
    queue.add([big], to: temp)
    var start = Date(), updates = Set<Int64>()
    await wait(120) { updates.insert(queue.items[0].sent); return queue.items[0].isFinished }
    expect(queue.items[0].phase == .done, "400 MB file: \(queue.items[0].phase), \(Int(400 / Date().timeIntervalSince(start))) MB/s, \(updates.count) progress updates")

    let odd = make("My $(x) Folder/it's a \"test\" ünï.bin", bytes: 300_000)
    for n in 0..<300 { _ = make("My $(x) Folder/many/\(n).txt", bytes: 2000) }
    let singles = (0..<20).map { make("single \($0).txt", bytes: 500) }
    start = Date()
    queue.add([odd.deletingLastPathComponent()] + singles, to: temp)
    await wait(60) { queue.items.allSatisfy(\.isFinished) }
    expect(queue.items.allSatisfy { $0.phase == .done }, "301-file folder and 20 separate files in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
    queue.add([big], to: temp)
    await wait { queue.items.last!.phase == .conflict(canReplace: true) }
    expect(queue.items.last!.phase == .conflict(canReplace: true), "asks before replacing")

    // Same size and date, different contents: Replace still has to send it.
    let spoil = await ssh.command("cd \(shellQuote(temp)) && t=$(stat -c %Y 'single 0.txt') && head -c 500 /dev/zero > 'single 0.txt' && touch -d @$t 'single 0.txt'", "test")
    expect(spoil.status == 0, "spoils a copy on the Frame")
    queue.add([singles[0]], to: temp)
    let replaced = queue.items.last!
    await wait { replaced.phase == .conflict(canReplace: true) }
    queue.replaceExisting(replaced)
    await wait { replaced.isFinished }
    expect(replaced.phase == .done && replaced.alreadyThere == 0, "replaces it (checksums below confirm)")

    let kill = Process()
    kill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
    kill.arguments = ["-P", "\(getpid())", "-x", "ssh"]
    _ = await run(kill, "test")
    await wait { link.state != .ready }
    expect(link.state != .ready, "notices a lost connection")
    await wait { link.state == .ready }
    expect(link.state == .ready, "reconnects by itself")

    queue.add([make("café ünï.txt", bytes: 700)], to: temp)
    let accented = queue.items.last!
    await wait { accented.isFinished }

    func sums(_ text: String) -> [String] { text.split(separator: "\n").map(String.init).sorted() }
    let list = "find . -type f ! -name .DS_Store -exec %@ {} +"
    let mac = Process()
    mac.executableURL = URL(fileURLWithPath: "/bin/sh")
    mac.arguments = ["-c", "cd \(shellQuote(source.path)) && " + list.replacingOccurrences(of: "%@", with: "shasum -a 256")]
    let here = await run(mac, "test").output
    let frame = await ssh.command("cd \(shellQuote(temp)) && " + list.replacingOccurrences(of: "%@", with: "sha256sum"), "test").output
    expect(sums(here).count == 323 && sums(here) == sums(frame), "all \(sums(frame).count) checksums match")
    let doomed = [queue.items[1], queue.items[2], accented]  // the folder, "single 0.txt" and the accented one
    for item in doomed { queue.delete(item) }
    await wait { doomed.allSatisfy { $0.phase != .deleting } }
    expect(doomed.allSatisfy { $0.phase == .deleted(alreadyGone: false) }, "deletes a folder and two files: \(doomed.map(\.phase))")
    let left = await ssh.command("cd \(shellQuote(temp)) && ls -A | wc -l; ls -d 'big file.bin' 'single 1.txt'", "test").output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    expect(left == ["20", "big file.bin", "single 1.txt"], "and nothing else: \(left)")
    let removed = await ssh.command("rm -rf \(shellQuote(temp)) && [ ! -e \(shellQuote(temp)) ]", "test")
    expect(removed.status == 0, "temporary folder removed")
}

/// A stand-in headset run by Tests/fake-headset.py.
final class FakeHeadset {
    let address: HeadsetAddress, folder: URL
    private let process = Process(), input = Pipe()

    init(_ name: String, mode: String = "") {
        folder = root.appendingPathComponent(name)
        try! files.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", CommandLine.arguments[2], folder.path] + (mode.isEmpty ? [] : [mode])
        process.standardInput = input
        process.standardOutput = output
        try! process.run()
        let ports = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        precondition(ports.count == 2, "the stand-in headset didn't start")
        address = HeadsetAddress(host: "127.0.0.1", sshPort: ports[0], pairingPort: ports[1])
    }
    func stop() { try? input.fileHandleForWriting.close(); process.waitUntilExit() }
}

/// Pairs with stand-in headsets, using the real ssh, curl and ssh-keygen.
@MainActor func pairingTests() async {
    defer { try? files.removeItem(at: root) }
    func newStore(_ name: String) -> HeadsetStore {
        HeadsetStore(folder: root.appendingPathComponent("\(name) support/Frame Drop"))
    }
    let store = newStore("main"), a = FakeHeadset("a"), b = FakeHeadset("b"), denying = FakeHeadset("deny", mode: "deny"), bad = FakeHeadset("bad", mode: "bad-key")
    let busy = FakeHeadset("busy", mode: "busy"), slow = FakeHeadset("slow", mode: "slow")
    defer { for headset in [a, b, denying, bad, busy, slow] { headset.stop() } }
    /// Waits for the end, and returns each stage it went through.
    func finish(_ pairing: Pairing) async -> [Pairing.Stage] {
        var seen = [pairing.stage]
        await wait(40) {
            if pairing.stage != seen.last { seen.append(pairing.stage) }
            if case .failed = pairing.stage { return true }
            return pairing.stage == .done
        }
        return seen
    }
    func mode(_ url: URL) -> Int { (try? files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0 }
    func signIn(_ address: HeadsetAddress, as headset: Headset) async -> CommandResult {
        let ssh = SSH(label: "check")
        defer { ssh.cleanUp() }
        try! ssh.configure(address: address, headset: headset, store: store)
        return await ssh.command("echo hello", "test")
    }

    print("Pairing")
    expect(FrameLink.plan(for: await a.address.askHostKey(), store: store) == .pair, "a headset with SSH off, and none saved: offers to pair")
    let first = Pairing(store: store, macName: "Test Mac's Book.local"), refused = Pairing(store: newStore("deny"))
    var paired = 0
    first.onPaired = { paired += 1 }
    expect(first.name == "frame-drop@Test-Mac-s-Book", "shows the headset a plain name: \(first.name)")
    first.start { a.address }
    refused.start { denying.address }
    let blocked = Pairing(store: newStore("busy")), unanswered = Pairing(store: newStore("slow"))
    blocked.start { busy.address }
    unanswered.start { slow.address }
    async let refusedStages = finish(refused)
    async let blockedStages = finish(blocked)
    async let unansweredStages = finish(unanswered)
    let stages = await finish(first)
    expect(stages == [.developerMode, .pairNewHost, .approve, .finishing, .done], "goes through every step: \(stages)")
    expect(paired == 1 && store.paired.count == 1, "saves the headset")
    expect(await refusedStages.last == .failed("The headset didn't accept the request: denied by user") && newStore("deny").paired.isEmpty, "stops when the request is turned down")
    let blockedSeen = await blockedStages
    expect(blockedSeen == [.developerMode, .pairNewHost, .earlierPrompt, .approve, .finishing, .done], "waits for an earlier prompt to close, then asks again: \(blockedSeen)")
    expect(await unansweredStages.last == .failed("The request wasn't answered in time."), "says when nobody answered")
    expect(mode(store.keyFile) == 0o600 && mode(store.folder) == 0o700, "keeps the key private")

    guard case .hostKey(let keyA) = await a.address.askHostKey() else { return expect(false, "reads the host key") }
    let headsetA = Headset(hostKey: keyA, user: NSUserName())
    expect(FrameLink.plan(for: .hostKey(keyA), store: store) == .signIn(headsetA), "recognizes it next time")
    expect(await signIn(a.address, as: headsetA).output == "hello\n", "signs in with its own key")

    print("Second headset")
    expect(FrameLink.plan(for: await b.address.askHostKey(), store: store) != .signIn(headsetA), "isn't mistaken for the first")
    let keyBefore = try? Data(contentsOf: store.keyFile)
    let second = Pairing(store: store)
    second.start { b.address }
    expect(await finish(second).last == .done && store.paired.count == 2, "pairs too, and both are saved")
    expect((try? Data(contentsOf: store.keyFile)) == keyBefore, "reuses the same key")
    guard case .hostKey(let keyB) = await b.address.askHostKey() else { return expect(false, "reads the host key") }
    expect(keyA != keyB && FrameLink.plan(for: .hostKey(keyB), store: store) == .signIn(Headset(hostKey: keyB, user: NSUserName())), "tells them apart")
    let wrong = await signIn(b.address, as: headsetA)
    expect(wrong.status != 0 && wrong.errors.contains("Host key verification failed"), "refuses a headset that claims to be another")

    print("When things go wrong")
    let broken = Pairing(store: newStore("bad"))
    broken.start { bad.address }
    let brokenEnd = await finish(broken).last
    if case .failed(let message) = brokenEnd { expect(message.contains("signing in didn't work"), "checks that the key works: \(message)") } else { expect(false, "checks that the key works: \(String(describing: brokenEnd))") }
    expect(newStore("bad").paired.isEmpty, "doesn't save one that doesn't work")
    let unplugged = Pairing(store: store)
    unplugged.start { nil }
    expect(await finish(unplugged).last == .failed("The headset was unplugged."), "notices the cable coming out")
    let nobody = Pairing(store: store)
    nobody.start { HeadsetAddress(host: "127.0.0.1", sshPort: 1, pairingPort: 1) }
    try? await Task.sleep(for: .seconds(1))
    expect(nobody.stage == .developerMode, "waits for Developer Mode")
    nobody.isPresented = false
    try? "".write(to: a.folder.appendingPathComponent("authorized_keys"), atomically: true, encoding: .utf8)
    expect(await signIn(a.address, as: headsetA).errors.lowercased().contains("permission denied ("), "a headset that forgot the key is offered pairing again")
    if case .giveUp = FrameLink.plan(for: .silent(""), store: store) { expect(true, "a saved headset that's silent isn't called unpaired") } else { expect(false, "a saved headset that's silent isn't called unpaired") }

    print("Only its own pairing")
    let other = newStore("other")
    expect(FrameLink.plan(for: .hostKey(keyA), store: other) == .pair, "a headset it hasn't paired is offered pairing")
    let own = SSH(label: "own")
    try! own.configure(address: a.address, headset: headsetA, store: store)
    let settings = (try? String(contentsOfFile: own.configPath, encoding: .utf8)) ?? ""
    own.cleanUp()
    expect(settings.contains(store.keyFile.path) && !settings.contains("/.ssh") && !settings.contains("Include"), "signs in with its own key and nothing from ~/.ssh")
    try! other.add(headsetA)
    expect(other.headset(hostKey: keyA) == headsetA && other.headset(hostKey: keyB) == nil, "knows only the headset it paired")

    print("Unpairing")
    try! store.remove(headsetA)
    expect(store.paired.map(\.hostKey) == [keyB], "forgets only that headset")
    let home = root.appendingPathComponent("home"), list = home.appendingPathComponent(".ssh/authorized_keys")
    try! files.createDirectory(at: list.deletingLastPathComponent(), withIntermediateDirectories: true)
    func removeKey(from text: String) async -> (status: Int32, text: String?) {
        try! text.write(to: list, atomically: true, encoding: .utf8)
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", Pairing.removalScript(key: "ssh-rsa AAAA+mine/==")]
        shell.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        let status = await run(shell, "test").status
        return (status, try? String(contentsOf: list, encoding: .utf8))
    }
    expect(await removeKey(from: "ssh-ed25519 one a\nssh-rsa AAAA+mine/== frame-drop@Mac\nssh-rsa two b\n") == (0, "ssh-ed25519 one a\nssh-rsa two b\n"), "takes off only its own key")
    expect(await removeKey(from: "ssh-rsa AAAA+mine/== frame-drop@Mac\n") == (0, ""), "works when it's the only one")
    expect(await removeKey(from: "ssh-rsa two b\n") == (4, "ssh-rsa two b\n"), "leaves the list alone when its key isn't there")
}

switch CommandLine.arguments[1] {
case "--live": await liveTests()
case "--pairing": await pairingTests()
default: await tests()
}
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
