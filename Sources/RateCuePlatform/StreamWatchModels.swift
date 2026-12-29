// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import Security

/// Where a model endpoint is. It decides what leaves this Mac when the StreamWatch agent uses the model.
public enum ModelReach: String, Codable, Sendable {
    case thisMac
    case localNetwork
    case internet

    public var label: String {
        switch self {
        case .thisMac: "on this Mac"
        case .localNetwork: "on the local network"
        case .internet: "hosted on the internet"
        }
    }
}

/// One model the StreamWatch agent can be pointed at: an OpenAI-compatible endpoint and a model on it.
/// The API key is never part of a profile; it lives in the Keychain under the profile's identifier.
public struct ModelProfile: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public var baseURL: String
    public var model: String
    /// Sends the "disable thinking" chat-template option that some local servers accept. Hosted APIs refuse it.
    public var disableThinking: Bool
    /// Seconds the agent rests between research cycles. For a paid endpoint this is the spending throttle.
    public var cyclePauseSeconds: Int
    /// True when the agent signs in with the Anthropic CLI's login (`ant auth login`) and no key is stored.
    /// Absent in files written before this existed.
    public var anthropicLogin: Bool?

    public var usesAnthropicLogin: Bool { anthropicLogin == true }
    public static let anthropicHost = "api.anthropic.com"

    public init(
        id: String = UUID().uuidString, name: String, baseURL: String, model: String,
        disableThinking: Bool = false, cyclePauseSeconds: Int? = nil, anthropicLogin: Bool = false
    ) {
        self.anthropicLogin = anthropicLogin ? true : nil
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.disableThinking = disableThinking
        self.cyclePauseSeconds = cyclePauseSeconds
            ?? (ModelProfile.reach(ofBaseURL: self.baseURL) == .internet
                ? ModelProfile.hostedCyclePause : ModelProfile.localCyclePause)
    }

    public static let localCyclePause = 30
    /// A quarter of an hour: at most 96 cycles a day on an endpoint that bills for them.
    public static let hostedCyclePause = 900
    /// The agent's default limits: at most 14 model calls a cycle, each with about 12,000 tokens of
    /// context and at most 4,096 tokens of reply.
    public static let inputTokensPerCycleUpperBound = 170_000
    public static let outputTokensPerCycleUpperBound = 57_000

    public var host: String? { URLComponents(string: baseURL)?.host }

    /// True when both are at the same host, whatever the port, the path and the model. A saved key belongs to the host
    /// it was saved for.
    public func isAtTheHost(of other: ModelProfile) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return host == other.host?.lowercased()
    }
    public var reach: ModelReach { Self.reach(ofBaseURL: baseURL) }

    public var cyclesPerDayUpperBound: Int { 86_400 / max(1, cyclePauseSeconds) }

    /// What a person should know before the agent's working context goes to someone else's servers.
    public func hostedNotice(agentVerified: Bool = true) -> String {
        let pause = cyclePauseSeconds % 60 == 0 && cyclePauseSeconds >= 60
            ? "\(cyclePauseSeconds / 60)-minute" : "\(cyclePauseSeconds)-second"
        let unverified = agentVerified ? "" : """
             RateCue could not find the agent's program to confirm it is new enough to apply that filter.
            """
        let credential = usesAnthropicLogin
            ? """
              No key is stored. The agent asks the Anthropic CLI for a short-lived token from your login, \
              and stops when that login expires, until you run 'ant auth login' again.
              """
            : """
              The API key stays in the Keychain and is written to the agent's settings file, readable only \
              by you, while this model is in use.
              """
        return """
            \(name) runs at \(host ?? "an internet address"), outside this Mac and your network.

            What is sent: the agent's working context. That is playback times and formats, audio device \
            details, lines from the playback and audio parts of Music's log, RateCue source code and the \
            web pages it reads. Titles, artists, albums and track identifiers are withheld, and for a \
            hosted model the agent drops the rest of Music's log, which can hold account details.\(unverified)

            What it can cost: with a \(pause) pause the agent runs at most \(cyclesPerDayUpperBound) \
            cycles a day. One cycle is at most about \(Self.inputTokensPerCycleUpperBound / 1_000),000 input and \
            \(Self.outputTokensPerCycleUpperBound / 1_000),000 output tokens, billed by the provider. A longer pause spends less.

            \(credential)
            """
    }

    public static func reach(ofBaseURL text: String) -> ModelReach {
        guard var host = URLComponents(string: text)?.host?.lowercased(), !host.isEmpty else { return .internet }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host == "localhost" || host == "::1" || host.hasPrefix("127.") { return .thisMac }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        if octets.count == 4, host.split(separator: ".").count == 4 {
            switch (octets[0], octets[1]) {
            case (10, _), (192, 168), (169, 254): return .localNetwork
            case (172, 16...31), (100, 64...127): return .localNetwork
            default: return .internet
            }
        }
        if host.contains(":") {
            // Unique-local and link-local IPv6.
            return host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe8") ? .localNetwork : .internet
        }
        return host.hasSuffix(".local") || !host.contains(".") ? .localNetwork : .internet
    }

    public struct Invalid: LocalizedError, Equatable, Sendable {
        public let message: String
        public var errorDescription: String? { message }
    }

    /// The agent's settings file is read by a shell, so every value written to it is held to a strict
    /// character set. A value outside it is refused, not escaped.
    static func isSafe(_ value: String, allowed: String, maximumLength: Int) -> Bool {
        !value.isEmpty && value.utf8.count <= maximumLength
            && value.unicodeScalars.allSatisfy { $0.isASCII && (allowed.unicodeScalars.contains($0) || alphanumerics.contains($0)) }
    }

    private static let alphanumerics = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

    public func validate() throws {
        guard !name.isEmpty, name.count <= 60, !name.contains(where: \.isNewline) else {
            throw Invalid(message: "Give the model a name of up to 60 characters.")
        }
        guard Self.isSafe(baseURL, allowed: "._:/-[]", maximumLength: 300),
              let components = URLComponents(string: baseURL),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.query == nil, components.fragment == nil, components.user == nil else {
            throw Invalid(message: "The endpoint must be an http or https address such as https://api.example.com/v1, without a query or credentials.")
        }
        guard scheme == "https" || reach != .internet else {
            throw Invalid(message: "An endpoint on the internet must use https. Plain http is accepted only on this Mac or the local network.")
        }
        guard !usesAnthropicLogin || (scheme == "https" && host.lowercased() == Self.anthropicHost) else {
            throw Invalid(message: "The Anthropic login works only with https://\(Self.anthropicHost).")
        }
        guard Self.isSafe(model, allowed: "._:/@+-", maximumLength: 200) else {
            throw Invalid(message: "The model name can contain letters, digits and . _ : / @ + - only.")
        }
        guard (5...86_400).contains(cyclePauseSeconds) else {
            throw Invalid(message: "The pause between cycles must be between 5 seconds and one day.")
        }
    }

    public static func validate(key: String) throws {
        guard isSafe(key, allowed: "._+/=:-", maximumLength: 512) else {
            throw Invalid(message: "The API key contains characters RateCue cannot store safely in the agent's settings. Keys of letters, digits and . _ + / = : - are accepted.")
        }
    }
}

