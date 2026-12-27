// SPDX-License-Identifier: GPL-3.0-only
import CoreFoundation
import Foundation
import os

public struct RateCueSettings: Encodable, Equatable, Sendable {
    public var preferredOutputUID: String?
    public var authorizedAudioPath: String?
    public var monitorMusic = false
    public var autoSwitch = false
    public var autoReadMusicPanel = false
    public var showSampleRate = true
    public var showBitDepth = true
    /// Shows RateCue's mark, the waveform and the target ring, in the menu bar.
    public var showMark = true
    public var developerMode = false
    public var midiSetupSwitcher = false
    /// Lets the MIDI Setup Switcher also set the output stream's bit depth.
    public var midiSetupMatchBitDepth = true
    /// Gives the device at least 24 bits for a track whose level Music changes (`DepthRoom`). Off, the
    /// device has each track's own depth, which is what RateCue is there to confirm.
    public var midiSetupDepthRoom = false
    /// How long before the predicted track boundary the switcher writes the next track's format. Nil is off.
    public var midiSetupPredictiveLeadMilliseconds: Int?
    /// Pauses Music while a write made ahead of the track change takes effect, and starts it again after.
    public var midiSetupPauseDuringSwitch = false
    /// Sets the device for the better stream Music set aside when it started a track in a lesser one,
    /// so that the device does not change format inside the track when Music steps up.
    public var midiSetupSwitchForStepUp = false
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

    /// True when a track whose level Music changes is given a device of at least 24 bits: the option is on,
    /// and so is Match Bit Depth, without which RateCue leaves the device's bit depth alone.
    public var givesDepthRoom: Bool { midiSetupMatchBitDepth && midiSetupDepthRoom }

    /// True when RateCue is set to change the device's format itself, which is when it warns of what
    /// can spoil a matched format. MIDI Setup Switcher counts whenever it is on. Auto Switch counts only
    /// where the build offers it, by listing a qualified output: with none listed the menu has no such
    /// option and the engine never writes, so a setting left on by an earlier build is not switching.
    public func switchesDevice(autoSwitchOffered: Bool) -> Bool {
        midiSetupSwitcher || (autoSwitch && autoSwitchOffered)
    }

    /// Whether a write that is under way, or that stands ahead of the next track, is no longer wanted: when
    /// RateCue is told to set the device no more, or its bit depth no more, or at another moment. A change
    /// that only says how many bits the device is given lets such a write finish, and the track is weighed
    /// by it afterwards.
    public func stopsSwitch(comparedTo previous: RateCueSettings) -> Bool {
        midiSetupSwitcher != previous.midiSetupSwitcher
            || (previous.midiSetupMatchBitDepth && !midiSetupMatchBitDepth)
            || midiSetupPredictiveLeadMilliseconds != previous.midiSetupPredictiveLeadMilliseconds
    }

    /// Whether the track that plays is weighed again, because the device can be given something else for it.
    public func weighsTrackAgain(comparedTo previous: RateCueSettings) -> Bool {
        stopsSwitch(comparedTo: previous)
            || midiSetupMatchBitDepth != previous.midiSetupMatchBitDepth
            || midiSetupDepthRoom != previous.midiSetupDepthRoom
    }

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
    case showMark(Bool)
    case developerMode(Bool)
    case midiSetupSwitcher(Bool)
    case midiSetupMatchBitDepth(Bool)
    case midiSetupDepthRoom(Bool)
    case midiSetupPredictiveLead(Int?)
    case midiSetupPauseDuringSwitch(Bool)
    case midiSetupSwitchForStepUp(Bool)
    case automaticUpdateCheck(Bool)
    case presentationMode(Bool)
    case keepAlertsOffOutput(Bool)
}

public struct SettingsStore: Sendable {
    private let domain: String
    /// The domain an earlier build kept its preferences in, when this store adopts them.
    private let earlierDomain: String?

    /// The app's own preferences. What a build before 0.5.0 saved under the earlier identifier is
    /// copied in once, before the first read or write.
    public init() {
        self.init(domain: AppIdentity.bundleIdentifier, adoptingFrom: AppIdentity.earlierBundleIdentifier)
    }

    public init(domain: String, adoptingFrom earlierDomain: String? = nil) {
        self.domain = domain
        self.earlierDomain = earlierDomain
    }

    /// The preference that says the earlier domain has been looked at, and which domain it was.
    static let adoptionMarker = "preferencesAdoptedFrom"
    private static let adoptedInThisProcess = OSAllocatedUnfairLock(initialState: Set<String>())

