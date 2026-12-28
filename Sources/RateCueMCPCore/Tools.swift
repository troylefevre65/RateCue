// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RateCuePlatform

/// The MCP tool surface. Every tool returns typed values only: no device names, paths, titles or free text.
public enum MCPToolset {
    public typealias Exchange = @Sendable (AppExchange.Action, String?, TimeInterval) throws -> Any

    private static let null = NSNull()
    private static let states = ["playing", "paused", "stopped"]
    /// The on/off options a control tool may set. Left out on purpose: the options that name a device or
    /// a path, the ones that operate Music's interface or capture hardware, and the two the
    /// specification lets only a person turn on, after a confirmation: Presentation Mode, which stops
    /// the screen locking on its own, and the automatic update check, which uses the network.
    /// Developer Mode is left out too: it is the condition for the StreamWatch tools, so a client
    /// that could turn it on could meet that condition for itself.
    private static let preferences = [
        "monitorMusic", "autoSwitch", "showSampleRate", "showBitDepth", "showMark", "midiSetupSwitcher",
        "midiMatchBitDepth", "midiDepthRoom", "midiSwitchPause", "midiSwitchStepUp", "keepAlertsOffOutput"
    ]
    private static let commands = AppExchange.Action.playback.arguments!

    private static func object(_ properties: [String: Any]) -> [String: Any] {
        ["type": "object", "additionalProperties": false, "required": properties.keys.sorted(), "properties": properties]
    }