/// A starting point for a new profile. Addresses only; nothing here has been run with a real key.
public struct ModelPreset: Equatable, Sendable {
    public let name: String
    public let baseURL: String
    public let suggestedModels: [String]
    public let disableThinking: Bool

    public static let all: [ModelPreset] = [
        ModelPreset(name: "Ollama on this Mac", baseURL: "http://127.0.0.1:11434/v1", suggestedModels: [], disableThinking: false),
        ModelPreset(name: "LM Studio on this Mac", baseURL: "http://127.0.0.1:1234/v1", suggestedModels: [], disableThinking: false),
        ModelPreset(name: "llama.cpp server on this Mac", baseURL: "http://127.0.0.1:8080/v1", suggestedModels: [], disableThinking: true),
        ModelPreset(
            name: "Claude (Anthropic)", baseURL: "https://api.anthropic.com/v1",
            suggestedModels: ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"],
            disableThinking: false
        ),
        ModelPreset(name: "OpenAI", baseURL: "https://api.openai.com/v1", suggestedModels: [], disableThinking: false),
        ModelPreset(name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1", suggestedModels: [], disableThinking: false)
    ]
}

/// Holds API keys for model profiles.
public protocol ModelKeyStore: Sendable {
    func key(for profileID: String) throws -> String?
    func setKey(_ key: String?, for profileID: String) throws
    /// Whether a key is stored, answered without reading it where the store allows.
    func hasKey(for profileID: String) -> Bool
}

extension ModelKeyStore {
    public func hasKey(for profileID: String) -> Bool { ((try? key(for: profileID)) ?? nil) != nil }
}

/// API keys in the login Keychain, one generic password per profile.
public struct KeychainModelKeyStore: ModelKeyStore {
    public static let service = "org.ratecue.streamwatch.model-key"

