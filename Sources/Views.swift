import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var link: FrameLink
    @ObservedObject var queue: TransferQueue
    @ObservedObject var pairing: Pairing
    @ObservedObject var requests: WindowRequests
    @AppStorage("destination") private var savedDestination = ""
    @AppStorage("customFolders") private var customFolders = ""
    /// Something is being dragged over the window.
    @State private var isDragOver = false
    private var isTargeted: Bool { isDragOver && canSend }
    @State private var isChoosingFiles = false
    @State private var isTypingFolder = false
    @State private var finderProblem: (title: String, message: String)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var topHeight: CGFloat = 0
    @State private var listHeight: CGFloat = 0

    private static let margin: CGFloat = 16, spacing: CGFloat = 14, dropAreaHeight: CGFloat = 170, listTitleHeight: CGFloat = 18, listSpacing: CGFloat = 6
    private static let shortestRow: CGFloat = 50, listOverhang: CGFloat = 8

    /// The height that would show every transfer without scrolling.
    private var idealHeight: CGFloat? {
        guard !queue.items.isEmpty else { return nil }
        return Self.margin * 2 + topHeight + Self.spacing * 2 + Self.dropAreaHeight
            + Self.listTitleHeight + Self.listSpacing
            // New rows take a moment to be measured, so count them too.
            + max(listHeight, CGFloat(queue.items.count) * Self.shortestRow)
    }

    /// For the drop area and the list making room for each other.
    private var layoutAnimation: Animation? { reduceMotion ? nil : .smooth(duration: 0.3) }

    private var extraFolders: [String] {
        customFolders.split(separator: "\n").map(String.init).filter { path in !link.folders.contains { $0.path == path } }
    }

    /// The saved folder if it still exists, otherwise Downloads, otherwise whatever there is.
    private var destination: String? {
        let known = link.folders.map(\.path) + extraFolders
        if known.contains(savedDestination) { return savedDestination }
        return known.first { $0 == link.home + "/Downloads" } ?? known.first
    }

    var body: some View {
        VStack(spacing: Self.spacing) {
            VStack(spacing: Self.spacing) {
                HStack(alignment: .top) {
                    StatusHeader(state: link.state, freeBytes: freeBytes, battery: link.battery)
                    Button { openWindow(id: "commands") } label: { Image(systemName: "terminal") }
                        .buttonStyle(.borderless).help("Show the commands Frame Drop runs")
                        .accessibilityLabel("Show the commands Frame Drop runs")
                }
                if !link.folders.isEmpty { destinationRow }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topHeight = $0 }
            dropArea
            if !queue.items.isEmpty {
                // Gone quickly, so the growing drop area doesn't slide over it.
                transferList.transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
        }
        .animation(layoutAnimation, value: queue.items.isEmpty)
        .padding(Self.margin)
        .background(WindowFitter(contentHeight: idealHeight, rows: queue.items.count, animated: !reduceMotion))
        .frame(minWidth: 380, maxWidth: .infinity, minHeight: 360, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in canSend && send(urls) } isTargeted: { isDragOver = $0 }
        .fileImporter(isPresented: $isChoosingFiles, allowedContentTypes: [.item, .folder],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { _ = send(urls) }
        }
        .task(id: requests.filesFromFinder.isEmpty) { await sendFilesFromFinder() }
        .alert(finderProblem?.title ?? "", isPresented: Binding(get: { finderProblem != nil }, set: { if !$0 { finderProblem = nil } })) {
            Button("OK") {}
        } message: {
            Text(finderProblem?.message ?? "")
        }
        .onDisappear {  // closing the main window quits the app
            dismissWindow(id: "commands")
            dismissWindow(id: "updates")
            dismissWindow(id: "help")
            dismissWindow(id: "settings")
        }
        .sheet(isPresented: $pairing.isPresented) { PairingSheet(pairing: pairing, onRetry: pair) }
        .sheet(isPresented: $isTypingFolder) {
            FolderSheet(link: link, onChoose: choose)
        }
        .sheet(isPresented: $requests.isNamingFolder) {
            if let destination {
                NewFolderSheet(link: link, choices: folderChoices, parent: destination, onCreate: choose)
            }
        }
    }

    private func choose(_ path: String) {
        if !link.folders.contains(where: { $0.path == path }), !extraFolders.contains(path) {
            customFolders += (customFolders.isEmpty ? "" : "\n") + path
        }
        savedDestination = path
    }

    private var canSend: Bool { link.state == .ready && destination != nil }

    private func pair() { pairing.start { link.address } }

    private var freeBytes: Int64? {
        guard link.state == .ready, let destination else { return nil }
        return (link.folders.first { $0.path == destination } ?? link.folders.first { $0.path == link.home })?.freeBytes
    }

    private func send(_ urls: [URL]) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard let destination, !files.isEmpty else { return false }
        queue.add(files, to: destination)
        return true
    }

    /// Files from Finder's Send to Steam Frame go where a drop would. Waits a moment if the headset
    /// is on its way to connecting, which it may be if Frame Drop was opened to send them.
    private func sendFilesFromFinder() async {
        guard !requests.filesFromFinder.isEmpty else { return }
        let end = Date().addingTimeInterval(10)
        while !Task.isCancelled {
            if canSend {
                _ = send(requests.filesFromFinder)
                requests.filesFromFinder = []
                return
            }
            let justOpened = Date().timeIntervalSince(requests.opened) < 8
            let worthWaiting = switch link.state {
            case .connecting, .waitingForNetwork, .ready: true
            case .unplugged, .quiet: justOpened
            case .needsPairing, .failed: false
            }
            guard worthWaiting, Date() < end else { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard !Task.isCancelled else { return }
        requests.filesFromFinder = []
        finderProblem = switch link.state {
        case .needsPairing: ("Pair your Steam Frame first", "Click Pair… in the Frame Drop window, then try again.")
        case .failed(let message): ("Can't connect to the Steam Frame", message)
        case .quiet(isFrame: true): ("Steam Frame is asleep or off", "Wake it or turn it on, then try again.")
        default: ("Steam Frame is not connected", "Plug in and turn on Steam Frame, then try again.")
        }
    }

    private func label(for path: String) -> String {
        if path == link.home { return "Home folder" }
        if path.hasPrefix(link.home + "/") { return String(path.dropFirst(link.home.count + 1)) }
        if path.hasPrefix("/run/media/") { return "SD card: " + (path as NSString).lastPathComponent }
        return path
    }

    /// Stands for "New folder…" in the list. Real paths all start with a slash.
    private static let newFolder = "new folder"

    private var folderChoices: FolderChoices {
        func places(_ paths: [String]) -> [FolderChoices.Place] { paths.map { .init(path: $0, label: label(for: $0)) } }
        return FolderChoices(found: places(link.folders.map(\.path)), added: places(extraFolders))
    }

    private var destinationRow: some View {
        HStack {
            Picker("Send to", selection: Binding(get: { destination ?? "" }, set: { choice in
                if choice == Self.newFolder { requests.isNamingFolder = true } else { savedDestination = choice }
            })) {
                folderChoices
                if link.state == .ready {
                    Divider()
                    Text("New folder…").tag(Self.newFolder)
                }
            }
            Button("Other…") { isTypingFolder = true }
                .disabled(link.state != .ready)
                .help("Type the path of another folder on the Frame")
        }
    }

    private var dropArea: some View {
        VStack(spacing: 10) {
            // With transfers listed below, there's only room for the pairing message.
            if link.state != .needsPairing || queue.items.isEmpty {
                DropIcon(isHovering: isTargeted, isSending: queue.isSending, connection: connection,
                         isRefusing: isDragOver && !canSend)
                    .frame(height: 60)
            }
            if link.state == .needsPairing {
                pairingPrompt
            } else {
                Text(dropTitle).font(.headline)
                Button("Choose Files…") { isChoosingFiles = true }.disabled(!canSend)
            }
        }
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, minHeight: 150, maxHeight: queue.items.isEmpty ? .infinity : Self.dropAreaHeight)
        .background(RoundedRectangle(cornerRadius: 12).fill(isTargeted ? Color.blue.opacity(0.12) : Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(
            isTargeted ? Color.blue : Color.secondary.opacity(0.4),
            style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: isTargeted ? [] : [6, 4])))
    }

    private var pairingPrompt: some View {
        VStack(spacing: 14) {
            Text("Steam Frame isn't paired yet").font(.headline)
            Button("Pair…", action: pair)
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        }
    }

    /// Red while the Frame can't be reached, filling with blue as it connects. Not red while it needs pairing,
    /// which is a step to take rather than a problem.
    private var connection: DropIcon.Connection {
        switch link.state {
        case .ready, .needsPairing: .ready
        case .connecting: .connecting
        case .waitingForNetwork: .waitingForNetwork
        case .unplugged, .quiet, .failed: .offline
        }
    }

    private var dropTitle: String {
        guard canSend, let destination else { return "Steam Frame is not connected" }
        return isTargeted ? "Send to \(label(for: destination))" : "Drop files or folders here"
    }

    private var transferList: some View {
        VStack(alignment: .leading, spacing: Self.listSpacing) {
            HStack {
                Text("Transfers").font(.subheadline.weight(.semibold))
                Spacer()
                if queue.canClear { Button("Clear Finished") { queue.clearFinished() }.buttonStyle(.link) }
            }
            .frame(height: Self.listTitleHeight)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(queue.newestFirst) { item in
                            VStack(spacing: 0) {
                                TransferRow(item: item, queue: queue, isOnline: link.state == .ready,
                                            place: label(for: item.destination))
                                Divider()
                            }
                            .transition(.opacity)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    .padding(.horizontal, Self.listOverhang)
                    .animation(layoutAnimation, value: queue.newestFirst.map(\.id))
                }
                // The list cuts off whatever leaves it, so it's a little wider than the rows look.
                .padding(.horizontal, -Self.listOverhang)
                .onChange(of: queue.latestDrop) {
                    if let newest = queue.newestFirst.first { scroller.scrollTo(newest.id, anchor: .top) }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct StatusHeader: View {
    let state: FrameLink.State
    let freeBytes: Int64?
    let battery: Battery?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which message shows. Waiting for the headset's network and signing in share one, so plugging in
    /// changes it twice rather than three times in a few seconds.
    private enum Kind: Hashable { case unplugged, asleep, notResponding, connecting, needsPairing, failed, ready }

    private var kind: Kind {
        switch state {
        case .ready: .ready
        case .failed: .failed
        case .unplugged: .unplugged
        case .quiet(isFrame: true): .asleep
        case .quiet(isFrame: false): .notResponding
        case .waitingForNetwork, .connecting: .connecting
        case .needsPairing: .needsPairing
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // The spinner sits where the icon goes, so nothing appears or disappears beside the text.
            ZStack {
                if kind == .connecting {
                    ProgressView().controlSize(.small).transition(iconChange)
                } else {
                    Image(systemName: icon).font(.title2).foregroundStyle(color).id(kind).transition(iconChange)
                }
            }
            .frame(width: 30, height: 24)
            // Each new message slides up into place as the old one drifts out above it.
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    detail.font(.callout).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
                .id(kind)
                .transition(textChange)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.35), value: kind)
        .accessibilityElement(children: .combine)
    }

    private var textChange: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)),
                                              removal: .opacity.combined(with: .offset(y: -10)))
    }
    private var iconChange: AnyTransition { reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity) }

    private var icon: String {
        switch kind {
        case .ready: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .asleep: "moon.zzz.fill"
        default: "cable.connector"
        }
    }
    private var color: Color {
        switch kind {
        case .ready: .blue
        case .failed: .orange
        default: .secondary
        }
    }
    private var title: String {
        switch kind {
        case .ready: "Steam Frame connected"
        case .failed: "Can't connect to the Steam Frame"
        case .unplugged, .notResponding: "Steam Frame not connected"
        case .asleep: "Steam Frame is asleep or off"
        case .needsPairing: "Steam Frame plugged in"
        case .connecting: "Connecting to the Steam Frame…"
        }
    }
    private var detail: Text {
        switch state {
        case .ready: readyDetail
        case .failed(let message): Text(message)
        case .unplugged: Text("Plug in and turn on Steam Frame")
        case .quiet(isFrame: true): Text("It's still plugged in. Wake it or turn it on to connect.")
        case .quiet(isFrame: false): Text("Something is plugged in but not responding. If it's your Steam Frame, turn it on.")
        case .waitingForNetwork, .connecting: Text("Starting its USB connection")
        case .needsPairing: Text("Waiting to be paired")
        }
    }

    /// Example: "760.96 GB free · Battery 99%"
    private var readyDetail: Text {
        let space = Text(freeBytes.map { "\($0.formatted(.byteCount(style: .file))) free" } ?? "USB cable")
        guard let battery else { return space }
        let level = battery.isLow
            ? Text("\(Image(systemName: "exclamationmark.triangle.fill")) Battery low, \(battery.percent)%").foregroundStyle(.orange)
            : Text("Battery \(battery.percent)%")
        return Text("\(space) · \(level)")
    }
}

