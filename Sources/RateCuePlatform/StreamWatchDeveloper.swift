// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

public struct StreamWatchDeveloper: Sendable {
    public enum Service: String, CaseIterable, Codable, Sendable {
        case collector
        case agent

        public var label: String {
            "com.streamwatch.\(rawValue)"
        }
    }

    public enum Control: String, CaseIterable, Codable, Sendable {
        case start
        case stop
        case restart
    }

    public struct CommandResult: Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String

        public init(status: Int32, stdout: String, stderr: String) {
            self.status = status
            self.stdout = stdout
            self.stderr = stderr
        }
    }

    public typealias Runner = @Sendable ([String]) -> CommandResult

    public struct ServiceSnapshot: Codable, Equatable, Sendable {
        public let service: Service
        public let installed: Bool
        public let loaded: Bool
        public let running: Bool
        public let pid: Int32?
    }

    public struct LLMSnapshot: Codable, Equatable, Sendable {
        public let configured: Bool
        public let reachable: Bool
        public let model: String?
        public let modelAvailable: Bool
        /// Where the endpoint is. A hosted one receives what the agent sends and bills for it.
        public let location: ModelReach?
        public let host: String?
        /// False when the endpoint was not asked this time.
        public let checked: Bool
        public let keyRefused: Bool
    }

    /// When a status read may ask the model endpoint what it serves.
    public enum ModelCheck: Sendable {
        case skip
        /// Asks an endpoint on this Mac or the local network; a hosted one is asked only on request.
        case localOnly
        case full
    }

    public struct Snapshot: Codable, Equatable, Sendable {
        public let collector: ServiceSnapshot
        public let agent: ServiceSnapshot
        public let llm: LLMSnapshot
        public let reportAvailable: Bool
        public let reportAgeSeconds: Int?
        public let collectorDatabaseAvailable: Bool
        public let observationCount: Int?
        public let agentDatabaseAvailable: Bool
        public let cycleCount: Int?
        public let findingCount: Int?
    }

    public struct Error: LocalizedError, Equatable, Sendable {
        public let message: String

        public var errorDescription: String? { message }
    }

    private let homeDirectory: URL
    private let userID: uid_t
    private let runner: Runner
    private let anthropicCLI: String?
    private let pause: @Sendable (TimeInterval) -> Void

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        userID: uid_t = getuid(),
        runner: @escaping Runner = StreamWatchDeveloper.run,
        anthropicCLI: String? = StreamWatchModels.findAnthropicCLI(),
        pause: @escaping @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    ) {
        self.homeDirectory = homeDirectory
        self.userID = userID
        self.runner = runner
        self.anthropicCLI = anthropicCLI
        self.pause = pause
    }

    public var reportURL: URL {
        let environment = Self.environment(at: homeDirectory.appendingPathComponent("streamwatch/agent.env"))
        if let path = environment["REPORT_PATH"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return homeDirectory.appendingPathComponent("streamwatch/report.md")
    }

    /// The page the collector makes of how the week's tracks were mastered, from the version after 0.4.0 on.
    public var mastersURL: URL { homeDirectory.appendingPathComponent("streamwatch/masters.html") }

    public func snapshot(checkLLM: Bool = false) -> Snapshot {
        snapshot(check: checkLLM ? .full : .skip)
    }

    /// `previous` is the last answer an endpoint gave; it is reported again when the endpoint is not asked.
    public func snapshot(check: ModelCheck, carrying previous: LLMSnapshot? = nil) -> Snapshot {
        let environment = Self.environment(at: homeDirectory.appendingPathComponent("streamwatch/agent.env"))
        let collectorDB = environment["STREAMWATCH_DB"].map { URL(fileURLWithPath: $0) }
            ?? homeDirectory.appendingPathComponent("streamwatch/streamwatch.db")
        let agentDB = environment["AGENT_DB"].map { URL(fileURLWithPath: $0) }
            ?? homeDirectory.appendingPathComponent("streamwatch/agent.db")
        let report = reportURL
        let collectorCount = integerQuery(
            at: collectorDB,
            sql: "SELECT count(*) FROM playback_events WHERE kind='track_start';"
        )
        let cycleCount = integerQuery(at: agentDB, sql: "SELECT count(*) FROM cycles;")
        let findingCount = integerQuery(at: agentDB, sql: "SELECT count(*) FROM findings;")
        return Snapshot(
            collector: serviceSnapshot(.collector),
            agent: serviceSnapshot(.agent),
            llm: llmSnapshot(environment, check: check, previous: previous),
            reportAvailable: FileManager.default.isReadableFile(atPath: report.path),
            reportAgeSeconds: ageSeconds(for: report),
            collectorDatabaseAvailable: FileManager.default.isReadableFile(atPath: collectorDB.path),
            observationCount: collectorCount,
            agentDatabaseAvailable: FileManager.default.isReadableFile(atPath: agentDB.path),
            cycleCount: cycleCount,
            findingCount: findingCount
        )
    }

    public func control(service: Service, command: Control) throws -> Snapshot {
        let state = serviceSnapshot(service)
        let target = "gui/\(userID)/\(service.label)"
        let plist = homeDirectory
            .appendingPathComponent("Library/LaunchAgents/\(service.label).plist")
        switch command {
        case .start:
            guard state.installed else { throw Error(message: "\(service.rawValue.capitalized) LaunchAgent is not installed.") }
            if !state.running {
                let result = runner(["/bin/launchctl", "bootstrap", "gui/\(userID)", plist.path])
                guard result.status == 0 else { throw Error(message: commandMessage(result)) }
            }
        case .stop:
            if state.loaded {
                let result = runner(["/bin/launchctl", "bootout", target])
                guard result.status == 0 || !serviceSnapshot(service).loaded else {
                    throw Error(message: commandMessage(result))
                }
                awaitUnloaded(service)
            }
        case .restart:
            guard state.installed else { throw Error(message: "\(service.rawValue.capitalized) LaunchAgent is not installed.") }
            if state.loaded {
                _ = runner(["/bin/launchctl", "bootout", target])
                awaitUnloaded(service)
            }
            let result = runner(["/bin/launchctl", "bootstrap", "gui/\(userID)", plist.path])
            guard result.status == 0 else { throw Error(message: commandMessage(result)) }
        }
        return snapshot(checkLLM: false)
    }

    /// How long a stop or a restart waits, at the most, until launchd has let go of a service. launchd
    /// kills a program that has not ended five seconds after it was told to.
    public static let longestWait: TimeInterval = 10

    /// launchd answers `bootout` while the program is still ending, and refuses to load the service
    /// again before it is gone. The collector looks once a second whether it was told to end.
    private func awaitUnloaded(_ service: Service) {
        for _ in 0..<Int(Self.longestWait / 0.2) {
            guard serviceSnapshot(service).loaded else { return }
            pause(0.2)
        }
    }

    public static func parseEnvironment(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            values[key] = value
        }
        return values
    }

    public static func run(_ arguments: [String]) -> CommandResult {
        guard let executable = arguments.first else { return .init(status: 1, stdout: "", stderr: "Missing command") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(arguments.dropFirst())
        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        do {
            try process.run()
        } catch {
            return .init(status: 1, stdout: "", stderr: error.localizedDescription)
        }
        // Both pipes are drained before waiting. A command that writes more than a pipe holds, such as a
        // long model list, would otherwise block on the full pipe and never exit.
        let errorHandle = error.fileHandleForReading
        let errorData = PipeData()
        let drained = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: drained) {
            errorData.set(errorHandle.readDataToEndOfFile())
        }
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        drained.wait()
        process.waitUntilExit()
        return .init(
            status: process.terminationStatus,
            stdout: String(data: outputData, encoding: .utf8) ?? "",
            stderr: String(data: errorData.value, encoding: .utf8) ?? ""
        )
    }

    private final class PipeData: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        var value: Data {
            lock.lock()
            defer { lock.unlock() }
            return data
        }

        func set(_ new: Data) {
            lock.lock()
            data = new
            lock.unlock()
        }
    }

    private func serviceSnapshot(_ service: Service) -> ServiceSnapshot {
        let plist = homeDirectory.appendingPathComponent("Library/LaunchAgents/\(service.label).plist")
        let result = runner(["/bin/launchctl", "print", "gui/\(userID)/\(service.label)"])
        let running = result.status == 0 && result.stdout.contains("state = running")
        let pid = running
            ? result.stdout.split(separator: "\n").compactMap { line -> Int32? in
                let parts = line.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count >= 2, parts[0] == "pid" else { return nil }
                return Int32(parts[1])
            }.first
            : nil
        return ServiceSnapshot(
            service: service,
            installed: FileManager.default.isReadableFile(atPath: plist.path),
            loaded: result.status == 0,
            running: running,
            pid: pid
        )
    }

    private func llmSnapshot(
        _ environment: [String: String], check: ModelCheck, previous: LLMSnapshot?
    ) -> LLMSnapshot {
        let model = environment["LLM_MODEL"].flatMap { $0.isEmpty ? nil : $0 }
        let base = environment["LLM_BASE_URL"].flatMap { $0.isEmpty ? nil : $0 }
        let location = base.map(ModelProfile.reach(ofBaseURL:))
        let host = base.flatMap { URLComponents(string: $0)?.host }
        func result(reachable: Bool, available: Bool, checked: Bool, refused: Bool = false) -> LLMSnapshot {
            LLMSnapshot(
                configured: model != nil && base != nil, reachable: reachable, model: model,
                modelAvailable: available, location: location, host: host, checked: checked, keyRefused: refused
            )
        }
        let ask = check == .full || (check == .localOnly && location != .internet)
        guard ask, let base else {
            if check != .full, let previous, previous.checked, previous.model == model, previous.host == host {
                return previous
            }
            return result(reachable: false, available: false, checked: false)
        }
        // A hosted endpoint answers only with its key or login; a local one ignores it.
        let credential: StreamWatchModels.Credential = environment["LLM_AUTH"] == "anthropic-login"
            ? .anthropicLogin : .key(environment["LLM_API_KEY"] ?? "")
        switch StreamWatchModels.listModels(baseURL: base, credential: credential, runner: runner, anthropicCLI: anthropicCLI) {
        case let .models(ids):
            return result(reachable: true, available: model.map(ids.contains) == true, checked: true)
        case .keyRefused:
            return result(reachable: true, available: false, checked: true, refused: true)
        case .unreachable:
            return result(reachable: false, available: false, checked: true)
        }
    }

    private func integerQuery(at database: URL, sql: String) -> Int? {
        guard FileManager.default.isReadableFile(atPath: database.path) else { return nil }
        let result = runner(["/usr/bin/sqlite3", database.path, sql])
        guard result.status == 0 else { return nil }
        return Int(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func environment(at url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        return parseEnvironment(text)
    }

    private func ageSeconds(for url: URL) -> Int? {
        guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return nil }
        return max(0, Int(Date().timeIntervalSince(modified)))
    }

    private func commandMessage(_ result: CommandResult) -> String {
        let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return detail.isEmpty ? "Launchctl command failed." : detail
    }
}
