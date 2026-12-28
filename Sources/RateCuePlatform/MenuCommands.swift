// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The project rule that every function has a CLI or API entry point, as a table: each action a menu
/// item can start, by the name of its handler, with the command that does the same without the menu,
/// written as it is in `RateCue --help`.
///
/// A test holds the table to the actions the menu has and to the text of `--help`, so a menu item
/// added without a line here fails, and so does a line whose command is gone. `menu-tooltips` prints
/// the table beside what each row of the menu says.
public enum MenuCommands {
    public static let actions: [String: String] = [
        // Status
        "showOtherSwitcherWarning": "menu-status",
        "showMusicVolumeWarning": "menu-status",
        "showMusicLevelWarning": "menu-status",
        "showTrackMaster": "menu-status",
        "showDolbyAtmosNote": "menu-status",
        // Settings
        "selectDevice": "--device <uid|exact-name|none>",
        "toggleAutomation": "--monitor-music <on|off>",
        "toggleAutomatic": "--auto-switch <on|off>",
        "toggleMIDISetupSwitcher": "--midi-setup-switcher <on|off>",
        "toggleMIDIMatchBitDepth": "--midi-match-bit-depth <on|off>",
        "toggleMIDIDepthRoom": "--midi-depth-room <on|off>",
        "selectPredictiveLead": "--midi-switch-ahead <off|0...1000>",
        "togglePauseDuringSwitch": "--midi-switch-pause <on|off>",
        "toggleSwitchForStepUp": "--midi-switch-step-up <on|off>",
        "toggleRate": "--show-rate <on|off>",
        "toggleDepth": "--show-depth <on|off>",
        "toggleMark": "--show-mark <on|off>",
        "toggleAutomaticUpdateCheck": "--automatic-update-check <on|off>",
        "togglePresentationMode": "--presentation-mode <on|off>",
        "toggleKeepAlertsOffOutput": "--keep-alerts-off-output <on|off>",
        "toggleLogin": "app login-item [status|on|off]",
        // Music evidence. The CLI reads the panel itself; the menu's reading asks a person to confirm it.
        "toggleAutomaticPanelRead": "--auto-read-panel <on|off>",
        "readMusicFormatPanel": "probe-format [--panel|--fresh-panel]",
        "readFreshMusicFormatPanel": "probe-format [--panel|--fresh-panel]",
        "showAccessibilityAccess": "app diagnostics",
        "showLogAccessOptions": "log-helper [status|install|remove]",
        "showLogHelper": "log-helper [status|install|remove]",
        // Advanced Diagnostics
        "showLogs": "app logs",
        "copyDiagnostics": "app diagnostics",
        "copyFirstTrackTrace": "first-track-trace export [<output.json>]",
        "deleteFirstTrackTrace": "first-track-trace stop",
        "restartFirstTrackTrace": "first-track-trace restart",
        "showQualificationSnapshot": "app qualification-snapshot",
        "chooseLocalAudio": "--local-audio <file-or-folder>",
        "removeFolder": "--clear-local-audio",
        // Developer Mode
        "toggleDeveloperMode": "--developer-mode <on|off>",
        "toggleDeveloperCollector": "developer control <collector|agent> <start|stop|restart>",
        "restartDeveloperCollector": "developer control <collector|agent> <start|stop|restart>",
        "toggleDeveloperAgent": "developer control <collector|agent> <start|stop|restart>",
        "restartDeveloperAgent": "developer control <collector|agent> <start|stop|restart>",
        "selectDeveloperModel": "developer model use <name>",
        "addDeveloperModel": "developer model add --name <name>",
        "editDeveloperModel": "developer model edit <name>",
        "removeDeveloperModel": "developer model remove <name>",
        "checkDeveloperModel": "developer model check",
        "openDeveloperReport": "developer report [--open]",
        "openDeveloperMasters": "developer masters [--open]",
        "copyDeveloperStatus": "developer status",
        "refreshDeveloperStatusNow": "developer status",
        // RateCue Remote's helper
        "pairRemoteHandset": "remote pair",
        "removeRemoteHandset": "remote forget <handset-id>",
        "toggleRemoteHelper": "remote control <start|stop|restart>",
        "restartRemoteHelper": "remote control <start|stop|restart>",
        // The app
        "showAbout": "--version",
        "checkForUpdates": "check-for-updates",
        "showAvailableUpdate": "check-for-updates",
        "showHelp": "--help",
        "showCredits": "--credits",
        "quit": "app quit"
    ]

    /// What `menu-tooltips` prints: the text every row of the menu shows when the pointer rests on it,
    /// as it is written, and for a row that starts something the command that does the same. A row
    /// that also says how things stand, or gives a device's identifier, adds that in the menu.
    public struct Report: Encodable, Equatable, Sendable {
        public struct Action: Encodable, Equatable, Sendable {
            /// The name of the menu item's handler, which is how the tests and the source name it.
            public let action: String
            public let command: String?
            public let toolTip: String
        }

        public struct Row: Encodable, Equatable, Sendable {
            /// The name of a row that shows something or opens a submenu, as `MenuToolTips.Line` has it.
            public let row: String
            public let toolTip: String
        }

        public let actions: [Action]
        public let rows: [Row]

        public init() {
            actions = MenuToolTips.actions.sorted { $0.key < $1.key }.map {
                Action(action: $0.key, command: MenuCommands.actions[$0.key], toolTip: $0.value)
            }
            rows = MenuToolTips.Line.allCases.map { Row(row: "\($0)", toolTip: $0.text) }
        }
    }
}