    /// JSON true/false only; JSON numbers also bridge to Bool, so the type is checked explicitly.
    private static func flag(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func whole(_ value: Any?, _ range: ClosedRange<Int>) -> Int? {
        guard flag(value) == nil, let number = value as? Int, range.contains(number) else { return nil }
        return number
    }

    private static func settingsObject(_ settings: SettingsStore) throws -> [String: Any] {
        let value = try settings.read()
        return [
            "monitorMusic": value.monitorMusic, "autoSwitch": value.autoSwitch,
            "showSampleRate": value.showSampleRate, "showBitDepth": value.showBitDepth,
            "showMark": value.showMark,
            "autoReadMusicPanel": value.autoReadMusicPanel,
            "developerMode": value.developerMode,
            "midiSetupSwitcher": value.midiSetupSwitcher,
            "midiMatchBitDepth": value.midiSetupMatchBitDepth,
            "midiDepthRoom": value.midiSetupDepthRoom,
            "midiSwitchAheadMilliseconds": value.midiSetupPredictiveLeadMilliseconds as Any? ?? null,
            "midiSwitchPause": value.midiSetupPauseDuringSwitch,
            "midiSwitchStepUp": value.midiSetupSwitchForStepUp,
            "automaticUpdateCheck": value.automaticUpdateCheck,
            "presentationMode": value.presentationMode,
            "keepAlertsOffOutput": value.keepAlertsOffOutput,
            "preferredDeviceSelected": value.preferredOutputUID != nil,
            "localAudioAuthorized": value.authorizedAudioPath != nil
        ]
    }

    /// The format on display and how sure RateCue is of it. Before this tool an assistant could read the
    /// bit-depth model's scores and not the format the menu bar shows.
    public static func format(reader: @escaping MCPServer.Reader) -> MCPTool {
        MCPTool(
            name: "ratecue_get_format",
            description: "Read the format RateCue shows for the current track and how sure it is: source rate and depth or lossy, whether a lossy stream is Dolby Atmos, the certainty level, whether it is confirmed or an estimate, the next track's buffered or queued format, with the better stream Music set aside for it when it set one aside, or that it is a Dolby Atmos stream, the device's format, in deviceMatch whether that is the track's, where RateCue can say: matches, onPurpose while RateCue holds or leaves it at another one, or differs, in stepUpWait the stream the device is being kept at while Music plays a lesser one and is expected to switch to it, in droppedFrom the lossless stream Music dropped the track from while it plays a lossy one, and in depthRoom whether an option keeps the device at more bits than the track because Music changes the level of its tracks, which are the three times the device and the track differ on purpose, whether macOS plays alerts and sound effects through that device, Music's own volume, which turns the audio down when it is below 100, whether RateCue is set to change the device's format itself, which is when it warns of a reduced volume or another rate switcher, and whether a confirmation rests on a stream label kept from an earlier run of RateCue. An estimate is unverified.",
            outputSchema: FormatOutput.schema
        ) { _, cancelled in try FormatOutput.make(reader(cancelled)) }
    }

    private static let loginStates = ["enabled", "requiresApproval", "notRegistered", "notFound"]

    /// About, Launch at Login and Accessibility Access, as values. Nothing here is changed or requested.
    static func appInformation(
        version: @escaping @Sendable () throws -> String, reader: @escaping MCPServer.Reader,
        exchange: @escaping Exchange
    ) -> MCPTool {
        MCPTool(
            name: "ratecue_get_app_info",
            description: "Read RateCue's version, the version of a newer release when a check for updates found one, whether Launch at Login is on, whether the app has Accessibility access, and in musicAccessWithheld whether macOS refused its last read of Music's window all the same, as macOS does while its question about RateCue and Music is unanswered. Makes no network request.",
            outputSchema: object([
                "version": ["type": "string", "pattern": "^[0-9]+(\\.[0-9]+){0,3}$"],
                "availableUpdateVersion": ["type": ["string", "null"], "pattern": "^[0-9]+(\\.[0-9]+){0,3}$"],
                "launchAtLogin": ["enum": loginStates],
                "accessibilityAccess": ["type": "boolean"],
                "musicAccessWithheld": ["type": ["boolean", "null"]]
            ]),
            timeout: 6
        ) { _, cancelled in
            // A version is digits and dots. Anything else, such as a development label, is not passed on.
            func plain(_ text: String) -> String? { ReleaseVersion(text) == nil || text.hasPrefix("v") ? nil : text }
            guard let own = plain(try version()) else { throw AppExchange.Failure.failed }
            let update = try reader(cancelled).availableUpdateVersion
            guard update == nil || update.flatMap(plain) != nil,
                  let login = (try exchange(.loginItem, "status", 2) as? [String: Any])?["status"] as? String,
                  loginStates.contains(login),
                  let diagnostics = try exchange(.diagnostics, nil, 2) as? [String: Any],
                  let access = flag(diagnostics["accessibilityAccess"])
            else { throw AppExchange.Failure.invalidResponse }
            // An app from before 0.8.5 does not say whether a read was refused. That is null here, and
            // not taken as false.
            let withheld = diagnostics["musicAccessWithheld"]
            guard withheld == nil || flag(withheld) != nil else { throw AppExchange.Failure.invalidResponse }
            return ["version": own, "availableUpdateVersion": update as Any? ?? null,
                    "launchAtLogin": login, "accessibilityAccess": access,
                    "musicAccessWithheld": flag(withheld) as Any? ?? null]
        }
    }

    public static func diagnostics(reader: @escaping MCPServer.Reader) -> MCPTool {
        MCPTool(
            name: "ratecue_get_diagnostics",
            description: "Read the current redacted menu snapshot. Scores are uncalibrated; correlated depth is unverified. History and benchmarks are unavailable.",
            outputSchema: SnapshotOutput.schema
        ) { _, cancelled in try SnapshotOutput.make(reader(cancelled)) }
    }

    static func developerObject(
        _ developer: StreamWatchDeveloper, check: StreamWatchDeveloper.ModelCheck
    ) throws -> [String: Any] {
        let data = try JSONEncoder().encode(developer.snapshot(check: check))
        guard var value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppExchange.Failure.invalidResponse
        }
        // Where the model is, as a category. The endpoint's host name is an identifier and stays out.
        if var llm = value["llm"] as? [String: Any] {
            llm.removeValue(forKey: "host")
            value["llm"] = llm
        }
        return withNulls(value, for: developerOutput)
    }

    /// The encoder leaves out what is nil, such as the process of a service that does not run, and the schema requires every
    /// field: a client that checks the answer against it would refuse the whole. So what is not known is null, as it is in the
    /// answers of the other tools.
    private static func withNulls(_ value: [String: Any], for schema: [String: Any]) -> [String: Any] {
        let properties = schema["properties"] as? [String: Any] ?? [:]
        var value = value
        for (name, property) in properties {
            if let inner = value[name] as? [String: Any], let property = property as? [String: Any] {
                value[name] = withNulls(inner, for: property)
            } else if value[name] == nil {
                value[name] = null
            }
        }
        return value
    }

    private static var developerOutput: [String: Any] {
        let boolean: [String: Any] = ["type": "boolean"]
        let integer: [String: Any] = ["type": ["integer", "null"], "minimum": 0]
        let optionalPID: [String: Any] = ["type": ["integer", "null"], "minimum": 1]
        let service = object([
            "service": ["enum": StreamWatchDeveloper.Service.allCases.map(\.rawValue)],
            "installed": boolean,
            "loaded": boolean,
            "running": boolean,
            "pid": optionalPID
        ])
        return object([
            "collector": service,
            "agent": service,
            "llm": object([
                "configured": boolean, "reachable": boolean,
                "model": ["type": ["string", "null"]], "modelAvailable": boolean,
                "location": ["type": ["string", "null"], "enum": ["thisMac", "localNetwork", "internet", NSNull()]],
                "checked": boolean, "keyRefused": boolean
            ]),
            "reportAvailable": boolean,
            "reportAgeSeconds": integer,
            "collectorDatabaseAvailable": boolean,
            "observationCount": integer,
            "agentDatabaseAvailable": boolean,
            "cycleCount": integer,
            "findingCount": integer
        ])
    }