    public struct Failure: LocalizedError, Sendable {
        public let status: OSStatus
        public var errorDescription: String? {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "status \(status)"
            return "The Keychain could not be used: \(detail)."
        }
    }

    public init() {}

    private func query(_ profileID: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service,
         kSecAttrAccount as String: profileID]
    }

    public func key(for profileID: String) throws -> String? {
        var request = query(profileID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        return String(data: data, encoding: .utf8)
    }

    public func hasKey(for profileID: String) -> Bool {
        SecItemCopyMatching(query(profileID) as CFDictionary, nil) == errSecSuccess
    }

    public func setKey(_ key: String?, for profileID: String) throws {
        let deleted = SecItemDelete(query(profileID) as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw Failure(status: deleted) }
        guard let key, !key.isEmpty else { return }
        var item = query(profileID)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrLabel as String] = "RateCue: StreamWatch model key"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}

/// Model profiles for the StreamWatch agent, and the one it is using.
///
/// Selecting a profile rewrites the model settings in the agent's environment file and leaves every other
/// line of that file as it was. The agent reads the file when it starts, so the caller restarts it.
public struct StreamWatchModels: Sendable {
    public enum KeyChange: Sendable {
        case keep
        case set(String)
        case clear
    }

    public enum Check: Equatable, Sendable {
        /// The endpoint answered and offers the profile's model.
        case ready
        /// The endpoint answered and does not list the model. Some endpoints list only part of what they serve.
        case modelNotListed([String])
        case keyRefused
        case unreachable(String)
    }

    public struct State: Equatable, Sendable {
        public let profiles: [ModelProfile]
        /// The profile whose endpoint and model the agent's settings currently name.
        public let activeID: String?
        public let keyed: Set<String>

        public var active: ModelProfile? { profiles.first { $0.id == activeID } }
    }

    private struct Stored: Codable {
        var version = 1
        var profiles: [ModelProfile] = []
    }

    public struct Failure: LocalizedError, Equatable, Sendable {
        public let message: String
        public var errorDescription: String? { message }
    }

    public static let placeholderKey = "local"
    /// Values local servers are conventionally given where a key is expected. None of them is a secret.
    static let placeholderKeys: Set<String> = ["local", "ollama", "lm-studio", "none", "empty", "sk-no-key-required"]

    /// Whether the installed agent is new enough to be pointed at a hosted endpoint: from the version
    /// that understands `LOG_SCOPE` on, it sends such an endpoint only the playback part of Music's log.
    public enum AgentSupport: Equatable, Sendable {
        case supported
        case outdated(String)
        /// The agent's program was not found where StreamWatch's instructions put it.
        case unknown
    }
    private let homeDirectory: URL
    private let keys: any ModelKeyStore
    private let runner: StreamWatchDeveloper.Runner
    private let anthropicCLI: String?

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        keys: any ModelKeyStore = KeychainModelKeyStore(),
        runner: @escaping StreamWatchDeveloper.Runner = StreamWatchDeveloper.run,
        anthropicCLI: String? = StreamWatchModels.findAnthropicCLI()
    ) {
        self.homeDirectory = homeDirectory
        self.keys = keys
        self.runner = runner
        self.anthropicCLI = anthropicCLI
    }

