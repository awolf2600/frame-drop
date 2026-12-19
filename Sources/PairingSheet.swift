import SwiftUI

struct PairingSheet: View {
    @ObservedObject var pairing: Pairing
    let onRetry: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(pairing.stage == .done ? "Your Steam Frame is paired" : "Pair your Steam Frame").font(.title3.weight(.semibold))
                if pairing.stage == .done {
                    Text("Frame Drop will connect by itself whenever you plug it in.").foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                step(1, "Turn on Developer Mode", "Steam Settings › System › Enable Developer Mode")
                step(2, "Open Pair new host", "Steam Settings › Developer › Pair new host")
                step(3, "Approve this Mac", "Listed as \(pairing.name.replacingOccurrences(of: "-", with: "\u{2011}"))")
            }
            if pairing.stage == .earlierPrompt {
                Label("An earlier pairing request is still open in the headset. Close it there, and Frame Drop will ask again.",
                      systemImage: "exclamationmark.bubble.fill").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .failed(let message) = pairing.stage {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup(isExpanded: $showsDetails) {
                Text("Frame Drop makes a key and keeps it in your Library folder. Approving lets anyone with that key open files and run commands on the headset. To undo it, choose Headset › Unpair Headset.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                // On its own, only the arrow can be clicked.
                Text("What approving does").contentShape(Rectangle()).onTapGesture { showsDetails.toggle() }
            }
            .font(.callout)
            HStack {
                Spacer()
                if pairing.stage == .done {
                    Button("Done") { pairing.isPresented = false }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel") { pairing.isPresented = false }.keyboardShortcut(.cancelAction)
                    if case .failed = pairing.stage { Button("Try Again", action: onRetry).keyboardShortcut(.defaultAction) }
                }
            }
        }
        .animation(reduceMotion ? nil : GrowsDownward.animation, value: showsDetails)
        .padding(20)
        .frame(width: 400)
        .modifier(GrowsDownward())
    }

    /// The step being waited on, or 4 once the headset has accepted.
    private var current: Int? {
        switch pairing.stage {
        case .developerMode: 1
        case .pairNewHost: 2
        case .approve, .earlierPrompt: 3
        case .finishing, .done: 4
        case .failed: nil
        }
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: current.map { number < $0 } == true ? "checkmark.circle.fill" : "\(number).circle")
                .font(.title2).foregroundStyle(current.map { number <= $0 } == true ? Color.blue : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(number == current ? .semibold : .regular)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if number == current || (number == 3 && pairing.stage == .finishing) { ProgressView().controlSize(.small) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The Headset menu in the menu bar.
struct HeadsetMenu: View {
    @ObservedObject var link: FrameLink
    @ObservedObject var queue: TransferQueue
    let pairing: Pairing
    let requests: WindowRequests
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Pair Headset…") { pairing.start { link.address } }
            .disabled(link.address == nil || queue.isSending)
        Button("Unpair Headset…", action: unpair)
            .disabled(link.state != .ready || queue.isSending)
        Divider()
        Button("New Folder on Headset…") {
            openWindow(id: "main")
            requests.isNamingFolder = true
        }
        .disabled(link.state != .ready)
        Button("Open Terminal on Headset") {
            if !link.ssh.openTerminal() { Self.tell("Terminal couldn't be opened", "Try again in a moment.") }
        }
        .disabled(link.state != .ready)
        Divider()
        Group {
            Button("Sleep") { run(.sleep, failure: "The headset couldn't be put to sleep") }
            Button("Restart…") {
                guard Self.ask("Restart this Steam Frame?", "Anything running on it will close, and you could lose unsaved progress. Frame Drop will reconnect when it's back on.", button: "Restart") else { return }
                run(.restart, failure: "The headset couldn't be restarted")
            }
            Button("Shut Down…") {
                guard Self.ask("Shut down this Steam Frame?", "Anything running on it will close, and you could lose unsaved progress. To turn it back on, use the power button on the headset.", button: "Shut Down") else { return }
                run(.shutDown, failure: "The headset couldn't be shut down")
            }
        }
        .disabled(link.state != .ready || queue.isSending)
    }

    private func run(_ action: HeadsetPower, failure: String) {
        Task { if let problem = await link.power(action) { Self.tell(failure, problem) } }
    }

    private func unpair() {
        guard Self.ask("Unpair this Steam Frame?", "Frame Drop's key will be removed from the headset. You'll need to pair it again before this key can be used to send files.", button: "Unpair") else { return }
        Task { if let problem = await link.unpair() { Self.tell("The headset is still paired", problem) } }
    }

    private static func ask(_ title: String, _ message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func tell(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