struct TransferRow: View {
    @ObservedObject var item: Transfer
    let queue: TransferQueue
    let isOnline: Bool
    let place: String
    @State private var isConfirmingDelete = false
    @State private var isConfirmingDiscard = false
    @State private var isFindingOriginal = false
    @State private var wrongOriginal: String?
    @State private var isOriginalGone = false
    @AppStorage(TransferQueue.resumeKey) private var resumes = true

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).lineLimit(1).truncationMode(.middle).help(item.unfinished?.knowsOriginal == false ? "" : item.source.path)
                if item.phase == .sending {
                    ProgressView(value: Double(item.sent), total: Double(max(item.total, 1)))
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                if case .conflict(let canReplace) = item.phase {
                    HStack {
                        if canReplace { Button(item.isFolder ? "Merge" : "Replace") { queue.replaceExisting(item) } }
                        Button("Keep Both") { queue.keepBoth(item) }
                        Button("Skip") { queue.skip(item) }
                    }
                    .controlSize(.small)
                }
                if item.unfinished != nil, item.phase == .stopped {
                    HStack {
                        if item.canResume {
                            Button(resumes ? "Resume" : "Send Again") { isOriginalGone = !queue.resume(item) }
                        } else {
                            Button("Find Original…") { isFindingOriginal = true }
                        }
                        Button("Delete from Frame") { isConfirmingDiscard = true }
                    }
                    .controlSize(.small)
                    .fileImporter(isPresented: $isFindingOriginal, allowedContentTypes: [item.isFolder ? .folder : .item]) { result in
                        guard case .success(let url) = result, !queue.locate(item, at: url) else { return }
                        wrongOriginal = url.lastPathComponent
                    }
                    .alert("“\(item.name)” isn't where it was", isPresented: $isOriginalGone) {
                        Button("OK") {}
                    } message: {
                        Text("It may have been moved or deleted. To resume sending it, find the original.")
                    }
                    .alert("That isn't “\(item.name)”", isPresented: Binding(get: { wrongOriginal != nil }, set: { if !$0 { wrongOriginal = nil } })) {
                        Button("OK") {}
                    } message: {
                        Text("Choose the \(item.isFolder ? "folder" : "file") named “\(item.name)” to resume sending it.")
                    }
                    .alert("Delete “\(item.remoteName ?? item.name)” from your Steam Frame?", isPresented: $isConfirmingDiscard) {
                        Button("Delete", role: .destructive) { queue.discard(item) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(discardWarning)
                    }
                }
            }
            Spacer(minLength: 0)
            trailingButton
        }
        .padding(.vertical, 8)
        .alert("Delete “\(item.remoteName ?? item.name)” from your Steam Frame?", isPresented: $isConfirmingDelete) {
            Button("Delete", role: .destructive) { queue.delete(item) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteWarning)
        }
    }

    private var discardWarning: String {
        guard item.isFolder else { return "The part that arrived will be deleted from \(place). You can't undo this." }
        return item.wasMerged
            ? "The unfinished parts will be deleted. Files that finished sending stay in the folder. You can't undo this."
            : "The whole folder will be deleted from \(place), including the files that finished sending. You can't undo this."
    }

    private var deleteWarning: String {
        let what = item.isFolder ? "The whole folder will be deleted from \(place), including anything added to it since."
            : "It will be deleted from \(place)."
        let onlyCopy = FileManager.default.fileExists(atPath: item.source.path) ? ""
            : " The original isn't where it was, so this may be your only copy."
        return "\(what) You can't undo this.\(onlyCopy)"
    }

    @ViewBuilder private var trailingButton: some View {
        switch item.phase {
        case .queued, .checking, .sending:
            iconButton("xmark.circle.fill", "Stop sending \(item.name)") { queue.stop(item) }
        case .stopped where item.unfinished != nil:
            EmptyView()  // Resume and Delete from Frame are under the name
        case .stopped, .skipped, .failed:
            iconButton("arrow.clockwise.circle.fill", "Try sending \(item.name) again") { queue.retry(item) }
            iconButton("xmark.circle.fill", "Remove \(item.name) from this list") { queue.remove(item) }
        case .done:
            if !item.wasMerged {
                TrashButton(label: "Delete \(item.name) from the Steam Frame") { isConfirmingDelete = true }
                    .disabled(!queue.canDelete(item))
            }
        case .deleting:
            ProgressView().controlSize(.small)
        case .conflict, .deleted:
            EmptyView()
        }
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(.borderless).foregroundStyle(.secondary).help(label).accessibilityLabel(label)
    }

    private var icon: String {
        switch item.phase {
        case .queued where item.isPaused: "pause.circle.fill"
        case .queued, .checking: "clock"
        case .sending: "arrow.up.circle"
        case .done: "checkmark.circle.fill"
        case .stopped where item.unfinished != nil: "clock.arrow.circlepath"
        case .stopped: "stop.circle"
        case .skipped: "minus.circle"
        case .conflict: "questionmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .deleting, .deleted: "trash"
        }
    }
    private var color: Color {
        switch item.phase {
        case .sending, .done: .blue
        case .conflict, .failed: .orange
        case .queued where item.isPaused: .red
        case .stopped where item.unfinished != nil: .orange
        default: .secondary
        }
    }
    private var detail: String {
        func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
        switch item.phase {
        case .queued:
            if item.isPaused {
                return resumes ? "Paused. Picks up where it left off when the cable is reconnected."
                    : "Paused. Sends again when the cable is reconnected."
            }
            return isOnline ? "Waiting" : "Waiting for the Frame to connect"
        case .checking: return "Getting ready"
        case .sending:
            var parts = ["\(size(item.sent)) of \(size(item.total))"]
            if item.isPickingUp { parts.insert("Picking up where it left off", at: 0) }
            if item.bytesPerSecond > 0 { parts.append("\(size(Int64(item.bytesPerSecond)))/s") }
            if let left = item.secondsLeft {
                parts.append(Duration.seconds(max(left, 1)).formatted(.units(allowed: [.hours, .minutes, .seconds],
                                                                            width: .abbreviated, maximumUnitCount: 2)) + " left")
            }
            return parts.joined(separator: " · ")
        case .done:
            if let problem = item.deleteProblem { return "Couldn't delete this. \(problem)" }
            let renamed = item.remoteName.map { $0 != item.name ? " as “\($0)”" : "" } ?? ""
            if item.alreadyThere > 0 {
                let sent = item.total - item.alreadyThere
                return sent == 0 ? "\(place) already had all of this. Nothing needed sending."
                    : "\(size(sent)) sent to \(place). The other \(size(item.alreadyThere)) was already there."
            }
            return "\(size(item.total)) sent to \(place)\(renamed)"
        case .stopped:
            guard let unfinished = item.unfinished else { return "Stopped" }
            guard unfinished.knowsOriginal else {
                return "\(size(unfinished.onFrame)) left in \(place) by a send that didn't finish. To resume it, find the original."
            }
            let amount = item.isFolder && item.wasMerged ? "Part of it"
                : size(unfinished.onFrame) + (item.total > unfinished.onFrame ? " of \(size(item.total))" : "")
            let found = "Didn't finish sending last time. \(amount) is on the Frame"
            return item.canResume ? found + "." : found + ", but the original isn't where it was. To resume it, find the original."
        case .skipped: return "Skipped. The copy already in \(place) wasn't changed."
        case .conflict: return "\(place) already has \(item.isFolder ? "a folder" : "something") with this name."
        case .failed(let message): return message
        case .deleting: return "Deleting from \(place)"
        case .deleted(let alreadyGone): return alreadyGone ? "This was already gone from \(place)" : "Deleted from \(place)"
        }
    }
}