    /// How a request to a model endpoint is signed.
    enum Credential: Equatable {
        case none
        case key(String)
        /// A short-lived token from the Anthropic CLI's login.
        case anthropicLogin
    }

    /// Where the Anthropic CLI is installed. An app started from the Finder has no shell search path.
    public static func findAnthropicCLI() -> String? {
        ["/opt/homebrew/bin/ant", "/usr/local/bin/ant",
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/ant").path]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// A current access token from the Anthropic CLI's login. The CLI renews it when it is close to expiry.
    static func anthropicLoginToken(runner: StreamWatchDeveloper.Runner, cli: String?) -> Result<String, Failure> {
        guard let cli else {
            return .failure(Failure(message: "The Anthropic CLI (ant) is not installed. Install it, then run 'ant auth login' in Terminal."))
        }
        let result = runner([cli, "auth", "print-credentials", "--access-token"])
        let token = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        // The token goes into a request header, so it is held to the same character set as a key.
        guard result.status == 0, (try? ModelProfile.validate(key: token)) != nil else {
            return .failure(Failure(message: "The Anthropic CLI has no usable login. Run 'ant auth login' in Terminal."))
        }
        return .success(token)
    }

    private func credential(for profile: ModelProfile) -> Credential {
        if profile.usesAnthropicLogin { return .anthropicLogin }
        return ((try? keys.key(for: profile.id)) ?? nil).map(Credential.key) ?? .none
    }

    private var directory: URL { homeDirectory.appendingPathComponent("streamwatch", isDirectory: true) }
    private var profilesURL: URL { directory.appendingPathComponent("model-profiles.json") }
    private var environmentURL: URL { directory.appendingPathComponent("agent.env") }

    private func stored() -> Stored {
        guard let data = try? Data(contentsOf: profilesURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return Stored() }
        return stored
    }

    private func write(_ stored: Stored) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try Self.writePrivately(try encoder.encode(stored), to: profilesURL)
    }

    /// Replaces a file with owner-only permissions from the first byte, so a key is never readable by others.
    static func writePrivately(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(
            atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]
        ) else { throw Failure(message: "Could not write \(url.lastPathComponent).") }
        guard rename(temporary.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw Failure(message: "Could not replace \(url.lastPathComponent).")
        }
    }

    public func state() -> State {
        let profiles = stored().profiles
        let environment = (try? String(contentsOf: environmentURL, encoding: .utf8))
            .map(StreamWatchDeveloper.parseEnvironment) ?? [:]
        let active = profiles.first {
            $0.baseURL == Self.normalized(environment["LLM_BASE_URL"]) && $0.model == environment["LLM_MODEL"]
        }
        let keyed = Set(profiles.filter { keys.hasKey(for: $0.id) }.map(\.id))
        return State(profiles: profiles, activeID: active?.id, keyed: keyed)
    }

    private static func normalized(_ url: String?) -> String? {
        url.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
    }

