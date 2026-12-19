import Foundation

/// Every command Frame Drop runs, for the Commands window. Kept in memory only, so it's gone when the app quits.
@MainActor
final class CommandLog: ObservableObject {
    static let shared = CommandLog()

    struct Entry: Identifiable {
        enum State: Equatable {
            case note, running
            case finished(status: Int32, seconds: Double)
        }
        let id: Int
        let purpose: String
        /// The exact command, ready to paste into Terminal. Empty for a note.
        let command: String
        /// The part that runs on the headset, shown on its own because the quoting makes it hard to read.
        let remoteScript: String?
        var time = Date()
        var state: State
        var output = ""
        /// How many times in a row this ran with the same result.
        var count = 1
    }

    @Published private(set) var entries: [Entry] = []
    private var lastID = 0
    private let limit = 500

    func begin(_ purpose: String, _ process: Process, remoteScript: String? = nil) -> Int {
        let words = [process.executableURL?.path ?? ""] + (process.arguments ?? [])
        let command = words.map(Self.quoteIfNeeded).joined(separator: " ")
        return add(purpose, command: command, remoteScript: remoteScript, state: .running)
    }

    func finish(_ id: Int, status: Int32, output: String = "") {
        guard let index = entries.lastIndex(where: { $0.id == id }) else { return }
        entries[index].state = .finished(status: status, seconds: Date().timeIntervalSince(entries[index].time))
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[index].output = text.count > 4000 ? text.prefix(4000) + "\n…" : text
        // A check that repeats with the same result takes the place of the one before it.
        if index > 0, entries[index - 1].command == entries[index].command,
           case .finished(status, _) = entries[index - 1].state {
            entries[index].count += entries[index - 1].count
            entries.remove(at: index - 1)
        }
    }

    /// For steps that don't run a command.
    func note(_ purpose: String, detail: String = "") {
        _ = add(purpose, command: "", remoteScript: nil, state: .note)
        entries[entries.count - 1].output = detail
    }

    func clear() { entries.removeAll { $0.state != .running } }

    private func add(_ purpose: String, command: String, remoteScript: String?, state: Entry.State) -> Int {
        lastID += 1
        entries.append(Entry(id: lastID, purpose: purpose, command: command, remoteScript: remoteScript, state: state))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
        return lastID
    }

    nonisolated static func quoteIfNeeded(_ word: String) -> String {
        word.wholeMatch(of: #/[A-Za-z0-9_@%+=:,./-]+/#) != nil ? word : shellQuote(word)
    }

    var text: String {
        entries.map { entry in
            let repeats = entry.count > 1 ? " (\(entry.count) times)" : ""
            return ["# \(entry.time.formatted(date: .omitted, time: .standard)) \(entry.purpose)\(repeats)", entry.command, entry.output]
                .filter { !$0.isEmpty }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}
