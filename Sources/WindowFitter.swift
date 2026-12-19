import SwiftUI

/// Makes the window taller when the list needs room, up to a limit, and gives back the height the
/// user chose once it doesn't. Any resize that didn't come from here counts as the user's choice.
struct WindowFitter: NSViewRepresentable {
    /// Height everything in the window would like, or nil when the list is empty.
    var contentHeight: CGFloat?
    var rows: Int
    var animated = true

    /// The tallest this makes the window, title bar included. The user can still drag it taller.
    static let tallest: CGFloat = 800
    static let duration = 0.3

    /// Keeps the top edge where it is, and moves up only if the bottom would leave the screen.
    /// `lift` is how far up it has been moved so far, so shrinking can undo that.
    static func place(_ frame: NSRect, height: CGFloat, lift: CGFloat, screen: NSRect?) -> (frame: NSRect, lift: CGFloat) {
        let height = min(height, screen?.height ?? height)
        let bottom = frame.maxY - lift - height
        let newLift = max(0, (screen?.minY ?? bottom) - bottom)
        return (NSRect(x: frame.minX, y: bottom + newLift, width: frame.width, height: height), newLift)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = AttachingView()
        view.onWindow = { [coordinator = context.coordinator] in coordinator.attach(to: $0) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        DispatchQueue.main.async { coordinator.fit(contentHeight, rows: rows, animated: animated) }
    }

    final class AttachingView: NSView {
        var onWindow: ((NSWindow) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindow?(window) }
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        private weak var window: NSWindow?
        private var userHeight: CGFloat = 0
        private var lift: CGFloat = 0
        private var goal: NSRect?  // where the window is headed while it animates
        private var animations = 0
        private var rows = 0
        private var mayShrink = false
        private var latest: (contentHeight: CGFloat?, animated: Bool) = (nil, true)

        func attach(to window: NSWindow) {
            guard window !== self.window else { return }
            NotificationCenter.default.removeObserver(self)
            self.window = window
            userHeight = window.frame.height
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: window)
            center.addObserver(self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: window)
            center.addObserver(self, selector: #selector(restore), name: NSWindow.willCloseNotification, object: window)
            center.addObserver(self, selector: #selector(restore), name: NSApplication.willTerminateNotification, object: nil)
        }

        @objc private func resized() {
            guard animations == 0, let window else { return }
            userHeight = window.frame.height
            lift = 0
        }

        @objc private func moved() { if animations == 0 { lift = 0 } }

        /// macOS remembers the window's size for next time, so leave it at the user's own.
        @objc private func restore() { move(to: userHeight, animated: false) }

        func fit(_ contentHeight: CGFloat?, rows newRows: Int, animated: Bool) {
            latest = (contentHeight, animated)
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            // Rows change height as they go from sending to done. Only removing rows makes the window
            // smaller, so it doesn't wobble with each file.
            let rowsChanged = newRows != rows
            if rowsChanged { mayShrink = newRows < rows }
            rows = newRows
            // Let a running animation finish unless rows came or went. It checks again at the end.
            // (inLiveResize is also true during our own animations, so it only means the user here.)
            guard animations == 0 ? !window.inLiveResize : rowsChanged else { return }
            let titleBar = window.frame.height - window.contentLayoutRect.height
            let wanted = contentHeight.map { min($0 + titleBar, WindowFitter.tallest) } ?? 0
            let height = max(userHeight, wanted.rounded(.up))
            let now = (goal ?? window.frame).height
            if height > now + 1 || (mayShrink && height < now - 1) { move(to: height, animated: animated) }
        }

        private func move(to height: CGFloat, animated: Bool) {
            guard let window else { return }
            let current = goal ?? window.frame
            let screen = window.screen?.visibleFrame
            let placed = WindowFitter.place(current, height: height, lift: lift, screen: screen)
            guard placed.frame != current else { return }
            goal = placed.frame
            lift = placed.lift
            animations += 1
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? WindowFitter.duration : 0
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                if animated { window.animator().setFrame(placed.frame, display: true) }
                else { window.setFrame(placed.frame, display: true) }
            } completionHandler: {
                MainActor.assumeIsolated {
                    self.animations -= 1
                    guard self.animations == 0 else { return }
                    self.goal = nil
                    self.fit(self.latest.contentHeight, rows: self.rows, animated: self.latest.animated)
                }
            }
        }
    }
}

/// Makes a sheet grow and shrink smoothly from its bottom edge. macOS centers a sheet again each time its
/// height changes, so on its own it grows both ways, in one jump.
struct GrowsDownward: ViewModifier {
    /// Whatever changes the height should use this too, so the sheet and its contents move together.
    static let animation = Animation.smooth(duration: 0.25)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
                withAnimation(height == 0 || reduceMotion ? nil : Self.animation) { height = new }
            }
            .modifier(Height(height: height))
            .background(SheetTopKeeper())
    }

    /// Passes on every height along the way, so the sheet's window follows the animation.
    private struct Height: ViewModifier, Animatable {
        var height: CGFloat
        var animatableData: CGFloat {
            get { height }
            set { height = newValue }
        }
        func body(content: Content) -> some View { content.frame(height: height > 0 ? height : nil, alignment: .top) }
    }
}

/// Keeps a sheet's top edge where it opened. A sheet can't be moved directly, but macOS asks the main window's
/// delegate where to put it. That delegate is SwiftUI's, so this stands in for it while the sheet is open and
/// passes everything else along.
private struct SheetTopKeeper: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = WindowFitter.AttachingView()
        view.onWindow = { [coordinator = context.coordinator] in coordinator.attach(to: $0) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.stepAside() }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        private weak var sheet: NSWindow?
        private weak var parent: NSWindow?
        nonisolated(unsafe) private weak var usual: (any NSWindowDelegate)?
        private var parentSize = NSSize.zero

        func attach(to window: NSWindow) {
            guard sheet == nil else { return }
            sheet = window
            NotificationCenter.default.addObserver(self, selector: #selector(opened), name: NSWindow.didMoveNotification, object: window)
        }

        @objc private func opened() {
            guard parent == nil, let sheet, let window = sheet.sheetParent else { return }
            NotificationCenter.default.removeObserver(self)
            parent = window
            usual = window.delegate
            parentSize = window.frame.size
            window.delegate = self
            NotificationCenter.default.addObserver(self, selector: #selector(stepAside), name: NSWindow.didEndSheetNotification, object: window)
        }

        @objc func stepAside() {
            NotificationCenter.default.removeObserver(self)
            if let parent, parent.delegate === self { parent.delegate = usual }
            parent = nil
        }

        func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
            guard sheet === self.sheet else { return usual?.window?(window, willPositionSheet: sheet, using: rect) ?? rect }
            // Center it as usual when the main window was resized. Otherwise its own height is about to change.
            guard window.frame.size == parentSize else { parentSize = window.frame.size; return rect }
            return NSRect(x: rect.minX, y: sheet.frame.maxY - window.frame.minY, width: rect.width, height: rect.height)
        }

        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || usual?.responds(to: selector) == true
        }
        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
            usual?.responds(to: selector) == true ? usual : super.forwardingTarget(for: selector)
        }
    }
}
