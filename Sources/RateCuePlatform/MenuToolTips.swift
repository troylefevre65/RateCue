// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// What a row of the menu shows when the pointer rests on it: a sentence or two on what the row shows,
/// or on what choosing it does. Every row has one.
///
/// A row that starts something takes its text by the name of its action, and a test holds `actions` to
/// the actions the menu has, so a menu item added without a line here fails. A row that only shows
/// something, or opens a submenu, names a `Line`, and the menu has no way to add a row without one.
public enum MenuToolTips {
    /// The text for each action a menu item can start, by the name of its handler.
    public static let actions: [String: String] = [
        // Status
        "showOtherSwitcherWarning": "Another app that sets the device's sample rate is running while RateCue is "
            + "set to do the same, and each can undo the other's change. Choose this line for what to do.",
        "showMusicVolumeWarning": MusicVolume.toolTip,
        "showMusicLevelWarning": MusicLevel.toolTip,
        "showTrackMaster": TrackMaster.toolTip,
        "showDolbyAtmosNote": DolbyAtmosNote.toolTip,
        "showLogAccessOptions": MusicLogAccess.toolTip,
        "showLogHelper": MusicLogHelper.menuToolTip,

        // Settings
        "selectDevice": "Makes this the device RateCue shows and sets. It does not change where Music plays.",
        "toggleKeepAlertsOffOutput": "When macOS plays alerts and sound effects through the device chosen above, "
            + "RateCue sends them to this Mac's built-in output.",
        "toggleAutomation": "Follows the track Music is playing and shows its format. The switching options and "
            + "Presentation Mode need it on.",
        "toggleAutomatic": "Sets the device's sample rate when a qualified source rate differs from it: that of "
            + "an authorized local file, read from the file's header. It does not set the bit depth.",
        "toggleMIDISetupSwitcher": "Sets the selected device's sample rate when the track's format differs from "
            + "it, as you would by hand in Audio MIDI Setup. It writes only to a USB or Thunderbolt device that "
            + "Music is confirmed to be playing to. Turned on while a track plays, it acts at once, with a moment "
            + "of silence.",
        "toggleMIDIMatchBitDepth": "Sets the device's bit depth along with its sample rate. Turned on while a "
            + "track plays, it acts at once, with a moment of silence.",
        "toggleMIDIDepthRoom": "When Music adjusts playback level, the resulting samples may require more precision "
            + "than the original recording's bit depth. With this option enabled, RateCue selects at least "
            + "\(DepthRoom.bitDepth)-bit output when available to reduce the risk of losing precision during output "
            + "conversion. Tracks without level adjustment retain their native bit depth. Changing the device format "
            + "may briefly interrupt playback. It needs Match Bit Depth.",
        "selectPredictiveLead": "When the device changes for the next track. Off: once Music's decoder reports the "
            + "new track. Otherwise: this long before the current track is predicted to end, and at once when "
            + "Music is told to skip or go back. With Pause Music While the Device Switches on, a change made "
            + "as a track ends is placed by the pause, not by this time.",
        "togglePauseDuringSwitch": "Pauses Music a tenth of a second before a track ends when the device has to "
            + "change for the next one, and starts it at the next track when the device reports the new format. "
            + "Nothing plays while the device changes: there is a silence, and the last tenth of a second of the "
            + "ending track is not played. A change made on a skip or on going back does not pause Music.",
        "toggleSwitchForStepUp": "When Music starts a track in a lesser stream than the best one it lists, sets "
            + "the device for the best one at the start, so the device does not change when Music switches to it. "
            + "If Music has not switched \(Int(StepUpWait.maximumWait)) seconds in, the device follows the stream "
            + "that is playing.",
        "toggleRate": "Shows the sample rate in the menu bar.",
        "toggleDepth": "Shows the bit depth in the menu bar.",
        "toggleMark": "Shows RateCue's mark, the waveform and the ring, in front of the format in the menu bar. "
            + "Without it the format stands alone, or the name RateCue when there is no format to show.",
        "toggleAutomaticUpdateCheck": "Asks GitHub once a day whether a newer release is out, and adds a line to "
            + "this menu when there is one. It downloads and installs nothing.",
        "togglePresentationMode": "Keeps the display awake while Music is playing, so the screen saver does not "
            + "start and the screen does not lock on its own. It needs Monitor Apple Music.",
        "toggleLogin": "Opens RateCue when you log in to this Mac.",

        // Music evidence
        "toggleAutomaticPanelRead": "Reads Music's Lossless panel by itself after a change of track, route or "
            + "rate, opening and closing the panel as it needs to. It needs Accessibility access, and what it "
            + "reads stays an estimate.",
        "readMusicFormatPanel": "Reads the Lossless panel you have open in Music, and asks whether to show what "
            + "it says. It needs Accessibility access, and the reading stays an estimate.",
        "readFreshMusicFormatPanel": "Takes you through opening Music's Lossless panel on the current track, and "
            + "reads it as it opens. It needs Accessibility access, and the reading stays an estimate.",
        "showAccessibilityAccess": "Says whether macOS lets RateCue read Music's window, which the panel readers "
            + "need, and how to give that access.",

        // Advanced Diagnostics
        "showLogs": "Shows this session's log: what RateCue saw and did, with the times.",
        "copyDiagnostics": "Copies a summary of the evidence, the settings and the device to the clipboard. It "
            + "leaves out track titles, paths and device identifiers.",
        "copyFirstTrackTrace": "Copies the trace of RateCue's first looks at a track to the clipboard, as JSON.",
        "deleteFirstTrackTrace": "Drops the trace held in memory and stops the capture.",
        "restartFirstTrackTrace": "Drops the trace held in memory and waits for playback to start again.",
        "showQualificationSnapshot": "Shows a report of the qualified source format and the output in use, to "
            + "copy or save as JSON. Estimates are left out of it.",
        "chooseLocalAudio": "Lets RateCue read the header of a file you choose, or of the files in a folder, so "
            + "that a local lossless track is confirmed from the file itself.",
        "removeFolder": "Stops reading the local files you chose.",

        // Developer Mode
        "toggleDeveloperMode": "Shows the StreamWatch collector and agent in this menu and lets you start and "
            + "stop them. It installs nothing.",
        "toggleDeveloperCollector": "Starts or stops the StreamWatch collector, which records what Music and the "
            + "device do.",
        "restartDeveloperCollector": "Stops the StreamWatch collector and starts it again.",
        "toggleDeveloperAgent": "Starts or stops the StreamWatch agent, which reads the collector's records "
            + "with the model chosen below.",
        "restartDeveloperAgent": "Stops the StreamWatch agent and starts it again.",
        "selectDeveloperModel": "Makes this the model the StreamWatch agent uses.",
        "addDeveloperModel": "Saves another model for the StreamWatch agent: its name, its endpoint and its "
            + "API key.",
        "editDeveloperModel": "Changes this saved model.",
        "removeDeveloperModel": "Removes this saved model.",
        "checkDeveloperModel": "Asks the model's endpoint whether it answers and offers the model, and says what "
            + "it found.",
        "openDeveloperReport": "Opens the report the StreamWatch agent last wrote.",
        "openDeveloperMasters": "Opens StreamWatch's page of the last seven days: which tracks were mastered "
            + "loudest, which most dynamically, and what Music turned them to. It names the tracks, and is on "
            + "this Mac alone.",
        "copyDeveloperStatus": "Copies the state of the StreamWatch services to the clipboard, as JSON.",
        "refreshDeveloperStatusNow": "Reads the state of the StreamWatch services again, and says what it found.",

        // RateCue Remote's helper
        "pairRemoteHandset": "Has the helper open a pairing for one remote, for two minutes, and shows the QR "
            + "code and the code to type. A remote is a phone, a tablet or an Apple TV with the app. Once "
            + "paired, it can control Music on this Mac.",
        "removeRemoteHandset": "Removes this remote from the helper. It can no longer control Music on this "
            + "Mac until it is paired again.",
        "toggleRemoteHelper": "Starts or stops the helper that lets a paired remote control Music on this "
            + "Mac. Stopped here, it starts again at the next login.",
        "restartRemoteHelper": "Stops the helper and starts it again. Remotes stay paired and connect again "
            + "by themselves.",

        // The app
        "showAbout": "The version of RateCue, with its license and credits.",
        "checkForUpdates": "Asks GitHub now whether a newer release is out. It downloads and installs nothing.",
        "showAvailableUpdate": "A newer release is out. Choose this line for its download page.",
        "showHelp": "How to read the display, and what the main options do.",
        "showCredits": "RateCue's license, where its source is, and the work it owes something to.",
        "quit": "Quits RateCue. The device stays at the format it has."
    ]

