// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
@testable import RateCuePlatform
import Foundation
import Testing

/// Keep Alerts Off the Output Device: when it sends alerts and sound effects to the Mac's built-in
/// output, and when it leaves them where they are.
struct AlertsOutputTests {
    private func device(_ id: AudioObjectID, _ name: String, uid: String? = nil, transport: UInt32) -> OutputDevice {
        OutputDevice(
            objectID: id, uid: uid ?? "uid-\(id)", name: name, transport: transport, nominalRate: 44_100,
            availableRates: [44_100...44_100], isRateSettable: false
        )
    }

    private var dac: OutputDevice { device(70, "Eitr 2", transport: kAudioDeviceTransportTypeUSB) }
    private var speakers: OutputDevice {
        device(80, "Mac mini Speakers", uid: "BuiltInSpeakerDevice", transport: kAudioDeviceTransportTypeBuiltIn)
    }

    @Test func alertsOnTheChosenDeviceAreSentToTheBuiltInOutput() {
        let outputs = [dac, speakers]
        #expect(AlertsOutput.decide(enabled: true, chosen: dac, alerts: 70, outputs: outputs) == .move(to: speakers))
        // Any chosen device that is not the Mac's own: wireless and display outputs as well as wired ones.
        for transport in [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeAirPlay,
                          kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeThunderbolt,
                          kAudioDeviceTransportTypeVirtual] {
            let other = device(71, "Other", transport: transport)
            #expect(
                AlertsOutput.decide(enabled: true, chosen: other, alerts: 71, outputs: [other, speakers])
                    == .move(to: speakers)
            )
        }
    }

    @Test func alertsAreLeftAloneWhenThereIsNothingToKeepThemOff() {
        let outputs = [dac, speakers]
        func reason(
            enabled: Bool = true, chosen: OutputDevice?, alerts: AudioObjectID?, outputs: [OutputDevice]
        ) -> AlertsOutput.Decision {
            AlertsOutput.decide(enabled: enabled, chosen: chosen, alerts: alerts, outputs: outputs)
        }
        // The option is off, whatever else is true.
        #expect(reason(enabled: false, chosen: dac, alerts: 70, outputs: outputs) == .leave(.optionOff))
        // No device is chosen, or the chosen one is unplugged.
        #expect(reason(chosen: nil, alerts: 70, outputs: outputs) == .leave(.noChosenDevice))
        // The chosen device is the Mac's own output: alerts may play through it.
        #expect(reason(chosen: speakers, alerts: 80, outputs: outputs) == .leave(.chosenIsBuiltIn))
        // Alerts already play somewhere else, the built-in output or a third device.
        #expect(reason(chosen: dac, alerts: 80, outputs: outputs) == .leave(.alertsElsewhere))
        #expect(reason(chosen: dac, alerts: 99, outputs: outputs) == .leave(.alertsElsewhere))
        // macOS did not say which device plays alerts: nothing is assumed.
        #expect(reason(chosen: dac, alerts: nil, outputs: outputs) == .leave(.alertsDeviceUnknown))
        // A Mac with no built-in output has nowhere else to send them.
        let display = device(90, "Display", transport: kAudioDeviceTransportTypeDisplayPort)
        #expect(reason(chosen: dac, alerts: 70, outputs: [dac, display]) == .leave(.noBuiltInOutput))
        #expect(reason(chosen: dac, alerts: 70, outputs: []) == .leave(.noBuiltInOutput))
    }

    @Test func theSpeakersArePreferredAmongBuiltInOutputs() {
        let headphones = device(
            81, "External Headphones", uid: "BuiltInHeadphoneOutputDevice", transport: kAudioDeviceTransportTypeBuiltIn
        )
        #expect(AlertsOutput.builtInOutput(in: [dac, headphones, speakers]) == speakers)
        // A Mac whose built-in output has another identifier: the first one listed.
        let older = device(82, "Built-in Output", uid: "AppleHDAEngineOutput:1B,0,1,2:0", transport: kAudioDeviceTransportTypeBuiltIn)
        #expect(AlertsOutput.builtInOutput(in: [dac, older, headphones]) == older)
        #expect(AlertsOutput.builtInOutput(in: [dac]) == nil)
        #expect(speakers.isBuiltIn && !dac.isBuiltIn)
    }

    @Test func theOptionIsOnUntilTurnedOffAndPersists() throws {
        let domain = "RateCue.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = SettingsStore(domain: domain)
        #expect(RateCueSettings().keepAlertsOffOutput)
        #expect(try store.read().keepAlertsOffOutput)
        try store.apply(try RateCueCLI.configurationEdits(["--keep-alerts-off-output", "off"], devices: { [] }))
        #expect(try !store.read().keepAlertsOffOutput)
        try store.apply(try RateCueCLI.configurationEdits(["--keep-alerts-off-output", "on"], devices: { [] }))
        #expect(try store.read().keepAlertsOffOutput)
        try store.apply([.keepAlertsOffOutput(false)])
        #expect(try !store.read().keepAlertsOffOutput)
        #expect(throws: (any Error).self) {
            try RateCueCLI.configurationEdits(["--keep-alerts-off-output", "yes"], devices: { [] })
        }
    }

    @Test func aDeviceThatIsNoLongerTheOneReadIsNotWrittenTo() {
        // No device has this identifier, so its UID cannot be read back and nothing is written.
        let gone = device(0xFFFF_FFF0, "Gone", transport: kAudioDeviceTransportTypeBuiltIn)
        #expect(AudioHardware.setAlertsOutput(gone) == kAudioHardwareBadDeviceError)
        #expect(AlertsOutput.move(to: gone) == .refused(kAudioHardwareBadDeviceError))
    }

    @Test func theLogAndDiagnosticsSayWhatWasDone() {
        #expect(AlertsOutput.logLine(.moved, from: "Eitr 2", to: "Mac mini Speakers")
            == "Keep Alerts Off the Output Device: alerts and sound effects now play through Mac mini Speakers, no longer through Eitr 2.")
        let refused = AlertsOutput.logLine(.refused(-50), from: "Eitr 2", to: "Mac mini Speakers")
        #expect(refused.contains("macOS refused") && refused.contains("Core Audio error -50"))
        #expect(refused.hasSuffix("RateCue will try again when the output device or this option changes."))
        let notApplied = AlertsOutput.logLine(.notApplied, from: "Eitr 2", to: "Mac mini Speakers")
        #expect(notApplied.contains("still play through Eitr 2"))
        #expect(AlertsOutput.noBuiltInLogLine(chosen: "Eitr 2")
            == "Keep Alerts Off the Output Device: alerts and sound effects play through Eitr 2, and this Mac has no built-in output to send them to. Nothing was changed.")

        func status(_ enabled: Bool, _ decision: AlertsOutput.Decision, alerts: String?, chosen: String? = "Eitr 2") -> String {
            AlertsOutput.statusText(enabled: enabled, decision: decision, alerts: alerts, chosen: chosen)
        }
        #expect(status(true, .leave(.alertsElsewhere), alerts: "Mac mini Speakers")
            == "on; alerts and sound effects play through Mac mini Speakers")
        #expect(status(false, .leave(.optionOff), alerts: "Eitr 2") == "off; alerts and sound effects play through Eitr 2")
        #expect(status(false, .leave(.optionOff), alerts: nil) == "off")
        #expect(status(true, .move(to: speakers), alerts: "Eitr 2")
            == "on; moving alerts and sound effects from Eitr 2 to Mac mini Speakers")
        #expect(status(true, .leave(.noBuiltInOutput), alerts: "Eitr 2").contains("no built-in output"))
        #expect(status(true, .leave(.chosenIsBuiltIn), alerts: "Mac mini Speakers", chosen: "Mac mini Speakers")
            .contains("built-in output, so nothing is changed"))
        // Every reason has words, and none repeats the option's state alone when there is more to say.
        for reason in AlertsOutput.Reason.allCases where reason != .optionOff && reason != .alertsElsewhere {
            #expect(status(true, .leave(reason), alerts: nil).count > "on; ".count)
        }
    }

    @Test func menuStatusSaysWhetherAlertsPlayThroughTheChosenDevice() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func snapshot(_ alerts: Bool?) -> MenuDiagnosticsSnapshot {
            MenuDiagnosticsSnapshot(
                snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
                menuTitle: "44.1 kHz / 16-bit", certainty: "Decoder confirmed", correlationScore: 0,
                correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
                correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
                alertsOnOutputDevice: alerts
            )
        }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(false))
        #expect(try store.read().alertsOnOutputDevice == false)
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains("\"alertsOnOutputDevice\" : false"))
        try store.write(snapshot(true))
        #expect(try store.read().alertsOnOutputDevice == true)
        // A snapshot from a build without the field, or one with no chosen device, still reads.
        try store.write(snapshot(nil))
        #expect(try store.read().alertsOnOutputDevice == nil)
        let older = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(!older.contains("alertsOnOutputDevice"))
    }
}
