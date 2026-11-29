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

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        userID: uid_t = getuid(),
        runner: @escaping Runner = StreamWatchDeveloper.run
    ) {
        self.homeDirectory = homeDirectory
        self.userID = userID
        self.runner = runner
    }

    public var reportURL: URL {
        let environment = Self.environment(at: homeDirectory.appendingPathComponent("streamwatch/agent.env"))
        if let path = environment["REPORT_PATH"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return homeDirectory.appendingPathComponent("streamwatch/report.md")
    }

    public func snapshot(checkLLM: Bool = false) -> Snapshot {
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
            llm: llmSnapshot(environment, check: checkLLM),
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
            }
        case .restart:
            guard state.installed else { throw Error(message: "\(service.rawValue.capitalized) LaunchAgent is not installed.") }
            if state.loaded {
                _ = runner(["/bin/launchctl", "bootout", target])
                Thread.sleep(forTimeInterval: 1)
            }
            let result = runner(["/bin/launchctl", "bootstrap", "gui/\(userID)", plist.path])
            guard result.status == 0 else { throw Error(message: commandMessage(result)) }
        }
        return snapshot(checkLLM: false)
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
            process.waitUntilExit()
        } catch {
            return .init(status: 1, stdout: "", stderr: error.localizedDescription)
        }
        let stdout = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return .init(status: process.terminationStatus, stdout: stdout, stderr: stderr)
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

    private func llmSnapshot(_ environment: [String: String], check: Bool) -> LLMSnapshot {
        let model = environment["LLM_MODEL"].flatMap { $0.isEmpty ? nil : $0 }
        let base = environment["LLM_BASE_URL"].flatMap { $0.isEmpty ? nil : $0 }
        guard check, let base, let url = URL(string: base)?.appendingPathComponent("models") else {
            return LLMSnapshot(configured: model != nil && base != nil, reachable: false,
                               model: model, modelAvailable: false)
        }
        let result = runner([
            "/usr/bin/curl", "--silent", "--show-error", "--fail", "--max-time", "3",
            url.absoluteString
        ])
        guard result.status == 0,
              let data = result.stdout.data(using: .utf8),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = body["data"] as? [[String: Any]] else {
            return LLMSnapshot(configured: true, reachable: false, model: model, modelAvailable: false)
        }
        let ids = rows.compactMap { $0["id"] as? String }
        return LLMSnapshot(
            configured: true, reachable: true, model: model,
            modelAvailable: model.map(ids.contains) == true
        )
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