    /// The text for an action, by the selector's name as AppKit gives it: `selectDevice:` or `quit`.
    public static func action(_ selector: String) -> String? {
        actions[selector.hasSuffix(":") ? String(selector.dropLast()) : selector]
    }

    /// The text for a device under **Select Output Device**, which also carries the device's identifier.
    public static func device(uid: String) -> String {
        "\(actions["selectDevice"] ?? "") Identifier: \(uid)"
    }

    /// A text followed by how things stand now, as the rows for alerts and Presentation Mode have it.
    public static func action(_ selector: String, now state: String?) -> String? {
        guard let text = action(selector) else { return nil }
        guard let state, !state.isEmpty else { return text }
        return "\(text) Now: \(state)\(state.hasSuffix(".") ? "" : ".")"
    }

    /// A row that only shows something, or opens a submenu.
    public enum Line: CaseIterable, Sendable {
        // The head of the menu
        case version, trackFormat, evidence, detection, upNext, status, preferredDevice, activeOutput
        // Submenus
        case selectOutputDevice, switchAhead, displayOptions, musicEvidence
        case advancedDiagnostics, developerMode, agentModel, editModel, removeModel
        // Rows that stand where there is nothing to choose
        case noOutputDevices, savedModels, checkingForUpdates
        // Advanced Diagnostics
        case depthEstimate, depthCorrelation, depthPrior, depthInfluence, automaticDepth
        case switcherStatus, preferredDeviceFormat, deviceBitDepths, sampleIntegrity, decoderFeed, musicMessage
        // Developer Mode
        case developerStatus, developerChecking, developerOff
        // RateCue Remote's helper
        case remote, remoteStatus, remoteHandset, remoteChecking, remoteNotManaged, remoteProblem, removeHandset

