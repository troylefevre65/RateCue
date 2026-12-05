// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// What identifies a running app: its bundle identifier and the name of its executable.
public struct RunningAppIdentity: Equatable, Sendable {
    public let bundleIdentifier: String?
    public let executableName: String?

    public init(bundleIdentifier: String?, executableName: String?) {
        self.bundleIdentifier = bundleIdentifier
        self.executableName = executableName
    }
}

/// Other apps that change the output device's sample rate to follow Music. RateCue reports that one is
/// running. It never quits, pauses or changes one.
public enum OtherRateSwitchers {
    struct Known {
        let name: String
        let bundleIdentifiers: Set<String>
        /// A copy built from source under another identifier keeps the executable's name.
        let executableNames: Set<String>
    }

    /// LosslessSwitcher 3.0, as installed: `com.vincent-neo.LosslessSwitcher`, executable `LosslessSwitcher`.
    static let known = [
        Known(
            name: "LosslessSwitcher",
            bundleIdentifiers: ["com.vincent-neo.losslessswitcher"],
            executableNames: ["losslessswitcher"]
        )
    ]

    /// Every name `running(among:)` can return, for readers that accept only names they know.
    public static var knownNames: [String] { known.map(\.name) }

    /// The names of the known switchers among the running apps, each once, in the order of `known`.
    public static func running(among apps: [RunningAppIdentity]) -> [String] {
        known.filter { switcher in
            apps.contains { app in
                app.bundleIdentifier.map { switcher.bundleIdentifiers.contains($0.lowercased()) } == true
                    || app.executableName.map { switcher.executableNames.contains($0.lowercased()) } == true
            }
        }.map(\.name)
    }

    private static func list(_ names: [String]) -> String {
        names.count <= 1 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    /// The line in the menu. Nil when none is running.
    public static func menuTitle(for names: [String]) -> String? {
        names.isEmpty ? nil : "⚠ \(list(names)) \(names.count == 1 ? "Is" : "Are") Running…"
    }

    /// What the menu line explains. `rateCueSwitches` is true when RateCue is set to change the device too.
    public static func warning(for names: [String], rateCueSwitches: Bool) -> (title: String, detail: String)? {
        guard !names.isEmpty else { return nil }
        let apps = list(names)
        let verb = names.count == 1 ? "changes" : "change"
        let pronoun = names.count == 1 ? "it" : "them"
        let detail = rateCueSwitches
            ? """
                \(apps) also \(verb) the sample rate of your output device, and so does RateCue while its switching is on. With both at work, each can undo the other's change: the device may switch more than once at a track change, or end on the wrong format.

                Use one of them. Quit \(apps), or turn off MIDI Setup Switcher here (and Auto Switch Sample Rate, if it is on) and let RateCue only show the format. RateCue does not quit other apps.
                """
            : """
                \(apps) also \(verb) the sample rate of your output device. RateCue is only showing the format at the moment, so the two do not get in each other's way.

                Quit \(apps) before you turn on MIDI Setup Switcher here. With both switching, each can undo the other's change. RateCue does not quit \(pronoun) for you.
                """
        return ("\(apps) \(names.count == 1 ? "is" : "are") running", detail)
    }

    /// A paragraph for the prompt that turns one of RateCue's switching options on. Empty when none is running.
    public static func enablingNote(for names: [String]) -> String {
        guard !names.isEmpty else { return "" }
        let apps = list(names)
        return "\n\n\(apps) \(names.count == 1 ? "is" : "are") running and also \(names.count == 1 ? "changes" : "change") this device's sample rate. With both switching, each can undo the other's change. Quit \(apps) first."
    }

    /// Lines for the session log when the set of running switchers changes.
    public static func logLines(from previous: [String], to current: [String]) -> [String] {
        current.filter { !previous.contains($0) }.map { "\($0) is running. It also changes the output device's sample rate." }
            + previous.filter { !current.contains($0) }.map { "\($0) is no longer running." }
    }
}