    /// Saves what the agent is configured with today as a profile, the first time profiles are used, so
    /// that switching away from it loses nothing. Its key moves into the Keychain.
    @discardableResult
    public func adoptCurrentConfiguration(named name: String? = nil) throws -> ModelProfile? {
        var stored = stored()
        guard stored.profiles.isEmpty,
              let text = try? String(contentsOf: environmentURL, encoding: .utf8) else { return nil }
        let environment = StreamWatchDeveloper.parseEnvironment(text)
        guard let base = environment["LLM_BASE_URL"], !base.isEmpty,
              let model = environment["LLM_MODEL"], !model.isEmpty else { return nil }
        let profile = ModelProfile(
            name: name ?? String(model.prefix(60)), baseURL: base, model: model,
            disableThinking: environment["NO_THINK"] == "1",
            cyclePauseSeconds: environment["CYCLE_PAUSE"].flatMap { Double($0) }.map { Int($0) }
        )
        try profile.validate()
        if let key = environment["LLM_API_KEY"], !Self.placeholderKeys.contains(key.lowercased()), !key.isEmpty,
           (try? ModelProfile.validate(key: key)) != nil {
            try keys.setKey(key, for: profile.id)
        }
        stored.profiles = [profile]
        try write(stored)
        return profile
    }

    /// Adds a profile or replaces the one with the same identifier.
    public func save(_ profile: ModelProfile, key: KeyChange = .keep) throws {
        try profile.validate()
        var stored = stored()
        guard !stored.profiles.contains(where: {
            $0.id != profile.id && $0.name.caseInsensitiveCompare(profile.name) == .orderedSame
        }) else { throw Failure(message: "Another model is already named \(profile.name).") }
        switch key {
        case .keep:
            // A saved key belongs to the host it was saved for, and is never carried to another one, whoever saves.
            if let before = stored.profiles.first(where: { $0.id == profile.id }), !profile.isAtTheHost(of: before) {
                try keys.setKey(nil, for: profile.id)
            }
        case .clear: try keys.setKey(nil, for: profile.id)
        case let .set(value):
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            try ModelProfile.validate(key: trimmed)
            try keys.setKey(trimmed, for: profile.id)
        }
        if let index = stored.profiles.firstIndex(where: { $0.id == profile.id }) {
            stored.profiles[index] = profile
        } else {
            stored.profiles.append(profile)
        }
        try write(stored)
    }

    public func remove(id: String) throws {
        let current = state()
        guard current.activeID != id else {
            throw Failure(message: "The agent is using this model. Select another one first.")
        }
        var stored = stored()
        stored.profiles.removeAll { $0.id == id }
        try write(stored)
        try keys.setKey(nil, for: id)
    }