        public var text: String {
            switch self {
            case .version:
                "The version of RateCue that is running."
            case .trackFormat:
                "The sample rate and bit depth of the track Music is playing. A dash stands for a value "
                    + "RateCue does not have."
            case .evidence:
                "Where the format shown comes from, and so whether it is confirmed or an estimate."
            case .detection:
                "How long after the track started RateCue had its sample rate, and its bit depth."
            case .upNext:
                "The format of the next track before it starts: the stream Music has buffered, or for a "
                    + "queued track the best one on offer. “Music set aside” names a better stream that "
                    + "Music is expected to switch to after the track starts."
            case .status:
                "What RateCue last did, or what it is waiting for."
            case .preferredDevice:
                "The device chosen under Select Output Device: the one RateCue shows and sets."
            case .activeOutput:
                "The device Music is playing to, when RateCue can confirm it."
            case .selectOutputDevice:
                "Chooses the device RateCue shows and sets. It does not change where Music plays."
            case .switchAhead:
                "Changes the device for the next track just before the current one ends, and at once when "
                    + "Music is told to skip or go back. The submenu sets how early."
            case .displayOptions:
                "What the menu bar shows."
            case .musicEvidence:
                "Reading the format from Music's own Lossless panel, and the access that needs."
            case .advancedDiagnostics:
                "The evidence behind the display, the device's formats, what RateCue uses of this Mac, the "
                    + "session log, and tools for local test files."
            case .developerMode:
                "The StreamWatch collector and agent, for development."
            case .agentModel:
                "The model the StreamWatch agent uses, and the ones saved for it."
            case .editModel:
                "Changes a saved model."
            case .removeModel:
                "Removes a saved model. The one in use is not listed: choose another first."
            case .noOutputDevices:
                "macOS lists no output device."
            case .savedModels:
                "The models saved for the StreamWatch agent."
            case .checkingForUpdates:
                "RateCue is asking GitHub for its list of releases."
            case .depthEstimate:
                "How likely the track is 16-bit or 24-bit, from all the evidence RateCue has for it."
            case .depthCorrelation:
                "Whether that estimate rests on evidence or on the prior alone, with the depth it points to "
                    + "and where the evidence came from."
            case .depthPrior:
                "The odds for 16-bit against 24-bit before any evidence for this track."
            case .depthInfluence:
                "One source of evidence for the bit depth, and how far it moves the estimate."
            case .automaticDepth:
                "What the automatic reading of Music's Lossless panel last found."
            case .switcherStatus:
                "Whether MIDI Setup Switcher is on, and what it last did or decided."
            case .preferredDeviceFormat:
                "The sample rate and bit depth the preferred device is set to now."
            case .deviceBitDepths:
                "The bit depths the preferred device offers at the track's sample rate."
            case .sampleIntegrity:
                "RateCue shows and sets formats. It does not show that the samples reach the DAC unchanged."
            case .decoderFeed:
                "Whether RateCue is following the records Music's decoder writes to the system log, and "
                    + "since when."
            case .musicMessage:
                "What RateCue's last look at Music returned."
            case .developerStatus:
                "The state of the StreamWatch services, as last read."
            case .developerChecking:
                "RateCue is reading the state of the StreamWatch services."
            case .developerOff:
                "Turn on Developer Mode (Beta), above, to see the StreamWatch services here."
            case .remote:
                "RateCue Remote's helper, which lets a paired remote control Music on this Mac: whether it "
                    + "runs, its remotes, and pairing another. It is a program of its own, and this row "
                    + "is here because it is installed."
            case .remoteStatus:
                "How the helper stood when this part of the menu was last opened. It is asked again each "
                    + "time, and the rows change when it has answered."
            case .remoteHandset:
                "A remote paired with the helper, and whether it is connected now."
            case .remoteChecking:
                "RateCue is asking the helper how it stands."
            case .remoteNotManaged:
                "RateCue and the helper do not read each other's answers. It can still be started and "
                    + "stopped from here."
            case .remoteProblem:
                "The helper runs and did not list its remotes. This is what it said."
            case .removeHandset:
                "Removes a paired remote. It is asked for before anything is removed."
            }
        }
    }
}
