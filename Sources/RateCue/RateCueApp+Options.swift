// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import AVFoundation
import RateCuePlatform
import RateCuePolicy
import ServiceManagement

// The menu items that change an option.
extension RateCueApp {
    @objc func toggleRate() {
        updatePreference(.showSampleRate(!showRate))
    }

    @objc func toggleDepth() {
        updatePreference(.showBitDepth(!showDepth))
    }

    @objc func toggleKeepAlertsOffOutput() {
        updatePreference(.keepAlertsOffOutput(!settings.keepAlertsOffOutput))
        // The next pass acts on the new setting, and writes what it did to the session log.
        audioRefresh.signal()
    }

    @objc func toggleAutomatic() {
        updatePreference(.autoSwitch(!automatic))
    }

    @objc func toggleMIDIMatchBitDepth() {
        updatePreference(.midiSetupMatchBitDepth(!settings.midiSetupMatchBitDepth))
    }

    @objc func selectPredictiveLead(_ sender: NSMenuItem) {
        guard sender.tag >= 0 else {
            updatePreference(.midiSetupPredictiveLead(nil))
            return
        }
        if settings.midiSetupPredictiveLeadMilliseconds == nil {
            let prompt = NSAlert()
            prompt.messageText = "Switch ahead of the track change?"
            prompt.informativeText = """
                Music buffers the next track several seconds early and logs the format it chose. With this option RateCue writes that format to the selected device at, or slightly before, the moment the current track is predicted to end, so the device is ready when the next track starts. When Music is told to skip to the next track, or to go back to the one before, RateCue writes the format Music queued for it at once.

                The write happens before Music shows the next track. An early write cuts into the end of the current track. If the track change does not happen, RateCue restores the previous format. This option has not been qualified on any hardware.
                """
            prompt.addButton(withTitle: "Enable")
            prompt.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard prompt.runModal() == .alertFirstButtonReturn else { return }
        }
        updatePreference(.midiSetupPredictiveLead(sender.tag))
    }

    @objc func togglePauseDuringSwitch() {
        guard !settings.midiSetupPauseDuringSwitch else {
            updatePreference(.midiSetupPauseDuringSwitch(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Pause Music while the device switches?"
        prompt.informativeText = """
            With this option, a write made as a track ends pauses Music first, a tenth of a second before the end of the track, wherever Switch Ahead of Track Change is set. When the device reports the new format, Music is started again at the next track. Nothing plays while the device changes: the silence lasts about a second when the sample rate changes, the last tenth of a second of the ending track is not played, and Music shows as paused for that moment. A write made when you skip to the next track or go back to the one before does not pause Music.

            It applies only while Switch Ahead of Track Change is on. If Music does not start again, press Play. If you pause Music yourself in that moment, RateCue will start it again. This option has not been qualified on any hardware.
            """
        prompt.addButton(withTitle: "Enable")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        updatePreference(.midiSetupPauseDuringSwitch(true))
    }

    @objc func toggleSwitchForStepUp() {
        guard !settings.midiSetupSwitchForStepUp else {
            updatePreference(.midiSetupSwitchForStepUp(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Switch for the stream Music steps up to?"
        prompt.informativeText = """
            When Music's own estimate of the connection is low, it can start a track in a lesser stream than the best one it lists for the track, and switch to the best one some seconds in. The device then changes format inside the track. With this option RateCue sets the device for the best stream when the track starts, so the device does not change when Music steps up.

            Until Music steps up, it plays the lesser stream into a device set for the better one, so those seconds are converted to the device's sample rate. If Music has not stepped up \(Int(StepUpWait.maximumWait)) seconds into the track, RateCue sets the device to the format the track is playing in, which is a change inside the track.

            RateCue reads this from a record in Music's log that Apple does not document, and acts before Music has chosen the better stream. This option has not been qualified on any hardware.
            """
        prompt.addButton(withTitle: "Enable")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        updatePreference(.midiSetupSwitchForStepUp(true))
    }

    @objc func toggleMIDISetupSwitcher() {
        if settings.midiSetupSwitcher {
            updatePreference(.midiSetupSwitcher(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Enable MIDI Setup Switcher?"
        prompt.informativeText = """
            This beta module consumes only current RateCue decoder or freshly observed panel evidence for the active track. It may change the selected Core Audio device's sample rate and, with Match Bit Depth on, its output bit depth before the short switch deadline. Late evidence never triggers a write.

            A missed deadline leaves the current track unchanged. The current device, route, and playback context must remain stable for a write.
            """ + OtherRateSwitchers.enablingNote(for: otherSwitchers)
        prompt.addButton(withTitle: "Enable Beta Switching")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        if prompt.runModal() == .alertFirstButtonReturn {
            updatePreference(.midiSetupSwitcher(true))
        }
    }

    @objc func toggleAutomation() {
        permissionMessage = nil
        preferenceGeneration += 1
        if automation {
            updatePreference(.monitorMusic(false))
            return
        }
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: musicBundleID).first?.processIdentifier else {
            alert("Open Music first", detail: "Start Apple Music, then enable monitoring to grant read-only Automation access.")
            return
        }
        let generation = preferenceGeneration
        Task {
            let status = await Task.detached { MusicObserver.requestPermission(pid: pid) }.value
            guard reloadSettings(), generation == preferenceGeneration else { return }
            if status == 0 {
                updatePreference(.monitorMusic(true))
            } else {
                permissionMessage = "Music Automation not enabled (status \(status))"
                alert("Music Automation not enabled", detail: "Review System Settings > Privacy & Security > Automation. Status: \(status).")
            }
        }
    }

    @objc func selectDevice(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        updatePreference(.device(uid))
    }

    @objc func chooseLocalAudio() {
        let panel = NSOpenPanel()
        panel.title = "Authorize inspection of local stereo lossless files"
        panel.message = "Choose one fixture file or a dedicated folder. RateCue checks only the file associated with the current Music track."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.canCreateDirectories = false
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            self.updatePreference(.localAudio(url))
        }
    }

    @objc func removeFolder() {
        updatePreference(.localAudio(nil))
    }

    @objc func toggleCamera() { toggleVerification("cameraVerification", media: .video) }
    @objc func toggleRelay() { toggleVerification("relayVerification", media: .audio) }

    private func toggleVerification(_ key: String, media: AVMediaType) {
        if defaults.bool(forKey: key) {
            defaults.set(false, forKey: key)
            verifier.stop()
            preferenceGeneration += 1
        } else {
            Task {
                if await AVCaptureDevice.requestAccess(for: media) {
                    defaults.set(true, forKey: key)
                    preferenceGeneration += 1
                } else {
                    alert("Hardware verification access denied", detail: "Access can be granted in System Settings > Privacy & Security.")
                }
            }
        }
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            appendLog("Launch at Login: \(error.localizedDescription)")
            alert("Launch at Login could not be changed", detail: error.localizedDescription)
        }
    }

    @objc func togglePresentationMode() {
        guard !settings.presentationMode else {
            updatePreference(.presentationMode(false))
            updatePresentationMode()
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Turn on Presentation Mode?"
        prompt.informativeText = """
            While Music is playing, RateCue will keep the display awake. The screen saver will not start, and the Mac will not lock its screen on its own. A minute after Music stops or is paused, the display follows your usual settings again.

            It works only while Monitor Apple Music is on, because that is how RateCue knows Music is playing. Lock the screen yourself when you leave the Mac with others around.
            """
        prompt.addButton(withTitle: "Turn On")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        updatePreference(.presentationMode(true))
        updatePresentationMode()
    }
}
