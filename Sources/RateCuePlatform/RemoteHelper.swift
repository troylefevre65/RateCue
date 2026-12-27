// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// RateCue Remote's helper, as RateCue shows it and manages it.
///
/// The helper is a program of its own: a background app with a user LaunchAgent, which lets a paired
/// handset control Music on this Mac. RateCue runs none of it. It asks the helper's own command, which
/// answers in JSON with `--json`, and it starts and stops the LaunchAgent with `launchctl`, as it does
/// for the StreamWatch services. Nothing here is used unless the helper's app is on this Mac.
public struct RemoteHelper: Sendable {
    public static let label = "org.ratecue.remote.helper"
    /// The `interface` of the helper's JSON answers that this build reads. The helper raises it when a
    /// field leaves or changes its meaning.
    public static let interface = 1

    public enum Control: String, CaseIterable, Codable, Sendable {
        case start
        case stop
        case restart
    }

    /// A remote that is paired with the helper: a phone, a tablet or an Apple TV with RateCue Remote's app.
    /// The helper's command calls it a handset, and so do the names here. A person never reads that word.
    public struct Handset: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let pairedAt: String?
        public let connected: Bool

        public init(id: String, name: String, pairedAt: String? = nil, connected: Bool = false) {
            self.id = id
            self.name = name
            self.pairedAt = pairedAt
            self.connected = connected
        }
    }

    public struct Snapshot: Codable, Equatable, Sendable {
        /// The helper's app is on this Mac.
        public let installed: Bool
        /// Its LaunchAgent's file is in place, so it can be started and stopped from here.
        public let agentInstalled: Bool
        /// launchd has the LaunchAgent loaded.
        public let loaded: Bool
        public let running: Bool
        public let pid: Int32?
        /// The `interface` the helper answered with. Nil for a helper that does not answer in JSON,
        /// which is one built before it could.
        public let interfaceFound: Int?
        public let version: String?
        public let port: Int?
        public let handsetCount: Int?
        /// The paired handsets. Nil when the helper was not asked for them, or is not running.
        public let handsets: [Handset]?
        /// Why the handsets could not be listed, in the helper's words.
        public let problem: String?

        /// The helper answers in the JSON this build reads.
        public var manageable: Bool { interfaceFound == RemoteHelper.interface }
    }

    /// A pairing the helper has opened: what a remote reads with its camera, or is typed into it.
    public struct Pairing: Codable, Equatable, Sendable {
        /// The first six of the digits. An older app takes these alone.
        public let code: String
        /// All twelve that a person types. The last six say which helper it is and are others at each pairing.
        /// A remote sends the code only to the helper that they name, so there is nothing to compare. Nil from a
        /// helper up to 0.3.16, which has the code alone.
        public let digits: String?
        /// The number a remote shows when it pairs by the code alone. It must match.
        public let check: String
        public let seconds: Int
        /// What the QR code holds. Nil when this Mac has no address on a home network.
        public let link: String?

        public init(code: String, digits: String? = nil, check: String, seconds: Int, link: String?) {
            self.code = code
            self.digits = digits
            self.check = check
            self.seconds = seconds
            self.link = link
        }
    }

    public enum PairingEvent: Equatable, Sendable {
        case opened(Pairing)
        case paired(id: String, name: String)
        /// The pairing ran out with no handset paired.
        case closed
        case failed(String)

        /// True for an event after which the helper says nothing more.
        public var ends: Bool {
            if case .opened = self { return false }
            return true
        }
    }

    public struct Error: LocalizedError, Equatable, Sendable {
        public let message: String

        public init(message: String) { self.message = message }

        public var errorDescription: String? { message }
    }

    public typealias Runner = StreamWatchDeveloper.Runner

    private let homeDirectory: URL
    private let userID: uid_t
    private let runner: Runner
    private let applicationFolders: [URL]
    private let pause: @Sendable (Double) -> Void

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        userID: uid_t = getuid(),
        applicationFolders: [URL]? = nil,
        runner: @escaping Runner = StreamWatchDeveloper.run,
        pause: @escaping @Sendable (Double) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) {
        self.homeDirectory = homeDirectory
        self.userID = userID
        self.runner = runner
        self.pause = pause
        // Where the helper's installer puts it, and where a person might move it.
        self.applicationFolders = applicationFolders
            ?? [homeDirectory.appendingPathComponent("Applications"), URL(fileURLWithPath: "/Applications")]
    }

    /// The helper's own command, inside its app. Nil when the app is not on this Mac.
    public var executable: URL? {
        applicationFolders
            .map { $0.appendingPathComponent("RateCue Remote Helper.app/Contents/MacOS/ratecue-remote-helper") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public var isInstalled: Bool { executable != nil }

    var agentFile: URL {
        homeDirectory.appendingPathComponent("Library/LaunchAgents/\(Self.label).plist")
    }

    private var target: String { "gui/\(userID)/\(Self.label)" }

    // MARK: Reading

    /// How the helper stands. With `listHandsets` a running helper is also asked for its handsets.
    public func snapshot(listHandsets: Bool = true) -> Snapshot {
        let agent = agentState()
        let agentInstalled = FileManager.default.isReadableFile(atPath: agentFile.path)
        guard executable != nil else {
            return Snapshot(
                installed: false, agentInstalled: agentInstalled, loaded: agent.loaded, running: agent.running, pid: agent.pid,
                interfaceFound: nil, version: nil, port: nil, handsetCount: nil, handsets: nil, problem: nil
            )
        }
        let status = try? ask(["status"])
        let interfaceFound = status?["interface"] as? Int
        // A helper started by hand runs with no LaunchAgent loaded, and says so itself.
        let running = status?["running"] as? Bool ?? agent.running
        var handsets: [Handset]?
        var problem: String?
        if listHandsets, running, interfaceFound == Self.interface {
            do { handsets = try readHandsets() } catch { problem = error.localizedDescription }
        }
        return Snapshot(
            installed: true, agentInstalled: agentInstalled, loaded: agent.loaded, running: running,
            pid: (status?["processIdentifier"] as? Int).map(Int32.init(clamping:)) ?? agent.pid,
            interfaceFound: interfaceFound, version: status?["version"] as? String, port: status?["port"] as? Int,
            handsetCount: handsets?.count ?? status?["handsets"] as? Int, handsets: handsets, problem: problem
        )
    }

    public func handsets() throws -> [Handset] {
        _ = try manageableStatus()
        return try readHandsets()
    }

    private func readHandsets() throws -> [Handset] {
        let answer = try ask(["handsets"])
        guard let list = answer["handsets"] as? [[String: Any]] else { throw Self.unread }
        return list.compactMap { entry in
            guard let id = entry["id"] as? String else { return nil }
            return Handset(
                id: id, name: entry["name"] as? String ?? "", pairedAt: entry["pairedAt"] as? String,
                connected: entry["connected"] as? Bool ?? false
            )
        }
    }

    /// Removes a paired handset. Its token stops working at once.
    public func forget(id: String) throws {
        _ = try manageableStatus()
        let answer = try ask(["forget", id])
        guard answer["removed"] as? String == id else { throw Self.unread }
    }

    // MARK: Starting and stopping

    /// Starts, stops or restarts the helper's LaunchAgent, and says how the helper then stands. The
    /// helper is not asked for its handsets: a helper that has just started would look at Music for it.
    public func control(_ command: Control) throws -> Snapshot {
        let state = agentState()
        let installed = FileManager.default.isReadableFile(atPath: agentFile.path)
        let notInstalled = Error(message: "The helper's LaunchAgent is not installed. Its installer puts it in place.")
        switch command {
        case .start:
            guard installed else { throw notInstalled }
            if !state.loaded {
                try launchctl(["bootstrap", "gui/\(userID)", agentFile.path])
            } else if !state.running {
                try launchctl(["kickstart", target])
            }
            awaitHelper(running: true)
        case .stop:
            guard state.loaded else {
                if snapshot(listHandsets: false).running {
                    throw Error(message: "The helper is running and was not started by its LaunchAgent, so RateCue cannot stop it.")
                }
                break
            }
            let result = runner(["/bin/launchctl", "bootout", target])
            guard result.status == 0 || !agentState().loaded else { throw Error(message: Self.message(result)) }
            awaitAgent(loaded: false)
        case .restart:
            guard installed else { throw notInstalled }
            if state.loaded {
                _ = runner(["/bin/launchctl", "bootout", target])
                // launchd refuses to load an agent it is still taking down.
                awaitAgent(loaded: false)
            }
            try launchctl(["bootstrap", "gui/\(userID)", agentFile.path])
            awaitHelper(running: true)
        }
        return snapshot(listHandsets: false)
    }

    private func launchctl(_ arguments: [String]) throws {
        let result = runner(["/bin/launchctl"] + arguments)
        guard result.status == 0 else { throw Error(message: Self.message(result)) }
    }

    /// Waits, ten seconds at the most, for launchd to have the agent loaded or not. launchd kills a
    /// program that has not ended five seconds after it was told to.
    private func awaitAgent(loaded: Bool) {
        for _ in 0..<50 {
            if agentState().loaded == loaded { return }
            pause(0.2)
        }
    }

    /// Waits, five seconds at the most, for the helper to say that it runs. It listens a moment
    /// after launchd has started it.
    private func awaitHelper(running: Bool) {
        for _ in 0..<25 {
            if snapshot(listHandsets: false).running == running { return }
            pause(0.2)
        }
    }

    private func agentState() -> (loaded: Bool, running: Bool, pid: Int32?) {
        let result = runner(["/bin/launchctl", "print", target])
        let running = result.status == 0 && result.stdout.contains("state = running")
        let pid = running
            ? result.stdout.split(separator: "\n").compactMap { line -> Int32? in
                let parts = line.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2, parts[0] == "pid" else { return nil }
                return Int32(parts[1])
            }.first
            : nil
        return (result.status == 0, running, pid)
    }

    // MARK: The helper's answers

    static let unread = Error(
        message: "The helper answered in a form this RateCue does not read. One of the two is older than the other: update both."
    )
    static let notInstalled = Error(message: "RateCue Remote's helper is not installed on this Mac.")
    static let olderHelper = "This helper is older than RateCue can manage. Update the helper."
    static let newerHelper = "This helper is newer than RateCue can manage. Update RateCue."

    /// The helper's `status`, when it answers in the JSON this build reads. Anything but `status` is
    /// asked only after this: a helper built before it answered in JSON takes `--json` for nothing and
    /// acts on the rest of the command, and what it then prints cannot be read here.
    private func manageableStatus() throws -> [String: Any] {
        guard executable != nil else { throw Self.notInstalled }
        guard let status = try? ask(["status"]), let found = status["interface"] as? Int else {
            throw Error(message: Self.olderHelper)
        }
        guard found == Self.interface else {
            throw Error(message: found > Self.interface ? Self.newerHelper : Self.olderHelper)
        }
        return status
    }

    /// Runs one of the helper's commands with `--json` and reads its one line.
    private func ask(_ arguments: [String]) throws -> [String: Any] {
        guard let executable else { throw Self.notInstalled }
        let result = runner([executable.path] + arguments + ["--json"])
        guard let answer = Self.object(fromLine: result.stdout) else { throw Self.unread }
        if let problem = answer["error"] as? String { throw Error(message: problem) }
        return answer
    }

    /// The JSON object on the first line of what a command printed. Nil for anything else, such as
    /// the sentences of a helper built before it answered in JSON.
    static func object(fromLine text: String) -> [String: Any]? {
        guard let line = text.split(whereSeparator: \.isNewline).first,
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              object["interface"] is Int else { return nil }
        return object
    }

    /// One line of `pair --json`, as an event. Nil for a line that is not one.
    public static func pairingEvent(fromLine line: String) -> PairingEvent? {
        guard let object = object(fromLine: line) else { return nil }
        if let problem = object["error"] as? String { return .failed(problem) }
        if let pairing = object["pairing"] as? [String: Any], let code = pairing["code"] as? String {
            return .opened(Pairing(
                code: code, digits: typed(pairing["digits"], beginningWith: code), check: pairing["check"] as? String ?? "",
                seconds: pairing["seconds"] as? Int ?? 120, link: pairing["link"] as? String
            ))
        }
        if let paired = object["paired"] as? [String: Any] {
            return .paired(id: paired["id"] as? String ?? "", name: paired["name"] as? String ?? "")
        }
        if object["closed"] as? Bool == true { return .closed }
        return nil
    }

    /// The twelve digits to type, where the helper gave them. Of anything else the code alone is shown, which
    /// every app takes.
    private static func typed(_ digits: Any?, beginningWith code: String) -> String? {
        guard let digits = digits as? String, digits.utf8.count == 12, digits.hasPrefix(code),
              digits.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) else { return nil }
        return digits
    }

    private static func message(_ result: StreamWatchDeveloper.CommandResult) -> String {
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? "The launchctl command failed." : detail
    }

    // MARK: Pairing

    /// A pairing to open and follow. It throws, and opens nothing, unless the helper runs and answers
    /// in the JSON this build reads.
    public func pairing() throws -> PairingSession {
        let status = try manageableStatus()
        guard let executable else { throw Self.notInstalled }
        guard status["running"] as? Bool == true else {
            throw Error(message: "The helper is not running. Start it, then pair.")
        }
        return PairingSession(command: [executable.path, "pair", "--json"])
    }

    /// One run of the helper's `pair --json`: the pairing as it opens, and how it ends. The helper
    /// keeps a pairing open for two minutes and for one handset. Ending this does not close it early.
    public final class PairingSession: @unchecked Sendable {
        private let command: [String]
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        public init(command: [String]) {
            self.command = command
        }

        /// Starts the command. `handler` is called on a background thread for each event, and the
        /// last one it is given ends the session.
        public func start(_ handler: @escaping @Sendable (PairingEvent) -> Void) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: command[0])
            process.arguments = Array(command.dropFirst())
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            lock.lock()
            self.process = process
            lock.unlock()
            do {
                try process.run()
            } catch {
                handler(.failed("The helper's command could not be started: \(error.localizedDescription)"))
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                var pending = Data()
                var ended = false
                let handle = output.fileHandleForReading
                while !ended {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    pending.append(chunk)
                    while let newline = pending.firstIndex(of: 0x0A) {
                        let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                        pending.removeSubrange(pending.startIndex...newline)
                        guard let event = RemoteHelper.pairingEvent(fromLine: line) else { continue }
                        handler(event)
                        if event.ends {
                            ended = true
                            break
                        }
                    }
                }
                process.waitUntilExit()
                if !ended, !isCancelled {
                    handler(.failed("The helper ended without saying how the pairing ended."))
                }
            }
        }

        private var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        /// Stops following the pairing. Nothing more is reported.
        public func cancel() {
            lock.lock()
            cancelled = true
            let running = process
            lock.unlock()
            if running?.isRunning == true { running?.terminate() }
        }
    }
}

