// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import Testing

/// Presentation Mode and the warning about other rate switchers.
struct SessionOptionsTests {
    // MARK: - Presentation Mode

    @Test func presentationModeKeepsTheDisplayAwakeOnlyWhileMusicPlaysOrJustStopped() {
        func keeps(enabled: Bool = true, playing: Bool, last: TimeInterval?, now: TimeInterval = 1_000) -> Bool {
            PresentationMode.keepsDisplayAwake(enabled: enabled, playing: playing, lastPlayingAt: last, now: now)
        }
        // Off, it never holds the display, whatever Music does.
        #expect(!keeps(enabled: false, playing: true, last: 1_000))
        // On and playing.
        #expect(keeps(playing: true, last: nil))
        // A track change, a short pause or a reading of Music that failed: still held within the grace period.
        #expect(keeps(playing: false, last: 999))
        #expect(keeps(playing: false, last: 1_000 - PresentationMode.gracePeriod + 1))
        // Stopped or paused for longer: the display follows the system's settings again.
        #expect(!keeps(playing: false, last: 1_000 - PresentationMode.gracePeriod))
        #expect(!keeps(playing: false, last: 0))
        // Music has not been seen playing since launch.
        #expect(!keeps(playing: false, last: nil))
        // A time ahead of now says nothing.
        #expect(!keeps(playing: false, last: 2_000))
        // The grace covers the pause RateCue itself makes around an early write, and then some.
        #expect(PresentationMode.gracePeriod >= 30)
    }