struct TrashButton: View {
    let label: String
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) { TrashIcon(isHighlighted: isHovering && isEnabled) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
            .onHover { isHovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovering)
    }
}

/// A little darker, on a faint background, while the pointer is over it.
struct TrashIcon: View {
    let isHighlighted: Bool

    var body: some View {
        Image(systemName: "trash")
            .foregroundStyle(isHighlighted ? Color.primary : Color.secondary)
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(isHighlighted ? 0.08 : 0)))
            .contentShape(Rectangle())
            .padding(-5)  // the background spreads past the icon without moving it
    }
}

struct FolderSheet: View {
    let link: FrameLink
    let onChoose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var isChecking = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a folder on the Frame").font(.headline)
            TextField("Folder path", text: $path, prompt: Text("~/.local/share/")).onSubmit(check)
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use Folder", action: check).keyboardShortcut(.defaultAction)
                    .disabled(isChecking || path.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func check() {
        guard !isChecking else { return }
        isChecking = true
        Task {
            if let full = await link.validate(folder: path) {
                onChoose(full)
                dismiss()
            } else {
                error = "The Frame has no folder there that you can save to."
            }
            isChecking = false
        }
    }
}

/// The folders to pick from: the ones found on the Frame, then any that were typed in or made here.
struct FolderChoices: View {
    struct Place: Identifiable {
        let path: String, label: String
        var id: String { path }
    }
    let found: [Place], added: [Place]

