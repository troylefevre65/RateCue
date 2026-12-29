// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
@testable import RateCueMCPCore
import Testing

private final class MemoryKeyStore: ModelKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: String] = [:]

    func key(for profileID: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return keys[profileID]
    }

    func setKey(_ key: String?, for profileID: String) throws {
        lock.lock()
        defer { lock.unlock() }
        keys[profileID] = key
    }
}

/// Answers `curl` the way a model endpoint would, and records what it was asked.
private final class EndpointFake: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    private var headers: [String] = []
    var reply = StreamWatchDeveloper.CommandResult(
        status: 0, stdout: #"{"data":[{"id":"b-model"},{"id":"a-model"}]}"# + "\n200", stderr: ""
    )

    /// What the Anthropic CLI prints when asked for the login's access token.
    var login = StreamWatchDeveloper.CommandResult(status: 0, stdout: "sk-ant-oat01-Example_Token-1\n", stderr: "")

    var calls: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var sentHeaders: [String] {
        lock.lock()
        defer { lock.unlock() }
        return headers
    }

    func run(_ arguments: [String]) -> StreamWatchDeveloper.CommandResult {
        lock.lock()
        defer { lock.unlock() }
        recorded.append(arguments)
        if arguments.first?.hasSuffix("/ant") == true { return login }
        if let flag = arguments.firstIndex(of: "--header"), arguments.indices.contains(flag + 1) {
            let path = String(arguments[flag + 1].dropFirst())
            headers.append((try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
        }
        return reply
    }
}

struct StreamWatchModelsTests {
    private struct Fixture {
        let home: URL
        let keys = MemoryKeyStore()
        let endpoint = EndpointFake()
        let models: StreamWatchModels

        var directory: URL { home.appendingPathComponent("streamwatch") }
        var environmentURL: URL { directory.appendingPathComponent("agent.env") }

        init(environment: String? = """
            # StreamWatch agent
            LLM_BASE_URL=http://192.168.0.20:8080/v1
            LLM_API_KEY=ollama
            LLM_MODEL=local-model
            NO_THINK=1
            AGENT_DB=/tmp/agent.db
            CYCLE_PAUSE=60

            """) throws {
            home = FileManager.default.temporaryDirectory
                .appendingPathComponent("ratecue-models-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent("streamwatch"), withIntermediateDirectories: true
            )
            if let environment {
                try environment.write(
                    to: home.appendingPathComponent("streamwatch/agent.env"), atomically: true, encoding: .utf8
                )
            }
            models = StreamWatchModels(
                homeDirectory: home, keys: keys, runner: endpoint.run, anthropicCLI: "/fake/bin/ant"
            )
        }

        func environment() throws -> [String: String] {
            StreamWatchDeveloper.parseEnvironment(try String(contentsOf: environmentURL, encoding: .utf8))
        }

        func installAgent(_ program: String) throws {
            let path = directory.appendingPathComponent("checkout/agent.py")
            try FileManager.default.createDirectory(
                at: path.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try program.write(to: path, atomically: true, encoding: .utf8)
            try "#!/bin/sh\nexec /usr/bin/python3 \\\n  \(path.path)\n"
                .write(to: directory.appendingPathComponent("run-agent.sh"), atomically: true, encoding: .utf8)
        }

        func remove() { try? FileManager.default.removeItem(at: home) }
    }

    private static let hosted = ModelProfile(
        name: "Claude", baseURL: "https://api.anthropic.com/v1/", model: "claude-opus-5-5"
    )

    @Test func endpointLocationDecidesWhatLeavesTheMac() {
        let cases: [(String, ModelReach)] = [
            ("http://127.0.0.1:11434/v1", .thisMac), ("http://localhost:1234/v1", .thisMac),
            ("http://[::1]:8080/v1", .thisMac), ("http://192.168.0.20:8080/v1", .localNetwork),
            ("http://10.1.2.3/v1", .localNetwork), ("http://172.20.0.5/v1", .localNetwork),
            ("http://100.100.1.2/v1", .localNetwork), ("http://studio.local:8080/v1", .localNetwork),
            ("http://llm-box:8080/v1", .localNetwork), ("https://api.anthropic.com/v1", .internet),
            ("https://172.32.0.1/v1", .internet), ("https://8.8.8.8/v1", .internet), ("not an address", .internet)
        ]
        for (url, reach) in cases {
            #expect(ModelProfile.reach(ofBaseURL: url) == reach, "\(url)")
        }
    }

    @Test func profilesTakeSafeDefaultsFromTheirLocation() {
        #expect(Self.hosted.baseURL == "https://api.anthropic.com/v1")
        #expect(Self.hosted.cyclePauseSeconds == ModelProfile.hostedCyclePause)
        #expect(Self.hosted.cyclesPerDayUpperBound == 96)
        let local = ModelProfile(name: " Ollama ", baseURL: "http://127.0.0.1:11434/v1", model: " qwen3:14b ")
        #expect(local.name == "Ollama")
        #expect(local.model == "qwen3:14b")
        #expect(local.cyclePauseSeconds == ModelProfile.localCyclePause)
        let notice = Self.hosted.hostedNotice()
        #expect(notice.contains("api.anthropic.com"))
        #expect(notice.contains("15-minute pause"))
        #expect(notice.contains("at most 96 cycles a day"))
        #expect(notice.contains("170,000 input and 57,000 output tokens"))
        #expect(!notice.contains("could not find"))
        #expect(Self.hosted.hostedNotice(agentVerified: false).contains("could not find the agent's program"))
    }

    @Test func valuesTheShellWouldInterpretAreRefused() throws {
        func profile(url: String = "http://127.0.0.1:8080/v1", model: String = "m", pause: Int? = nil) -> ModelProfile {
            ModelProfile(name: "x", baseURL: url, model: model, cyclePauseSeconds: pause)
        }
        try profile().validate()
        try profile(url: "https://openrouter.ai/api/v1", model: "anthropic/claude-opus-5.5:beta@1+x").validate()
        for url in ["http://api.example.com/v1", "ftp://127.0.0.1/v1", "https://user:pw@example.com/v1",
                    "https://example.com/v1?x=1", "http://127.0.0.1/v1;rm", "http://127.0.0.1/$(id)", "127.0.0.1:8080", ""] {
            #expect(throws: ModelProfile.Invalid.self, "\(url)") { try profile(url: url).validate() }
        }
        for model in ["a b", "m;id", "$(id)", "`id`", "m\"x", "m'x", ""] {
            #expect(throws: ModelProfile.Invalid.self, "\(model)") { try profile(model: model).validate() }
        }
        #expect(throws: ModelProfile.Invalid.self) { try profile(pause: 2).validate() }
        #expect(throws: ModelProfile.Invalid.self) { try ModelProfile(name: "", baseURL: "http://127.0.0.1/v1", model: "m").validate() }
        try ModelProfile.validate(key: "sk-ant-api03_AbC-123.xyz+/=")
        for key in ["has space", "semi;colon", "$(id)", "quote\"", "new\nline", ""] {
            #expect(throws: ModelProfile.Invalid.self, "\(key)") { try ModelProfile.validate(key: key) }
        }
    }

    @Test func rewritingSettingsKeepsEveryOtherLine() {
        let text = "# note\nLLM_MODEL=old\n\nAGENT_DB=/x/agent.db\n  CYCLE_PAUSE = 30\n"
        let updated = StreamWatchModels.updatingEnvironment(
            text, with: [("LLM_MODEL", "new"), ("CYCLE_PAUSE", "900"), ("LOG_SCOPE", "playback")]
        )
        #expect(updated == "# note\nLLM_MODEL=new\n\nAGENT_DB=/x/agent.db\nCYCLE_PAUSE=900\nLOG_SCOPE=playback\n")
        #expect(StreamWatchModels.updatingEnvironment("", with: [("A", "1")]) == "A=1\n")
    }

    @Test func theFirstLookSavesTheAgentsPresentSettings() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let adopted = try #require(try fixture.models.adoptCurrentConfiguration())
        #expect(adopted.name == "local-model")
        #expect(adopted.baseURL == "http://192.168.0.20:8080/v1")
        #expect(adopted.disableThinking)
        #expect(adopted.cyclePauseSeconds == 60)
        // "ollama" is a convention, not a secret, and is not kept as a key.
        #expect(!fixture.keys.hasKey(for: adopted.id))
        let state = fixture.models.state()
        #expect(state.profiles == [adopted])
        #expect(state.activeID == adopted.id)
        #expect(try fixture.models.adoptCurrentConfiguration() == nil)

        let keyed = try Fixture(environment: "LLM_BASE_URL=https://api.openai.com/v1\nLLM_API_KEY=sk-real-1\nLLM_MODEL=gpt\n")
        defer { keyed.remove() }
        let profile = try #require(try keyed.models.adoptCurrentConfiguration())
        #expect(try keyed.keys.key(for: profile.id) == "sk-real-1")
        #expect(profile.cyclePauseSeconds == ModelProfile.hostedCyclePause)

        let empty = try Fixture(environment: nil)
        defer { empty.remove() }
        #expect(try empty.models.adoptCurrentConfiguration() == nil)
    }

    @Test func selectingAModelRewritesOnlyTheModelSettings() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.installAgent("LOG_SCOPE = ENV('LOG_SCOPE', '')\n")
        let original = try #require(try fixture.models.adoptCurrentConfiguration())
        try fixture.models.save(Self.hosted, key: .set("  sk-ant-test_1  "))
        #expect(fixture.models.state().keyed == [Self.hosted.id])

        try fixture.models.activate(id: Self.hosted.id)
        var environment = try fixture.environment()
        #expect(environment["LLM_BASE_URL"] == "https://api.anthropic.com/v1")
        #expect(environment["LLM_API_KEY"] == "sk-ant-test_1")
        #expect(environment["LLM_MODEL"] == "claude-opus-5-5")
        #expect(environment["NO_THINK"] == "0")
        #expect(environment["CYCLE_PAUSE"] == "900")
        #expect(environment["LOG_SCOPE"] == "playback")
        #expect(environment["AGENT_DB"] == "/tmp/agent.db")
        #expect(try String(contentsOf: fixture.environmentURL, encoding: .utf8).hasPrefix("# StreamWatch agent\n"))
        let mode = try FileManager.default.attributesOfItem(atPath: fixture.environmentURL.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(fixture.models.state().activeID == Self.hosted.id)

        // Going back restores the local settings and takes the hosted key out of the file.
        try fixture.models.activate(id: original.id)
        environment = try fixture.environment()
        #expect(environment["LLM_BASE_URL"] == "http://192.168.0.20:8080/v1")
        #expect(environment["LLM_API_KEY"] == StreamWatchModels.placeholderKey)
        #expect(environment["NO_THINK"] == "1")
        #expect(environment["CYCLE_PAUSE"] == "60")
        #expect(environment["LOG_SCOPE"] == "all")
        #expect(!(try String(contentsOf: fixture.environmentURL, encoding: .utf8)).contains("sk-ant-test_1"))
        let profiles = try String(contentsOf: fixture.directory.appendingPathComponent("model-profiles.json"), encoding: .utf8)
        #expect(!profiles.contains("sk-ant-test_1"))
    }

    @Test func aHostedModelNeedsAKeyAndACurrentAgent() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let before = try String(contentsOf: fixture.environmentURL, encoding: .utf8)
        try fixture.models.save(Self.hosted)
        #expect(throws: StreamWatchModels.Failure.self) { try fixture.models.activate(id: Self.hosted.id) }

        try fixture.models.save(Self.hosted, key: .set("sk-ant-test_1"))
        #expect(fixture.models.agentSupport() == .unknown)
        try fixture.installAgent("print('an agent from before hosted models')\n")
        guard case .outdated = fixture.models.agentSupport() else {
            Issue.record("An agent without the log filter must be reported as outdated.")
            return
        }
        #expect(throws: StreamWatchModels.Failure.self) { try fixture.models.activate(id: Self.hosted.id) }
        #expect(try String(contentsOf: fixture.environmentURL, encoding: .utf8) == before)

        try fixture.installAgent("LOG_SCOPE = ENV('LOG_SCOPE', '')\n")
        #expect(fixture.models.agentSupport() == .supported)
        try fixture.models.activate(id: Self.hosted.id)
        #expect(try fixture.environment()["LOG_SCOPE"] == "playback")
    }

    @Test func savedModelsAreNamedOnceAndTheOneInUseStays() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let active = try #require(try fixture.models.adoptCurrentConfiguration())
        try fixture.models.save(Self.hosted, key: .set("sk-ant-test_1"))
        let twin = ModelProfile(name: "claude", baseURL: "https://api.openai.com/v1", model: "gpt")
        #expect(throws: StreamWatchModels.Failure.self) { try fixture.models.save(twin) }
        #expect(fixture.models.profile(named: "CLAUDE") == Self.hosted)

        var renamed = Self.hosted
        renamed.name = "Claude Opus"
        try fixture.models.save(renamed)
        #expect(fixture.models.state().profiles.map(\.name) == ["local-model", "Claude Opus"])
        #expect(try fixture.keys.key(for: renamed.id) == "sk-ant-test_1")

        #expect(throws: StreamWatchModels.Failure.self) { try fixture.models.remove(id: active.id) }
        try fixture.models.remove(id: renamed.id)
        #expect(fixture.models.state().profiles == [active])
        #expect(try fixture.keys.key(for: renamed.id) == nil)
    }

    @Test func theEndpointIsAskedWithTheKeyInAFileNotAnArgument() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.models.save(Self.hosted, key: .set("sk-ant-test_1"))
        #expect(fixture.models.check(Self.hosted) == .modelNotListed(["a-model", "b-model"]))
        let call = try #require(fixture.endpoint.calls.last)
        #expect(call.last == "https://api.anthropic.com/v1/models")
        #expect(!call.joined(separator: " ").contains("sk-ant-test_1"))
        #expect(fixture.endpoint.sentHeaders.last == "x-api-key: sk-ant-test_1\nanthropic-version: 2023-06-01\n")
        let headerPath = try #require(call.first { $0.hasPrefix("@") }).dropFirst()
        #expect(!FileManager.default.fileExists(atPath: String(headerPath)))

        let openAI = ModelProfile(name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "a-model")
        try fixture.models.save(openAI, key: .set("sk-open-1"))
        #expect(fixture.models.check(openAI) == .ready)
        #expect(fixture.endpoint.sentHeaders.last == "Authorization: Bearer sk-open-1\n")

        let local = ModelProfile(name: "Local", baseURL: "http://127.0.0.1:11434/v1", model: "b-model")
        #expect(fixture.models.check(local) == .ready)
        #expect(fixture.endpoint.calls.last?.contains("--header") == false)

        fixture.endpoint.reply = .init(status: 0, stdout: #"{"error":"bad key"}"# + "\n401", stderr: "")
        #expect(fixture.models.check(openAI) == .keyRefused)
        fixture.endpoint.reply = .init(status: 7, stdout: "\n000", stderr: "curl: (7) Failed to connect")
        #expect(fixture.models.check(openAI) == .unreachable("curl: (7) Failed to connect"))
        fixture.endpoint.reply = .init(status: 0, stdout: "<html>\n502", stderr: "")
        #expect(fixture.models.check(openAI) == .unreachable("The endpoint answered with HTTP 502 and no model list."))
    }

    @Test func aSavedKeyIsSentOnlyToTheEndpointItWasSavedFor() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.models.save(Self.hosted, key: .set("sk-ant-test_1"))
        _ = fixture.models.models(atBaseURL: "https://api.anthropic.com/v1", typedKey: "", editing: Self.hosted)
        #expect(fixture.endpoint.sentHeaders.count == 1)
        // The form now names another host: the saved key stays where it is.
        _ = fixture.models.models(atBaseURL: "https://api.example.com/v1", typedKey: "", editing: Self.hosted)
        #expect(fixture.endpoint.sentHeaders.count == 1)
        #expect(fixture.endpoint.calls.last?.contains("--header") == false)
        _ = fixture.models.models(atBaseURL: "https://api.example.com/v1", typedKey: " typed-key ", editing: Self.hosted)
        #expect(fixture.endpoint.sentHeaders.last == "Authorization: Bearer typed-key\n")
        let calls = fixture.endpoint.calls.count
        guard case .failure = fixture.models.models(atBaseURL: "http://api.example.com/v1", typedKey: "k", editing: nil) else {
            Issue.record("A plain-http internet endpoint must not be asked.")
            return
        }
        #expect(fixture.endpoint.calls.count == calls)
    }

    @Test func anAnthropicLoginStandsInForAKey() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let login = ModelProfile(
            name: "Claude Haiku", baseURL: "https://api.anthropic.com/v1", model: "a-model", anthropicLogin: true
        )
        #expect(login.usesAnthropicLogin)
        #expect(login.hostedNotice().contains("No key is stored"))
        #expect(!Self.hosted.hostedNotice().contains("No key is stored"))
        // The login is Anthropic's and is not offered to any other host.
        #expect(throws: ModelProfile.Invalid.self) {
            try ModelProfile(name: "x", baseURL: "https://api.openai.com/v1", model: "m", anthropicLogin: true).validate()
        }

        try fixture.installAgent("LOG_SCOPE and LLM_AUTH == 'anthropic-login'\n")
        try fixture.models.save(login)
        #expect(fixture.models.check(login) == .ready)
        #expect(fixture.endpoint.calls.contains(["/fake/bin/ant", "auth", "print-credentials", "--access-token"]))
        #expect(fixture.endpoint.sentHeaders.last
            == "Authorization: Bearer sk-ant-oat01-Example_Token-1\nanthropic-beta: oauth-2025-04-20\nanthropic-version: 2023-06-01\n")

        try fixture.models.activate(id: login.id)
        let environment = try fixture.environment()
        #expect(environment["LLM_AUTH"] == "anthropic-login")
        #expect(environment["LLM_API_KEY"] == StreamWatchModels.placeholderKey)
        #expect(environment["LLM_MODEL"] == "a-model")
        #expect(environment["LOG_SCOPE"] == "playback")
        #expect(!(try String(contentsOf: fixture.environmentURL, encoding: .utf8)).contains("sk-ant-oat01"))
        #expect(!fixture.keys.hasKey(for: login.id))

        // Status reads follow the setting the agent runs with.
        let developer = StreamWatchDeveloper(
            homeDirectory: fixture.home, userID: 501, runner: fixture.endpoint.run, anthropicCLI: "/fake/bin/ant"
        )
        let status = developer.snapshot(check: .full).llm
        #expect(status.checked && status.reachable && status.modelAvailable)

        // A profile saved before this existed reads as a key profile, and selecting one restores key sign-in.
        let old = try JSONDecoder().decode(
            ModelProfile.self,
            from: Data(#"{"id":"1","name":"n","baseURL":"http://127.0.0.1/v1","model":"m","disableThinking":false,"cyclePauseSeconds":30}"#.utf8)
        )
        #expect(!old.usesAnthropicLogin)
        let local = ModelProfile(name: "Local", baseURL: "http://127.0.0.1:11434/v1", model: "b-model")
        try fixture.models.save(local)
        try fixture.models.activate(id: local.id)
        #expect(try fixture.environment()["LLM_AUTH"] == "key")
    }

    @Test func anAnthropicLoginThatCannotBeUsedIsRefusedBeforeAnythingChanges() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let before = try String(contentsOf: fixture.environmentURL, encoding: .utf8)
        let login = ModelProfile(
            name: "Claude Haiku", baseURL: "https://api.anthropic.com/v1", model: "a-model", anthropicLogin: true
        )
        try fixture.models.save(login)

        // An agent that would not know what to do with the setting.
        try fixture.installAgent("LOG_SCOPE only\n")
        #expect(throws: StreamWatchModels.Failure.self) { try fixture.models.activate(id: login.id) }

        try fixture.installAgent("LOG_SCOPE and 'anthropic-login'\n")
        fixture.endpoint.login = .init(status: 1, stdout: "", stderr: "not logged in")
        #expect(throws: StreamWatchModels.Failure.self) { try fixture.models.activate(id: login.id) }
        guard case .unreachable = fixture.models.check(login) else {
            Issue.record("A missing login must be reported, not sent as an empty token.")
            return
        }
        // Output that is not a bare token never reaches a request header.
        fixture.endpoint.login = .init(status: 0, stdout: "{\"access_token\": \"x\"}\n", stderr: "")
        #expect(throws: StreamWatchModels.Failure.self) { try fixture.models.activate(id: login.id) }
        #expect(try String(contentsOf: fixture.environmentURL, encoding: .utf8) == before)

        let absent = StreamWatchModels(
            homeDirectory: fixture.home, keys: fixture.keys, runner: fixture.endpoint.run, anthropicCLI: nil
        )
        #expect(throws: StreamWatchModels.Failure.self) { try absent.activate(id: login.id) }
    }

    @Test func theCommandLineSavesAndSelectsModels() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.installAgent("LOG_SCOPE = ENV('LOG_SCOPE', '')\n")
        let developer = StreamWatchDeveloper(homeDirectory: fixture.home, userID: 501, runner: fixture.endpoint.run)
        func run(_ args: String..., key: String? = nil) throws -> Int32 {
            try RateCueCLI.modelCommand(args, developer: developer, models: fixture.models, readKey: { key })
        }
        let add = ["add", "--name", "Claude", "--url", "https://api.anthropic.com/v1", "--model", "claude-opus-5-5"]

        #expect(try run("list") == 0)
        #expect(fixture.models.state().profiles.map(\.name) == ["local-model"])
        // A hosted endpoint is refused until the caller accepts what that means, and needs its key.
        #expect(throws: (any Error).self) { try RateCueCLI.modelCommand(add, developer: developer, models: fixture.models) { "k" } }
        #expect(throws: (any Error).self) {
            try RateCueCLI.modelCommand(add + ["--allow-internet", "--key-stdin"], developer: developer, models: fixture.models) { "" }
        }
        #expect(fixture.models.profile(named: "Claude") == nil)
        #expect(try RateCueCLI.modelCommand(
            add + ["--allow-internet", "--key-stdin", "--cycle-pause", "1800"], developer: developer, models: fixture.models
        ) { " sk-ant-test_1 " } == 0)
        let saved = try #require(fixture.models.profile(named: "Claude"))
        #expect(saved.cyclePauseSeconds == 1_800)
        #expect(try fixture.keys.key(for: saved.id) == "sk-ant-test_1")

        #expect(throws: (any Error).self) { try run("use", "Claude") }
        #expect(try fixture.environment()["LLM_MODEL"] == "local-model")
        #expect(throws: (any Error).self) { try run("use", "Nobody", "--allow-internet") }
        #expect(try run("use", "Claude", "--allow-internet") == 0)
        #expect(try fixture.environment()["LLM_MODEL"] == "claude-opus-5-5")
        #expect(try fixture.environment()["CYCLE_PAUSE"] == "1800")
        // The agent was not running, so it is not started on a paid endpoint behind the user's back.
        #expect(!fixture.endpoint.calls.contains { $0.contains("bootstrap") })

        #expect(try run("models", "Claude") == 0)
        #expect(throws: (any Error).self) { try run("remove", "Claude") }
        #expect(try run("use", "local-model") == 0)
        #expect(try run("remove", "Claude") == 0)
        #expect(fixture.models.profile(named: "Claude") == nil)
        #expect(throws: (any Error).self) { try run("add", "--name", "x", "--url", "http://127.0.0.1/v1;id", "--model", "m") }
        #expect(throws: (any Error).self) { try run("frobnicate") }
        #expect(try run("add", "--name", "Haiku", "--url", "https://api.anthropic.com/v1", "--model", "claude-haiku-5-5",
                        "--anthropic-login", "--cycle-pause", "300", "--allow-internet") == 0)
        #expect(fixture.models.profile(named: "Haiku")?.usesAnthropicLogin == true)
        #expect(throws: (any Error).self) {
            try run("add", "--name", "Both", "--url", "https://api.anthropic.com/v1", "--model", "m",
                    "--anthropic-login", "--key-stdin", "--allow-internet", key: "k")
        }
    }

    @Test func theCommandLineChecksTheEndpointAndEditsASavedModel() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.installAgent("LOG_SCOPE = ENV('LOG_SCOPE', '')\n")
        let developer = StreamWatchDeveloper(homeDirectory: fixture.home, userID: 501, runner: fixture.endpoint.run)
        func run(_ args: String..., key: String? = nil) throws -> Int32 {
            try RateCueCLI.modelCommand(args, developer: developer, models: fixture.models, readKey: { key })
        }

        // Check Model Endpoint from the command line. The endpoint answers and does not list
        // "local-model", and the exit code says so.
        #expect(try run("check") == 1)
        #expect(throws: (any Error).self) { try run("check", "extra") }

        // Edit Model from the command line. The model in use is written to the agent's settings again.
        #expect(throws: (any Error).self) { try run("edit", "local-model") }
        #expect(throws: (any Error).self) { try run("edit", "local-model", "--allow-internet") }
        #expect(throws: (any Error).self) { try run("edit", "Nobody", "--model", "a-model") }
        #expect(throws: (any Error).self) { try run("edit", "local-model", "--disable-thinking", "maybe") }
        #expect(try run("edit", "local-model", "--model", "a-model", "--cycle-pause", "120") == 0)
        #expect(try fixture.environment()["LLM_MODEL"] == "a-model")
        #expect(try fixture.environment()["CYCLE_PAUSE"] == "120")
        #expect(try fixture.environment()["LLM_BASE_URL"] == "http://192.168.0.20:8080/v1")
        let active = try #require(fixture.models.profile(named: "local-model"))
        #expect(active.model == "a-model")
        #expect(active.disableThinking)
        #expect(fixture.models.state().activeID == active.id)
        // The endpoint lists "a-model": ready.
        #expect(try run("check") == 0)
        // The agent was not running, so the edit did not start it.
        #expect(!fixture.endpoint.calls.contains { $0.contains("bootstrap") })

        // A rename keeps the model's identity, and so its key.
        #expect(try run("edit", "local-model", "--name", "Workshop", "--key-stdin", key: " sk-test-1 ") == 0)
        let renamed = try #require(fixture.models.profile(named: "Workshop"))
        #expect(renamed.id == active.id)
        #expect(fixture.models.profile(named: "local-model") == nil)
        #expect(try fixture.keys.key(for: renamed.id) == "sk-test-1")
        #expect(try run("edit", "Workshop", "--clear-key") == 0)
        #expect(try fixture.keys.key(for: renamed.id) == nil)
        #expect(throws: (any Error).self) { try run("edit", "Workshop", "--clear-key", "--key-stdin", key: "k") }
        #expect(throws: (any Error).self) { try run("edit", "Workshop", "--key-stdin", key: "") }

        // A model that is not in use is saved and nothing else: the agent's settings stay as they were.
        #expect(try run("add", "--name", "Spare", "--url", "http://127.0.0.1:1234/v1", "--model", "b-model") == 0)
        #expect(try run("edit", "Spare", "--url", "http://127.0.0.1:4321/v1") == 0)
        #expect(fixture.models.profile(named: "Spare")?.baseURL == "http://127.0.0.1:4321/v1")
        #expect(try fixture.environment()["LLM_BASE_URL"] == "http://192.168.0.20:8080/v1")
        // Two models cannot share a name, and a hosted endpoint still needs the caller's consent.
        #expect(throws: (any Error).self) { try run("edit", "Spare", "--name", "workshop") }
        #expect(throws: (any Error).self) { try run("edit", "Spare", "--url", "https://api.openai.com/v1") }
        #expect(fixture.models.profile(named: "Spare")?.baseURL == "http://127.0.0.1:4321/v1")
        #expect(try run("edit", "Spare", "--url", "https://api.openai.com/v1", "--allow-internet") == 0)
        #expect(fixture.models.profile(named: "Spare")?.reach == .internet)
    }

    /// A saved key belongs to the host it was saved for. An address at another host leaves it behind, from the command
    /// line as in Edit Model, and whoever saves.
    @Test func aSavedKeyIsNotCarriedToAnotherHost() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.installAgent("LOG_SCOPE = ENV('LOG_SCOPE', '')\n")
        let developer = StreamWatchDeveloper(homeDirectory: fixture.home, userID: 501, runner: fixture.endpoint.run)
        func run(_ args: String..., key: String? = nil) throws -> Int32 {
            try RateCueCLI.modelCommand(args, developer: developer, models: fixture.models, readKey: { key })
        }
        let hosted = "https://api.openai.com/v1"
        let added = try run(
            "add", "--name", "Spare", "--url", hosted, "--model", "b-model", "--key-stdin", "--allow-internet", key: "sk-test-1"
        )
        #expect(added == 0)
        let spare = try #require(fixture.models.profile(named: "Spare"))

        // The same host, with another path, another port and another model: the key stays.
        #expect(try run("edit", "Spare", "--url", "https://API.openai.com:8443/v2", "--model", "a-model", "--allow-internet") == 0)
        #expect(try fixture.keys.key(for: spare.id) == "sk-test-1")
        // Another host: it does not go there.
        #expect(try run("edit", "Spare", "--url", "https://openrouter.ai/api/v1", "--allow-internet") == 0)
        #expect(fixture.models.profile(named: "Spare")?.baseURL == "https://openrouter.ai/api/v1")
        #expect(try fixture.keys.key(for: spare.id) == nil)
        // A key that comes with the new address is that host's.
        #expect(try run("edit", "Spare", "--url", hosted, "--key-stdin", "--allow-internet", key: "sk-test-2") == 0)
        #expect(try fixture.keys.key(for: spare.id) == "sk-test-2")

        // Whoever saves: the store itself does not keep a key for another host.
        var moved = try #require(fixture.models.profile(named: "Spare"))
        moved.baseURL = "http://127.0.0.1:8080/v1"
        try fixture.models.save(moved)
        #expect(try fixture.keys.key(for: spare.id) == nil)

        // The model in use: the agent's settings get the new address without the key of the old one.
        #expect(try run("edit", "local-model", "--key-stdin", key: "sk-test-3") == 0)
        #expect(try fixture.environment()["LLM_API_KEY"] == "sk-test-3")
        #expect(try run("edit", "local-model", "--url", "http://10.0.0.9:8080/v1") == 0)
        #expect(try fixture.environment()["LLM_BASE_URL"] == "http://10.0.0.9:8080/v1")
        #expect(try fixture.environment()["LLM_API_KEY"] == StreamWatchModels.placeholderKey)
        #expect(!(try String(contentsOf: fixture.environmentURL, encoding: .utf8)).contains("sk-test-3"))
        #expect(fixture.models.state().keyed.isEmpty)

        // What the same host is: the name alone, in any capitals. A name that only ends alike is another host.
        let one = ModelProfile(name: "One", baseURL: "https://api.example.com/v1", model: "m")
        #expect(one.isAtTheHost(of: ModelProfile(name: "Two", baseURL: "https://API.Example.com:8443/other", model: "n")))
        #expect(!one.isAtTheHost(of: ModelProfile(name: "Two", baseURL: "https://api.example.org/v1", model: "m")))
        #expect(!one.isAtTheHost(of: ModelProfile(name: "Two", baseURL: "https://example.com/v1", model: "m")))
        #expect(!ModelProfile(name: "None", baseURL: "", model: "m").isAtTheHost(of: ModelProfile(name: "None", baseURL: "", model: "m")))
    }

    @Test func theAutomationInterfaceNeverAsksAHostedEndpointOrNamesItsHost() throws {
        let fixture = try Fixture(environment: "LLM_BASE_URL=https://api.openai.com/v1\nLLM_API_KEY=sk-open-1\nLLM_MODEL=a-model\n")
        defer { fixture.remove() }
        let developer = StreamWatchDeveloper(homeDirectory: fixture.home, userID: 501, runner: fixture.endpoint.run)
        let status = try MCPToolset.developerObject(developer, check: .localOnly)
        let model = try #require(status["llm"] as? [String: Any])
        #expect(model["location"] as? String == "internet")
        #expect(model["checked"] as? Bool == false)
        #expect(model["host"] == nil)
        #expect(!fixture.endpoint.calls.contains { $0.first == "/usr/bin/curl" })
        let text = String(data: try JSONSerialization.data(withJSONObject: status), encoding: .utf8) ?? ""
        #expect(!text.contains("sk-open-1"))
        #expect(!text.contains("api.openai.com"))
    }

    @Test func aCommandWithMoreOutputThanAPipeHoldsStillFinishes() {
        // 400,000 bytes on each stream; a pipe holds 65,536. Waiting before reading never returned.
        let result = StreamWatchDeveloper.run([
            "/bin/sh", "-c", "head -c 400000 /dev/zero | tr '\\0' o; head -c 400000 /dev/zero | tr '\\0' e >&2; exit 3"
        ])
        #expect(result.status == 3)
        #expect(result.stdout.utf8.count == 400_000)
        #expect(result.stderr.utf8.count == 400_000)
    }

    @Test func aHostedEndpointIsAskedOnlyOnRequest() throws {
        let fixture = try Fixture(environment: "LLM_BASE_URL=https://api.openai.com/v1\nLLM_API_KEY=sk-open-1\nLLM_MODEL=a-model\n")
        defer { fixture.remove() }
        let developer = StreamWatchDeveloper(homeDirectory: fixture.home, userID: 501, runner: fixture.endpoint.run)
        func curls() -> Int { fixture.endpoint.calls.filter { $0.first == "/usr/bin/curl" }.count }

        let background = developer.snapshot(check: .localOnly).llm
        #expect(curls() == 0)
        #expect(!background.checked)
        #expect(background.location == .internet)
        #expect(background.host == "api.openai.com")

        let asked = developer.snapshot(check: .full).llm
        #expect(curls() == 1)
        #expect(asked.checked && asked.reachable && asked.modelAvailable && !asked.keyRefused)
        // Later background reads repeat that answer without asking again.
        #expect(developer.snapshot(check: .localOnly, carrying: asked).llm == asked)
        #expect(curls() == 1)

        fixture.endpoint.reply = .init(status: 0, stdout: "{}\n401", stderr: "")
        let refused = developer.snapshot(check: .full, carrying: asked).llm
        #expect(refused.checked && refused.keyRefused && !refused.modelAvailable)

        let local = try Fixture()
        defer { local.remove() }
        let localDeveloper = StreamWatchDeveloper(homeDirectory: local.home, userID: 501, runner: local.endpoint.run)
        let status = localDeveloper.snapshot(check: .localOnly).llm
        #expect(status.checked && status.location == .localNetwork)
        #expect(local.endpoint.calls.contains { $0.first == "/usr/bin/curl" })
    }
}
