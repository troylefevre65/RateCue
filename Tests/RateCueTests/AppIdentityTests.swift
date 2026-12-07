// SPDX-License-Identifier: GPL-3.0-only
import CoreFoundation
import Foundation
import Testing
@testable import RateCuePlatform

@Suite struct AppIdentityTests {
    private static func value(_ key: String, in domain: String) -> Any? {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesCopyValue(key as CFString, domain as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private static func set(_ key: String, _ value: Any, in domain: String) {
        CFPreferencesSetValue(key as CFString, value as CFPropertyList, domain as CFString,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesAppSynchronize(domain as CFString)
    }

    /// Two empty preference domains, removed when the test ends: an earlier build's and the current one.
    private func withDomains(_ body: (_ earlier: String, _ current: String) throws -> Void) throws {
        let earlier = "RateCue.tests.earlier.\(UUID().uuidString)"
        let current = "RateCue.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: current))
        defer {
            defaults.removePersistentDomain(forName: earlier)
            defaults.removePersistentDomain(forName: current)
        }
        try body(earlier, current)
    }

    @Test func thePackagedIdentifierIsTheOneTheCodeChecks() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repository.appendingPathComponent("Packaging/Info.plist"))
        let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(info["CFBundleIdentifier"] as? String == AppIdentity.bundleIdentifier)
        #expect(AppIdentity.bundleIdentifier == "org.ratecue.RateCue")
        #expect(AppIdentity.earlierBundleIdentifier == "org.damon.BitStreamManager")
        #expect(AppExchange.notification.rawValue == "org.ratecue.RateCue.appRequest")
    }

    @Test func preferencesSavedUnderTheEarlierIdentifierAreCopiedOnce() throws {
        try withDomains { earlier, current in
            try SettingsStore(domain: earlier).apply([.monitorMusic(true), .device("UID-earlier"), .midiSetupPredictiveLead(150)])
            // The app keeps this one itself, outside the settings the store names.
            Self.set("updateCheckedAt", 123.0, in: earlier)
            // Set under the current identifier before the copy, as by a command run first.
            try SettingsStore(domain: current).apply([.device("UID-current")])

            let store = SettingsStore(domain: current, adoptingFrom: earlier)
            #expect(store.adoptEarlierPreferences() == ["midiSetupPredictiveLeadMs", "observeMusic", "updateCheckedAt"])
            let adopted = try store.read()
            #expect(adopted.monitorMusic)
            #expect(adopted.midiSetupPredictiveLeadMilliseconds == 150)
            #expect(adopted.preferredOutputUID == "UID-current", "a preference already set is kept")
            #expect(Self.value("updateCheckedAt", in: current) as? Double == 123.0)
            #expect(Self.value(SettingsStore.adoptionMarker, in: current) as? String == earlier)

            // Once: what the earlier build saves afterwards stays its own.
            try SettingsStore(domain: earlier).apply([.autoSwitch(true)])
            #expect(store.adoptEarlierPreferences() == nil)
            #expect(try !store.read().autoSwitch)

            // The earlier domain is left as it was, for a build that still reads it.
            let left = try SettingsStore(domain: earlier).read()
            #expect(left.preferredOutputUID == "UID-earlier" && left.monitorMusic)
            #expect(Self.value(SettingsStore.adoptionMarker, in: earlier) == nil)
        }
    }

    @Test func theFirstReadOrWriteAdoptsWithoutBeingAsked() throws {
        try withDomains { earlier, current in
            try SettingsStore(domain: earlier).apply([.presentationMode(true)])
            #expect(try SettingsStore(domain: current, adoptingFrom: earlier).read().presentationMode)
        }
        try withDomains { earlier, current in
            try SettingsStore(domain: earlier).apply([.presentationMode(true)])
            let store = SettingsStore(domain: current, adoptingFrom: earlier)
            try store.apply([.autoSwitch(true)])
            let settings = try store.read()
            #expect(settings.presentationMode && settings.autoSwitch)
        }
    }

    @Test func withNothingSavedEarlierItIsStillDoneOnce() throws {
        try withDomains { earlier, current in
            let store = SettingsStore(domain: current, adoptingFrom: earlier)
            #expect(store.adoptEarlierPreferences() == [])
            #expect(Self.value(SettingsStore.adoptionMarker, in: current) as? String == earlier)
            // An earlier build run afterwards does not change the current settings.
            try SettingsStore(domain: earlier).apply([.monitorMusic(true)])
            #expect(store.adoptEarlierPreferences() == nil)
            #expect(try !store.read().monitorMusic)
        }
    }

    @Test func aStoreForAnotherDomainAdoptsNothing() throws {
        try withDomains { _, current in
            let store = SettingsStore(domain: current)
            #expect(store.adoptEarlierPreferences() == nil)
            _ = try store.read()
            #expect(Self.value(SettingsStore.adoptionMarker, in: current) == nil)
        }
    }

    @Test func theLogLineSaysHowManyAndFromWhere() {
        #expect(SettingsStore.adoptionLogLine(count: 14)
            == "Settings: 14 copied from the earlier identifier, org.damon.BitStreamManager.")
    }
}