    var body: some View {
        ForEach(found) { Text($0.label).tag($0.path) }
        if !added.isEmpty {
            Divider()
            ForEach(added) { Text($0.label).tag($0.path) }
        }
    }
}

struct NewFolderSheet: View {
    let link: FrameLink
    let choices: FolderChoices
    let onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var name = ""
    /// The folder it goes in, or `other` to use the typed path.
    @State private var parent: String
    @State private var typedParent = ""
    @State private var isCreating = false
    @State private var problem: String?

    private static let other = "other"

    init(link: FrameLink, choices: FolderChoices, parent: String, onCreate: @escaping (String) -> Void) {
        self.link = link
        self.choices = choices
        self.onCreate = onCreate
        _parent = State(initialValue: parent)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New folder on Steam Frame").font(.headline)
            Form {
                TextField("Name", text: $name, prompt: Text("Folder name")).onSubmit(create)
                Picker("Where", selection: $parent) {
                    choices
                    Divider()
                    Text("Other…").tag(Self.other)
                }
                if parent == Self.other {
                    TextField("Path", text: $typedParent, prompt: Text("~/.local/share/")).onSubmit(create)
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create", action: create).keyboardShortcut(.defaultAction).disabled(!canCreate)
            }
        }
        .animation(reduceMotion ? nil : GrowsDownward.animation, value: parent == Self.other)
        .animation(reduceMotion ? nil : GrowsDownward.animation, value: problem)
        .padding(20)
        .frame(width: 380)
        .modifier(GrowsDownward())
        .onChange(of: parent) { problem = nil }
    }

    private var canCreate: Bool {
        func isFilled(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }
        return !isCreating && isFilled(name) && (parent != Self.other || isFilled(typedParent))
    }

    private func create() {
        guard canCreate else { return }
        isCreating = true
        Task {
            problem = await make()
            isCreating = false
        }
    }

    /// Returns what went wrong, if anything.
    private func make() async -> String? {
        var place = parent
        if parent == Self.other {
            guard let full = await link.validate(folder: typedParent) else { return "The Frame has no folder there that you can save to." }
            place = full
        }
        switch await link.makeFolder(name, in: place) {
        case .failure(let failure): return failure.message
        case .success(let path):
            await link.refresh()
            onCreate(path)
            dismiss()
            return nil
        }
    }
}
