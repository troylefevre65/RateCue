// SPDX-License-Identifier: GPL-3.0-only
import Foundation

// What the Developer Mode menu, its alerts, the session log and the CLI say about StreamWatch.
// One wording for all of them, so that a menu item and its command report the same thing.

extension StreamWatchDeveloper.ServiceSnapshot {
    /// One phrase: `not installed`, `stopped`, `loaded, stopped`, `running` or `running (PID 123)`.
    public var statusText: String {
        guard installed else { return "not installed" }
        guard running else { return loaded ? "loaded, stopped" : "stopped" }
        return pid.map { "running (PID \($0))" } ?? "running"
    }
}

extension StreamWatchDeveloper.LLMSnapshot {
    /// What a look at the model endpoint found.
    public enum Readiness: String, CaseIterable, Codable, Sendable {
        case notConfigured, notChecked, keyRefused, unreachable, modelNotOffered, ready
    }

    public var readiness: Readiness {
        guard let model, !model.isEmpty else { return .notConfigured }
        if !checked { return .notChecked }
        if keyRefused { return .keyRefused }
        if !reachable { return .unreachable }
        return modelAvailable ? .ready : .modelNotOffered
    }

    /// The model's name, with its host when it is a hosted one. Nil when no model is configured.
    public var displayName: String? {
        guard let model, !model.isEmpty else { return nil }
        return location == .internet ? "\(model) (hosted, \(host ?? "internet"))" : model
    }

    /// One line: the model and what the last check found.
    public var statusText: String {
        guard let name = displayName else { return "not configured" }
        return switch readiness {
        case .notConfigured: "not configured"
        case .notChecked: "\(name), not checked"
        case .keyRefused: "\(name), API key refused"
        case .unreachable: "\(name), endpoint unreachable"
        case .modelNotOffered: "\(name), not in the endpoint's list"
        case .ready: "\(name), ready"
        }
    }

    /// What **Check Model Endpoint** shows when the check ends.
    public var checkNotice: (title: String, detail: String) {
        let name = displayName ?? "The model"
        let place = location.map { " \($0.label)" } ?? ""
        return switch readiness {
        case .notConfigured:
            ("No model is configured",
             "The StreamWatch agent has no model endpoint. Add one under Agent Model, or with 'developer model add'.")
        case .notChecked:
            ("The model endpoint was not asked",
             "\(name): no answer was requested from the endpoint\(place), so nothing is known about it.")
        case .keyRefused:
            ("The model endpoint refused the API key",
             "\(name): the endpoint\(place) answered and refused the key. Enter a new key under Agent Model > Edit Model.")
        case .unreachable:
            ("The model endpoint did not answer",
             "\(name): nothing answered at the endpoint\(place). Check that its server is running and that the address is right.")
        case .modelNotOffered:
            ("The endpoint does not offer the model",
             "\(name): the endpoint\(place) answered, and this model is not in its list. "
                + "'developer model models <name>' lists what it offers.")
        case .ready:
            ("The model endpoint is ready", "\(name): the endpoint\(place) answered, and it offers this model.")
        }
    }
}

extension StreamWatchDeveloper.Snapshot {
    public var reportText: String {
        reportAvailable ? "available\(reportAgeSeconds.map { " (\($0)s old)" } ?? "")" : "unavailable"
    }

    public var countsText: String {
        "Observed tracks: \(observationCount.map(String.init) ?? "—") • "
            + "cycles: \(cycleCount.map(String.init) ?? "—") • "
            + "findings: \(findingCount.map(String.init) ?? "—")"
    }

    /// The status rows of the Developer Mode menu, which **Refresh Status** shows when the read ends.
    public var statusLines: [String] {
        [
            "Collector: \(collector.statusText)", "Agent: \(agent.statusText)", "Model: \(llm.statusText)",
            "Report: \(reportText)", countsText
        ]
    }

    /// The session log line for a service that was started, stopped or restarted.
    public func controlLogLine(service: StreamWatchDeveloper.Service, command: StreamWatchDeveloper.Control) -> String {
        let state = service == .collector ? collector : agent
        return "StreamWatch \(service.rawValue): \(command.rawValue) requested; now \(state.statusText)"
    }
}

/// Where something is that StreamWatch wrote to be read: its report, or its page of the week's masters.
public struct StreamWatchPage: Codable, Equatable, Sendable {
    public let path: String
    public let available: Bool
    public let ageSeconds: Int?

    public init(path: String, available: Bool, ageSeconds: Int?) {
        self.path = path
        self.available = available
        self.ageSeconds = ageSeconds
    }
}

extension StreamWatchDeveloper {
    /// What stands in for the page of the week's masters while there is none, in the menu's alert and in the command.
    public static let noMastersYet = "StreamWatch after 0.4.0 writes the page, within a minute of the first track "
        + "whose master RateCue knows."

    /// The agent's report, for **Open StreamWatch Report** and `developer report`.
    public func report() -> StreamWatchPage { page(at: reportURL) }

    /// The page of how the week's tracks were mastered, for **Open the Week's Masters** and `developer masters`.
    /// It names what was played, so only the listener gets to it: the MCP helper has nothing of it.
    public func masters() -> StreamWatchPage { page(at: mastersURL) }

    /// The file, whether it can be read, and how old it is. Reads nothing else.
    private func page(at url: URL) -> StreamWatchPage {
        let readable = FileManager.default.isReadableFile(atPath: url.path)
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return StreamWatchPage(
            path: url.path, available: readable,
            ageSeconds: readable ? modified.map { max(0, Int(Date().timeIntervalSince($0))) } : nil
        )
    }
}