    @Test func presentationModeIsOffUntilTurnedOnAndPersists() throws {
        let domain = "RateCue.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = SettingsStore(domain: domain)
        #expect(try !store.read().presentationMode)
        try store.apply(try RateCueCLI.configurationEdits(["--presentation-mode", "on"], devices: { [] }))
        #expect(try store.read().presentationMode)
        try store.apply([.presentationMode(false)])
        #expect(try !store.read().presentationMode)
        #expect(throws: (any Error).self) {
            try RateCueCLI.configurationEdits(["--presentation-mode", "yes"], devices: { [] })
        }
    }

    /// What `pmset` lists for this process, or nil where it cannot be asked.
    private static func assertions() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let text = String(data: data, encoding: .utf8),
              text.contains("Assertion status system-wide") else { return nil }
        return text
    }

    @Test func displayWakeTakesOneDisplaySleepAssertionAndGivesItBack() {
        let reason = "RateCue test \(UUID().uuidString)"
        let wake = DisplayWake(reason: reason)
        #expect(!wake.isHeld)
        #expect(!wake.hold(false))
        #expect(wake.hold(true))
        #expect(wake.isHeld)
        // Asking again takes no second assertion.
        #expect(!wake.hold(true))
        if let listing = Self.assertions() {
            let lines = listing.split(separator: "\n").filter { $0.contains(reason) }
            #expect(lines.count == 1, "expected one assertion, found \(lines.count)")
            #expect(lines.allSatisfy { $0.contains("DisplaySleep") }, "not a display-sleep assertion: \(lines)")
        }
        #expect(wake.hold(false))
        #expect(!wake.isHeld)
        #expect(!wake.hold(false))
        if let listing = Self.assertions() {
            #expect(!listing.contains(reason))
        }
    }

    @Test func presentationModeLogLinesSayWhichWayItWent() {
        #expect(PresentationMode.logLine(keepingAwake: true) == "Presentation Mode: keeping the display awake while Music plays.")
        #expect(PresentationMode.logLine(keepingAwake: false) == "Presentation Mode: no longer keeping the display awake.")
    }

    // MARK: - Other rate switchers

    private static func app(_ bundle: String?, _ executable: String?) -> RunningAppIdentity {
        RunningAppIdentity(bundleIdentifier: bundle, executableName: executable)
    }

    @Test func losslessSwitcherIsRecognisedByItsIdentifierOrItsExecutable() {
        let others = [
            Self.app("com.apple.Music", "Music"), Self.app(AppIdentity.bundleIdentifier, "RateCue"),
            Self.app("com.apple.finder", "Finder"), Self.app(nil, nil)
        ]
        #expect(OtherRateSwitchers.running(among: others).isEmpty)
        #expect(OtherRateSwitchers.running(among: []).isEmpty)
        // LosslessSwitcher 3.0 as installed, read from its Info.plist on 2026-12-04.
        #expect(OtherRateSwitchers.running(among: others + [Self.app("com.vincent-neo.LosslessSwitcher", "LosslessSwitcher")])
            == ["LosslessSwitcher"])
        // The identifier alone, in any letter case, and the executable alone, as in a copy built under another identifier.
        #expect(OtherRateSwitchers.running(among: [Self.app("COM.VINCENT-NEO.LOSSLESSSWITCHER", nil)]) == ["LosslessSwitcher"])
        #expect(OtherRateSwitchers.running(among: [Self.app("org.example.fork", "LosslessSwitcher")]) == ["LosslessSwitcher"])
        #expect(OtherRateSwitchers.running(among: [Self.app(nil, "LosslessSwitcher")]) == ["LosslessSwitcher"])
        // Two copies running are reported once.
        #expect(OtherRateSwitchers.running(among: [
            Self.app("com.vincent-neo.LosslessSwitcher", "LosslessSwitcher"), Self.app("com.vincent-neo.LosslessSwitcher", "LosslessSwitcher")
        ]) == ["LosslessSwitcher"])
        // A name that only resembles it is not it.
        #expect(OtherRateSwitchers.running(among: [Self.app("org.example.LosslessSwitcherHelper", "LosslessSwitcherHelper")]).isEmpty)
        #expect(OtherRateSwitchers.running(among: [Self.app("org.example.player", "Lossless")]).isEmpty)
    }

    @Test func warningSaysWhatToDoAndThatRateCueQuitsNothing() throws {
        #expect(OtherRateSwitchers.menuTitle(for: [], rateCueSwitches: true) == nil)
        #expect(OtherRateSwitchers.warning(for: [], rateCueSwitches: true) == nil)
        #expect(OtherRateSwitchers.enablingNote(for: []) == "")
        #expect(OtherRateSwitchers.menuTitle(for: ["LosslessSwitcher"], rateCueSwitches: true) == "⚠ LosslessSwitcher Is Running…")

        let both = try #require(OtherRateSwitchers.warning(for: ["LosslessSwitcher"], rateCueSwitches: true))
        #expect(both.title == "LosslessSwitcher is running")
        #expect(both.detail.hasPrefix("LosslessSwitcher also changes the sample rate of your output device, and so does RateCue"))
        #expect(both.detail.contains("each can undo the other's change"))
        #expect(both.detail.contains("Quit LosslessSwitcher, or turn off MIDI Setup Switcher here"))
        #expect(both.detail.hasSuffix("RateCue does not quit other apps."))

        // Turning switching on is when the conflict begins, and the prompt for it says so.
        #expect(OtherRateSwitchers.enablingNote(for: ["LosslessSwitcher"])
            == "\n\nLosslessSwitcher is running and also changes this device's sample rate. With both switching, each can undo the other's change. Quit LosslessSwitcher first.")

        // More than one, should another switcher be added to the list.
        #expect(OtherRateSwitchers.menuTitle(for: ["LosslessSwitcher", "Another"], rateCueSwitches: true)
            == "⚠ LosslessSwitcher and Another Are Running…")
        let two = try #require(OtherRateSwitchers.warning(for: ["LosslessSwitcher", "Another"], rateCueSwitches: true))
        #expect(two.title == "LosslessSwitcher and Another are running")
        #expect(two.detail.hasPrefix("LosslessSwitcher and Another also change the sample rate"))
        #expect(two.detail.contains("Quit LosslessSwitcher and Another, or turn off MIDI Setup Switcher here"))
    }

    /// A setting RateCue cannot act on is not switching. Auto Switch left on by an earlier build, in a
    /// build that lists no qualified output and so has no such option in its menu, brings no warning on.
    @Test func autoSwitchCountsAsSwitchingOnlyWhereTheBuildOffersIt() {
        var settings = RateCueSettings()
        #expect(!settings.switchesDevice(autoSwitchOffered: false))
        #expect(!settings.switchesDevice(autoSwitchOffered: true))
        settings.autoSwitch = true
        #expect(!settings.switchesDevice(autoSwitchOffered: false))
        #expect(settings.switchesDevice(autoSwitchOffered: true))
        settings.midiSetupSwitcher = true
        #expect(settings.switchesDevice(autoSwitchOffered: false))
        settings.autoSwitch = false
        #expect(settings.switchesDevice(autoSwitchOffered: true))
        settings.midiSetupSwitcher = false
        #expect(!settings.switchesDevice(autoSwitchOffered: true))
    }

    /// While RateCue only shows the format, another switcher cannot undo anything RateCue does: no mark,
    /// no line in the menu and nothing for the line to explain. The name is still found and still logged.
    @Test func aSwitcherIsWarnedOfOnlyWhileRateCueSwitchesToo() {
        let running = ["LosslessSwitcher"]
        #expect(OtherRateSwitchers.warns(of: running, rateCueSwitches: true))
        #expect(!OtherRateSwitchers.warns(of: running, rateCueSwitches: false))
        #expect(!OtherRateSwitchers.warns(of: [], rateCueSwitches: true))
        #expect(!OtherRateSwitchers.warns(of: [], rateCueSwitches: false))
        #expect(OtherRateSwitchers.menuTitle(for: running, rateCueSwitches: false) == nil)
        #expect(OtherRateSwitchers.warning(for: running, rateCueSwitches: false) == nil)
        #expect(OtherRateSwitchers.menuTitle(for: ["LosslessSwitcher", "Another"], rateCueSwitches: false) == nil)
        #expect(OtherRateSwitchers.logLines(from: [], to: running).count == 1)
    }

    @Test func sessionLogRecordsASwitcherStartingAndQuitting() {
        #expect(OtherRateSwitchers.logLines(from: [], to: ["LosslessSwitcher"])
            == ["LosslessSwitcher is running. It also changes the output device's sample rate."])
        #expect(OtherRateSwitchers.logLines(from: ["LosslessSwitcher"], to: []) == ["LosslessSwitcher is no longer running."])
        #expect(OtherRateSwitchers.logLines(from: ["LosslessSwitcher"], to: ["LosslessSwitcher"]).isEmpty)
        #expect(OtherRateSwitchers.logLines(from: [], to: []).isEmpty)
    }

    // MARK: - menu-status

    @Test func menuStatusCarriesBothAndReadsSnapshotsWrittenBeforeThem() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func snapshot(awake: Bool?, switchers: [String]?) -> MenuDiagnosticsSnapshot {
            MenuDiagnosticsSnapshot(
                snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
                menuTitle: "44.1 kHz / 16-bit", certainty: "Decoder confirmed", correlationScore: 0,
                correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
                correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
                displayKeptAwake: awake, otherRateSwitchers: switchers
            )
        }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(awake: true, switchers: ["LosslessSwitcher"]))
        let read = try store.read()
        #expect(read.displayKeptAwake == true)
        #expect(read.otherRateSwitchers == ["LosslessSwitcher"])
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains("\"displayKeptAwake\" : true"))

        // A snapshot from a build without the fields still reads, with both absent.
        try store.write(snapshot(awake: nil, switchers: nil))
        let older = try store.read()
        #expect(older.displayKeptAwake == nil)
        #expect(older.otherRateSwitchers == nil)
        let olderJSON = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(!olderJSON.contains("displayKeptAwake"))
        #expect(!olderJSON.contains("otherRateSwitchers"))
    }
}
