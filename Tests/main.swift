// Runs the real transfer code against folders on this Mac, with Tests/fake-ssh in place of ssh.
// Usage: scripts/test.sh, or scripts/test.sh --live to use a plugged-in Steam Frame
import Foundation

let root = URL(fileURLWithPath: NSTemporaryDirectory() + "usb2frame-tests-\(getpid())")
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
func size(_ url: URL) -> Int64 { ((try? files.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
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
    await wait(5) { queue.items[0].bytesPerSecond > 0 }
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
    let kept = size(there(".frame-drop-partial/big.bin"))
    expect(kept > 5_000_000, "keeps what arrived in a hidden folder: \(kept) bytes")

    print("Trying again after stopping")
    queue.extraArguments = []
    queue.retry(queue.items[0])
    await wait { queue.items[0].isFinished }
    expect(queue.items[0].phase == .done, "finishes: \(queue.items[0].phase)")
    expect(queue.items[0].resumeFrom == kept, "picks up where it stopped: \(queue.items[0].resumeFrom) bytes")
    expect(same(big, there("big.bin")), "arrives intact")
    expect(!files.fileExists(atPath: there(".frame-drop-partial").path), "the hidden folder is gone afterwards")
    queue.extraArguments = ["--bwlimit=10000"]

    print("Cable pulled, then plugged back in")
    let small = make("Pair/a.bin", bytes: 2_000_000), second = make("Pair/b.bin", bytes: 30_000_000)
    queue.add([small.deletingLastPathComponent()], to: remote.path)
    await wait { queue.items[1].sent > 10_000_000 }
    queue.online = false
    expect(queue.items[1].isPaused && queue.isPaused && !queue.isSending, "shows as paused straight away: \(queue.items[1].phase)")
    await wait(5) { size(there("Pair/.frame-drop-partial/b.bin")) > 0 }
    expect(size(there("Pair/.frame-drop-partial/b.bin")) > 0, "keeps the part of b.bin that arrived")
    queue.extraArguments = []
    queue.online = true
    await wait { queue.items[1].isFinished }
    expect(queue.items[1].phase == .done, "finishes without asking about its own folder: \(queue.items[1].phase)")
    expect(same(small, there("Pair/a.bin")) && same(second, there("Pair/b.bin")), "both files arrive intact")
    expect(!files.fileExists(atPath: there("Pair/.frame-drop-partial").path), "picks up b.bin and tidies away the hidden folder")
    expect(!queue.isPaused, "no longer paused")

    print("Taking a stopped send off the list")
    let dropped = make("dropped.bin", bytes: 30_000_000)
    queue.extraArguments = ["--bwlimit=10000"]
    queue.add([dropped], to: remote.path)
    let gone = queue.items.last!
    await wait { gone.sent > 3_000_000 }
    queue.stop(gone)
    await wait(5) { size(there(".frame-drop-partial/dropped.bin")) > 0 }
    expect(size(there(".frame-drop-partial/dropped.bin")) > 0, "keeps the part that arrived while it's listed")
    queue.remove(gone)
    await wait(10) { !files.fileExists(atPath: there(".frame-drop-partial").path) }
    expect(!files.fileExists(atPath: there(".frame-drop-partial").path), "deletes it once it's off the list")
    expect(!files.fileExists(atPath: there("dropped.bin").path), "and leaves nothing under the real name")
    queue.extraArguments = []

    await moreResumeTests()
    await unfinishedTests()

    print("Problems")
    let huge = source.appendingPathComponent("huge.img")
    files.createFile(atPath: huge.path, contents: nil)
    truncate(huge.path, 900_000_000_000_000)
    queue.add([huge, source.appendingPathComponent("missing.txt")], to: remote.path)
    queue.add([first], to: remote.path + "/nowhere")
    await wait { queue.items[4].isFinished }
    for (index, word) in [(2, "Not enough room"), (3, "isn't where it was"), (4, "isn't on the Frame")] {
        if case .failed(let message) = queue.items[index].phase {
            expect(message.contains(word), message)
        } else { expect(false, "item \(index) should fail: \(queue.items[index].phase)") }
    }

    print("Icon motion")
    let cycle = DropIcon.shakeLength + DropIcon.shakePause
    let held = stride(from: 0.0, through: cycle * 2, by: 0.005).map { (time: $0, angle: DropIcon.turn(after: $0, amount: 1)) }
    let swings = zip(held, held.dropFirst()).filter { ($0.angle < 0) != ($1.angle < 0) && $0.angle != 0 }.count
    let paused = held.filter { $0.time.truncatingRemainder(dividingBy: cycle) >= DropIcon.shakeLength }
    expect(held[0].angle == 0 && swings == 4 && held.map { abs($0.angle) }.max()! > 12 && held.map { abs($0.angle) }.max()! <= 16,
           "shakes its head left, right and left, twice in \(String(format: "%.2f", cycle * 2)) s, up to 16°")
    expect(!paused.isEmpty && paused.allSatisfy { $0.angle == 0 }, "and faces forward for \(DropIcon.shakePause) s between shakes")
    let letGo = Date(), dying = DropIcon.Ease(from: 1, target: 0, since: letGo, seconds: 0.12, bounces: false)
    expect((0...100).allSatisfy { abs(DropIcon.turn(after: 0.8 + Double($0) / 1000, amount: dying.value(at: letGo.addingTimeInterval(0.8)))) < 0.05 },
           "and comes back to facing forward once it's let go")
    let soon = Date(), bounce = DropIcon.Ease(from: 0.3, target: 1, since: soon, seconds: DropIcon.riseLength, bounces: true)
    let heights = stride(from: 0.0, through: DropIcon.riseLength, by: 0.01).map { bounce.value(at: soon.addingTimeInterval($0)) }
    expect(abs(heights.first! - 0.3) < 0.001 && abs(heights.last! - 1) < 0.001 && heights.max()! > 1.02 && heights.max()! < 1.1,
           "the arrow comes up a little past its place and settles back: up to \(String(format: "%.2f", heights.max()!))")
    let filling = DropIcon.Ease(from: 0, target: 0.7, since: soon, seconds: 1, bounces: false)
    expect(filling.value(at: soon) == 0 && filling.value(at: soon.addingTimeInterval(3)) > 0.66 && filling.value(at: soon.addingTimeInterval(30)) <= 0.7,
           "the blue rises most of the way while it waits, and no further")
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

/// Process ids of the stand-in receiving rsync for `name`, which Tests/fake-ssh runs on this Mac.
func receivers(_ name: String) -> [pid_t] {
    let pgrep = Process(), out = Pipe()
    pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    pgrep.arguments = ["-f", "^rsync --server.*\(name)"]
    pgrep.standardOutput = out
    try? pgrep.run()
    pgrep.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }
}

@MainActor func moreResumeTests() async {
    print("Cable pulled during a single file")
    let cut = makeQueue(limit: 10_000)
    let cutFile = make("cut.bin", bytes: 60_000_000)
    cut.add([cutFile], to: remote.path)
    let piece = cut.items[0]
    await wait { piece.sent > 5_000_000 }
    cut.online = false
    expect(piece.isPaused && cut.isPaused && !cut.isSending, "shows as paused straight away: \(piece.phase)")
    await wait(5) { receivers("cut.bin").isEmpty && size(there(".frame-drop-partial/cut.bin")) > 0 }
    let cutKept = size(there(".frame-drop-partial/cut.bin"))
    expect(cutKept > 0, "keeps what arrived: \(cutKept) bytes")
    cut.online = true
    await wait { piece.bytesPerSecond > 0 || piece.isFinished }
    expect(piece.bytesPerSecond > 3_000_000 && piece.bytesPerSecond < 20_000_000,
           "after picking up, the speed is the cable's (limited to 10 MB/s here): \(Int(piece.bytesPerSecond / 1e6)) MB/s")
    await wait { piece.isFinished }
    expect(!cut.isPaused, "no longer paused once it carries on")
    expect(piece.phase == .done && piece.resumeFrom == cutKept, "adds the rest to what arrived, from \(piece.resumeFrom) bytes: \(piece.phase)")
    expect(same(cutFile, there("cut.bin")), "arrives intact")
    expect(!files.fileExists(atPath: there(".frame-drop-partial").path), "the hidden folder is gone afterwards")

    print("Cut off, picked up, then stopped and taken off the list")
    let resumed = make("resumed.bin", bytes: 40_000_000)
    cut.extraArguments = ["--bwlimit=10000"]
    cut.add([resumed], to: remote.path)
    let again = cut.items.last!
    await wait { again.sent > 5_000_000 }
    cut.online = false
    await wait(5) { receivers("resumed.bin").isEmpty && size(there(".frame-drop-partial/resumed.bin")) > 0 }
    let before = size(there(".frame-drop-partial/resumed.bin"))
    cut.online = true
    await wait { again.phase == .sending && again.sent > before + 5_000_000 }
    cut.stop(again)
    await wait(5) { receivers("resumed.bin").isEmpty }
    let stoppedAt = size(there(".frame-drop-partial/resumed.bin"))
    expect(again.phase == .stopped && stoppedAt > before, "stopping keeps what arrived both times: \(before) then \(stoppedAt) bytes")
    expect(!files.fileExists(atPath: there("resumed.bin").path), "nothing under the real name")
    cut.remove(again)
    await wait(10) { !files.fileExists(atPath: there(".frame-drop-partial").path) }
    expect(!files.fileExists(atPath: there(".frame-drop-partial").path) && !files.fileExists(atPath: there("resumed.bin").path),
           "taking it off the list deletes it from the Frame completely")

    print("A send that stops moving")
    let stuck = makeQueue(limit: 10_000)
    stuck.stallLimit = 2
    let stuckFile = make("stuck.bin", bytes: 30_000_000)
    stuck.add([stuckFile], to: remote.path)
    let slow = stuck.items[0]
    await wait { slow.sent > 3_000_000 }
    let frozen = receivers("stuck.bin")
    frozen.forEach { Darwin.kill($0, SIGSTOP) }
    let started = Date()
    await wait(10) { slow.phase != .sending }
    // 2 seconds without progress, plus up to a second for rsync's last report and a second for the next look.
    expect(!frozen.isEmpty && Date().timeIntervalSince(started) < 6,
           "notices within a few seconds: \(slow.phase) after \(String(format: "%.1f", Date().timeIntervalSince(started))) s")
    stuck.extraArguments = []
    await wait(20) { slow.isFinished }
    expect(slow.phase == .done && same(stuckFile, there("stuck.bin")), "tries once more and finishes: \(slow.phase)")
    expect(frozen.allSatisfy { Darwin.kill($0, 0) != 0 }, "the stuck rsync was made to stop")

    let twiceFile = make("twice.bin", bytes: 30_000_000)
    stuck.extraArguments = ["--bwlimit=10000"]
    stuck.add([twiceFile], to: remote.path)
    let twice = stuck.items[1]
    await wait { twice.sent > 3_000_000 }
    let firstFrozen = receivers("twice.bin")
    firstFrozen.forEach { Darwin.kill($0, SIGSTOP) }
    stuck.extraArguments = ["--bwlimit=1000"]  // slow enough to still be going when it's frozen again
    var secondFrozen: [pid_t] = []
    await wait(20) {
        secondFrozen = twice.phase == .sending ? receivers("twice.bin").filter { !firstFrozen.contains($0) } : []
        return !secondFrozen.isEmpty
    }
    try? await Task.sleep(for: .milliseconds(300))
    secondFrozen.forEach { Darwin.kill($0, SIGSTOP) }
    await wait(10) { twice.isFinished }
    if case .failed(let message) = twice.phase {
        expect(message.contains("stopped taking data"), "gives up the second time: \(message)")
    } else { expect(false, "should give up the second time: \(twice.phase)") }
    (firstFrozen + secondFrozen).forEach { Darwin.kill($0, SIGKILL) }
    stuck.remove(twice)

    print("Picking up turned off")
    let fresh = makeQueue(limit: 10_000)
    fresh.resumesFiles = { false }
    let whole = make("whole.bin", bytes: 30_000_000)
    fresh.add([whole], to: remote.path)
    let wholeItem = fresh.items[0]
    await wait { wholeItem.sent > 3_000_000 }
    fresh.stop(wholeItem)
    await wait { !fresh.isBusy }
    try? await Task.sleep(for: .milliseconds(300))
    expect(!files.fileExists(atPath: there(".frame-drop-partial/whole.bin").path) && !files.fileExists(atPath: there("whole.bin").path),
           "keeps nothing from a stopped send")
    // Left from when it was on: not used, and deleted once the send is done.
    try! files.createDirectory(at: there(".frame-drop-partial"), withIntermediateDirectories: true)
    try! Data(count: 1_000_000).write(to: there(".frame-drop-partial/whole.bin"))
    fresh.extraArguments = []
    fresh.retry(wholeItem)
    await wait { wholeItem.isFinished }
    expect(wholeItem.phase == .done && wholeItem.resumeFrom == 0 && same(whole, there("whole.bin")),
           "sends the whole file: \(wholeItem.phase), from \(wholeItem.resumeFrom)")
    await wait(10) { !files.fileExists(atPath: there(".frame-drop-partial").path) }
    expect(!files.fileExists(atPath: there(".frame-drop-partial").path), "and deletes the part left from before")
}

/// usb2frame is closed with sends that didn't finish, and opened again.
@MainActor func unfinishedTests() async {
    print("Unfinished sends after usb2frame is reopened")
    let record = root.appendingPathComponent("Unfinished sends.json")
    let box = remote.appendingPathComponent("unfinished")
    try! files.createDirectory(at: box, withIntermediateDirectories: true)
    func launch() -> TransferQueue {
        let queue = TransferQueue(ssh: SSH(executable: CommandLine.arguments[1]))
        queue.isUnplugged = { false }
        queue.unfinishedFile = record
        queue.searchRoot = box.path
        queue.headset = "frame-1"
        return queue
    }
    func stopPartWay(_ queue: TransferQueue, _ url: URL, at bytes: Int64, merge: Bool = false) async -> Transfer {
        queue.add([url], to: box.path)
        let item = queue.items.last!
        if merge {
            await wait { if case .conflict = item.phase { return true }; return false }
            queue.replaceExisting(item)
        }
        await wait { item.sent > bytes }
        queue.stop(item)
        await wait(5) { receivers(item.name).isEmpty }
        return item
    }
    func saved() -> [UnfinishedSend] {
        (try? Data(contentsOf: record)).flatMap { try? JSONDecoder().decode([UnfinishedSend].self, from: $0) } ?? []
    }

    let first = launch()
    first.online = true
    first.extraArguments = ["--bwlimit=10000"]
    let file = make("left.bin", bytes: 30_000_000), moved = make("moved.bin", bytes: 20_000_000)
    let folder = source.appendingPathComponent("Left folder"), merged = source.appendingPathComponent("Merged")
    for name in ["a.bin", "b.bin", "c.bin"] { _ = make("Left folder/\(name)", bytes: 10_000_000) }
    for name in ["a.bin", "b.bin"] { _ = make("Merged/\(name)", bytes: 10_000_000) }
    try! files.createDirectory(at: box.appendingPathComponent("Merged"), withIntermediateDirectories: true)
    try! Data("theirs".utf8).write(to: box.appendingPathComponent("Merged/keep.txt"))
    _ = await stopPartWay(first, file, at: 5_000_000)
    _ = await stopPartWay(first, moved, at: 3_000_000)
    _ = await stopPartWay(first, folder, at: 15_000_000)
    _ = await stopPartWay(first, merged, at: 5_000_000, merge: true)
    expect(saved().map(\.name).sorted() == ["Left folder", "Merged", "left.bin", "moved.bin"], "remembers the four on the Mac: \(saved().map(\.name))")
    first.online = false  // usb2frame is closed

    // The original moves while usb2frame is closed, and a part it has no record of is on the Frame.
    // Parts older than a minute, so the look through the Frame finds them as well as the record does.
    try! files.removeItem(at: moved)
    let strayOriginal = make("stray.bin", bytes: 3_000_000)
    try! Data(contentsOf: strayOriginal).prefix(1_000_000).write(to: box.appendingPathComponent(".frame-drop-partial/stray.bin"))
    for path in try! files.subpathsOfDirectory(atPath: box.path) where path.contains(".frame-drop-partial/") {
        try! files.setAttributes([.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: box.appendingPathComponent(path).path)
    }
    let kept = size(box.appendingPathComponent(".frame-drop-partial/left.bin"))

    let second = launch()
    second.online = true
    await wait(10) { second.items.count >= 5 }
    try? await Task.sleep(for: .milliseconds(300))
    func back(_ name: String) -> Transfer? { second.items.first { $0.name == name } }
    expect(second.items.count == 5, "brings back five, each once: \(second.items.map(\.name))")
    guard let left = back("left.bin"), let gone = back("moved.bin"), let leftFolder = back("Left folder"),
          let mergedBack = back("Merged"), let stray = back("stray.bin") else { return expect(false, "brings back each one") }
    expect(second.items.allSatisfy { $0.phase == .stopped } && !second.canClear, "waiting for an answer, and Clear Finished leaves them")
    expect(left.unfinished == .init(onFrame: kept, knowsOriginal: true) && left.canResume, "a file can be resumed: \(String(describing: left.unfinished)), \(kept) on the Frame")
    expect(gone.unfinished?.knowsOriginal == true && !gone.canResume, "not if its original moved")
    expect(leftFolder.isFolder && (leftFolder.unfinished?.onFrame ?? 0) >= 10_000_000 && leftFolder.canResume, "a folder: \(String(describing: leftFolder.unfinished))")
    expect(mergedBack.wasMerged && mergedBack.canResume, "a folder that went into one already there")
    expect(stray.unfinished == .init(onFrame: 1_000_000, knowsOriginal: false) && !stray.canResume
           && stray.destination == box.path, "a part with no record shows, but can't be resumed")
    expect(saved().count == 4, "still remembers the four while they're listed")

    // Moved while usb2frame is open: Resume doesn't start, and it asks for the original instead.
    let elsewhere = source.appendingPathComponent("moved away.bin")
    try! files.moveItem(at: file, to: elsewhere)
    expect(!second.resume(left) && !left.canResume && left.phase == .stopped && left.unfinished != nil,
           "Resume notices the original was moved, and offers Find Original")
    try! files.moveItem(at: elsewhere, to: file)
    second.checkOriginals()
    expect(left.canResume, "and offers Resume again once it's back")
    expect(second.resume(left), "Resume starts")
    await wait { left.isFinished }
    expect(left.phase == .done && left.resumeFrom == kept && same(file, box.appendingPathComponent("left.bin")),
           "Resume picks up from \(left.resumeFrom) bytes: \(left.phase)")
    expect(!second.locate(stray, at: file), "Find Original won't take a file with another name")
    expect(second.locate(stray, at: strayOriginal), "takes one with the same name")
    let found = second.items.first { $0.name == "stray.bin" }!
    await wait { found.isFinished }
    expect(found.phase == .done && found.resumeFrom == 1_000_000 && same(strayOriginal, box.appendingPathComponent("stray.bin")),
           "and resumes from it, from \(found.resumeFrom) bytes: \(found.phase)")
    for item in [gone, leftFolder, mergedBack] { second.discard(item) }
    await wait(10) { !files.fileExists(atPath: box.appendingPathComponent(".frame-drop-partial").path)
        && !files.fileExists(atPath: box.appendingPathComponent("Left folder").path)
        && !files.fileExists(atPath: box.appendingPathComponent("Merged/.frame-drop-partial").path) }
    expect(second.items.count == 2, "Delete from Frame takes them off the list")
    expect(!files.fileExists(atPath: box.appendingPathComponent(".frame-drop-partial").path), "deletes the parts of single files")
    expect(!files.fileExists(atPath: box.appendingPathComponent("Left folder").path), "deletes a folder it made, finished files too")
    let rest = (try? files.contentsOfDirectory(atPath: box.appendingPathComponent("Merged").path)) ?? []
    expect(rest.sorted() == ["a.bin", "keep.txt"] || rest.sorted() == ["keep.txt"],
           "leaves what else is in a folder it merged into, deleting only the unfinished part: \(rest.sorted())")
    expect(saved().isEmpty, "remembers nothing once they're dealt with: \(saved().map(\.name))")

    let third = launch()
    third.online = true
    try? await Task.sleep(for: .seconds(1.5))
    expect(third.items.isEmpty, "nothing comes back the next time")
    try? files.removeItem(at: box)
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
    print("Picking up where it stopped")
    func onFrame(_ script: String) async -> String {
        await ssh.command("cd \(shellQuote(temp)) && { \(script); }", "test").output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func partial(_ name: String) async -> Int64 {
        for _ in 0..<25 {
            if let bytes = Int64(await onFrame("wc -c < \(shellQuote(".frame-drop-partial/" + name)) 2>/dev/null || echo 0")), bytes > 0 { return bytes }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return 0
    }
    func matches(_ url: URL, _ name: String) async -> Bool {
        let mac = Process()
        mac.executableURL = URL(fileURLWithPath: "/usr/bin/shasum")
        mac.arguments = ["-a", "256", url.path]
        let here = await run(mac, "test").output.prefix(64), there = await onFrame("sha256sum \(shellQuote(name))").prefix(64)
        return here.count == 64 && here == there
    }
    let noHiddenFolder = "[ ! -e .frame-drop-partial ] && echo gone"

    let stopped = make("stopped.bin", bytes: 300_000_000)
    queue.add([stopped], to: temp)
    let first = queue.items.last!
    await wait(60) { first.sent > 120_000_000 }
    queue.stop(first)
    await wait { !queue.isBusy }
    let kept = await partial("stopped.bin")
    expect(kept > 100_000_000, "the Frame keeps what arrived: \(kept / 1_000_000) MB")
    start = Date()
    queue.retry(first)
    await wait(60) { first.isFinished }
    expect(first.phase == .done && first.resumeFrom == kept,
           "picks up from \(first.resumeFrom / 1_000_000) MB, done in \(String(format: "%.1f", Date().timeIntervalSince(start))) s: \(first.phase)")
    expect(await matches(stopped, "stopped.bin"), "matches the original")
    expect(await onFrame(noHiddenFolder) == "gone", "the hidden folder is gone")

    print("Cable pulled while the Frame was receiving")
    // Its own connection, frozen while the Mac's side is killed, leaves rsync on the Frame waiting the way a pulled cable does.
    let pulled = make("pulled.bin", bytes: 300_000_000)
    let freeze = Process()
    freeze.executableURL = URL(fileURLWithPath: "/bin/sh")
    freeze.arguments = ["-c", """
        /usr/bin/rsync -rlptW --partial-dir=.frame-drop-partial -e \(shellQuote("\(ssh.executable) -F \(shellQuote(ssh.configPath)) -o ControlPath=none")) \
          \(shellQuote(pulled.path)) \(shellQuote("\(SSH.host):\(shellQuote(temp + "/"))")) >/dev/null 2>&1 &
        r=$!; sleep 5; c=$(pgrep -P $r -x ssh) && kill -STOP $c && kill -KILL $r && echo $c
        """]
    let frozen = await run(freeze, "test").output.trimmingCharacters(in: .whitespacesAndNewlines)
    let waiting = await onFrame("pgrep -f '^rsync --server.*[.]frame-drop-partial' | wc -l; find . -name '*pulled*' -size +50M -printf '%p %s\\n'")
    let lines = waiting.split(separator: "\n")
    expect(!frozen.isEmpty && (Int(lines.first ?? "") ?? 0) > 0 && lines.count == 2,
           "rsync on the Frame is left waiting, holding its part: \(lines)")
    start = Date()
    queue.add([pulled], to: temp)
    let second = queue.items.last!
    await wait(60) { second.isFinished }
    expect(second.phase == .done && second.resumeFrom > 100_000_000,
           "stops it, then picks up from \(second.resumeFrom / 1_000_000) MB, done in \(String(format: "%.1f", Date().timeIntervalSince(start))) s: \(second.phase)")
    expect(await matches(pulled, "pulled.bin"), "matches the original")
    expect(await onFrame("pgrep -f '^rsync --server.*[.]frame-drop-partial' | wc -l; ls -A | grep -c '^[.]pulled' || true; \(noHiddenFolder)") == "0\n0\ngone",
           "nothing left waiting or hidden")
    if let pid = pid_t(frozen) { Darwin.kill(pid, SIGKILL) }

    print("Cable pulled on the shared connection")
    // Freezing the shared connection is the nearest thing to pulling the cable: nothing moves either way, and rsync
    // on the Frame is left waiting. Plugging back in opens a new one while the old one is still stuck, which is how
    // the Frame sees it until it gives up on the old one about 25 seconds later.
    let cable = make("cable.bin", bytes: 300_000_000)
    queue.add([cable], to: temp)
    let fourth = queue.items.last!
    await wait(60) { fourth.sent > 100_000_000 }
    let findMaster = Process(), masterOut = Pipe()
    findMaster.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    findMaster.arguments = ["-P", String(getpid()), "-f", " -M -N "]
    findMaster.standardOutput = masterOut
    try? findMaster.run()
    findMaster.waitUntilExit()
    let master = pid_t(String(decoding: masterOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").first ?? "")
    if let master { Darwin.kill(master, SIGSTOP) }
    queue.online = false
    expect(master != nil && fourth.isPaused && queue.isPaused, "shows as paused at once: \(fourth.phase)")
    try? await Task.sleep(for: .seconds(2))
    ssh.openSharedConnection()
    queue.online = true
    start = Date()
    await wait(10) { fourth.isFinished }
    if let master { Darwin.kill(master, SIGCONT) }  // it was told to quit when the new one opened, and now does
    await wait(60) { fourth.isFinished }
    expect(fourth.phase == .done && fourth.resumeFrom > 50_000_000,
           "picks up from \(fourth.resumeFrom / 1_000_000) MB once it's back, done in \(String(format: "%.1f", Date().timeIntervalSince(start))) s: \(fourth.phase)")
    expect(await matches(cable, "cable.bin"), "matches the original")
    expect(await onFrame("pgrep -f '^rsync --server.*[.]frame-drop-partial' | wc -l; \(noHiddenFolder)") == "0\ngone",
           "nothing left waiting or hidden")

    print("Taking a stopped send off the list")
    let dropped = make("dropped.bin", bytes: 300_000_000)
    queue.add([dropped], to: temp)
    let third = queue.items.last!
    await wait(60) { third.sent > 80_000_000 }
    queue.stop(third)
    await wait { !queue.isBusy }
    let firstPart = await partial("dropped.bin")
    queue.retry(third)
    await wait(60) { third.phase == .sending && third.sent > firstPart + 60_000_000 }
    queue.stop(third)
    await wait { !queue.isBusy }
    try? await Task.sleep(for: .seconds(1))
    let secondPart = await partial("dropped.bin")
    expect(firstPart > 0 && secondPart > firstPart,
           "keeps its part while it's listed, after picking up too: \(firstPart / 1_000_000) then \(secondPart / 1_000_000) MB")
    queue.remove(third)
    var after = ""
    for _ in 0..<25 where after != "gone" {
        try? await Task.sleep(for: .milliseconds(200))
        after = await onFrame(noHiddenFolder + " || true")
    }
    let underRealName = await onFrame("[ -e dropped.bin ] && echo there || echo absent")
    expect(after == "gone" && underRealName == "absent", "deletes its part once it's off the list")

    print("Unfinished sends after usb2frame is reopened")
    queue.unfinishedFile = root.appendingPathComponent("Unfinished sends.json")
    let behind = make("left behind.bin", bytes: 200_000_000)
    queue.add([behind], to: temp)
    let behindItem = queue.items.last!
    await wait(60) { behindItem.sent > 60_000_000 }
    queue.stop(behindItem)
    await wait { !queue.isBusy }
    let behindKept = await partial("left behind.bin")
    // A part with no record that isn't the start of its original. The Frame's rsync checks the whole file
    // when adding to one, so it should notice and send it again in full.
    let wrong = make("wrong.bin", bytes: 30_000_000)
    _ = await onFrame("head -c 5000000 /dev/zero > .frame-drop-partial/wrong.bin && touch -d '10 minutes ago' .frame-drop-partial/wrong.bin")
    let reopened = TransferQueue(ssh: ssh)
    reopened.unfinishedFile = queue.unfinishedFile
    reopened.searchRoot = temp
    reopened.headset = queue.headset
    reopened.online = true
    await wait(15) { reopened.items.count >= 2 }
    let behindBack = reopened.items.first { $0.name == "left behind.bin" }, wrongBack = reopened.items.first { $0.name == "wrong.bin" }
    expect(reopened.items.count == 2 && behindBack?.unfinished == .init(onFrame: behindKept, knowsOriginal: true)
           && wrongBack?.unfinished == .init(onFrame: 5_000_000, knowsOriginal: false),
           "finds both: \(reopened.items.map { "\($0.name) \(String(describing: $0.unfinished))" }), \(behindKept) kept")
    if let behindBack, let wrongBack {
        reopened.resume(behindBack)
        await wait(60) { behindBack.isFinished }
        expect(behindBack.phase == .done && behindBack.resumeFrom == behindKept, "Resume picks up from \(behindBack.resumeFrom / 1_000_000) MB: \(behindBack.phase)")
        expect(await matches(behind, "left behind.bin"), "matches the original")
        reopened.locate(wrongBack, at: wrong)
        let found = reopened.items.first { $0.name == "wrong.bin" }!
        await wait(60) { found.isFinished }
        expect(found.phase == .done && found.resumeFrom == 5_000_000, "Find Original resumes from the part: \(found.phase)")
        expect(await matches(wrong, "wrong.bin"), "a part that didn't match is sent again, so the file matches the original")
    }
    reopened.online = false

    // Quit part-way, the way usb2frame does when it closes, and opened again at once.
    let quitting = make("quit part-way.bin", bytes: 200_000_000)
    queue.add([quitting], to: temp)
    let quitItem = queue.items.last!
    await wait(60) { quitItem.sent > 60_000_000 }
    queue.stopAll()
    let quick = TransferQueue(ssh: ssh)
    quick.unfinishedFile = queue.unfinishedFile
    quick.searchRoot = temp
    quick.headset = queue.headset
    quick.online = true
    await wait(15) { quick.items.contains { $0.name == "quit part-way.bin" } }
    let quickBack = quick.items.first { $0.name == "quit part-way.bin" }
    expect((quickBack?.unfinished?.onFrame ?? 0) > 50_000_000, "opened again straight away, it still finds the part: \(String(describing: quickBack?.unfinished))")
    if let quickBack {
        quick.resume(quickBack)
        await wait(60) { quickBack.isFinished }
        expect(quickBack.phase == .done && quickBack.resumeFrom > 50_000_000, "and picks up from \(quickBack.resumeFrom / 1_000_000) MB: \(quickBack.phase)")
        expect(await matches(quitting, "quit part-way.bin"), "matches the original")
    }
    quick.online = false
    queue.unfinishedFile = nil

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
        HeadsetStore(folder: root.appendingPathComponent("\(name) support/usb2frame"))
    }

    print("The folder from before the rename")
    let support = root.appendingPathComponent("renamed support"), old = support.appendingPathComponent("Frame Drop")
    try! files.createDirectory(at: old, withIntermediateDirectories: true)
    try! "key".write(to: old.appendingPathComponent("id_rsa"), atomically: true, encoding: .utf8)
    try! "frame-drop ssh-ed25519 AAAA steamos\n".write(to: old.appendingPathComponent("headsets"), atomically: true, encoding: .utf8)
    let moved = AppFolder.prepare(in: support)
    expect(moved.lastPathComponent == "usb2frame" && !files.fileExists(atPath: old.path)
           && (try? String(contentsOf: moved.appendingPathComponent("id_rsa"), encoding: .utf8)) == "key",
           "moves the Frame Drop folder, key and all, to usb2frame")
    expect(HeadsetStore(folder: moved).paired == [Headset(hostKey: "ssh-ed25519 AAAA")], "and still knows the headset paired before")
    try! files.createDirectory(at: old, withIntermediateDirectories: true)
    expect(AppFolder.prepare(in: support).path == moved.path && files.fileExists(atPath: old.path)
           && files.fileExists(atPath: moved.appendingPathComponent("id_rsa").path),
           "leaves both alone once usb2frame has its own")
    let fresh = root.appendingPathComponent("new support")
    expect(AppFolder.prepare(in: fresh).lastPathComponent == "usb2frame" && !files.fileExists(atPath: fresh.path),
           "uses usb2frame on a Mac that never had Frame Drop")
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
    expect(first.name == "usb2frame@Test-Mac-s-Book", "shows the headset a plain name: \(first.name)")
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
