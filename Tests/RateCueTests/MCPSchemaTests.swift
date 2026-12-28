// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RateCueMCPCore
import RateCuePlatform
import Testing

/// What each MCP tool answers, held to the schema that the same tool gives out. A client may check an answer against that schema, and
/// refuses one that lacks a field the schema requires.
struct MCPSchemaTests {
    /// The words of JSON Schema that `faults` knows, which are those RateCue's schemas use.
    private static let words: Set<String> = [
        "type", "enum", "const", "required", "properties", "additionalProperties", "items", "minimum", "maximum",
        "exclusiveMinimum", "exclusiveMaximum", "pattern", "maxItems", "uniqueItems", "format"
    ]

    private static func kind(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return "boolean" }
            return number.doubleValue == number.doubleValue.rounded() ? "integer" : "number"
        }
        if value is String { return "string" }
        return value is [Any] ? "array" : "object"
    }

    /// Where a value is otherwise than its schema has it, by the names of the fields and never by what is in them. A word of the
    /// schema that is not known here is a fault too, so that a new one is not passed over.
    private static func faults(_ value: Any, _ schema: [String: Any], at place: String = "answer") -> [String] {
        let unknown = schema.keys.filter { !words.contains($0) }.sorted()
        var found = unknown.map { "\(place): nothing here checks \($0)" }
        let kind = kind(value)
        let one = (schema["type"] as? String).map { [$0] }
        if let kinds = one ?? schema["type"] as? [String], !kinds.contains(kind), kind != "integer" || !kinds.contains("number") {
            return found + ["\(place) is of the kind \(kind)"]
        }
        if let allowed = schema["enum"] as? [Any], !allowed.contains(where: { (value as AnyObject).isEqual($0) }) {
            found.append("\(place) is none of the values it may have")
        }
        if let only = schema["const"], !(value as AnyObject).isEqual(only) { found.append("\(place) is another value") }
        if let number = (value as? NSNumber)?.doubleValue, kind != "boolean" {
            let least = (schema["minimum"] as? NSNumber)?.doubleValue ?? -.infinity
            let most = (schema["maximum"] as? NSNumber)?.doubleValue ?? .infinity
            let above = (schema["exclusiveMinimum"] as? NSNumber)?.doubleValue ?? -.infinity
            let below = (schema["exclusiveMaximum"] as? NSNumber)?.doubleValue ?? .infinity
            if number < least || number > most || number <= above || number >= below { found.append("\(place) is out of its range") }
        }
        if let text = value as? String {
            if let pattern = schema["pattern"] as? String, text.range(of: pattern, options: .regularExpression) == nil {
                found.append("\(place) is not written as it should be")
            }
            if schema["format"] as? String == "date-time", ISO8601DateFormatter().date(from: text) == nil {
                found.append("\(place) is no date")
            }
        }
        if let list = value as? [Any] { found += faults(list: list, schema, at: place) }
        if let object = value as? [String: Any] { found += faults(object: object, schema, at: place) }
        return found
    }

    private static func faults(list: [Any], _ schema: [String: Any], at place: String) -> [String] {
        var found: [String] = []
        if let most = schema["maxItems"] as? Int, list.count > most { found.append("\(place) has too many") }
        if schema["uniqueItems"] as? Bool == true, NSSet(array: list).count != list.count { found.append("\(place) has one twice") }
        guard let items = schema["items"] as? [String: Any] else { return found }
        for (index, item) in list.enumerated() { found += faults(item, items, at: "\(place)[\(index)]") }
        return found
    }

    private static func faults(object: [String: Any], _ schema: [String: Any], at place: String) -> [String] {
        let properties = schema["properties"] as? [String: Any] ?? [:]
        let required = schema["required"] as? [String] ?? []
        var found = required.filter { object[$0] == nil }.sorted().map { "\(place).\($0) is absent" }
        for name in object.keys.sorted() {
            if let property = properties[name] as? [String: Any] {
                found += faults(object[name]!, property, at: "\(place).\(name)")
            } else if schema["additionalProperties"] as? Bool == false {
                found.append("\(place).\(name) is not in the schema")
            }
        }
        return found
    }

    /// The answer and the schema as a client gets them: as JSON.
    private func faults(_ tool: MCPTool, _ arguments: [String: Any]) throws -> [String] {
        func sent(_ object: [String: Any]) throws -> [String: Any] {
            let data = try JSONSerialization.data(withJSONObject: object)
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let answer = try tool.run(arguments) { false }
        return Self.faults(try sent(answer), try sent(tool.outputSchema))
    }

    private let arguments: [String: [String: Any]] = [
        "ratecue_playback": ["command": "play"],
        "ratecue_set_preference": ["name": "showMark", "enabled": true],
        "ratecue_set_switch_ahead": ["leadMilliseconds": NSNull()],
        "ratecue_set_launch_at_login": ["enabled": true],
        "ratecue_streamwatch_control": ["service": "collector", "command": "start"]
    ]

    /// A status of the menu app: with a format and all that goes with it, or with none.
    private func snapshot(known: Bool) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123, menuTitle: "title", certainty: "words",
            correlationScore: 0, correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: known ? "playing" : nil, automaticPanelStatus: nil,
            publicationStatus: known ? "priorOnly" : "noContext", correlationModelVersion: 2,
            contributions: known
                ? [.init(source: "ratePrior", candidate: nil, strength: "prior", likelihoodRatio: 1, logOddsContribution: 0)] : [],
            upcoming: known ? .init(stage: "prebuffered", rateHz: 44_100, bitDepth: 16, changesCurrentItem: false) : nil,
            deviceRateHz: known ? 96_000 : nil, deviceBitDepth: known ? 24 : nil,
            displayRateHz: known ? 96_000 : nil, displayBitDepth: known ? 24 : nil, displayLossy: false,
            certaintyLevel: known ? "decoderConfirmed" : "unknown", otherRateSwitchers: [],
            availableUpdateVersion: known ? "9.9" : nil, musicVolume: known ? 100 : nil
        )
    }

    private func trace() throws -> FirstTrackTrace {
        let playing: FirstTrackTrace.Event = .init(
            kind: .sample, atMilliseconds: 100, playbackGeneration: 1, routeGeneration: 1,
            collectionStartMilliseconds: 50, availableAtMilliseconds: 100, state: .playing, disposition: .used,
            reportedRateHz: 44_100, trackChanged: false, processChanged: false
        )
        return try FirstTrackTrace.decode(JSONSerialization.data(withJSONObject: [
            "schemaVersion": 2, "clockBasis": "processUptimeRelativeToFirstRetainedEvent",
            "sessionBoundary": "captureStartNotListeningSession", "endedAtMilliseconds": 200, "bounded": false,
            "preRollTruncated": false, "events": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(playing))]
        ]))
    }

    /// Every tool, against an app that knows all that is asked or nothing of it.
    private func tools(_ store: SettingsStore, _ developer: StreamWatchDeveloper, known: Bool) throws -> [MCPTool] {
        let status = snapshot(known: known)
        let trace = try trace()
        let access: [String: any Sendable] = known ? ["accessibilityAccess": true, "musicAccessWithheld": false] : ["accessibilityAccess": false]
        let all: [String: any Sendable] = [
            "playbackState": "playing", "sourceRateHz": 96_000, "sourceBitDepth": 24, "preferredDeviceRateHz": 96_000,
            "observationAgeMilliseconds": 120, "autoSwitchEnabled": true, "activeOutputs": ["a device"]
        ]
        let observation: [String: any Sendable] = known ? all : ["autoSwitchEnabled": false]
        let exchange: MCPToolset.Exchange = { action, argument, _ in
            switch action {
            case .loginItem: return ["status": "enabled"]
            case .diagnostics: return access
            case .traceExport, .traceRestart: return try trace.exchangeObject()
            case .traceStop: return ["stopped": true]
            case .playback:
                let sent: [String: Any] = ["command": argument ?? "", "commandSent": true, "confirmed": false]
                return sent
            case .qualificationSnapshot: return observation
            default: throw AppExchange.Failure.noResponse
            }
        }
        return MCPToolset.standard(
            allowControl: true, reader: { _ in status }, settings: store, developer: developer, version: { "0.11.4" },
            exchange: exchange
        )
    }

    @Test func everyAnswerHoldsToTheSchemaOfItsTool() throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent("ratecue-schema-\(UUID().uuidString)")
        defer { try? files.removeItem(at: home) }
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try files.createDirectory(at: agents, withIntermediateDirectories: true)
        // launchd knows of no service here, and loads one when it is told to.
        let developer = StreamWatchDeveloper(homeDirectory: home, userID: 501, runner: { command in
            .init(status: command.contains("print") ? 113 : 0, stdout: "", stderr: "")
        }, anthropicCLI: nil)
        let domain = try TestDomain()
        defer { domain.remove() }
        let store = SettingsStore(domain: domain.name)
        try store.apply([.developerMode(true)])

        // A Mac without StreamWatch, and an app that follows nothing.
        let without = try tools(store, developer, known: false)
        #expect(without.count == 14)
        for tool in without where tool.name != "ratecue_streamwatch_control" {
            let found = try faults(tool, arguments[tool.name] ?? [:])
            #expect(found.isEmpty, "\(tool.name), with nothing known: \(found)")
        }
        // A collector is installed and does not run, and the app knows all that is asked.
        try "<plist/>".write(to: agents.appendingPathComponent("com.streamwatch.collector.plist"), atomically: true, encoding: .utf8)
        for tool in try tools(store, developer, known: true) {
            let found = try faults(tool, arguments[tool.name] ?? [:])
            #expect(found.isEmpty, "\(tool.name): \(found)")
        }
    }

    @Test func theCheckItselfFindsWhatIsAmiss() {
        let schema: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["pid", "state"],
            "properties": [
                "pid": ["type": ["integer", "null"], "minimum": 1], "state": ["enum": ["on", NSNull()] as [Any]],
                "list": ["type": "array", "maxItems": 1, "items": ["type": "string"]]
            ] as [String: Any]
        ]
        #expect(Self.faults(["pid": NSNull(), "state": NSNull()], schema) == [])
        #expect(Self.faults(["pid": 4, "state": "on", "list": ["a"]] as [String: Any], schema) == [])
        #expect(Self.faults(["state": "on"], schema) == ["answer.pid is absent"])
        #expect(Self.faults(["pid": 0, "state": "off"] as [String: Any], schema)
            == ["answer.pid is out of its range", "answer.state is none of the values it may have"])
        #expect(Self.faults(["pid": true, "state": "on"] as [String: Any], schema) == ["answer.pid is of the kind boolean"])
        #expect(Self.faults(["pid": 1, "state": "on", "list": ["a", 2] as [Any], "host": "x"] as [String: Any], schema)
            == ["answer.host is not in the schema", "answer.list has too many", "answer.list[1] is of the kind integer"])
        #expect(Self.faults("a", ["minLength": 2]) == ["answer: nothing here checks minLength"])
    }
}