    /// Read-only tools, plus control tools when the user has explicitly allowed them for this helper.
    /// `MCP-SPECIFICATION.md` has the table of every RateCue function with its CLI command and tool.
    /// Nothing here writes audio hardware; rate switching stays with RateCue's deterministic engine.
    public static func standard(
        allowControl: Bool,
        reader: @escaping MCPServer.Reader = { try MenuDiagnosticsStore.readValidated(isCancelled: $0) },
        settings: SettingsStore = SettingsStore(),
        developer: StreamWatchDeveloper = StreamWatchDeveloper(),
        version: @escaping @Sendable () throws -> String = { try AppInformation().version },
        exchange: @escaping Exchange = { try AppExchange.send($0, argument: $1, timeout: $2) }
    ) -> [MCPTool] {
        let boolean: [String: Any] = ["type": "boolean"]
        let integer: [String: Any] = ["type": ["integer", "null"], "minimum": 0]
        let outcome: [String: Any] = ["enum": ["observedByDeadline", "observedAfterDeadline", "notObservedByDeadline", "inconclusive"]]
        var settingsProperties = Dictionary(uniqueKeysWithValues: (preferences + [
            "autoReadMusicPanel", "preferredDeviceSelected", "localAudioAuthorized", "automaticUpdateCheck",
            "presentationMode", "developerMode"
        ]).map { ($0, boolean as Any) })
        settingsProperties["midiSwitchAheadMilliseconds"] = ["type": ["integer", "null"], "minimum": 0, "maximum": 1_000]
        let settingsOutput = object(settingsProperties)
        var tools = [
            diagnostics(reader: reader),
            format(reader: reader),
            appInformation(version: version, reader: reader, exchange: exchange),
            MCPTool(
                name: "ratecue_get_settings",
                description: "Read RateCue's preferences: every on/off option and the Switch Ahead lead in milliseconds (null when off). Device identity and local paths are reported only as present or absent.",
                outputSchema: settingsOutput
            ) { _, _ in try settingsObject(settings) },
            MCPTool(
                name: "ratecue_get_streamwatch_status",
                description: "Read StreamWatch collector, agent, model and local research status. Requires Developer Mode, which is turned on at the Mac and cannot be set through MCP.",
                outputSchema: developerOutput,
                timeout: 6
            ) { _, _ in
                guard try settings.read().developerMode else { throw AppExchange.Failure.failed }
                // A hosted endpoint is asked only when a person asks, never because a tool was called.
                return try developerObject(developer, check: .localOnly)
            },
            MCPTool(
                name: "ratecue_get_qualification_snapshot",
                description: "Read the menu app's current observation: playback state, source rate and depth as displayed, preferred device rate and whether automatic switching is on. Unverified.",
                outputSchema: object([
                    "playbackState": ["enum": states + [null] as [Any]], "observationAgeMilliseconds": integer,
                    "sourceRateHz": integer, "sourceBitDepth": integer, "preferredDeviceRateHz": integer,
                    "autoSwitchEnabled": boolean, "activeOutputCount": ["type": "integer", "minimum": 0]
                ])
            ) { _, _ in
                guard let value = try exchange(.qualificationSnapshot, nil, 2) as? [String: Any],
                      let automatic = flag(value["autoSwitchEnabled"]) else { throw AppExchange.Failure.invalidResponse }
                let state = value["playbackState"] as? String
                return [
                    "playbackState": state.flatMap { states.contains($0) ? $0 : nil } ?? null as Any,
                    "observationAgeMilliseconds": whole(value["observationAgeMilliseconds"], 0...86_400_000) ?? null as Any,
                    "sourceRateHz": whole(value["sourceRateHz"], 1...768_000) ?? null as Any,
                    "sourceBitDepth": whole(value["sourceBitDepth"], 1...32) ?? null as Any,
                    "preferredDeviceRateHz": whole(value["preferredDeviceRateHz"], 1...768_000) ?? null as Any,
                    "autoSwitchEnabled": automatic,
                    "activeOutputCount": min((value["activeOutputs"] as? [Any])?.count ?? 0, 64)
                ]
            },
            MCPTool(
                name: "ratecue_get_first_track_assessment",
                description: "Assess the first track captured by a trace-enabled menu app: delays for reported rate, displayed depth and device alignment, observed facts, a rule-based hypothesis and a timeline. The hypothesis is consistent with the trace, not a proven cause.",
                inputSchema: [
                    "type": "object", "additionalProperties": false,
                    "properties": ["deadlineMilliseconds": ["type": "integer", "minimum": 1, "maximum": 120_000]]
                ],
                outputSchema: object([
                    "diagnosticVersion": ["const": 2], "deadlineMilliseconds": ["type": "integer"],
                    "firstPlayingEventIndex": integer, "boundaryUncertaintyMilliseconds": integer,
                    "rate": outcome, "rateDelayMilliseconds": integer,
                    "displayedDepth": outcome, "displayedDepthDelayMilliseconds": integer,
                    "deviceAligned": outcome, "deviceAlignedDelayMilliseconds": integer,
                    "findings": ["type": "array", "items": object([
                        "fact": ["type": "string"], "eventIndices": ["type": "array", "items": ["type": "integer"]]
                    ])],
                    "ruleHypothesis": ["enum": FirstTrackAssessment.Mechanism.allCases.map(\.rawValue)],
                    "timeline": ["type": "array", "maxItems": FirstTrackTimeline.maximumRows, "items": ["type": "string"]],
                    "rootCause": ["type": "null"], "independentPlaybackBoundary": ["type": "null"],
                    "logVisibilityTime": ["type": "null"]
                ]),
                timeout: 4,
                accepts: { $0.isEmpty || ($0.count == 1 && whole($0["deadlineMilliseconds"], 1...120_000) != nil) }
            ) { arguments, _ in
                let trace = try FirstTrackTrace.request(send: { try exchange($0, nil, 2) })
                let assessment = try FirstTrackAssessment.assess(
                    trace, deadlineMilliseconds: whole(arguments["deadlineMilliseconds"], 1...120_000) ?? 10_000,
                    includeTimeline: true
                )
                guard let value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(assessment)) as? [String: Any]
                else { throw AppExchange.Failure.invalidResponse }
                return value
            }
        ]
        guard allowControl else { return tools }