    /// Copies each preference the earlier domain has and this one lacks, once. A preference already
    /// set here is kept. The earlier domain is left as it was, so an earlier build still finds its own.
    /// Returns the keys copied, or nil when this store adopts nothing or it was done before.
    @discardableResult
    public func adoptEarlierPreferences() -> [String]? {
        guard let earlierDomain else { return nil }
        let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
        CFPreferencesAppSynchronize(domain as CFString)
        guard CFPreferencesCopyValue(Self.adoptionMarker as CFString, domain as CFString, user, host) == nil else {
            return nil
        }
        CFPreferencesAppSynchronize(earlierDomain as CFString)
        let earlier = CFPreferencesCopyKeyList(earlierDomain as CFString, user, host) as? [String] ?? []
        let present = Set(CFPreferencesCopyKeyList(domain as CFString, user, host) as? [String] ?? [])
        let wanted = earlier.filter { !present.contains($0) }
        var values = CFPreferencesCopyMultiple(wanted as CFArray, earlierDomain as CFString, user, host)
            as? [String: Any] ?? [:]
        values[Self.adoptionMarker] = earlierDomain
        CFPreferencesSetMultiple(values as CFDictionary, nil, domain as CFString, user, host)
        CFPreferencesAppSynchronize(domain as CFString)
        return wanted.sorted()
    }

    /// The line for the session log when preferences were copied.
    public static func adoptionLogLine(count: Int, from earlierDomain: String = AppIdentity.earlierBundleIdentifier) -> String {
        "Settings: \(count) copied from the earlier identifier, \(earlierDomain)."
    }

    /// Every read and write goes through this, so the command line and the MCP helper adopt the
    /// earlier preferences as the app does, whichever of them runs first.
    private func adoptOncePerProcess() {
        guard earlierDomain != nil, Self.adoptedInThisProcess.withLock({ $0.insert(domain).inserted }) else { return }
        adoptEarlierPreferences()
    }

    public struct SyncError: LocalizedError {
        public var errorDescription: String? { "Unable to synchronize RateCue preferences." }
    }

    public func read() throws -> RateCueSettings {
        adoptOncePerProcess()
        guard CFPreferencesAppSynchronize(domain as CFString) else { throw SyncError() }
        let keys = ["preferredUID", "approvedAudioPath", "approvedFolder", "observeMusic", "automatic",
                    "autoReadMusicPanel", "showRate", "showDepth", "showMark", "developerMode", "midiSetupSwitcher",
                    "midiSetupMatchBitDepth", "midiSetupDepthRoom", "midiSetupPredictiveLeadMs",
                    "midiSetupPauseDuringSwitch", "midiSetupSwitchForStepUp", "automaticUpdateCheck",
                    "presentationMode", "keepAlertsOffOutput"]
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
        settings.showMark = values["showMark"] as? Bool ?? true
        settings.developerMode = values["developerMode"] as? Bool ?? false
        settings.midiSetupSwitcher = values["midiSetupSwitcher"] as? Bool ?? false
        settings.midiSetupMatchBitDepth = values["midiSetupMatchBitDepth"] as? Bool ?? true
        settings.midiSetupDepthRoom = values["midiSetupDepthRoom"] as? Bool ?? false
        settings.midiSetupPredictiveLeadMilliseconds = (values["midiSetupPredictiveLeadMs"] as? Int)
            .flatMap { (0...1_000).contains($0) ? $0 : nil }
        settings.midiSetupPauseDuringSwitch = values["midiSetupPauseDuringSwitch"] as? Bool ?? false
        settings.midiSetupSwitchForStepUp = values["midiSetupSwitchForStepUp"] as? Bool ?? false
        settings.automaticUpdateCheck = values["automaticUpdateCheck"] as? Bool ?? false
        settings.presentationMode = values["presentationMode"] as? Bool ?? false
        settings.keepAlertsOffOutput = values["keepAlertsOffOutput"] as? Bool ?? true
        return settings
    }

    public func apply(_ edits: [SettingEdit]) throws {
        adoptOncePerProcess()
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
            case let .showMark(on): set("showMark", on)
            case let .developerMode(on): set("developerMode", on)
            case let .midiSetupSwitcher(on): set("midiSetupSwitcher", on)
            case let .midiSetupMatchBitDepth(on): set("midiSetupMatchBitDepth", on)
            case let .midiSetupDepthRoom(on): set("midiSetupDepthRoom", on)
            case let .midiSetupPredictiveLead(milliseconds):
                set("midiSetupPredictiveLeadMs", milliseconds.map { max(0, min(1_000, $0)) })
            case let .midiSetupPauseDuringSwitch(on): set("midiSetupPauseDuringSwitch", on)
            case let .midiSetupSwitchForStepUp(on): set("midiSetupSwitchForStepUp", on)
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
