// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import AppKit
import CoreImage
import Foundation
import Testing

/// A Mac as the helper's management sees it: launchd, and the helper's own command. Nothing is run.
private final class FakeMac: @unchecked Sendable {
    let home: URL
    let command: String

    /// launchd has the LaunchAgent, and has started its program.
    var loaded = false
    var started = false
    /// What the helper's answers carry as `interface`. Nil for one that answers in sentences.
    var interface: Int? = 1
    var handsets: [[String: Any]] = []
    var handsetsProblem: String?
    var bootstrapRefusal: String?
    /// How often a started helper is asked before it says that it runs. Nil: it never does.
    var asksBeforeItListens: Int? = 0
    /// How often launchd still shows the agent after it was told to unload it.
    var looksBeforeItIsGone = 0

    private(set) var asked: [[String]] = []
    private(set) var pauses = 0
    private var asksLeft = 0
    private var looksLeft = 0

    init(installed: Bool = true, agent: Bool = true) throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("ratecue-remote-\(UUID().uuidString)")
        let folder = home.appendingPathComponent("Applications/RateCue Remote Helper.app/Contents/MacOS")
        command = folder.appendingPathComponent("ratecue-remote-helper").path
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if installed {
            try "#!/bin/sh\n".write(toFile: command, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command)
        }
        let agents = home.appendingPathComponent("Library/LaunchAgents")
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        if agent {
            try "<plist/>".write(
                to: agents.appendingPathComponent("org.ratecue.remote.helper.plist"), atomically: true, encoding: .utf8
            )
        }
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    var helper: RemoteHelper {
        RemoteHelper(
            homeDirectory: home, userID: 501, applicationFolders: [home.appendingPathComponent("Applications")],
            runner: { [self] in run($0) }, pause: { [self] _ in pauses += 1 }
        )
    }

    var agentFile: String { home.appendingPathComponent("Library/LaunchAgents/org.ratecue.remote.helper.plist").path }

    /// The launchctl verbs asked for, in order, without the looks.
    var launchdTold: [String] {
        asked.filter { $0[0] == "/bin/launchctl" && $0[1] != "print" }.map { $0[1] }
    }

    /// What the helper's own command was asked, without its path.
    var helperAsked: [[String]] { asked.filter { $0[0] == command }.map { Array($0.dropFirst()) } }

    private func line(_ fields: [String: Any]) -> StreamWatchDeveloper.CommandResult {
        var fields = fields
        fields["interface"] = interface
        let data = try! JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        return .init(status: fields["error"] == nil ? 0 : 1, stdout: String(decoding: data, as: UTF8.self) + "\n", stderr: "")
    }

    private func start() {
        loaded = true
        started = true
        asksLeft = asksBeforeItListens ?? .max
    }

    func run(_ arguments: [String]) -> StreamWatchDeveloper.CommandResult {
        asked.append(arguments)
        if arguments[0] == "/bin/launchctl" {
            switch arguments[1] {
            case "print":
                if looksLeft > 0 {
                    looksLeft -= 1
                    return .init(status: 0, stdout: "\tstate = not running\n", stderr: "")
                }
                guard loaded else { return .init(status: 113, stdout: "", stderr: "Could not find service") }
                let state = started ? "\tstate = running\n\tpid = 4242\n" : "\tstate = not running\n"
                return .init(status: 0, stdout: "gui/501/org.ratecue.remote.helper = {\n\(state)}\n", stderr: "")
            case "bootstrap":
                if let bootstrapRefusal { return .init(status: 5, stdout: "", stderr: bootstrapRefusal + "\n") }
                start()
            case "kickstart":
                start()
            case "bootout":
                looksLeft = loaded ? looksBeforeItIsGone : 0
                loaded = false
                started = false
            default:
                return .init(status: 64, stdout: "", stderr: "Unrecognized subcommand")
            }
            return .init(status: 0, stdout: "", stderr: "")
        }
        guard arguments[0] == command, arguments.last == "--json" else {
            return .init(status: 127, stdout: "", stderr: "not a command of this Mac")
        }
        guard interface != nil else {
            // A helper built before it answered in JSON: sentences, whatever was asked.
            return .init(status: 0, stdout: "The helper is running.\nRemotes paired: 1\n", stderr: "")
        }
        var listening = started
        if started, asksLeft > 0 {
            asksLeft -= 1
            listening = false
        }
        switch arguments[1] {
        case "status":
            var fields: [String: Any] = ["version": "0.2.0", "running": listening, "handsets": handsets.count]
            if listening {
                fields["processIdentifier"] = 4242
                fields["port"] = 47826
            }
            return line(fields)
        case "handsets":
            if let handsetsProblem { return line(["error": handsetsProblem]) }
            return line(["handsets": handsets])
        case "forget":
            guard handsets.contains(where: { $0["id"] as? String == arguments[2] }) else {
                return line(["error": "No remote has that identifier."])
            }
            handsets.removeAll { $0["id"] as? String == arguments[2] }
            return line(["removed": arguments[2]])
        default:
            return line(["error": "Not a command."])
        }
    }

    static var twoHandsets: [[String: Any]] { [
        ["id": "5a1b2c3d", "name": "Living room remote", "pairedAt": "2026-01-02T03:04:05.000Z", "connected": true],
        ["id": "9f8e7d6c", "name": "Kitchen remote", "pairedAt": "2026-01-03T03:04:05.000Z", "connected": false]
    ] }
}

