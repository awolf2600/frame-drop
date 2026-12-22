// Records the pictures in docs/ by running usb2frame's own windows against a stand-in headset.
// scripts/make-screenshots.sh builds and runs this. The windows sit far off to the side of the screen,
// so nothing shows while it records.
//
// The pointer, the file being dragged and the clicks are simulated, but everything they set off is
// the app's real code: the drop goes through SwiftUI's drop handling, and files are really copied with rsync.
import SwiftUI
import UniformTypeIdentifiers

@main
enum Screenshots {
    static func main() {
        setbuf(stdout, nil)
        let arguments = CommandLine.arguments
        guard arguments.count >= 4 else {
            print("Usage: screenshots <frames folder> <stand-in ssh> <pictures folder> [only these, like drop-light]")
            exit(2)
        }
        Task { @MainActor in
            await Studio(work: URL(fileURLWithPath: arguments[1]), fakeSSH: arguments[2],
                         pictures: URL(fileURLWithPath: arguments[3]), only: Set(arguments.dropFirst(4))).run()
            exit(0)
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.run()
    }
}

/// A window that's drawn as if it were in front, and is allowed to sit off the screen.
final class StageWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasKeyAppearance() -> Bool { true }
    @objc func _hasMainAppearance() -> Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    var pointer: NSPoint?
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer ?? super.mouseLocationOutsideOfEventStream }

    static let offscreen = NSPoint(x: -30000, y: 0)

    convenience init<Content: View>(_ title: String, size: NSSize, dark: Bool, content: Content) {
        self.init(contentRect: NSRect(origin: Self.offscreen, size: size),
                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        self.title = title
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        contentView = NSHostingView(rootView: content.environment(\.controlActiveState, .key)
            .frame(width: size.width, height: size.height))
        setFrameOrigin(Self.offscreen)
        orderFront(nil)
    }

    func picture() -> CGImage {
        let frame = contentView!.superview!
        let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)!
        frame.cacheDisplay(in: frame.bounds, to: rep)
        return rep.cgImage!
    }
}

/// Stands in for a file being dragged from Finder.
final class Drag: NSObject, NSDraggingInfo {
    let window: NSWindow
    let board = NSPasteboard(name: .init("usb2frame-screenshots"))
    var location = NSPoint.zero

    init(window: NSWindow, files: [URL]) {
        self.window = window
        board.clearContents()
        board.writeObjects(files as [NSURL])
    }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .link, .generic, .move] }
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { location }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {
        var stop: ObjCBool = false
        for (index, item) in (board.readObjects(forClasses: classes, options: searchOptions) ?? []).enumerated() {
            guard let writer = item as? NSPasteboardWriting else { continue }
            block(NSDraggingItem(pasteboardWriter: writer), index, &stop)
            if stop.boolValue { break }
        }
    }
}

/// An image to draw over the window, with the point in it that goes where the pointer is.
struct Sprite: @unchecked Sendable {
    var image: CGImage
    var size: CGSize
    /// From the top left, like NSCursor's hot spot.
    var anchor: CGPoint

    @MainActor init(_ image: NSImage, anchor: CGPoint) {
        size = image.size
        self.anchor = anchor
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        self.image = rep.cgImage!
    }

    @MainActor static let arrow = Sprite(NSCursor.arrow.image, anchor: NSCursor.arrow.hotSpot)
    @MainActor static let copy = Sprite(NSCursor.dragCopy.image, anchor: NSCursor.dragCopy.hotSpot)

    /// What Finder shows while a file is dragged: its icon and name, a little see-through.
    @MainActor static func dragged(_ file: URL) -> Sprite {
        let icon = NSWorkspace.shared.icon(forFile: file.path)
        let name = NSAttributedString(string: file.lastPathComponent, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white])
        let label = name.size(), width = max(64, label.width + 12), height = 64 + 4 + label.height + 4
        let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            NSGraphicsContext.current?.cgContext.setAlpha(0.8)
            icon.draw(in: NSRect(x: (width - 64) / 2, y: 0, width: 64, height: 64))
            let pill = NSRect(x: (width - label.width - 12) / 2, y: 68, width: label.width + 12, height: label.height + 4)
            NSColor.systemBlue.setFill()
            NSBezierPath(roundedRect: pill, xRadius: 5, yRadius: 5).fill()
            name.draw(at: NSPoint(x: pill.minX + 6, y: pill.minY + 2))
            return true
        }
        return Sprite(image, anchor: CGPoint(x: width / 2, y: 28))
    }
}