        let capture = object(["capturing": boolean])
        tools += [
            MCPTool(
                name: "ratecue_streamwatch_control",
                description: "Start, stop or restart one StreamWatch user LaunchAgent. Requires MCP control opt-in and Developer Mode, which is turned on at the Mac and cannot be set through MCP.",
                inputSchema: [
                    "type": "object", "additionalProperties": false, "required": ["service", "command"],
                    "properties": [
                        "service": ["enum": StreamWatchDeveloper.Service.allCases.map(\.rawValue)],
                        "command": ["enum": StreamWatchDeveloper.Control.allCases.map(\.rawValue)]
                    ]
                ],
                outputSchema: developerOutput, readOnly: false, timeout: StreamWatchDeveloper.longestWait + 5,
                accepts: {
                    $0.count == 2
                        && ($0["service"] as? String).flatMap(StreamWatchDeveloper.Service.init(rawValue:)) != nil
                        && ($0["command"] as? String).flatMap(StreamWatchDeveloper.Control.init(rawValue:)) != nil
                }
            ) { arguments, _ in
                guard try settings.read().developerMode,
                      let service = (arguments["service"] as? String)
                        .flatMap(StreamWatchDeveloper.Service.init(rawValue:)),
                      let command = (arguments["command"] as? String)
                        .flatMap(StreamWatchDeveloper.Control.init(rawValue:)) else {
                    throw AppExchange.Failure.failed
                }
                _ = try developer.control(service: service, command: command)
                return try developerObject(developer, check: .skip)
            },
            MCPTool(
                name: "ratecue_restart_first_track_capture",
                description: "Drop the buffered first-track trace and wait for the next playback start. Affects only the diagnostic buffer.",
                outputSchema: capture, readOnly: false
            ) { _, _ in
                _ = try FirstTrackTrace.request(restart: true, send: { try exchange($0, nil, 2) })
                return ["capturing": true]
            },
            MCPTool(
                name: "ratecue_stop_first_track_capture",
                description: "Stop first-track capture and drop its buffer.",
                outputSchema: capture, readOnly: false
            ) { _, _ in
                _ = try exchange(.traceStop, nil, 2)
                return ["capturing": false]
            },
            MCPTool(
                name: "ratecue_playback",
                description: "Send one transport command to Music through the menu app. It cannot choose what plays.",
                inputSchema: [
                    "type": "object", "additionalProperties": false, "required": ["command"],
                    "properties": ["command": ["enum": commands]]
                ],
                outputSchema: object([
                    "command": ["enum": commands], "commandSent": boolean, "confirmed": boolean,
                    "playbackState": ["enum": states + ["unknown"]]
                ]),
                readOnly: false, timeout: 10,
                accepts: { $0.count == 1 && ($0["command"] as? String).map(commands.contains) == true }
            ) { arguments, _ in
                let command = arguments["command"] as! String
                guard let value = try exchange(.playback, command, 8) as? [String: Any],
                      let sent = flag(value["commandSent"]), let confirmed = flag(value["confirmed"])
                else { throw AppExchange.Failure.invalidResponse }
                let state = value["playbackState"] as? String
                return ["command": command, "commandSent": sent, "confirmed": confirmed,
                        "playbackState": state.flatMap { states.contains($0) ? $0 : nil } ?? "unknown"]
            },
            MCPTool(
                name: "ratecue_set_preference",
                description: "Turn one RateCue on/off preference on or off. Turning autoSwitch or midiSetupSwitcher on lets RateCue's own engine change the device's format, and turning keepAlertsOffOutput on lets it send macOS alerts and sound effects to the Mac's built-in output; this tool never writes hardware itself.",
                inputSchema: [
                    "type": "object", "additionalProperties": false, "required": ["name", "enabled"],
                    "properties": ["name": ["enum": preferences], "enabled": boolean]
                ],
                outputSchema: settingsOutput, readOnly: false,
                accepts: {
                    $0.count == 2 && ($0["name"] as? String).map(preferences.contains) == true
                        && flag($0["enabled"]) != nil
                }
            ) { arguments, _ in
                let on = flag(arguments["enabled"])!
                let edit: SettingEdit = switch arguments["name"] as! String {
                case "monitorMusic": .monitorMusic(on)
                case "autoSwitch": .autoSwitch(on)
                case "showSampleRate": .showSampleRate(on)
                case "showBitDepth": .showBitDepth(on)
                case "showMark": .showMark(on)
                case "midiSetupSwitcher": .midiSetupSwitcher(on)
                case "midiMatchBitDepth": .midiSetupMatchBitDepth(on)
                case "midiDepthRoom": .midiSetupDepthRoom(on)
                case "midiSwitchPause": .midiSetupPauseDuringSwitch(on)
                case "midiSwitchStepUp": .midiSetupSwitchForStepUp(on)
                case "keepAlertsOffOutput": .keepAlertsOffOutput(on)
                default: throw AppExchange.Failure.failed
                }
                try settings.apply([edit])
                return try settingsObject(settings)
            },
            MCPTool(
                name: "ratecue_set_switch_ahead",
                description: "Set Switch Ahead of Track Change: how many milliseconds before the predicted end of a track the MIDI Setup Switcher writes the next track's format, or null to turn it off. Beta; an early write cuts into the end of the current track.",
                inputSchema: [
                    "type": "object", "additionalProperties": false, "required": ["leadMilliseconds"],
                    "properties": ["leadMilliseconds": ["type": ["integer", "null"], "minimum": 0, "maximum": 1_000]]
                ],
                outputSchema: settingsOutput, readOnly: false,
                accepts: {
                    $0.count == 1 && ($0["leadMilliseconds"] is NSNull || whole($0["leadMilliseconds"], 0...1_000) != nil)
                }
            ) { arguments, _ in
                try settings.apply([.midiSetupPredictiveLead(whole(arguments["leadMilliseconds"], 0...1_000))])
                return try settingsObject(settings)
            },
            MCPTool(
                name: "ratecue_set_launch_at_login",
                description: "Turn Launch at Login on or off through the menu app. macOS may still ask the person to approve the login item.",
                inputSchema: [
                    "type": "object", "additionalProperties": false, "required": ["enabled"],
                    "properties": ["enabled": boolean]
                ],
                outputSchema: object(["launchAtLogin": ["enum": loginStates]]), readOnly: false, timeout: 5,
                accepts: { $0.count == 1 && flag($0["enabled"]) != nil }
            ) { arguments, _ in
                let argument = flag(arguments["enabled"])! ? "on" : "off"
                guard let status = (try exchange(.loginItem, argument, 3) as? [String: Any])?["status"] as? String,
                      loginStates.contains(status) else { throw AppExchange.Failure.invalidResponse }
                return ["launchAtLogin": status]
            }
        ]
        return tools
    }
}
