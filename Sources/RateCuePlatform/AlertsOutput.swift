// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation

/// Keep Alerts Off the Output Device. macOS plays alerts and sound effects through one device, the one
/// Audio MIDI Setup marks with "Play Alerts and Sound Effects Through This Device". It has no "off" for
/// that, only a choice of device, so keeping them off the device chosen under Select Output Device
/// means sending them to the Mac's own built-in output. Which device Music plays to is a different
/// setting, and nothing here reads or changes it.
public enum AlertsOutput {
    public enum Decision: Equatable, Sendable {
        /// Alerts play through the chosen device: send them to this one, the Mac's built-in output.
        case move(to: OutputDevice)
        case leave(Reason)
    }

    public enum Reason: String, Sendable, CaseIterable {
        case optionOff
        /// No device is chosen, or the chosen device is not connected.
        case noChosenDevice
        case chosenIsBuiltIn
        /// macOS did not say which device plays alerts.
        case alertsDeviceUnknown
        /// Alerts already play through a device other than the chosen one.
        case alertsElsewhere
        /// Alerts play through the chosen device, and this Mac has no built-in output to send them to.
        case noBuiltInOutput
    }

    /// What a move came to.
    public enum Attempt: Equatable, Sendable {
        case moved
        case refused(OSStatus)
        /// Core Audio accepted the write, and alerts still play through the same device.
        case notApplied
    }

    /// The UID Apple silicon Macs give their own speakers.
    static let speakersUID = "BuiltInSpeakerDevice"

    /// The Mac's own output: its speakers when it has them, and otherwise its first built-in output.
    public static func builtInOutput(in outputs: [OutputDevice]) -> OutputDevice? {
        let builtIn = outputs.filter(\.isBuiltIn)
        return builtIn.first { $0.uid == speakersUID } ?? builtIn.first
    }

    /// `alerts` is the device macOS plays alerts and sound effects through, and `chosen` the connected
    /// device chosen under Select Output Device.
    public static func decide(
        enabled: Bool, chosen: OutputDevice?, alerts: AudioObjectID?, outputs: [OutputDevice]
    ) -> Decision {
        guard enabled else { return .leave(.optionOff) }
        guard let chosen else { return .leave(.noChosenDevice) }
        guard !chosen.isBuiltIn else { return .leave(.chosenIsBuiltIn) }
        guard let alerts else { return .leave(.alertsDeviceUnknown) }
        guard alerts == chosen.objectID else { return .leave(.alertsElsewhere) }
        guard let builtIn = builtInOutput(in: outputs) else { return .leave(.noBuiltInOutput) }
        return .move(to: builtIn)
    }

    /// Sends alerts and sound effects to `device` and reads back that macOS did. It waits up to half a
    /// second for the readback, so it is called off the main actor.
    public static func move(to device: OutputDevice) -> Attempt {
        let status = AudioHardware.setAlertsOutput(device)
        guard status == noErr else { return .refused(status) }
        for _ in 0..<10 {
            if AudioHardware.alertsOutput() == device.objectID { return .moved }
            usleep(50_000)
        }
        return .notApplied
    }

    static let name = "Keep Alerts Off the Output Device"
    private static let retry = "RateCue will try again when the output device or this option changes."

    /// The session log line for a move that was tried.
    public static func logLine(_ attempt: Attempt, from chosen: String, to builtIn: String) -> String {
        switch attempt {
        case .moved:
            "\(name): alerts and sound effects now play through \(builtIn), no longer through \(chosen)."
        case let .refused(status):
            "\(name): macOS refused to move alerts and sound effects from \(chosen) to \(builtIn) "
                + "(Core Audio error \(status)). \(retry)"
        case .notApplied:
            "\(name): macOS accepted the change, and alerts and sound effects still play through \(chosen). \(retry)"
        }
    }

    /// The session log line for a Mac that has nowhere else to send alerts.
    public static func noBuiltInLogLine(chosen: String) -> String {
        "\(name): alerts and sound effects play through \(chosen), and this Mac has no built-in output "
            + "to send them to. Nothing was changed."
    }

    /// What the option is doing now, for Copy Diagnostics and the menu item's tooltip. `alerts` and
    /// `chosen` are device names.
    public static func statusText(enabled: Bool, decision: Decision, alerts: String?, chosen: String?) -> String {
        let through = alerts.map { "alerts and sound effects play through \($0)" }
        guard enabled else { return "off" + (through.map { "; \($0)" } ?? "") }
        let detail: String? = switch decision {
        case let .move(target):
            "moving alerts and sound effects from \(chosen ?? "the output device") to \(target.name)"
        case .leave(.optionOff): through
        case .leave(.noChosenDevice): "no output device is chosen, or the chosen one is not connected"
        case .leave(.chosenIsBuiltIn): "the chosen device is this Mac's built-in output, so nothing is changed"
        case .leave(.alertsDeviceUnknown): "macOS did not say which device plays alerts and sound effects"
        case .leave(.alertsElsewhere): through
        case .leave(.noBuiltInOutput):
            "alerts and sound effects play through \(chosen ?? "the output device"), and this Mac has no "
                + "built-in output to send them to"
        }
        return "on" + (detail.map { "; \($0)" } ?? "")
    }
}