/// One frame's worth of everything that's drawn, handed to a background queue to put together.
struct Frame: @unchecked Sendable {
    var window: CGImage
    var windowSize: CGSize
    var sheet: (image: CGImage, rect: CGRect)?
    var sprites: [(Sprite, CGPoint)]
}

enum Compositor {
    static let margin: CGFloat = 48, scale: CGFloat = 2, radius: CGFloat = 16

    static func draw(_ frame: Frame, dark: Bool) -> CGImage {
        let size = CGSize(width: frame.windowSize.width + margin * 2, height: frame.windowSize.height + margin * 2)
        let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        func shadowed(_ rect: CGRect, radius: CGFloat, _ image: CGImage, strength: CGFloat) {
            let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -16), blur: 50, color: CGColor(gray: 0, alpha: dark ? 0.6 : strength))
            context.addPath(shape)
            context.setFillColor(dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 1, alpha: 1))
            context.fillPath()
            context.restoreGState()
            context.saveGState()
            context.addPath(shape)
            context.clip()
            context.draw(image, in: rect)
            context.restoreGState()
            context.addPath(shape)
            context.setStrokeColor(CGColor(gray: dark ? 1 : 0, alpha: dark ? 0.2 : 0.12))
            context.setLineWidth(0.5)
            context.strokePath()
        }
        shadowed(CGRect(origin: CGPoint(x: margin, y: margin), size: frame.windowSize), radius: radius, frame.window, strength: 0.3)
        if let sheet = frame.sheet {
            shadowed(sheet.rect.offsetBy(dx: margin, dy: margin), radius: 24, sheet.image, strength: 0.25)
        }
        for (sprite, point) in frame.sprites {
            let origin = CGPoint(x: margin + point.x - sprite.anchor.x, y: margin + point.y - (sprite.size.height - sprite.anchor.y))
            context.draw(sprite.image, in: CGRect(origin: origin, size: sprite.size))
        }
        return context.makeImage()!
    }

    static func save(_ image: CGImage, to url: URL) {
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        try! data.write(to: url)
    }
}

/// A usb2frame window with a stand-in headset behind it.
@MainActor
final class Stage {
    let window: StageWindow
    let queue: TransferQueue
    let link: FrameLink
    let home: String
    let dark: Bool
    var host: NSView { window.contentView! }

    init(folder: URL, fakeSSH: String, dark: Bool) {
        self.dark = dark
        home = folder.appendingPathComponent("home").path
        try? FileManager.default.removeItem(at: folder)
        try! FileManager.default.createDirectory(atPath: home + "/Downloads", withIntermediateDirectories: true)
        let ssh = SSH(executable: fakeSSH)
        queue = TransferQueue(ssh: ssh)
        queue.isUnplugged = { false }
        queue.headset = "stand-in"
        queue.online = true
        queue.extraArguments = ["--bwlimit=40000"]  // about what the cable does, so the copies take as long as real ones
        // Its own folder, so nothing in the real one is read or moved.
        let store = HeadsetStore(folder: folder.appendingPathComponent("store"))
        link = FrameLink(ssh: ssh, store: store)
        link.home = home
        link.folders = [RemoteFolder(path: home + "/Downloads", freeBytes: 761_000_000_000)]
        link.battery = Battery(line: "BATTERY\t86\t0")
        link.state = .ready
        // 520 is the height the app opens at.
        window = StageWindow("usb2frame", size: NSSize(width: 440, height: 520), dark: dark, content:
            ContentView(link: link, queue: queue, pairing: Pairing(store: store), requests: WindowRequests()).tint(.blue))
    }