    public func profile(named name: String) -> ModelProfile? {
        stored().profiles.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Points the agent at a profile by rewriting the model settings in its environment file.
    /// The agent must be restarted to pick them up.
    @discardableResult
    public func activate(id: String) throws -> ModelProfile {
        guard let profile = stored().profiles.first(where: { $0.id == id }) else {
            throw Failure(message: "That model is no longer saved.")
        }
        try profile.validate()
        let key = profile.usesAnthropicLogin ? nil : try keys.key(for: profile.id)
        if let key { try ModelProfile.validate(key: key) }
        if profile.usesAnthropicLogin {
            if case let .failure(failure) = Self.anthropicLoginToken(runner: runner, cli: anthropicCLI) { throw failure }
            if let program = installedAgent(), !program.text.contains("anthropic-login") {
                throw Failure(message: """
                    The installed StreamWatch agent (\(program.path)) predates signing in with the Anthropic \
                    login. Update StreamWatch, or save an API key for this model instead.
                    """)
            }
        }
        if profile.reach == .internet {
            guard key != nil || profile.usesAnthropicLogin else {
                throw Failure(message: "\(profile.name) is a hosted endpoint and has no API key saved.")
            }
            if case let .outdated(path) = agentSupport() {
                throw Failure(message: """
                    The installed StreamWatch agent (\(path)) predates hosted-model support and would send \
                    all of Music's log to the endpoint. Update StreamWatch, then select this model again.
                    """)
            }
        }
        guard let text = try? String(contentsOf: environmentURL, encoding: .utf8) else {
            throw Failure(message: "The StreamWatch agent's settings file was not found. Install the agent first.")
        }
        let updated = Self.updatingEnvironment(text, with: [
            ("LLM_BASE_URL", profile.baseURL),
            ("LLM_API_KEY", key ?? Self.placeholderKey),
            ("LLM_AUTH", profile.usesAnthropicLogin ? "anthropic-login" : "key"),
            ("LLM_MODEL", profile.model),
            ("NO_THINK", profile.disableThinking ? "1" : "0"),
            ("CYCLE_PAUSE", String(profile.cyclePauseSeconds)),
            // Stated, not left to the agent to infer: what a hosted endpoint may be sent of Music's log.
            ("LOG_SCOPE", profile.reach == .internet ? "playback" : "all")
        ])
        try Self.writePrivately(Data(updated.utf8), to: environmentURL)
        return profile
    }

    public func agentSupport() -> AgentSupport {
        guard let program = installedAgent() else { return .unknown }
        return program.text.contains("LOG_SCOPE") ? .supported : .outdated(program.path)
    }

    /// The agent program the launcher runs, where StreamWatch's instructions put it.
    private func installedAgent() -> (path: String, text: String)? {
        var candidates = [directory.appendingPathComponent("agent.py").path]
        if let launcher = try? String(contentsOf: directory.appendingPathComponent("run-agent.sh"), encoding: .utf8) {
            candidates += launcher.split(whereSeparator: { $0.isWhitespace || $0 == "\"" || $0 == "'" })
                .map(String.init).filter { $0.hasPrefix("/") && $0.hasSuffix("/agent.py") }
        }
        // The launcher names the program that runs; a stale copy beside it does not decide.
        return candidates.reversed().lazy.compactMap { path in
            (try? String(contentsOfFile: path, encoding: .utf8)).map { (path: path, text: $0) }
        }.first
    }

    /// Replaces the values of the named settings, keeping every other line, comment and the order.
    /// A setting the file does not have yet is added at the end.
    static func updatingEnvironment(_ text: String, with values: [(key: String, value: String)]) -> String {
        var remaining = values
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { rawLine -> String in
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("#"), let equals = trimmed.firstIndex(of: "=") else { return line }
            let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
            guard let index = remaining.firstIndex(where: { $0.key == key }) else { return line }
            let value = remaining.remove(at: index).value
            return "\(key)=\(value)"
        }
        if lines.last == "" { lines.removeLast() }
        lines.append(contentsOf: remaining.map { "\($0.key)=\($0.value)" })
        return lines.joined(separator: "\n") + "\n"
    }

    /// Asks the endpoint which models it serves. The key is passed to `curl` in a private file, never as
    /// an argument, so it does not appear in the process list.
    public func check(_ profile: ModelProfile) -> Check {
        switch Self.listModels(baseURL: profile.baseURL, credential: credential(for: profile), runner: runner, anthropicCLI: anthropicCLI) {
        case let .models(models): return models.contains(profile.model) ? .ready : .modelNotListed(models)
        case .keyRefused: return .keyRefused
        case let .unreachable(detail): return .unreachable(detail)
        }
    }

    public func models(for profile: ModelProfile) -> Result<[String], Failure> {
        switch Self.listModels(baseURL: profile.baseURL, credential: credential(for: profile), runner: runner, anthropicCLI: anthropicCLI) {
        case let .models(models): return .success(models)
        case .keyRefused: return .failure(Failure(message: "The endpoint refused the API key."))
        case let .unreachable(detail): return .failure(Failure(message: detail))
        }
    }

    /// Lists what an endpoint offers while a profile is being written. A key typed into the form is
    /// used as given; a saved key is sent only to the endpoint it was saved for.
    public func models(
        atBaseURL baseURL: String, typedKey: String?, editing existing: ModelProfile?, anthropicLogin: Bool = false
    ) -> Result<[String], Failure> {
        let draft = ModelProfile(name: "draft", baseURL: baseURL, model: "draft", anthropicLogin: anthropicLogin)
        do { try draft.validate() } catch { return .failure(Failure(message: error.localizedDescription)) }
        if anthropicLogin {
            switch Self.listModels(baseURL: draft.baseURL, credential: .anthropicLogin, runner: runner, anthropicCLI: anthropicCLI) {
            case let .models(models): return .success(models)
            case .keyRefused: return .failure(Failure(message: "The endpoint refused the Anthropic login. Run 'ant auth login' again."))
            case let .unreachable(detail): return .failure(Failure(message: detail))
            }
        }
        var key = typedKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if key?.isEmpty != false {
            key = existing.flatMap { $0.baseURL == draft.baseURL ? (try? keys.key(for: $0.id)) ?? nil : nil }
        } else if let typed = key, (try? ModelProfile.validate(key: typed)) == nil {
            return .failure(Failure(message: "The API key contains characters RateCue cannot store safely."))
        }
        switch Self.listModels(baseURL: draft.baseURL, key: key, runner: runner) {
        case let .models(models): return .success(models)
        case .keyRefused:
            return .failure(Failure(message: key == nil ? "The endpoint needs an API key." : "The endpoint refused the API key."))
        case let .unreachable(detail): return .failure(Failure(message: detail))
        }
    }

    enum Listing: Equatable {
        case models([String])
        case keyRefused
        case unreachable(String)
    }

    static func listModels(baseURL: String, key: String?, runner: StreamWatchDeveloper.Runner) -> Listing {
        listModels(baseURL: baseURL, credential: key.map(Credential.key) ?? .none, runner: runner, anthropicCLI: nil)
    }

    static func listModels(
        baseURL: String, credential: Credential, runner: StreamWatchDeveloper.Runner, anthropicCLI: String?
    ) -> Listing {
        guard let url = URL(string: baseURL)?.appendingPathComponent("models") else {
            return .unreachable("The endpoint address is not valid.")
        }
        let anthropic = url.host?.lowercased() == ModelProfile.anthropicHost
        var headers: String?
        switch credential {
        case .none:
            break
        case let .key(key):
            if !key.isEmpty, !placeholderKeys.contains(key.lowercased()) {
                // Anthropic's own model list takes the key in its own header; the OpenAI-style routes take a bearer token.
                headers = anthropic
                    ? "x-api-key: \(key)\nanthropic-version: 2023-06-01\n"
                    : "Authorization: Bearer \(key)\n"
            }
        case .anthropicLogin:
            guard anthropic else { return .unreachable("The Anthropic login works only with \(ModelProfile.anthropicHost).") }
            switch anthropicLoginToken(runner: runner, cli: anthropicCLI) {
            case let .success(token):
                headers = "Authorization: Bearer \(token)\nanthropic-beta: oauth-2025-04-20\nanthropic-version: 2023-06-01\n"
            case let .failure(failure):
                return .unreachable(failure.message)
            }
        }
        var arguments = [
            "/usr/bin/curl", "--silent", "--show-error", "--max-time", "10",
            "--write-out", "\n%{http_code}"
        ]
        var headerFile: URL?
        if let headers {
            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent("ratecue-model-check-\(UUID().uuidString)")
            guard FileManager.default.createFile(
                atPath: file.path, contents: Data(headers.utf8), attributes: [.posixPermissions: 0o600]
            ) else { return .unreachable("Could not prepare the request.") }
            headerFile = file
            arguments += ["--header", "@\(file.path)"]
        }
        defer { if let headerFile { try? FileManager.default.removeItem(at: headerFile) } }
        let result = runner(arguments + [url.absoluteString])
        let lines = result.stdout.split(separator: "\n", omittingEmptySubsequences: false)
        let status = lines.last.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard result.status == 0, let status else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return .unreachable(detail.isEmpty ? "The endpoint did not answer." : String(detail.prefix(200)))
        }
        if status == 401 || status == 403 { return .keyRefused }
        let body = lines.dropLast().joined(separator: "\n")
        guard (200..<300).contains(status), let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = object["data"] as? [[String: Any]] else {
            return .unreachable("The endpoint answered with HTTP \(status) and no model list.")
        }
        return .models(rows.compactMap { $0["id"] as? String }.sorted())
    }
}