// What the menu, the session log and the CLI say of the helper.
extension RemoteHelper.Snapshot {
    public var statusText: String {
        guard installed else { return "not installed" }
        guard running else { return "stopped" }
        var text = "running"
        if let version { text += " (\(version))" }
        if let port { text += ", port \(port)" }
        return text
    }

    public var handsetsText: String {
        guard let count = handsetCount else { return "—" }
        guard count > 0 else { return "none paired" }
        let connected = handsets.map { list in ", \(list.filter(\.connected).count) connected" } ?? ""
        return "\(count) paired\(connected)"
    }

    /// The status rows of the RateCue Remote menu.
    public var statusLines: [String] {
        ["Helper: \(statusText)", "Remotes: \(handsetsText)"]
    }

    /// What stands in the menu when the helper cannot be managed from this RateCue. Nil when it can.
    public var managementNote: String? {
        guard installed, !manageable else { return nil }
        guard let interfaceFound else { return RemoteHelper.olderHelper }
        return interfaceFound > RemoteHelper.interface ? RemoteHelper.newerHelper : RemoteHelper.olderHelper
    }

    /// A pairing can be opened from here.
    public var canPair: Bool { running && manageable }

    /// The session log line for a helper that was started, stopped or restarted. It names no handset.
    public func controlLogLine(_ command: RemoteHelper.Control) -> String {
        "RateCue Remote helper: \(command.rawValue) requested; now \(statusText)"
    }
}

extension RemoteHelper.Handset {
    /// A handset's row in the menu.
    public var menuTitle: String {
        "\(name.isEmpty ? "A remote" : name): \(connected ? "connected" : "not connected")"
    }
}