    /// Sends files without filming it, to set up a scene.
    func send(_ files: [URL]) async {
        queue.add(files, to: home + "/Downloads")
        while !queue.items.allSatisfy(\.isFinished) { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// Where something with this accessibility label is, in window coordinates.
    func find(_ label: String, in node: NSObject? = nil) -> NSRect? {
        // Read by name, since Swift can't tell AppKit's two versions of these apart.
        for case let element as NSObject in (node ?? host).value(forKey: "accessibilityChildren") as? [Any] ?? [] {
            let names = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].map { element.value(forKey: $0) as? String }
            if names.contains(label), let frame = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue {
                return window.convertFromScreen(frame)
            }
            if let found = find(label, in: element) { return found }
        }
        return nil
    }

    func settle() async {
        for _ in 0..<10 {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(40))
        }
    }
}

extension NSRect {
    var center: NSPoint { NSPoint(x: midX, y: midY) }
}

/// Films a stage, one frame at a time, while the pointer moves around it.
@MainActor
final class Recording {
    let stage: Stage
    let name: String
    let folder: URL
    static let framesPerSecond = 30.0

    private var times: [Double] = []
    private var start = Date()
    private let writer = OperationQueue()
    private(set) var pointer: NSPoint?
    private var look = Sprite.arrow
    private var carried: Sprite?
    private var drag: Drag?
    private var isDragInside = false
    private var isHoverInside = false

