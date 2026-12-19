import SwiftUI

/// Shows what Frame Drop runs, as it runs it.
struct CommandsView: View {
    @ObservedObject var log: CommandLog

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Every command Frame Drop runs. This list is never saved.").foregroundStyle(.secondary)
                Spacer()
                Button("Copy All") { copy(log.text) }.disabled(log.entries.isEmpty)
                Button("Clear") { log.clear() }.disabled(log.entries.isEmpty)
            }
            .padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(log.entries) { entry in
                        CommandRow(entry: entry) { copy(entry.command) }
                        Divider()
                    }
                }
            }
            .defaultScrollAnchor(.bottom)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .frame(minWidth: 420, minHeight: 240)
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct CommandRow: View {
    let entry: CommandLog.Entry
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(entry.time, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary).monospacedDigit()
                Text(entry.purpose).fontWeight(.medium)
                if entry.count > 1 { Text("\(entry.count) times").foregroundStyle(.secondary) }
                Spacer()
                status
                if !entry.command.isEmpty {
                    Button(action: onCopy) { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless).help("Copy this command").accessibilityLabel("Copy this command")
                }
            }
            .font(.callout)
            VStack(alignment: .leading, spacing: 6) {
                if let script = entry.remoteScript {
                    code(shortCommand)
                    Text("Runs on the headset:").font(.caption).foregroundStyle(.secondary)
                    code(script)
                } else if !entry.command.isEmpty {
                    code(entry.command)
                }
                if !entry.output.isEmpty {
                    if !entry.command.isEmpty { Text("Reply:").font(.caption).foregroundStyle(.secondary) }
                    code(entry.output).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The ssh command without the script, which is shown below it.
    private var shortCommand: String {
        entry.command.range(of: " 'sh -c ").map { String(entry.command[..<$0.lowerBound]) } ?? entry.command
    }

    private func code(_ text: String) -> some View {
        Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var status: some View {
        switch entry.state {
        case .note: EmptyView()
        case .running: Label("Running", systemImage: "circle.dotted").foregroundStyle(.secondary)
        case .finished(status: 0, let seconds):
            Label("\(seconds.formatted(.number.precision(.fractionLength(1)))) s", systemImage: "checkmark").foregroundStyle(.blue)
        case .finished(let code, _):
            Label("Ended with code \(code)", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}
