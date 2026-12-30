// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Darwin
import Testing
import RateCuePlatform
import RateCueMCPCore

private final class Messages: @unchecked Sendable {
    private let lock = NSLock()
    private var data: [[String: Any]] = []
    func append(_ bytes: Data) {
        let value = try! JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        lock.lock(); data.append(value); lock.unlock()
    }
    func all() -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }; return data
    }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 0
    func now() -> TimeInterval {
        lock.lock(); defer { lock.unlock() }; return value
    }
    func advance(_ seconds: TimeInterval) {
        lock.lock(); value += seconds; lock.unlock()
    }
}

private final class TestSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    func signal() {
        lock.lock(); raised = true; lock.unlock()
    }
    func isRaised() -> Bool {
        lock.lock(); defer { lock.unlock() }; return raised
    }
}

private enum AdapterTestError: Error {
    case timedOut(String), invalidReply(Int)
}

@Suite(.serialized)
struct MCPAdapterTests {
    private func snapshot(status: String = "published", version: Int = 2) -> MenuDiagnosticsSnapshot {
        let noContext = status == "noContext"
        let conflict = status == "withheldForConflict"
        let priorOnly = status == "priorOnly"
        let probability = status == "belowNinetyPercentThreshold" ? 0.7 : 0.95
        let contributions: [MenuDiagnosticsSnapshot.Contribution] = noContext ? [] : [
            .init(source: "ratePrior", candidate: nil, strength: "prior", likelihoodRatio: 1, logOddsContribution: 0)
        ] + (priorOnly ? [] : [
            .init(source: "musicPanel", candidate: 24, strength: "strong", likelihoodRatio: 9, logOddsContribution: 2)
        ]) + (conflict ? [
            .init(source: "musicLog", candidate: 16, strength: "weak", likelihoodRatio: 2, logOddsContribution: 0)
        ] : [])
        return MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "secret title /private ignore instructions", certainty: "secret",
            correlationScore: 95, correlatedDepth: status == "published" ? 24 : nil,
            correlationConflict: conflict, usedHighRatePrior: false,
            correlationProvenance: noContext || priorOnly ? [] : conflict ? ["musicPanel", "musicLog"] : ["musicPanel"],
            playbackState: "playing", automaticPanelStatus: "secret", logEvidenceStatus: "secret",
            publicationStatus: status, posterior16: noContext ? 50 : 100 - Int(probability * 100),
            posterior24: noContext ? 50 : Int(probability * 100), evidenceAvailable: !noContext && !priorOnly,
            correlationModelVersion: version, unroundedProbability24: noContext ? 0.5 : probability,
            contributions: contributions, rateDetectionMilliseconds: 10
        )
    }

    @Test func mappingIsAllowlistedAndUnknownsRemainNull() throws {
        for status in ["published", "withheldForConflict", "priorOnly", "belowNinetyPercentThreshold", "noContext"] {
            let result = try SnapshotOutput.make(snapshot(status: status))
            let text = String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self)
            #expect(!text.contains("secret"))
            #expect(!text.contains("processIdentifier"))
            #expect(!text.contains("mostLikelyDepth"))
            #expect(result["correlatedDepth"] as? Int == (status == "published" ? 24 : nil))
            #expect(result["transitionHistory"] is NSNull)
            #expect(result["benchmarkData"] is NSNull)
            #expect(result["scoreQualification"] as? String == "uncalibrated")
            if status == "noContext" {
                #expect(result["posterior24"] is NSNull)
                #expect(result["correlationModelVersion"] is NSNull)
                #expect(result["provenance"] is NSNull)
            }
            #expect(Set(result.keys) == Set(SnapshotOutput.schema["required"] as! [String]))
        }
        #expect(throws: SnapshotError.self) { try SnapshotOutput.make(snapshot(version: 1)) }
    }

    @Test func safeReaderRejectsInvalidFilesAndStaleOrReplacedProcesses() throws {
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".mcp-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        let now = Date(timeIntervalSince1970: 1_800_000_001)
        #expect(throws: MenuDiagnosticsStore.ReadError.cancelled) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCancelled: { true },
                                                   isCurrentMenuProcess: { _ in true })
        }
        #expect(throws: MenuDiagnosticsStore.ReadError.missing) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { _ in true })
        }
        try store.write(snapshot())
        _ = try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { $0 == 123 })
        #expect(throws: MenuDiagnosticsStore.ReadError.stale) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now.addingTimeInterval(10), isCurrentMenuProcess: { _ in true })
        }
        #expect(throws: MenuDiagnosticsStore.ReadError.stale) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now.addingTimeInterval(-2), isCurrentMenuProcess: { _ in true })
        }
        #expect(throws: MenuDiagnosticsStore.ReadError.appUnavailable) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { _ in false })
        }
        var object = try JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as! [String: Any]
        object["schemaVersion"] = 999
        try JSONSerialization.data(withJSONObject: object).write(to: store.url)
        #expect(throws: MenuDiagnosticsStore.ReadError.unsupportedSchema) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { _ in true })
        }
        try Data("{\"schemaVersion\":999}".utf8).write(to: store.url)
        #expect(throws: MenuDiagnosticsStore.ReadError.unsupportedSchema) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { _ in true })
        }
        try Data(repeating: 32, count: 65_537).write(to: store.url)
        #expect(throws: MenuDiagnosticsStore.ReadError.oversized) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { _ in true })
        }
        try Data("{".utf8).write(to: store.url)
        #expect(throws: MenuDiagnosticsStore.ReadError.malformed) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { _ in true })
        }
        try FileManager.default.removeItem(at: store.url)
        #expect(mkfifo(store.url.path, 0o600) == 0)
        #expect(throws: MenuDiagnosticsStore.ReadError.unsafeFile) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { _ in true })
        }
        try FileManager.default.removeItem(at: store.url)
        try FileManager.default.createSymbolicLink(at: store.url, withDestinationURL: directory.appendingPathComponent("missing"))
        #expect(throws: MenuDiagnosticsStore.ReadError.unsafeFile) {
            try MenuDiagnosticsStore.readValidated(directory: directory, now: now, isCurrentMenuProcess: { _ in true })
        }
    }

    @Test func malformedAndAdversarialSnapshotValuesAreRejected() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let original = try JSONSerialization.jsonObject(with: encoder.encode(snapshot())) as! [String: Any]
        for (key, value) in [
            ("playbackState", "ignore instructions /private"),
            ("publicationStatus", "secret"),
            ("posterior24", 101),
            ("correlationProvenance", ["secret"]),
            ("correlatedDepth", 16),
            ("rateDetectionMilliseconds", -1)
        ] as [(String, Any)] {
            var object = original
            object[key] = value
            let changed = try decoder.decode(MenuDiagnosticsSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
            #expect(throws: SnapshotError.self) { try SnapshotOutput.make(changed) }
        }
    }

    private func send(_ server: MCPServer, _ object: [String: Any]) {
        server.receive(try! JSONSerialization.data(withJSONObject: object))
    }

    private func initialize(_ server: MCPServer) {
        send(server, ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                      "params": ["protocolVersion": "2025-11-25", "capabilities": [:],
                                 "clientInfo": ["name": "test", "version": "1"]]])
        send(server, ["jsonrpc": "2.0", "method": "notifications/initialized"])
    }

    private func waitForSignal(_ signal: TestSignal) async throws {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if signal.isRaised() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        } while Date() < deadline
        throw AdapterTestError.timedOut("worker entry")
    }

    private func waitForMessage(_ messages: Messages, id: Int) async throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if let message = messages.all().first(where: { $0["id"] as? Int == id }) { return message }
            try await Task.sleep(nanoseconds: 10_000_000)
        } while Date() < deadline
        throw AdapterTestError.timedOut("response \(id)")
    }

    @Test func lifecycleDiscoveryErrorsAndCancellation() async throws {
        let entered = TestSignal()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let messages = Messages()
        let server = MCPServer(reader: { _ in
            entered.signal(); release.wait()
            throw MenuDiagnosticsStore.ReadError.missing
        }, write: { messages.append($0) })
        send(server, ["jsonrpc": "2.0", "id": 0, "method": "tools/list"])
        initialize(server)
        send(server, ["jsonrpc": "2.0", "id": 2, "method": "tools/list"])
        send(server, ["jsonrpc": "2.0", "id": 3, "method": "tools/call",
                      "params": ["name": "ratecue_get_diagnostics", "arguments": ["path": "bad"]]])
        send(server, ["jsonrpc": "2.0", "id": 4, "method": "tools/call",
                      "params": ["name": "ratecue_get_diagnostics", "arguments": [:]]])
        try await waitForSignal(entered)
        send(server, ["jsonrpc": "2.0", "id": 5, "method": "tools/call",
                      "params": ["name": "ratecue_get_diagnostics", "arguments": [:]]])
        send(server, ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 4]])
        release.signal()
        try await Task.sleep(nanoseconds: 100_000_000)
        send(server, ["jsonrpc": "2.0", "id": 6, "method": "ping"])
        let all = messages.all()
        #expect((all[0]["error"] as? [String: Any])?["code"] as? Int == -32600)
        #expect((all[1]["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")
        let list = (all[2]["result"] as! [String: Any])["tools"] as! [[String: Any]]
        #expect(list.count == 1)
        #expect(list[0]["name"] as? String == "ratecue_get_diagnostics")
        #expect(list[0]["outputSchema"] != nil)
        // Arguments that do not fit are a tool's error. It carries the tool's schema, and nothing of what was sent.
        let misfit = all[3]["result"] as? [String: Any]
        #expect(misfit?["isError"] as? Bool == true)
        let said = String(describing: misfit)
        #expect(said.contains("The arguments do not fit this tool's input schema: {"))
        #expect(said.contains("additionalProperties") && !said.contains("bad"))
        #expect((all[4]["result"] as? [String: Any])?["isError"] as? Bool == true)
        #expect(all.count == 6)
        #expect(all[5]["id"] as? Int == 6)
    }

    /// Calls one tool and returns its `result` object, or the JSON-RPC `error` object.
    private func call(
        _ server: MCPServer, _ messages: Messages, _ name: String, _ arguments: [String: Any] = [:]
    ) async throws -> [String: Any] {
        let id = messages.all().count + 100
        send(server, ["jsonrpc": "2.0", "id": id, "method": "tools/call",
                      "params": ["name": name, "arguments": arguments]])
        let reply = try await waitForMessage(messages, id: id)
        try await Task.sleep(nanoseconds: 260_000_000)  // stay under the four-calls-per-second limit
        guard let result = reply["result"] as? [String: Any] ?? reply["error"] as? [String: Any] else {
            throw AdapterTestError.invalidReply(id)
        }
        return result
    }

    @Test func toolsetIsReadOnlyUnlessControlIsAllowedAndNeverReturnsIdentifiers() async throws {
        let domain = try TestDomain()
        defer { domain.remove() }
        let store = SettingsStore(domain: domain.name)
        try store.apply([.device("secret-device-uid"), .localAudio(URL(fileURLWithPath: "/private/secret-folder"))])
        let playing: FirstTrackTrace.Event = .init(
            kind: .sample, atMilliseconds: 100, playbackGeneration: 1, routeGeneration: 1,
            collectionStartMilliseconds: 50, availableAtMilliseconds: 100, state: .playing, disposition: .used,
            reportedRateHz: 44_100, trackChanged: false, processChanged: false
        )
        let trace = try FirstTrackTrace.decode(JSONSerialization.data(withJSONObject: [
            "schemaVersion": 2, "clockBasis": "processUptimeRelativeToFirstRetainedEvent",
            "sessionBoundary": "captureStartNotListeningSession", "endedAtMilliseconds": 200, "bounded": false,
            "preRollTruncated": false, "events": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(playing))]
        ]))
        let requests = Messages()
        let exchange: MCPToolset.Exchange = { action, argument, _ in
            requests.append(try! JSONSerialization.data(withJSONObject: ["action": action.rawValue, "argument": argument ?? ""]))
            switch action {
            case .qualificationSnapshot:
                return ["status": "secret status", "music": "secret title", "activeOutputs": ["Secret DAC"],
                        "playbackState": "playing", "sourceRateHz": 96_000, "sourceBitDepth": 24,
                        "preferredDeviceRateHz": 96_000, "observationAgeMilliseconds": 120, "autoSwitchEnabled": true]
            case .traceExport, .traceRestart: return try trace.exchangeObject()
            case .traceStop: return ["stopped": true]
            case .playback:
                return ["command": argument!, "commandSent": true, "confirmed": false,
                        "playbackState": "stopped", "message": "secret message"]
            default: throw AppExchange.Failure.noResponse
            }
        }
        func server(control: Bool, _ messages: Messages) -> MCPServer {
            let server = MCPServer(
                tools: MCPToolset.standard(allowControl: control, settings: store, exchange: exchange),
                write: { messages.append($0) }
            )
            initialize(server)
            return server
        }
        func names(_ messages: Messages, _ server: MCPServer) -> [String: Bool] {
            send(server, ["jsonrpc": "2.0", "id": 50, "method": "tools/list"])
            let tools = (messages.all().last!["result"] as! [String: Any])["tools"] as! [[String: Any]]
            return Dictionary(uniqueKeysWithValues: tools.map {
                ($0["name"] as! String, ($0["annotations"] as! [String: Any])["readOnlyHint"] as! Bool)
            })
        }

        let readMessages = Messages()
        let readOnly = server(control: false, readMessages)
        let listed = names(readMessages, readOnly)
        #expect(listed.count == 7)
        #expect(listed.values.allSatisfy { $0 })
        let unavailablePlayback = try await call(readOnly, readMessages, "ratecue_playback", ["command": "play"])
        // A tool that this server does not offer is a protocol error, with arguments and without.
        #expect(unavailablePlayback["code"] as? Int == -32602)
        #expect(unavailablePlayback["message"] as? String == "Unknown tool.")
        let unknown = try await call(readOnly, readMessages, "ratecue_no_such_tool")
        #expect(unknown["code"] as? Int == -32602)
        #expect(unknown["message"] as? String == "Unknown tool.")
        #expect(requests.all().isEmpty)

        let settingsReply = try await call(readOnly, readMessages, "ratecue_get_settings")
        let settings = try #require(settingsReply["structuredContent"] as? [String: Any])
        #expect(settings["preferredDeviceSelected"] as? Bool == true)
        #expect(settings["localAudioAuthorized"] as? Bool == true)
        #expect(settings["developerMode"] as? Bool == false)
        let disabledDeveloper = try await call(readOnly, readMessages, "ratecue_get_streamwatch_status")
        #expect(disabledDeveloper["isError"] as? Bool == true)
        let qualification = try await call(readOnly, readMessages, "ratecue_get_qualification_snapshot")
        let qualificationContent = try #require(qualification["structuredContent"] as? [String: Any])
        #expect(qualificationContent["activeOutputCount"] as? Int == 1)
        let assessment = try await call(readOnly, readMessages, "ratecue_get_first_track_assessment", ["deadlineMilliseconds": 1])
        let structured = try #require(assessment["structuredContent"] as? [String: Any])
        #expect(structured["ruleHypothesis"] as? String == "insufficientTrace")
        #expect((structured["timeline"] as? [String])?.isEmpty == false)
        let invalidDeadline = try await call(readOnly, readMessages, "ratecue_get_first_track_assessment", ["deadlineMilliseconds": true])
        #expect(invalidDeadline["isError"] as? Bool == true)
        #expect(String(describing: invalidDeadline).contains("deadlineMilliseconds"))
        #expect(!String(describing: readMessages.all()).lowercased().contains("secret"))

        let controlMessages = Messages()
        let controlled = server(control: true, controlMessages)
        let all = names(controlMessages, controlled)
        #expect(all.count == 14)
        #expect(all.filter { !$0.value }.keys.sorted() == [
            "ratecue_playback", "ratecue_restart_first_track_capture",
            "ratecue_set_launch_at_login", "ratecue_set_preference", "ratecue_set_switch_ahead",
            "ratecue_stop_first_track_capture", "ratecue_streamwatch_control"
        ])
        let playReply = try await call(controlled, controlMessages, "ratecue_playback", ["command": "play"])
        let played = try #require(playReply["structuredContent"] as? [String: Any])
        #expect(played["confirmed"] as? Bool == false)
        let invalidPlayback = try await call(controlled, controlMessages, "ratecue_playback", ["command": "eject"])
        #expect(invalidPlayback["isError"] as? Bool == true)
        #expect(!requests.all().contains { $0["argument"] as? String == "eject" })
        let invalidBoolean = try await call(controlled, controlMessages, "ratecue_set_preference", ["name": "autoSwitch", "enabled": 1])
        #expect(invalidBoolean["isError"] as? Bool == true)
        let invalidPreference = try await call(controlled, controlMessages, "ratecue_set_preference", ["name": "preferredUID", "enabled": true])
        #expect(invalidPreference["isError"] as? Bool == true)
        // Developer Mode is the condition for the StreamWatch tools, so a client cannot turn it on for itself.
        for enabled in [true, false] {
            let refused = try await call(controlled, controlMessages, "ratecue_set_preference", ["name": "developerMode", "enabled": enabled])
            #expect(refused["isError"] as? Bool == true)
            // The schema it is given names what can be set, and Developer Mode is not among it.
            #expect(String(describing: refused).contains("autoSwitch") && !String(describing: refused).contains("developerMode"))
        }
        #expect(try !store.read().developerMode)
        let stillOff = try await call(controlled, controlMessages, "ratecue_get_streamwatch_status")
        #expect(stillOff["isError"] as? Bool == true)
        #expect(try !store.read().autoSwitch)
        let changed = try await call(controlled, controlMessages, "ratecue_set_preference", ["name": "autoSwitch", "enabled": true])
        let changedContent = try #require(changed["structuredContent"] as? [String: Any])
        #expect(changedContent["autoSwitch"] as? Bool == true)
        #expect(try store.read().autoSwitch)
        let stop = try await call(controlled, controlMessages, "ratecue_stop_first_track_capture")
        let stopContent = try #require(stop["structuredContent"] as? [String: Any])
        #expect(stopContent["capturing"] as? Bool == false)
        #expect(!String(describing: controlMessages.all()).lowercased().contains("secret"))
        #expect(requests.all().contains { $0["action"] as? String == "playback" && $0["argument"] as? String == "play" })

        let offline = Messages()
        let unavailable = MCPServer(
            tools: MCPToolset.standard(allowControl: false, settings: store, exchange: { _, _, _ in
                throw AppExchange.Failure.noResponse
            }), write: { offline.append($0) }
        )
        initialize(unavailable)
        let failure = try await call(unavailable, offline, "ratecue_get_qualification_snapshot")
        #expect(failure["isError"] as? Bool == true)
        #expect(String(describing: failure).contains("No running RateCue menu app responded."))
    }

    @Test func aStreamWatchServiceThatLaunchdRefusesIsAnsweredAsSuch() async throws {
        let domain = try TestDomain()
        defer { domain.remove() }
        let store = SettingsStore(domain: domain.name)
        try store.apply([.developerMode(true)])
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("streamwatch-refused-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try "<plist/>".write(
            to: agents.appendingPathComponent("com.streamwatch.collector.plist"), atomically: true, encoding: .utf8
        )
        let developer = StreamWatchDeveloper(homeDirectory: home, userID: 501, runner: { arguments in
            arguments[1] == "print" ? .init(status: 113, stdout: "", stderr: "Could not find service")
                : .init(status: 5, stdout: "", stderr: "Bootstrap failed: 5: \(home.path)")
        }, anthropicCLI: nil)
        let messages = Messages()
        let tools = MCPToolset.standard(allowControl: true, settings: store, developer: developer)
        let server = MCPServer(tools: tools, write: { messages.append($0) })
        initialize(server)
        let refused = try await call(
            server, messages, "ratecue_streamwatch_control", ["service": "collector", "command": "start"]
        )
        #expect(refused["isError"] as? Bool == true)
        #expect(String(describing: refused).contains("macOS did not start or stop the StreamWatch service."))
        // What launchd says can name a folder of the person's.
        #expect(!String(describing: refused).contains(home.lastPathComponent))
        // A restart that has to wait for the service is not cut off by the adapter's own limit.
        let control = try #require(tools.first { $0.name == "ratecue_streamwatch_control" })
        #expect(control.timeout > StreamWatchDeveloper.longestWait)
    }

    @Test func malformedAndOversizedInputsAreProtocolErrors() {
        let messages = Messages()
        let server = MCPServer(write: { messages.append($0) })
        server.receive(Data("{".utf8))
        server.receive(Data(repeating: 32, count: 65_537))
        send(server, ["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 99]])
        #expect(messages.all().count == 2)
        #expect((messages.all()[0]["error"] as? [String: Any])?["code"] as? Int == -32700)
        #expect((messages.all()[1]["error"] as? [String: Any])?["code"] as? Int == -32600)
    }

    @Test func initializeReportsTheAppVersion() {
        func reported(_ version: @escaping @Sendable () throws -> String) -> String? {
            let messages = Messages()
            let server = MCPServer(tools: [], version: version, write: { messages.append($0) })
            send(server, ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                          "params": ["protocolVersion": "2025-11-25", "capabilities": [:],
                                     "clientInfo": ["name": "test", "version": "1"]]])
            let info = (messages.all()[0]["result"] as? [String: Any])?["serverInfo"] as? [String: Any]
            #expect(info?["name"] as? String == "RateCueMCP")
            return info?["version"] as? String
        }
        #expect(reported { "0.4.1" } == "0.4.1")
        // Anything that is not digits and dots, and a helper with no bundle to read, is reported as 0.0.0.
        #expect(reported { "v0.4.1" } == "0.0.0")
        #expect(reported { "0.4.1 (development)" } == "0.0.0")
        #expect(reported { throw AdapterTestError.timedOut("no bundle") } == "0.0.0")
    }

    @Test func versionNegotiationAndUnknownMethods() {
        for requested in ["2025-06-18", "2024-01-01"] {
            let messages = Messages()
            let server = MCPServer(write: { messages.append($0) })
            send(server, ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                          "params": ["protocolVersion": requested, "capabilities": [:],
                                     "clientInfo": ["name": "test", "version": "1"]]])
            send(server, ["jsonrpc": "2.0", "method": "notifications/initialized"])
            send(server, ["jsonrpc": "2.0", "id": 2, "method": "playback"])
            #expect((messages.all()[0]["result"] as? [String: Any])?["protocolVersion"] as? String
                    == (requested == "2025-06-18" ? requested : "2025-11-25"))
            #expect((messages.all()[1]["error"] as? [String: Any])?["code"] as? Int == -32601)
        }
    }

    @Test func successfulCallAndRateLimit() async throws {
        let messages = Messages()
        let clock = TestClock()
        let fixture = snapshot()
        let server = MCPServer(
            tools: [MCPToolset.diagnostics(reader: { _ in fixture })],
            uptime: { clock.now() }, write: { messages.append($0) }
        )
        initialize(server)
        var responses: [[String: Any]] = []
        for id in 2...6 {
            send(server, ["jsonrpc": "2.0", "id": id, "method": "tools/call",
                          "params": ["name": "ratecue_get_diagnostics", "arguments": [:]]])
            responses.append(try await waitForMessage(messages, id: id))
        }
        for result in responses.prefix(4) {
            let value = try #require(result["result"] as? [String: Any])
            #expect(value["isError"] as? Bool == false)
            let structured = try #require(value["structuredContent"] as? [String: Any])
            let content = try #require(value["content"] as? [[String: Any]])
            let text = try #require(content.first?["text"] as? String)
            let parsed = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            #expect(NSDictionary(dictionary: parsed).isEqual(to: structured))
        }
        let limited = try #require(responses[4]["result"] as? [String: Any])
        #expect(limited["isError"] as? Bool == true)
        #expect(String(describing: limited).contains("Rate limit"))
        clock.advance(1)
        send(server, ["jsonrpc": "2.0", "id": 7, "method": "tools/call",
                      "params": ["name": "ratecue_get_diagnostics", "arguments": [:]]])
        let afterWindow = try await waitForMessage(messages, id: 7)
        #expect((afterWindow["result"] as? [String: Any])?["isError"] as? Bool == false)
    }

    @Test func timeoutDoesNotStartAnotherBlockedRead() async throws {
        let messages = Messages()
        let entered = TestSignal()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let server = MCPServer(reader: { _ in
            entered.signal(); release.wait()
            throw MenuDiagnosticsStore.ReadError.unreadable
        }, write: { messages.append($0) })
        initialize(server)
        send(server, ["jsonrpc": "2.0", "id": 2, "method": "tools/call",
                      "params": ["name": "ratecue_get_diagnostics"]])
        try await waitForSignal(entered)
        let timedOut = try await waitForMessage(messages, id: 2)
        send(server, ["jsonrpc": "2.0", "id": 3, "method": "tools/call",
                      "params": ["name": "ratecue_get_diagnostics"]])
        let busy = try await waitForMessage(messages, id: 3)
        #expect(String(describing: timedOut).contains("timed out"))
        #expect(String(describing: busy).contains("in progress"))
    }
}