    init(_ stage: Stage, _ name: String, frames: URL) {
        self.stage = stage
        self.name = name
        folder = frames.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: folder)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        writer.maxConcurrentOperationCount = 6
    }

    private func shoot() {
        let window = stage.window
        let sheet = window.attachedSheet.map { sheet -> (CGImage, CGRect) in
            let frame = sheet.contentView!.superview!
            let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)!
            frame.cacheDisplay(in: frame.bounds, to: rep)
            return (rep.cgImage!, sheet.frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY))
        }
        var sprites: [(Sprite, CGPoint)] = []
        if let pointer {
            if let carried { sprites.append((carried, pointer)) }
            sprites.append((look, pointer))
        }
        let frame = Frame(window: window.picture(), windowSize: window.frame.size, sheet: sheet, sprites: sprites)
        let url = folder.appendingPathComponent(String(format: "%05d.png", times.count)), dark = stage.dark
        times.append(Date().timeIntervalSince(start))
        writer.addOperation { Compositor.save(Compositor.draw(frame, dark: dark), to: url) }
    }

    /// Waits for the next frame's turn, then takes it.
    private func tick() async {
        if times.isEmpty { start = Date() }
        let due = start.addingTimeInterval(Double(times.count) / Self.framesPerSecond)
        if due.timeIntervalSinceNow > 0 { try? await Task.sleep(for: .seconds(due.timeIntervalSinceNow)) }
        shoot()
    }

    func hold(_ seconds: Double) async {
        let end = Date().addingTimeInterval(seconds)
        repeat { await tick() } while Date() < end
    }

    /// Moves the pointer along a gentle curve, easing in and out.
    func glide(to target: NSPoint, seconds: Double, bend: CGFloat = 0.15) async {
        guard let from = pointer else { pointer = target; return await hold(seconds) }
        let bow = NSPoint(x: (from.x + target.x) / 2 - (target.y - from.y) * bend, y: (from.y + target.y) / 2 + (target.x - from.x) * bend)
        let began = Date()
        while true {
            let raw = min(1, Date().timeIntervalSince(began) / seconds), t = raw * raw * (3 - 2 * raw)
            let a = 1 - t
            move(to: NSPoint(x: a * a * from.x + 2 * a * t * bow.x + t * t * target.x,
                             y: a * a * from.y + 2 * a * t * bow.y + t * t * target.y))
            await tick()
            if raw >= 1 { break }
        }
    }

    func place(at point: NSPoint?) {
        if let point { move(to: point) } else { pointer = nil }
    }

    /// Tells the window where the pointer is, the way AppKit would.
    private func move(to point: NSPoint) {
        pointer = point
        stage.window.pointer = point
        let host = stage.host, inside = host.frame.contains(point)
        if let drag {
            drag.location = point
            let target = Self.dropView(in: host)
            if inside, !isDragInside {
                isDragInside = true
                look = target.draggingEntered(drag).isEmpty ? .arrow : .copy
            } else if inside {
                look = target.draggingUpdated(drag).isEmpty ? .arrow : .copy
            } else if isDragInside {
                isDragInside = false
                target.draggingExited(drag)
                look = .arrow
            }
            return
        }
        guard let area = host.trackingAreas.first(where: { $0.owner === host }) else { return }
        func event(_ type: NSEvent.EventType) -> NSEvent {
            type == .mouseMoved
                ? NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
                : NSEvent.enterExitEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0,
                                         trackingNumber: unsafeBitCast(area, to: Int.self), userData: nil)!
        }
        if inside, !isHoverInside { host.mouseEntered(with: event(.mouseEntered)) }
        if inside { host.mouseMoved(with: event(.mouseMoved)) }
        if !inside, isHoverInside { host.mouseExited(with: event(.mouseExited)) }
        isHoverInside = inside
    }

    private static func dropView(in view: NSView) -> NSView {
        func search(_ view: NSView) -> NSView? {
            if !view.registeredDraggedTypes.isEmpty { return view }
            return view.subviews.lazy.compactMap(search).first
        }
        return search(view)!
    }

    /// Picks up a file just outside the window, ready to drag in.
    func pickUp(_ file: URL, at point: NSPoint) {
        drag = Drag(window: stage.window, files: [file])
        carried = .dragged(file)
        isDragInside = false
        move(to: point)
    }

    func drop() {
        guard let drag else { return }
        let target = Self.dropView(in: stage.host)
        if target.prepareForDragOperation(drag), target.performDragOperation(drag) { target.concludeDragOperation(drag) }
        self.drag = nil
        carried = nil
        look = .arrow
        isHoverInside = false
        move(to: pointer!)
    }

    /// Presses whatever is under the pointer, holding it down for a moment so the press shows.
    func click() async {
        guard let point = pointer else { return }
        if let sheet = stage.window.attachedSheet {
            let local = NSPoint(x: point.x - (sheet.frame.minX - stage.window.frame.minX),
                                y: point.y - (sheet.frame.minY - stage.window.frame.minY))
            if let button = Self.button(at: local, in: sheet.contentView!) { return await press(button) }
        }
        if let button = Self.button(at: point, in: stage.host) { return await press(button) }
        // SwiftUI draws some buttons itself, and those take ordinary mouse events.
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: stage.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseDown ? 1 : 0)!
        }
        stage.window.sendEvent(event(.leftMouseDown))
        await hold(0.15)
        stage.window.sendEvent(event(.leftMouseUp))
    }

    private func press(_ button: NSButton) async {
        button.highlight(true)
        await hold(0.15)
        button.highlight(false)
        button.performClick(nil)
    }

    private static func button(at point: NSPoint, in view: NSView) -> NSButton? {
        // The point is in the window's coordinates, which are also those of the view's frame view.
        var hit = view.hitTest(point)
        while let current = hit, !(current is NSButton) { hit = current.superview }
        return hit as? NSButton
    }

    /// Where a button in the open sheet is, in the window's coordinates.
    func sheetButton(_ title: String) -> NSPoint? {
        guard let sheet = stage.window.attachedSheet else { return nil }
        func search(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.title == title { return button }
            return view.subviews.lazy.compactMap(search).first
        }
        guard let button = search(sheet.contentView!.superview!) else { return nil }
        let inSheet = button.convert(button.bounds, to: nil).center
        return NSPoint(x: inSheet.x + sheet.frame.minX - stage.window.frame.minX, y: inSheet.y + sheet.frame.minY - stage.window.frame.minY)
    }

    /// Waits for the frames to be written, and returns how long each one shows, in milliseconds.
    func finish(lastFrame: Double) -> [(URL, Int)] {
        writer.waitUntilAllOperationsAreFinished()
        let ends = times.dropFirst() + [times.last! + lastFrame]
        return zip(times, ends).enumerated().map { index, pair in
            (folder.appendingPathComponent(String(format: "%05d.png", index)), Int(((pair.1 - pair.0) * 1000).rounded()))
        }
    }
}

@MainActor
struct Studio {
    let work: URL
    let fakeSSH: String
    let pictures: URL
    /// Leave empty for everything.
    let only: Set<String>

