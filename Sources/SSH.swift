import Foundation
import os

/// View with: log show --last 10m --info --predicate 'subsystem == "local.frame-drop"'
let appLog = Logger(subsystem: "local.frame-drop", category: "app")

struct CommandResult {
    var status: Int32
    var output: String
    var errors: String
}

/// Quotes a string so a POSIX shell sees it as one literal word.
func shellQuote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

/// Collects pipe output from background threads.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ chunk: Data) { lock.withLock { data.append(chunk) } }
    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}

/// Starts `process`, lists it in the Commands window, and waits for it to exit and close its output.
func run(_ process: Process, _ purpose: String, remoteScript: String? = nil,
         onOutput: (@Sendable (Data) -> Void)? = nil) async -> CommandResult {
    let entry = await CommandLog.shared.begin(purpose, process, remoteScript: remoteScript)
    let result = await start(process, onOutput: onOutput)
    await CommandLog.shared.finish(entry, status: result.status, output: result.output + result.errors)
    return result
}

private func start(_ process: Process, onOutput: (@Sendable (Data) -> Void)?) async -> CommandResult {
    let out = Pipe(), err = Pipe()
    let outBuffer = OutputBuffer(), errBuffer = OutputBuffer()
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = out
    process.standardError = err

    let group = DispatchGroup()
    group.enter()
    process.terminationHandler = { _ in group.leave() }
    for (pipe, buffer, callback) in [(out, outBuffer, onOutput), (err, errBuffer, nil)] {
        group.enter()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                group.leave()
            } else if let callback {
                callback(chunk)
            } else {
                buffer.append(chunk)
            }
        }
    }

    do {
        try process.run()
    } catch {
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        return CommandResult(status: -1, output: "", errors: error.localizedDescription)
    }
    return await withCheckedContinuation { done in
        group.notify(queue: .global()) {
            done.resume(returning: CommandResult(status: process.terminationStatus,
                                                 output: outBuffer.text, errors: errBuffer.text))
        }
    }
}

/// Runs commands on the Frame.
final class SSH: @unchecked Sendable {
    static let host = "frame"
    let executable: String
    let configPath: String
    private let socketPath: String
    private let hostsPath: String
    private let terminalFolder: String
    private var master: Process?
    /// Called on the main thread when the shared connection ends without being asked to.
    var onConnectionLost: (@MainActor () -> Void)?

    init(executable: String = "/usr/bin/ssh", label: String = "") {
        self.executable = executable
        let base = NSTemporaryDirectory() + "framedrop-\(getpid())" + (label.isEmpty ? "" : "-" + label)
        configPath = base + ".conf"
        socketPath = base + ".sock"
        hostsPath = base + ".hosts"
        terminalFolder = base + "-terminal"
    }

    /// Points the connection at one headset and accepts only that headset's host key.
    @MainActor
    func configure(address: HeadsetAddress, headset: Headset, store: HeadsetStore) throws {
        let lines = [
            "Host *",
            "  HostName \(address.host)",
            "  Port \(address.sshPort)",
            "  BatchMode yes",
            "  StrictHostKeyChecking yes",
            "  HostKeyAlias steam-frame",
            "  UserKnownHostsFile \"\(hostsPath)\"",
            "  GlobalKnownHostsFile none",
            "  ConnectTimeout 6",
            "  ServerAliveInterval 4",
            "  ServerAliveCountMax 3",
            "  Compression no",
            "  ControlMaster no",
            "  ControlPath \"\(socketPath)\"",
            "  User \(headset.user)",
            "  IdentityFile \"\(store.keyFile.path)\"",
            "  IdentitiesOnly yes",
            "  IdentityAgent none",
        ]
        let text = lines.joined(separator: "\n") + "\n", hosts = "steam-frame \(headset.hostKey)\n"
        try text.write(toFile: configPath, atomically: true, encoding: .utf8)
        try hosts.write(toFile: hostsPath, atomically: true, encoding: .utf8)
        CommandLog.shared.note("Writes temporary sign-in settings", detail: "\(configPath)\n\n\(text)\n\(hostsPath)\n\n\(hosts)")
    }

    func command(_ script: String, _ purpose: String) async -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-F", configPath, Self.host, "sh -c " + shellQuote(script)]
        return await run(process, purpose, remoteScript: script)
    }

    /// Keeps one connection open so each file doesn't need its own sign-in.
    @MainActor
    func openSharedConnection() {
        closeSharedConnection()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-F", configPath, "-M", "-N", Self.host]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let entry = CommandLog.shared.begin("Keeps one connection open, so each file doesn't need its own sign-in", process)
        process.terminationHandler = { [weak self] ended in
            appLog.notice("Shared connection ended, status \(ended.terminationStatus)")
            Task { @MainActor in
                CommandLog.shared.finish(entry, status: ended.terminationStatus)
                guard let self, self.master === ended else { return }
                self.onConnectionLost?()
            }
        }
        try? process.run()
        master = process
    }

    func closeSharedConnection() {
        if let master, master.isRunning { master.terminate() }
        master = nil
        try? FileManager.default.removeItem(atPath: socketPath)
    }

    /// Uses a connection of its own, so it stays open if Frame Drop quits or reconnects.
    var terminalCommand: String { "\(executable) -F \(shellQuote(configPath)) -S none \(Self.host)" }

    /// Terminal runs a file like this in a new window, and shows its name in the title.
    func writeTerminalScript() throws -> String {
        try FileManager.default.createDirectory(atPath: terminalFolder, withIntermediateDirectories: true)
        let path = terminalFolder + "/Steam Frame.command"
        try "#!/bin/sh\nclear 2>/dev/null\nexec \(terminalCommand)\n".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        return path
    }

    func cleanUp() {
        closeSharedConnection()
        try? FileManager.default.removeItem(atPath: terminalFolder)
        try? FileManager.default.removeItem(atPath: configPath)
        try? FileManager.default.removeItem(atPath: hostsPath)
    }

    /// Turns ssh and rsync errors into something a person can act on.
    static func explain(_ errors: String) -> String {
        let text = errors.lowercased()
        if text.contains("host key verification failed") || text.contains("host identification has changed") {
            return "The headset's identity changed while connecting."
        }
        if text.contains("permission denied (") || text.contains("too many authentication failures") {
            return "The headset no longer accepts this Mac."
        }
        if text.contains("no route to host") {
            return "macOS may be blocking the connection. Allow Frame Drop in System Settings › Privacy & Security › Local Network."
        }
        if text.contains("connection refused") || text.contains("timed out") || text.contains("host is down") {
            return "The headset isn't answering. Check that it's awake and Developer Mode is on."
        }
        if text.contains("no space left") { return "The Frame ran out of space." }
        if text.contains("operation not permitted") {
            return "macOS blocked reading this item. Allow Frame Drop in System Settings › Privacy & Security › Files & Folders."
        }
        if text.contains("permission denied") { return "Permission was denied for one or more files." }
        if text.contains("broken pipe") || text.contains("connection closed") || text.contains("unexpected end of file") {
            return "The connection to the headset was lost."
        }
        let lastLine = errors.split(separator: "\n").last.map(String.init) ?? ""
        return lastLine.isEmpty ? "Something went wrong." : lastLine
    }
}