struct RemoteHelperTests {
    // MARK: - How the helper stands

    @Test func aMacWithoutTheHelperHasNothingToShowAndTheHelperIsNotAsked() throws {
        let mac = try FakeMac(installed: false, agent: false)
        #expect(!mac.helper.isInstalled)
        let snapshot = mac.helper.snapshot()
        #expect(!snapshot.installed)
        #expect(!snapshot.agentInstalled)
        #expect(!snapshot.running)
        #expect(snapshot.statusText == "not installed")
        #expect(snapshot.managementNote == nil)
        #expect(!snapshot.canPair)
        #expect(mac.helperAsked.isEmpty)
    }

    @Test func aRunningHelperIsReadFromItsOwnAnswers() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.handsets = FakeMac.twoHandsets
        let snapshot = mac.helper.snapshot()
        #expect(snapshot.installed)
        #expect(snapshot.agentInstalled)
        #expect(snapshot.loaded)
        #expect(snapshot.running)
        #expect(snapshot.pid == 4242)
        #expect(snapshot.version == "0.2.0")
        #expect(snapshot.port == 47826)
        #expect(snapshot.interfaceFound == 1)
        #expect(snapshot.manageable)
        #expect(snapshot.canPair)
        #expect(snapshot.managementNote == nil)
        #expect(snapshot.problem == nil)
        #expect(snapshot.handsets == [
            .init(id: "5a1b2c3d", name: "Living room remote", pairedAt: "2026-01-02T03:04:05.000Z", connected: true),
            .init(id: "9f8e7d6c", name: "Kitchen remote", pairedAt: "2026-01-03T03:04:05.000Z", connected: false)
        ])
        #expect(snapshot.statusLines == ["Helper: running (0.2.0), port 47826", "Remotes: 2 paired, 1 connected"])
        #expect(snapshot.handsets?.map(\.menuTitle) == [
            "Living room remote: connected", "Kitchen remote: not connected"
        ])
        // Every question to the helper asks for JSON, and nothing was told to launchd.
        #expect(mac.helperAsked == [["status", "--json"], ["handsets", "--json"]])
        #expect(mac.launchdTold.isEmpty)
    }

    @Test func aStoppedHelperSaysWhatItKeptAndIsNotAskedForItsHandsets() throws {
        let mac = try FakeMac()
        mac.handsets = FakeMac.twoHandsets
        let snapshot = mac.helper.snapshot()
        #expect(!snapshot.loaded)
        #expect(!snapshot.running)
        #expect(snapshot.pid == nil)
        #expect(snapshot.port == nil)
        #expect(snapshot.handsets == nil)
        #expect(snapshot.handsetCount == 2)
        #expect(snapshot.statusLines == ["Helper: stopped", "Remotes: 2 paired"])
        #expect(snapshot.manageable)
        #expect(!snapshot.canPair)
        #expect(mac.helperAsked == [["status", "--json"]])
    }

    @Test func aHelperStartedByHandIsSeenToRun() throws {
        let mac = try FakeMac()
        mac.started = true
        let snapshot = mac.helper.snapshot()
        #expect(!snapshot.loaded)
        #expect(snapshot.running)
        #expect(snapshot.pid == 4242)
        #expect(snapshot.statusLines == ["Helper: running (0.2.0), port 47826", "Remotes: none paired"])
    }

    @Test func aHelperBuiltBeforeItAnsweredInJSONIsShownAndAskedNothingMore() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.interface = nil
        let helper = mac.helper
        let snapshot = helper.snapshot()
        // launchd says that it runs. What the helper printed is not guessed at.
        #expect(snapshot.running)
        #expect(snapshot.pid == 4242)
        #expect(snapshot.interfaceFound == nil)
        #expect(snapshot.version == nil)
        #expect(snapshot.handsets == nil)
        #expect(snapshot.statusLines == ["Helper: running", "Remotes: —"])
        #expect(!snapshot.manageable)
        #expect(!snapshot.canPair)
        #expect(snapshot.managementNote == "This helper is older than RateCue can manage. Update the helper.")
        // Such a helper takes `--json` for nothing and acts on the rest, so nothing but `status` is asked.
        #expect(throws: RemoteHelper.Error(message: RemoteHelper.olderHelper)) { try helper.handsets() }
        #expect(throws: RemoteHelper.Error(message: RemoteHelper.olderHelper)) { try helper.forget(id: "5a1b2c3d") }
        #expect(throws: RemoteHelper.Error(message: RemoteHelper.olderHelper)) { _ = try helper.pairing() }
        #expect(Set(mac.helperAsked) == [["status", "--json"]])
    }

    @Test func aHelperWithANewerInterfaceIsNotGuessedAt() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.interface = 2
        mac.handsets = FakeMac.twoHandsets
        let helper = mac.helper
        let snapshot = helper.snapshot()
        #expect(snapshot.running)
        #expect(snapshot.interfaceFound == 2)
        #expect(snapshot.handsets == nil)
        #expect(!snapshot.canPair)
        #expect(snapshot.managementNote == "This helper is newer than RateCue can manage. Update RateCue.")
        #expect(throws: RemoteHelper.Error(message: RemoteHelper.newerHelper)) { try helper.forget(id: "5a1b2c3d") }
        #expect(throws: RemoteHelper.Error(message: RemoteHelper.newerHelper)) { _ = try helper.pairing() }
        #expect(Set(mac.helperAsked) == [["status", "--json"]])
        #expect(mac.handsets.count == 2)
    }

    @Test func whatTheHelperSaysWentWrongWithItsHandsetsIsKept() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.handsets = FakeMac.twoHandsets
        mac.handsetsProblem = "The helper did not answer."
        let snapshot = mac.helper.snapshot()
        #expect(snapshot.running)
        #expect(snapshot.handsets == nil)
        #expect(snapshot.handsetCount == 2)
        #expect(snapshot.problem == "The helper did not answer.")
        #expect(snapshot.statusLines == ["Helper: running (0.2.0), port 47826", "Remotes: 2 paired"])
    }

    // MARK: - Handsets

    @Test func aHandsetIsRemovedByItsIdentifier() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.handsets = FakeMac.twoHandsets
        let helper = mac.helper
        try helper.forget(id: "9f8e7d6c")
        #expect(mac.helperAsked == [["status", "--json"], ["forget", "9f8e7d6c", "--json"]])
        #expect(try helper.handsets().map(\.id) == ["5a1b2c3d"])
        // What the helper refuses is said in its words.
        #expect(throws: RemoteHelper.Error(message: "No remote has that identifier.")) {
            try helper.forget(id: "9f8e7d6c")
        }
    }

    @Test func aHandsetWithoutAnIdentifierIsLeftOutAndMissingFieldsHaveDefaults() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.handsets = [["name": "No identifier"], ["id": "5a1b2c3d"]]
        let handsets = try mac.helper.handsets()
        #expect(handsets == [.init(id: "5a1b2c3d", name: "", pairedAt: nil, connected: false)])
        #expect(handsets[0].menuTitle == "A remote: not connected")
    }

    @Test func aMacWithoutTheHelperRefusesWhatNeedsIt() throws {
        let mac = try FakeMac(installed: false, agent: false)
        let helper = mac.helper
        #expect(throws: RemoteHelper.notInstalled) { try helper.handsets() }
        #expect(throws: RemoteHelper.notInstalled) { try helper.forget(id: "5a1b2c3d") }
        #expect(throws: RemoteHelper.notInstalled) { _ = try helper.pairing() }
        #expect(mac.helperAsked.isEmpty)
    }

    // MARK: - Starting and stopping

    @Test func startingLoadsTheAgentAndWaitsUntilTheHelperSaysItRuns() throws {
        let mac = try FakeMac()
        mac.asksBeforeItListens = 3
        let snapshot = try mac.helper.control(.start)
        #expect(mac.asked.contains(["/bin/launchctl", "bootstrap", "gui/501", mac.agentFile]))
        #expect(mac.launchdTold == ["bootstrap"])
        #expect(mac.pauses == 3)
        #expect(snapshot.running)
        #expect(snapshot.loaded)
        // A helper asked for its handsets looks at Music. One that has just started is not asked.
        #expect(Set(mac.helperAsked) == [["status", "--json"]])
        #expect(snapshot.controlLogLine(.start) == "RateCue Remote helper: start requested; now running (0.2.0), port 47826")
    }

    @Test func startingAnAgentThatIsLoadedAndStoppedStartsItsProgram() throws {
        let mac = try FakeMac()
        mac.loaded = true
        let snapshot = try mac.helper.control(.start)
        #expect(mac.asked.contains(["/bin/launchctl", "kickstart", "gui/501/org.ratecue.remote.helper"]))
        #expect(mac.launchdTold == ["kickstart"])
        #expect(snapshot.running)
    }

    @Test func startingAHelperThatRunsTellsLaunchdNothing() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        let snapshot = try mac.helper.control(.start)
        #expect(mac.launchdTold.isEmpty)
        #expect(mac.pauses == 0)
        #expect(snapshot.running)
    }

    @Test func stoppingUnloadsTheAgentAndWaitsUntilItIsGone() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.looksBeforeItIsGone = 2
        let snapshot = try mac.helper.control(.stop)
        #expect(mac.asked.contains(["/bin/launchctl", "bootout", "gui/501/org.ratecue.remote.helper"]))
        #expect(mac.launchdTold == ["bootout"])
        #expect(mac.pauses == 2)
        #expect(!snapshot.running)
        #expect(!snapshot.loaded)
        #expect(snapshot.controlLogLine(.stop) == "RateCue Remote helper: stop requested; now stopped")
    }

    @Test func stoppingAHelperThatIsStoppedTellsLaunchdNothing() throws {
        let mac = try FakeMac()
        let snapshot = try mac.helper.control(.stop)
        #expect(mac.launchdTold.isEmpty)
        #expect(!snapshot.running)
    }

    @Test func aHelperStartedByHandIsNotStoppedFromHere() throws {
        let mac = try FakeMac()
        mac.started = true
        let helper = mac.helper
        #expect(throws: RemoteHelper.Error(
            message: "The helper is running and was not started by its LaunchAgent, so RateCue cannot stop it."
        )) { _ = try helper.control(.stop) }
        #expect(mac.launchdTold.isEmpty)
    }

    @Test func restartingWaitsForTheAgentToGoBeforeItIsLoadedAgain() throws {
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.looksBeforeItIsGone = 4
        mac.asksBeforeItListens = 1
        let snapshot = try mac.helper.control(.restart)
        #expect(mac.launchdTold == ["bootout", "bootstrap"])
        // launchd refuses to load an agent it is still taking down: every look that still showed it
        // came before the load.
        let load = try #require(mac.asked.firstIndex { $0.count > 1 && $0[1] == "bootstrap" })
        let unload = try #require(mac.asked.firstIndex { $0.count > 1 && $0[1] == "bootout" })
        #expect(mac.asked[unload..<load].filter { $0[1] == "print" }.count == 5)
        #expect(mac.pauses == 5)
        #expect(snapshot.running)
    }

    @Test func aHelperThatLaunchdHasToKillIsWaitedFor() throws {
        // launchd takes a little over five seconds for that, and a look is made every 0.2.
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.looksBeforeItIsGone = 30
        let snapshot = try mac.helper.control(.restart)
        let load = try #require(mac.asked.firstIndex { $0.count > 1 && $0[1] == "bootstrap" })
        let unload = try #require(mac.asked.firstIndex { $0.count > 1 && $0[1] == "bootout" })
        #expect(mac.asked[unload..<load].filter { $0[1] == "print" }.count == 31)
        #expect(snapshot.running)
    }

    @Test func restartingAStoppedHelperStartsIt() throws {
        let mac = try FakeMac()
        let snapshot = try mac.helper.control(.restart)
        #expect(mac.launchdTold == ["bootstrap"])
        #expect(snapshot.running)
    }

    @Test func aHelperWithoutItsLaunchAgentIsNotStartedFromHere() throws {
        let mac = try FakeMac(agent: false)
        let helper = mac.helper
        #expect(!helper.snapshot().agentInstalled)
        for command in [RemoteHelper.Control.start, .restart] {
            #expect(throws: RemoteHelper.Error(
                message: "The helper's LaunchAgent is not installed. Its installer puts it in place."
            )) { _ = try helper.control(command) }
        }
        #expect(mac.launchdTold.isEmpty)
    }

    @Test func whatLaunchdRefusesIsSaidInItsWords() throws {
        let mac = try FakeMac()
        mac.bootstrapRefusal = "Bootstrap failed: 5: Input/output error"
        let helper = mac.helper
        #expect(throws: RemoteHelper.Error(message: "Bootstrap failed: 5: Input/output error")) {
            _ = try helper.control(.start)
        }
        #expect(mac.pauses == 0)
    }

    @Test func aHelperThatNeverSaysItRunsIsWaitedForFiveSecondsAndNoLonger() throws {
        let mac = try FakeMac()
        mac.asksBeforeItListens = nil
        let snapshot = try mac.helper.control(.start)
        #expect(mac.pauses == 25)
        #expect(!snapshot.running)
        #expect(snapshot.loaded)
        #expect(snapshot.controlLogLine(.start) == "RateCue Remote helper: start requested; now stopped")
    }

    // MARK: - Pairing

    private static let opening = #"{"interface":1,"pairing":{"check":"1234 5678","code":"123456","link":"ratecue-remote://pair?h=192.0.2.7","seconds":120}}"#
    private static let paired = #"{"interface":1,"paired":{"id":"5a1b2c3d","name":"Living room remote"}}"#
    /// Of a helper up to 0.3.16, which has the code alone.
    private static let pairing = RemoteHelper.Pairing(
        code: "123456", check: "1234 5678", seconds: 120, link: "ratecue-remote://pair?h=192.0.2.7"
    )
    private static let pairingByTwelve = RemoteHelper.Pairing(
        code: "123456", digits: "123456399055", check: "1234 5678", seconds: 120, link: "ratecue-remote://pair?h=192.0.2.7"
    )

    @Test func theLinesOfAPairingAreRead() {
        #expect(RemoteHelper.pairingEvent(fromLine: Self.opening) == .opened(Self.pairing))
        #expect(RemoteHelper.pairingEvent(fromLine: #"{"interface":1,"pairing":{"check":"1","code":"123456","seconds":90}}"#)
            == .opened(.init(code: "123456", check: "1", seconds: 90, link: nil)))
        #expect(RemoteHelper.pairingEvent(fromLine: Self.paired) == .paired(id: "5a1b2c3d", name: "Living room remote"))
        #expect(RemoteHelper.pairingEvent(fromLine: #"{"closed":true,"interface":1}"#) == .closed)
        #expect(RemoteHelper.pairingEvent(fromLine: #"{"error":"No helper is running on this Mac.","interface":1}"#)
            == .failed("No helper is running on this Mac."))
        // Sentences, a line with no `interface`, and a line this build knows nothing of are passed over.
        #expect(RemoteHelper.pairingEvent(fromLine: "Pairing is open for 2 minutes.") == nil)
        #expect(RemoteHelper.pairingEvent(fromLine: #"{"closed":true}"#) == nil)
        #expect(RemoteHelper.pairingEvent(fromLine: #"{"interface":1,"somethingNew":true}"#) == nil)
        #expect(RemoteHelper.pairingEvent(fromLine: "") == nil)
        #expect(!RemoteHelper.PairingEvent.opened(Self.pairing).ends)
        #expect(RemoteHelper.PairingEvent.closed.ends)
    }

    /// Runs `script` as the helper's `pair --json` would run, and gives every event up to the one that ends it.
    private func events(of script: String) async -> [RemoteHelper.PairingEvent] {
        let session = RemoteHelper.PairingSession(command: ["/bin/sh", "-c", script])
        let stream = AsyncStream<RemoteHelper.PairingEvent> { continuation in
            session.start { event in
                continuation.yield(event)
                if event.ends { continuation.finish() }
            }
        }
        var all: [RemoteHelper.PairingEvent] = []
        for await event in stream { all.append(event) }
        return all
    }

    @Test func aPairingIsFollowedFromItsOpeningToTheHandsetThatPaired() async {
        let script = "echo '\(Self.opening)'; echo 'A sentence for a person.'; sleep 0.2; echo '\(Self.paired)'"
        #expect(await events(of: script) == [.opened(Self.pairing), .paired(id: "5a1b2c3d", name: "Living room remote")])
    }

    @Test func aPairingThatRunsOutIsSaidToHaveClosed() async {
        let script = #"echo '\#(Self.opening)'; echo '{"closed":true,"interface":1}'; exit 2"#
        #expect(await events(of: script) == [.opened(Self.pairing), .closed])
    }

    @Test func aHelperThatRefusesToOpenAPairingIsHeard() async {
        let script = #"echo '{"error":"No helper is running on this Mac.","interface":1}'; exit 1"#
        #expect(await events(of: script) == [.failed("No helper is running on this Mac.")])
    }

    @Test func aCommandThatEndsWithoutSayingHowIsAFailure() async {
        #expect(await events(of: "echo '\(Self.opening)'") == [
            .opened(Self.pairing), .failed("The helper ended without saying how the pairing ended.")
        ])
    }

    @Test func aCommandThatCannotBeStartedIsAFailure() async throws {
        let session = RemoteHelper.PairingSession(command: ["/nowhere/ratecue-remote-helper", "pair", "--json"])
        let stream = AsyncStream<RemoteHelper.PairingEvent> { continuation in
            session.start { event in
                continuation.yield(event)
                continuation.finish()
            }
        }
        var all: [RemoteHelper.PairingEvent] = []
        for await event in stream { all.append(event) }
        #expect(all.count == 1)
        guard case let .failed(message) = try #require(all.first) else {
            Issue.record("not a failure: \(all)")
            return
        }
        #expect(message.hasPrefix("The helper's command could not be started: "))
    }

    private final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [RemoteHelper.PairingEvent] = []

        var all: [RemoteHelper.PairingEvent] {
            lock.lock()
            defer { lock.unlock() }
            return events
        }

        func add(_ event: RemoteHelper.PairingEvent) {
            lock.lock()
            events.append(event)
            lock.unlock()
        }
    }

    @Test func aPairingThatIsNoLongerFollowedReportsNothingMore() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("ratecue-pairing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        // The command says the pairing opened, and would say a minute later that a handset paired.
        let script = "echo '\(Self.opening)'; trap 'touch \"\(marker.path)\"; exit 0' TERM; sleep 60 & wait; echo '\(Self.paired)'"
        let session = RemoteHelper.PairingSession(command: ["/bin/sh", "-c", script])
        let heard = Heard()
        session.start { heard.add($0) }
        for _ in 0..<100 where heard.all.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        #expect(heard.all == [.opened(Self.pairing)])
        session.cancel()
        // The command was told to end, and its ending is not reported as a failure.
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: marker.path) {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(FileManager.default.fileExists(atPath: marker.path))
        try await Task.sleep(for: .milliseconds(300))
        #expect(heard.all == [.opened(Self.pairing)])
    }

    @Test func aPairingIsOpenedOnlyAtAHelperThatRuns() throws {
        let mac = try FakeMac()
        let helper = mac.helper
        #expect(throws: RemoteHelper.Error(message: "The helper is not running. Start it, then pair.")) {
            _ = try helper.pairing()
        }
        mac.loaded = true
        mac.started = true
        _ = try helper.pairing()
        // Asking for the session opens nothing: the helper's `pair` runs when the session is started.
        #expect(Set(mac.helperAsked) == [["status", "--json"]])
    }

    @Test func theTwelveDigitsAreReadWhereTheHelperGivesThem() {
        func opened(_ digits: String) -> RemoteHelper.PairingEvent? {
            RemoteHelper.pairingEvent(fromLine: #"{"interface":1,"pairing":{"check":"1234 5678","code":"123456","digits":"#
                + digits + #","link":"ratecue-remote://pair?h=192.0.2.7","seconds":120}}"#)
        }
        #expect(opened(#""123456399055""#) == .opened(Self.pairingByTwelve))
        // Whatever is no such number is not shown. The code is, which every app takes.
        for other in [#""654321399055""#, #""12345639905""#, #""1234563990551""#, #""123456 39905""#, #""12345639905٣""#, "123456399055", "null"] {
            #expect(opened(other) == .opened(Self.pairing), "\(other)")
        }
    }

    // MARK: - What the pairing window shows

    @Test func theDigitsAreReadInGroupsOfThreeAndTheWaitInMinutes() async {
        await MainActor.run {
            #expect(RemotePairingCard.spaced("123456399055") == "123 456 399 055")
            #expect(RemotePairingCard.spaced("123456") == "123 456")
            #expect(RemotePairingCard.spaced("12345678") == "12345678")
            #expect(RemotePairingCard.waiting(seconds: 120) == "Waiting for a remote. The pairing stays open for 2 minutes.")
            #expect(RemotePairingCard.waiting(seconds: 60) == "Waiting for a remote. The pairing stays open for a minute.")
            #expect(RemotePairingCard.waiting(seconds: 20) == "Waiting for a remote. The pairing stays open for a minute.")
            #expect(RemotePairingCard.statusText(for: .opened(Self.pairing)) == nil)
            #expect(RemotePairingCard.statusText(for: .paired(id: "5a1b2c3d", name: "Living room remote"))
                == "Paired with Living room remote.")
            #expect(RemotePairingCard.statusText(for: .paired(id: "5a1b2c3d", name: "")) == "Paired with a remote.")
            #expect(RemotePairingCard.statusText(for: .closed) == "The pairing closed with no remote paired.")
            #expect(RemotePairingCard.statusText(for: .failed("The helper did not answer.")) == "The helper did not answer.")
        }
    }

    @MainActor
    private func texts(in view: NSView) -> [String] {
        view.subviews.flatMap { ($0 as? NSTextField).map { [$0.stringValue] } ?? texts(in: $0) }
    }

    @MainActor
    private func pictures(in view: NSView) -> [NSImageView] {
        view.subviews.flatMap { ($0 as? NSImageView).map { [$0] } ?? pictures(in: $0) }
    }

    @Test func theCardShowsTheCodeToReadTheCodeToTypeAndTheCheckNumber() async {
        await MainActor.run {
            let card = RemotePairingCard(Self.pairing)
            #expect(texts(in: card.view) == [
                "In the app on a phone or a tablet, read this with the camera:",
                "Or type this code in the app, as on an Apple TV:",
                "123 456",
                "A remote that pairs by the typed code shows a check number. It must read: 1234 5678",
                "Waiting for a remote. The pairing stays open for 2 minutes."
            ])
            #expect(pictures(in: card.view).count == 1)
            #expect(pictures(in: card.view).first?.image?.size == NSSize(width: 320, height: 320))
            // The line that opens a pairing changes nothing that is shown.
            card.show(.opened(Self.pairing))
            #expect(card.statusText == "Waiting for a remote. The pairing stays open for 2 minutes.")
            #expect(pictures(in: card.view).count == 1)
        }
    }

    /// An app that takes all twelve digits has nothing to compare. An older one, with six, still asks.
    @MainActor @Test func theCardShowsAllTwelveDigitsWhereThereAreSoMany() throws {
        let card = RemotePairingCard(Self.pairingByTwelve)
        #expect(texts(in: card.view) == [
            "In the app on a phone or a tablet, read this with the camera:",
            "Or type these digits in the app, as on an Apple TV:",
            "123 456 399 055",
            "An app that takes only the first six then shows a check number. It must read: 1234 5678",
            "Waiting for a remote. The pairing stays open for 2 minutes."
        ])
        // On one line, in the size that is read from a chair beside the Mac.
        card.view.layoutSubtreeIfNeeded()
        let digits = try #require(card.view.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "123 456 399 055" })
        #expect(digits.font?.pointSize == 28)
        #expect(digits.intrinsicContentSize.width <= RemotePairingCard.width - 32)
        #expect(digits.intrinsicContentSize.height < 2 * 28)
        card.show(.paired(id: "5a1b2c3d", name: "Living room remote"))
        #expect(texts(in: card.view) == Self.afterAPairing)
        let alone = RemotePairingCard(.init(code: "123456", digits: "123456399055", check: "1234 5678", seconds: 120, link: nil))
        #expect(texts(in: alone.view).prefix(3) == [
            "This Mac has no address on a home network, so there is no QR code to read.", "Type these digits in the app:", "123 456 399 055"
        ])
    }

    private static let afterAPairing = [
        "Paired with Living room remote.",
        "If the remote now asks for a check number, confirm there that it is this one:",
        "1234 5678"
    ]

    @MainActor @Test func aCodeThatIsUsedUpIsTakenAway() throws {
        let card = RemotePairingCard(Self.pairing)
        card.show(.paired(id: "5a1b2c3d", name: "Living room remote"))
        // The handset asks for the check number now, and no other number stands beside it.
        #expect(texts(in: card.view) == Self.afterAPairing)
        #expect(pictures(in: card.view).isEmpty)
        let number = try #require(card.view.subviews.last as? NSTextField)
        #expect(number.font?.pointSize == 28)

        for (event, words) in [
            (RemoteHelper.PairingEvent.closed, "The pairing closed with no remote paired."),
            (.failed("The helper stopped."), "The helper stopped.")
        ] {
            let card = RemotePairingCard(Self.pairing)
            card.show(event)
            #expect(texts(in: card.view) == [words])
            #expect(pictures(in: card.view).isEmpty)
        }
    }

    @Test func aMacWithNoAddressShowsOnlyTheCodeToType() async {
        await MainActor.run {
            let card = RemotePairingCard(.init(code: "123456", check: "1234 5678", seconds: 120, link: nil))
            #expect(pictures(in: card.view).isEmpty)
            #expect(texts(in: card.view).prefix(3) == [
                "This Mac has no address on a home network, so there is no QR code to read.",
                "Type this code in the app:",
                "123 456"
            ])
        }
    }

    // MARK: - The pairing window

    /// A pairing window that is never put on the screen, and what became of it.
    @MainActor
    private final class Trial {
        private(set) var broughtForward = 0
        private(set) var paired = 0
        private(set) var ended = 0
        private(set) var window: RemotePairingWindow!

        init(open: @escaping @Sendable () throws -> RemoteHelper.PairingSession) {
            window = RemotePairingWindow(
                open: open, toFront: { [unowned self] _ in broughtForward += 1 },
                paired: { [unowned self] in paired += 1 }, ended: { [unowned self] in ended += 1 }
            )
        }
    }

    /// What stands above the window's button. In macOS 15 a button has its title in a text field of its own.
    @MainActor
    private func texts(in window: RemotePairingWindow) -> [String] {
        (window.panel.contentView as? NSStackView)?.arrangedSubviews.first.map { texts(in: $0) } ?? []
    }

    /// Waits until `holds`, a minute at the most: a Mac with few processors and many tests is slow to it.
    @MainActor
    private func wait(until holds: () -> Bool) async throws {
        for _ in 0..<3000 where !holds() { try await Task.sleep(for: .milliseconds(20)) }
    }

    @MainActor @Test func theWindowComesForwardInTheClickAndNotWhenTheHelperHasAnswered() async throws {
        let trial = Trial { throw RemoteHelper.Error(message: "The helper is not running. Start it, then pair.") }
        #expect(trial.broughtForward == 0)
        trial.window.begin()
        // The click on the menu is over here, and with it macOS's leave to come to the front. What the
        // helper answered is not seen before this test waits, since both are on the main actor.
        #expect(trial.broughtForward == 1)
        #expect(texts(in: trial.window) == ["Asking the helper to open a pairing…"])
        // As wide as it is with the code in it: it grows downwards only.
        #expect(trial.window.panel.contentView?.frame.width == RemotePairingCard.width)
        // Nor does it go when another app is in front, as a panel does unless it is told not to.
        #expect(!trial.window.panel.hidesOnDeactivate)
        try await wait { texts(in: trial.window) != ["Asking the helper to open a pairing…"] }
        #expect(texts(in: trial.window) == ["The helper is not running. Start it, then pair."])
        trial.window.panel.close()
        try await wait { trial.ended > 0 }
        #expect(trial.ended == 1)
        #expect(trial.paired == 0)
    }

    @MainActor @Test func theWindowFollowsAPairingToTheHandsetThatPaired() async throws {
        let script = "echo '\(Self.opening)'; echo '\(Self.paired)'"
        let trial = Trial { RemoteHelper.PairingSession(command: ["/bin/sh", "-c", script]) }
        trial.window.begin()
        try await wait { texts(in: trial.window) == Self.afterAPairing }
        #expect(texts(in: trial.window) == Self.afterAPairing)
        // Coming forward once more is the menu's doing, and nothing else's.
        #expect(trial.broughtForward == 1)
        #expect(trial.paired == 1)
        #expect(trial.ended == 0)
        trial.window.panel.close()
        try await wait { trial.ended > 0 }
        #expect(trial.ended == 1)
        #expect(trial.paired == 1)
    }

    /// A helper whose `pair` runs one script after the other, and refuses when there is none left.
    private final class InTurn: @unchecked Sendable {
        private let lock = NSLock()
        private var scripts: [String]
        private var count = 0

        init(_ scripts: [String]) { self.scripts = scripts }

        /// How often it was asked for a pairing.
        var asked: Int {
            lock.lock()
            defer { lock.unlock() }
            return count
        }

        func next() -> RemoteHelper.PairingSession {
            lock.lock()
            defer { lock.unlock() }
            count += 1
            return RemoteHelper.PairingSession(command: ["/bin/sh", "-c", scripts.isEmpty ? "exit 1" : scripts.removeFirst()])
        }
    }

    @MainActor @Test func theItemOpensTheNextPairingOnceTheLastHasEnded() async throws {
        let second = Self.opening.replacingOccurrences(of: "123456", with: "654321")
        let helper = InTurn(["echo '\(Self.opening)'; echo '\(Self.paired)'", "echo '\(second)'; exec sleep 60"])
        let trial = Trial { helper.next() }
        #expect(!trial.window.isPairing)
        trial.window.begin()
        #expect(trial.window.isPairing)
        try await wait { !trial.window.isPairing }
        #expect(texts(in: trial.window) == Self.afterAPairing)

        // Nobody closed the window. The next choice of the item is for another handset.
        trial.window.begin()
        #expect(trial.window.isPairing)
        #expect(texts(in: trial.window) == ["Asking the helper to open a pairing…"])
        try await wait { texts(in: trial.window).contains("654 321") }
        #expect(texts(in: trial.window).contains("654 321"))
        #expect(!texts(in: trial.window).contains("123 456"))
        #expect(trial.broughtForward == 2)

        // While that one is open, choosing the item brings the window forward and asks for nothing.
        trial.window.begin()
        #expect(trial.broughtForward == 3)
        #expect(texts(in: trial.window).contains("654 321"))
        #expect(helper.asked == 2)
        trial.window.panel.close()
        try await wait { trial.ended > 0 }
        #expect(trial.ended == 1)
        #expect(trial.paired == 1)
    }

    @MainActor @Test func aWindowClosedBeforeTheHelperAnsweredOpensNoPairing() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("ratecue-pairing-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        let asked = Heard()
        let trial = Trial {
            asked.add(.closed)
            return RemoteHelper.PairingSession(command: ["/usr/bin/touch", marker.path])
        }
        trial.window.begin()
        // Closed before the answer is seen: this test has not waited for anything yet.
        trial.window.panel.close()
        try await wait { !asked.all.isEmpty && trial.ended > 0 }
        #expect(asked.all.count == 1)
        #expect(trial.ended == 1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    // On the main actor, as the card is: a picture is not handed from one actor to another.
    @MainActor @Test func theQRCodeReadsBackAsTheLinkAndHasAQuietMargin() throws {
        // As the helper makes one, and as long as it gets: an address, a port, a certificate's fingerprint and a secret.
        let link = "ratecue-remote://pair?host=198.51.100.123&port=47826&cert=" + String(repeating: "0123456789abcdef", count: 4)
            + "&secret=" + String(repeating: "0123456789abcdef", count: 2)
        let image = try #require(RemotePairingCard.qrCode(for: link, side: RemotePairingCard.codeSide))
        #expect(image.size == NSSize(width: 320, height: 320))
        let picture = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        // Two pixels to the point, so the modules stay sharp on a display that draws that way.
        #expect(picture.width == 640)
        #expect(picture.height == 640)
        let detector = try #require(CIDetector(
            ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ))
        let found = detector.features(in: CIImage(cgImage: picture)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        #expect(found == [link])

        // White all around, four modules wide at the least, and nothing but black and white anywhere.
        let data = try #require(picture.dataProvider?.data as Data?)
        let row = picture.bytesPerRow
        var blackRows = Set<Int>()
        var blackColumns = Set<Int>()
        var shades = Set<UInt8>()
        for y in 0..<picture.height {
            for x in 0..<picture.width {
                let shade = data[y * row + x]
                shades.insert(shade)
                if shade < 128 {
                    blackRows.insert(y)
                    blackColumns.insert(x)
                }
            }
        }
        #expect(shades == [0, 255])
        let left = try #require(blackColumns.min())
        let right = try #require(blackColumns.max())
        let top = try #require(blackRows.min())
        let bottom = try #require(blackRows.max())
        // A code's corner markers are seven modules wide, and their outer ring is one module of black.
        var module = 0
        while data[top * row + left + module] < 128 { module += 1 }
        #expect(module % 7 == 0)
        let margin = 4 * module / 7
        #expect(left >= margin)
        #expect(top >= margin)
        #expect(picture.width - 1 - right >= margin)
        #expect(picture.height - 1 - bottom >= margin)
        #expect((right - left + 1) % (module / 7) == 0)
        // Five points to the module. A phone that is not sharp from nearby has to read them from further away.
        #expect(module == 7 * 5 * 2)
    }

    @MainActor @Test func textTooLongForACodeMakesNoPicture() {
        #expect(RemotePairingCard.qrCode(for: String(repeating: "a", count: 5000), side: RemotePairingCard.codeSide) == nil)
    }

    // MARK: - The command line

    @Test func theStatusTheCommandLinePrintsSaysWhetherTheHelperCanBeManaged() throws {
        func printed(_ snapshot: RemoteHelper.Snapshot) throws -> [String: Any] {
            let data = try JSONEncoder().encode(RateCueCLI.RemoteStatusReport(snapshot))
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.handsets = FakeMac.twoHandsets
        let running = try printed(mac.helper.snapshot())
        #expect(running["status"] as? String == "running (0.2.0), port 47826")
        #expect(running["manageable"] as? Bool == true)
        #expect(running["note"] == nil)
        // The fields RateCue read are all there, beside the three it adds.
        #expect(running["running"] as? Bool == true)
        #expect(running["pid"] as? Int == 4242)
        #expect(running["interfaceFound"] as? Int == 1)
        #expect((running["handsets"] as? [[String: Any]])?.count == 2)

        mac.interface = nil
        let older = try printed(mac.helper.snapshot())
        #expect(older["status"] as? String == "running")
        #expect(older["manageable"] as? Bool == false)
        #expect(older["note"] as? String == "This helper is older than RateCue can manage. Update the helper.")

        let absent = try printed(try FakeMac(installed: false, agent: false).helper.snapshot())
        #expect(absent["status"] as? String == "not installed")
        #expect(absent["installed"] as? Bool == false)
        #expect(absent["manageable"] as? Bool == false)
        #expect(absent["note"] == nil)
    }

    @Test func theCommandLineRefusesWhatItCannotDoWithoutTouchingTheHelper() throws {
        let absent = try FakeMac(installed: false, agent: false)
        for arguments in [["handsets"], ["forget", "5a1b2c3d"], ["pair"], ["control", "start"]] {
            #expect {
                try RateCueCLI.remoteCommand(arguments, helper: absent.helper)
            } throws: { $0.localizedDescription == "RateCue Remote's helper is not installed on this Mac." }
        }
        #expect(absent.launchdTold.isEmpty)
        #expect(absent.helperAsked.isEmpty)

        let mac = try FakeMac()
        mac.loaded = true
        mac.started = true
        mac.handsets = FakeMac.twoHandsets
        let usage = "Use remote status | handsets | pair | forget <handset-id> | control <start|stop|restart>."
        for arguments in [[], ["bogus"], ["status", "more"], ["forget"], ["control"], ["control", "sideways"], ["pair", "now"]] {
            #expect { try RateCueCLI.remoteCommand(arguments, helper: mac.helper) } throws: { $0.localizedDescription == usage }
        }
        #expect(mac.launchdTold.isEmpty)
        #expect(mac.helperAsked.isEmpty)
        #expect(mac.handsets.count == 2)
        // What the helper refuses comes back in its words.
        #expect { try RateCueCLI.remoteCommand(["forget", "nobody"], helper: mac.helper) } throws: {
            $0.localizedDescription == "No remote has that identifier."
        }
    }
}