    var mac: URL { work.appendingPathComponent("mac") }
    var frames: URL { work.appendingPathComponent("frames") }

    func run() async {
        // SwiftUI only describes its windows to assistive apps that ask for it. Stage.find needs those descriptions.
        NSApp.setValue(true, forKey: "accessibilityEnhancedUserInterface")
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXManualAccessibility"))
        try? FileManager.default.removeItem(at: mac)
        try! FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        for (name, megabytes) in [("Level pack.zip", 150), ("Trip to the coast.mp4", 412)] {
            try! Data(count: megabytes * 1_000_000).write(to: mac.appendingPathComponent(name))
        }
        // The stand-in headset reports the same free space as the window shows, instead of this Mac's.
        let tools = work.appendingPathComponent("bin")
        try! FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        let df = tools.appendingPathComponent("df")
        try! """
            #!/bin/sh
            echo 'Filesystem 1024-blocks Used Available Capacity Mounted on'
            echo '/dev/nvme0n1p8 975000000 231835938 743164062 24% /home'
            """.write(to: df, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: df.path)
        setenv("PATH", tools.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"), 1)

        for dark in [false, true] {
            let theme = dark ? "dark" : "light"
            func wanted(_ name: String) -> Bool { only.isEmpty || only.contains("\(name)-\(theme)") }
            CommandLog.shared.clear()
            var homes: [String] = []
            let scenes: [(String, (Stage) async -> Recording)] = [("drop", drop), ("conflict", conflict), ("delete", delete)]
            for (name, scene) in scenes where wanted(name) || wanted("commands") {
                let stage = Stage(folder: work.appendingPathComponent("\(name)-\(theme)"), fakeSSH: fakeSSH, dark: dark)
                homes.append(stage.home)
                record(await scene(stage), "\(name)-\(theme)")
            }
            if wanted("commands") {
                let mac = mac.path, ssh = fakeSSH, temporary = NSTemporaryDirectory()
                await commandsWindow(dark: dark, name: "commands-\(theme)") { text in
                    var text = text.replacingOccurrences(of: mac, with: "/Users/you/Downloads")
                        .replacingOccurrences(of: ssh, with: "/usr/bin/ssh")
                        .replacingOccurrences(of: temporary, with: "/var/folders/7x/k2m9q0zn5j1b3v8c4xw6tq0r0000gn/T/")
                        .replacingOccurrences(of: " --bwlimit=40000", with: "")  // only here to slow the recording down
                    for home in homes { text = text.replacingOccurrences(of: home, with: "/home/steamos") }
                    return text
                }
            }
        }
    }

    /// Writes the list of frames that img2webp turns into an animation.
    private func record(_ recording: Recording, _ name: String) {
        let shown = recording.finish(lastFrame: 1.0)
        let list = work.appendingPathComponent("\(name).args")
        let lines = ["-loop", "0", "-lossy", "-q", "85", "-m", "6"]
            + shown.flatMap { ["-d", String($0.1), $0.0.path] } + ["-o", pictures.appendingPathComponent("\(name).webp").path]
        try! lines.joined(separator: "\n").write(to: list, atomically: true, encoding: .utf8)
        print("  \(shown.count) frames, \(String(format: "%.1f", Double(shown.map(\.1).reduce(0, +)) / 1000)) seconds")
    }

    /// A file is dragged in, sent, and cleared away, ending where it started.
    private func drop(_ stage: Stage) async -> Recording {
        print("Recording drop-\(stage.dark ? "dark" : "light")")
        do {
            await stage.settle()
            let film = Recording(stage, "drop-\(stage.dark ? "dark" : "light")", frames: frames)
            let middle = stage.find("Drop files or folders here")!.center
            await film.hold(0.8)
            film.pickUp(mac.appendingPathComponent("Level pack.zip"), at: NSPoint(x: 520, y: -70))
            await film.glide(to: NSPoint(x: middle.x + 112, y: middle.y - 78), seconds: 1.2)
            await film.glide(to: NSPoint(x: middle.x + 98, y: middle.y - 90), seconds: 1.4, bend: 0.4)
            film.drop()
            await film.hold(0.4)
            await film.glide(to: NSPoint(x: 390, y: 70), seconds: 0.8)
            while stage.queue.isBusy { await film.hold(0.1) }
            await film.hold(1.4)
            await film.glide(to: stage.find("Clear Finished")!.center, seconds: 0.7)
            await film.hold(0.2)
            await film.click()
            await film.hold(0.7)
            await film.glide(to: NSPoint(x: 520, y: -70), seconds: 0.8)
            film.place(at: nil)
            await film.hold(0.3)
            return film
        }
    }

    /// The same name is already on the headset, so usb2frame asks, and Keep Both sends it under a new name.
    private func conflict(_ stage: Stage) async -> Recording {
        print("Recording conflict-\(stage.dark ? "dark" : "light")")
        do {
            let file = mac.appendingPathComponent("Level pack.zip")
            try! FileManager.default.copyItem(atPath: file.path, toPath: stage.home + "/Downloads/Level pack.zip")
            await stage.settle()
            let film = Recording(stage, "conflict-\(stage.dark ? "dark" : "light")", frames: frames)
            let middle = stage.find("Drop files or folders here")!.center
            await film.hold(0.5)
            film.pickUp(file, at: NSPoint(x: 520, y: -70))
            await film.glide(to: NSPoint(x: middle.x + 100, y: middle.y - 88), seconds: 1.1)
            await film.hold(0.5)
            film.drop()
            await film.hold(0.3)
            await film.glide(to: NSPoint(x: 400, y: 90), seconds: 0.6)
            while stage.find("Keep Both") == nil { await film.hold(0.1) }
            await film.hold(1.2)
            await film.glide(to: stage.find("Keep Both")!.center, seconds: 0.8)
            await film.hold(0.3)
            await film.click()
            await film.hold(0.3)
            await film.glide(to: NSPoint(x: 400, y: 90), seconds: 0.7)
            while stage.queue.isBusy { await film.hold(0.1) }
            await film.hold(2.0)
            return film
        }
    }

    /// The trash button lights up under the pointer, asks first, and deletes the copy on the headset.
    private func delete(_ stage: Stage) async -> Recording {
        print("Recording delete-\(stage.dark ? "dark" : "light")")
        do {
            let file = mac.appendingPathComponent("Trip to the coast.mp4")
            await stage.send([file])
            await stage.settle()
            let film = Recording(stage, "delete-\(stage.dark ? "dark" : "light")", frames: frames)
            await film.hold(0.6)
            film.place(at: NSPoint(x: 470, y: -40))
            let trash = stage.find("Delete Trip to the coast.mp4 from the Steam Frame")!.center
            await film.glide(to: trash, seconds: 1.1)
            await film.hold(0.8)
            await film.click()
            await film.hold(0.9)
            await film.glide(to: film.sheetButton("Delete")!, seconds: 0.8)
            await film.hold(0.4)
            await film.click()
            await film.hold(0.4)
            await film.glide(to: NSPoint(x: 360, y: 60), seconds: 0.7)
            while stage.queue.isBusy || stage.queue.items.contains(where: { $0.phase == .deleting }) { await film.hold(0.1) }
            await film.hold(2.0)
            return film
        }
    }

    /// The Commands window, showing what the scenes ran, with this Mac's folders swapped for ordinary ones.
    private func commandsWindow(dark: Bool, name: String, rewrite: (String) -> String) async {
        print("Picturing \(name)")
        CommandLog.shared.entries = CommandLog.shared.entries.map { entry in
            CommandLog.Entry(id: entry.id, purpose: rewrite(entry.purpose), command: rewrite(entry.command),
                             remoteScript: entry.remoteScript.map(rewrite), time: entry.time, state: entry.state,
                             output: rewrite(entry.output), count: entry.count)
        }
        let window = StageWindow("Commands", size: NSSize(width: 720, height: 460), dark: dark,
                                 content: CommandsView(log: .shared).tint(.blue))
        for _ in 0..<15 { window.contentView!.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(40)) }
        let frame = Frame(window: window.picture(), windowSize: window.frame.size, sheet: nil, sprites: [])
        Compositor.save(Compositor.draw(frame, dark: dark), to: pictures.appendingPathComponent("\(name).png"))
        window.orderOut(nil)
    }
}
