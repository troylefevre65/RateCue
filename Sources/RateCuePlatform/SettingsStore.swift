// SPDX-License-Identifier: GPL-3.0-only
import CoreFoundation
import Foundation

public struct RateCueSettings: Encodable, Equatable, Sendable {
    public var preferredOutputUID: String?
    public var authorizedAudioPath: String?
    public var monitorMusic = false
    public var autoSwitch = false
    public var autoReadMusicPanel = false
    public var showSampleRate = true
    public var showBitDepth = true
    public var cameraVerification = false
    public var relayVerification = false
    public var developerMode = false
    public var midiSetupSwitcher = false
    /// Lets the MIDI Setup Switcher also set the output stream's bit depth.
    public var midiSetupMatchBitDepth = true
    /// How long before the predicted track boundary the switcher writes the next track's format. Nil is off.
    public var midiSetupPredictiveLeadMilliseconds: Int?
    /// Pauses Music while a write made ahead of the track change takes effect, and starts it again after.
    public var midiSetupPauseDuringSwitch = false
    /// Asks GitHub once a day whether a newer release is published. Off, RateCue asks only when told to.
    public var automaticUpdateCheck = false
    /// Keeps the display awake, and the screen saver away, while Music is playing.
    public var presentationMode = false
    /// Sends alerts and sound effects to the Mac's built-in output when macOS plays them through the
    /// device chosen under Select Output Device.
    public var keepAlertsOffOutput = true

    public static let predictiveLeadChoices = [0, 150, 300, 500]

    public var authorizedAudio: URL? { authorizedAudioPath.map { URL(fileURLWithPath: $0) } }

    public init() {}

    public func invalidatesAutomaticPanelRead(comparedTo previous: RateCueSettings) -> Bool {
        monitorMusic != previous.monitorMusic || autoReadMusicPanel != previous.autoReadMusicPanel
    }
}

public enum SettingEdit: Sendable {
    case device(String?)
    case localAudio(URL?)
    case monitorMusic(Bool)
    case autoSwitch(Bool)
    case autoReadMusicPanel(Bool)
    case showSampleRate(Bool)
    case showBitDepth(Bool)
    case cameraVerification(Bool)
    case relayVerification(Bool)
    case developerMode(Bool)
    case midiSetupSwitcher(Bool)
    case midiSetupMatchBitDepth(Bool)
    case midiSetupPredictiveLead(Int?)
    case midiSetupPauseDuringSwitch(Bool)
    case automaticUpdateCheck(Bool)
    case presentationMode(Bool)
    case keepAlertsOffOutput(Bool)
}

public struct SettingsStore: Sendable {
    private let domain: String

    public init(domain: String = "org.damon.BitStreamManager") {
        self.domain = domain
    }

    public struct SyncError: LocalizedError {
        public var errorDescription: String? { "Unable to synchronize RateCue preferences." }
    }

    public func read() throws -> RateCueSettings {
        guard CFPreferencesAppSynchronize(domain as CFString) else { throw SyncError() }
        let keys = ["preferredUID", "approvedAudioPath", "approvedFolder", "observeMusic", "automatic",
                    "autoReadMusicPanel", "showRate", "showDepth", "cameraVerification", "relayVerification",
                    "developerMode", "midiSetupSwitcher", "midiSetupMatchBitDepth", "midiSetupPredictiveLeadMs",
                    "midiSetupPauseDuringSwitch", "automaticUpdateCheck", "presentationMode",
                    "keepAlertsOffOutput"]
        let values = CFPreferencesCopyMultiple(keys as CFArray, domain as CFString,
                                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any] ?? [:]
        var settings = RateCueSettings()
        settings.preferredOutputUID = values["preferredUID"] as? String
        settings.authorizedAudioPath = values["approvedAudioPath"] as? String
        if settings.authorizedAudioPath == nil, values["approvedFolder"] != nil {
            let defaults = domain == Bundle.main.bundleIdentifier ? UserDefaults.standard : UserDefaults(suiteName: domain)
            settings.authorizedAudioPath = defaults?.url(forKey: "approvedFolder")?.path
        }
        settings.monitorMusic = values["observeMusic"] as? Bool ?? false
        settings.autoSwitch = values["automatic"] as? Bool ?? false
        settings.autoReadMusicPanel = values["autoReadMusicPanel"] as? Bool ?? false
        settings.showSampleRate = values["showRate"] as? Bool ?? true
        settings.showBitDepth = values["showDepth"] as? Bool ?? true
        settings.cameraVerification = values["cameraVerification"] as? Bool ?? false
        settings.relayVerification = values["relayVerification"] as? Bool ?? false
        settings.developerMode = values["developerMode"] as? Bool ?? false
        settings.midiSetupSwitcher = values["midiSetupSwitcher"] as? Bool ?? false
        settings.midiSetupMatchBitDepth = values["midiSetupMatchBitDepth"] as? Bool ?? true
        settings.midiSetupPredictiveLeadMilliseconds = (values["midiSetupPredictiveLeadMs"] as? Int)
            .flatMap { (0...1_000).contains($0) ? $0 : nil }
        settings.midiSetupPauseDuringSwitch = values["midiSetupPauseDuringSwitch"] as? Bool ?? false
        settings.automaticUpdateCheck = values["automaticUpdateCheck"] as? Bool ?? false
        settings.presentationMode = values["presentationMode"] as? Bool ?? false
        settings.keepAlertsOffOutput = values["keepAlertsOffOutput"] as? Bool ?? true
        return settings
    }

    public func apply(_ edits: [SettingEdit]) throws {
        var changes: [String: Any] = [:]
        var removals: Set<String> = []
        func set(_ key: String, _ value: Any?) {
            if let value {
                changes[key] = value
                removals.remove(key)
            } else {
                changes.removeValue(forKey: key)
                removals.insert(key)
            }
        }
        for edit in edits {
            switch edit {
            case let .device(uid): set("preferredUID", uid)
            case let .localAudio(url):
                set("approvedAudioPath", url?.resolvingSymlinksInPath().standardizedFileURL.path)
                set("approvedFolder", nil)
            case let .monitorMusic(on): set("observeMusic", on)
            case let .autoSwitch(on): set("automatic", on)
            case let .autoReadMusicPanel(on): set("autoReadMusicPanel", on)
            case let .showSampleRate(on): set("showRate", on)
            case let .showBitDepth(on): set("showDepth", on)
            case let .cameraVerification(on): set("cameraVerification", on)
            case let .relayVerification(on): set("relayVerification", on)
            case let .developerMode(on): set("developerMode", on)
            case let .midiSetupSwitcher(on): set("midiSetupSwitcher", on)
            case let .midiSetupMatchBitDepth(on): set("midiSetupMatchBitDepth", on)
            case let .midiSetupPredictiveLead(milliseconds):
                set("midiSetupPredictiveLeadMs", milliseconds.map { max(0, min(1_000, $0)) })
            case let .midiSetupPauseDuringSwitch(on): set("midiSetupPauseDuringSwitch", on)
            case let .automaticUpdateCheck(on): set("automaticUpdateCheck", on)
            case let .presentationMode(on): set("presentationMode", on)
            case let .keepAlertsOffOutput(on): set("keepAlertsOffOutput", on)
            }
        }
        guard CFPreferencesAppSynchronize(domain as CFString) else { throw SyncError() }
        CFPreferencesSetMultiple(changes as CFDictionary, Array(removals) as CFArray, domain as CFString,
                                 kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesAppSynchronize(domain as CFString) else { throw SyncError() }
    }
}
