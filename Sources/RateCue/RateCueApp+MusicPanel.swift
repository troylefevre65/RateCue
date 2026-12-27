// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform
import RateCuePolicy

// The reads of Music's Lossless panel: the beta automatic read and the two reads asked for
// from the menu.
extension RateCueApp {
    @objc func toggleAutomaticPanelRead() {
        if settings.autoReadMusicPanel {
            updatePreference(.autoReadMusicPanel(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Automatically read Music's Lossless panel?"
        prompt.informativeText = """
            This beta feature reads Music's Lossless panel after playback, route, or reported-rate changes, including while Music is active. It opens a closed panel or closes and reopens an existing panel to establish freshness, then restores the open state. The interaction can be interrupted by playback or interface changes.

            Music's Now Playing view must be available and RateCue needs Accessibility access. The result can be stale and remains amber and unverified. The separately enabled MIDI Setup Switcher may use a reading that arrives within a few seconds of a track's start; the snapshot does not qualify the source format.
            """
        prompt.addButton(withTitle: "Enable Beta Reading")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        if prompt.runModal() == .alertFirstButtonReturn {
            updatePreference(.autoReadMusicPanel(true))
        }
    }

    func handleApplicationActivation() {
        guard settings.autoReadMusicPanel else { return }
        updateButton()
        audioRefresh.signal()
    }

    func scheduleAutomaticPanelRead() {
        // A track Music plays as a lossy file has no Lossless panel. A read for one would search
        // Music's window again and again for the length of the track and report a failure each time.
        // A read that began before the file player's report arrived is stopped.
        if settings.autoReadMusicPanel, panelSnapshot == nil,
           let cue = currentFilePlayerCue, cue.rulesOutLosslessPanel {
            automaticPanelTask?.cancel()
            automaticPanelRetryAt = nil
            automaticPanelStatus = cue.panelNotReadText
            return
        }
        let correlatedDepthAvailable = depthResolution(for: previous)?.candidate != nil
        let panelProbeReady = previous?.playback?.reportedRate == nil
            || MusicFormatPanel.automaticProbeReady(
                playbackBoundary: playbackBoundary,
                now: ProcessInfo.processInfo.systemUptime
            )
        guard settings.autoReadMusicPanel, automation, panelTask == nil, automaticPanelTask == nil,
              panelSnapshot == nil, !correlatedDepthAvailable,
              panelProbeReady,
              automaticPanelAttemptEpoch != epoch
                || automaticPanelRetryAt.map({ $0 <= ProcessInfo.processInfo.systemUptime }) == true,
              currentFormat.rate == nil, currentFormat.depth == nil,
              let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID else { return }
        guard MusicProcessFollower.isMusic(pid) else {
            automaticPanelStatus = "Music is unavailable."
            return
        }
        let selectedEpoch = epoch
        automaticPanelAttempts = automaticPanelAttemptEpoch == selectedEpoch ? automaticPanelAttempts + 1 : 1
        let attempts = automaticPanelAttempts
        automaticPanelAttemptEpoch = selectedEpoch
        automaticPanelRetryAt = nil
        automaticPanelStatus = "Reading Music's panel…"
        automaticPanelTask = Task { [weak self] in
            let worker = Task.detached {
                try MusicObserver.readAutomaticPanel(pid: pid, expectedTrackID: trackID)
            }
            let outcome = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self else { return }
            self.automaticPanelTask = nil
            defer { self.audioRefresh.signal() }
            guard !Task.isCancelled, self.settings.autoReadMusicPanel,
                  self.epoch == selectedEpoch, self.previousMusicPID == pid else { return }
            switch outcome {
            case let .success(reading):
                self.notePanelAccess(afterReadEndingWith: nil)
                if !self.acceptPanelReading(
                    reading, epoch: selectedEpoch, trackID: trackID, pid: pid,
                    automatic: true, allowMIDISwitch: true
                ) {
                    self.automaticPanelRetryAt = ProcessInfo.processInfo.systemUptime
                        + MusicFormatPanel.automaticRetryDelay(attempts: attempts, depthNotShown: false)
                }
            case let .failure(error):
                self.notePanelAccess(afterReadEndingWith: error)
                let depthNotShown = (error as? MusicFormatPanel.AutomaticError) == .depthNotShown
                let delay = MusicFormatPanel.automaticRetryDelay(attempts: attempts, depthNotShown: depthNotShown)
                let message = "\(error.localizedDescription) Next check in \(Int(delay)) s."
                self.automaticPanelStatus = message
                self.automaticPanelRetryAt = ProcessInfo.processInfo.systemUptime + delay
                self.appendLog("Automatic panel read: \(message)")
                self.updateButton()
            }
        }
    }

    @objc func readMusicFormatPanel() {
        guard panelTask == nil, automaticPanelTask == nil else { return }
        guard automation, let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID else {
            alert("Music is not being monitored", detail: "Enable Monitor Apple Music and start a track before reading the panel.")
            return
        }
        let selectedEpoch = epoch
        panelSnapshot = nil
        updateButton()
        panelTask = Task {
            defer {
                panelTask = nil
                audioRefresh.signal()
            }
            let outcome = await Task.detached { () -> Result<MusicFormatPanel.Result, Error> in
                Result { try MusicObserver.readOpenPanel(pid: pid, expectedTrackID: trackID) }
            }.value
            let reading: MusicFormatPanel.Result
            switch outcome {
            case let .success(result): reading = result
            case let .failure(error):
                alert("Music panel check failed", detail: error.localizedDescription)
                return
            }
            musicAccessWithheldAt = reading == .accessWithheld ? Date() : nil
            let text: String
            switch reading {
            case .accessibilityDenied:
                text = "\(MusicFormatPanel.accessibilityGuidance) This manual check only reads the panel."
            case .accessWithheld:
                text = "\(MusicFormatPanel.accessWithheldGuidance) This manual check only reads the panel."
            case .unavailable:
                text = "Music's Now Playing view could not be observed reliably. Make the Now Playing view visible and try again."
            case .noOpenPanel:
                text = "No readable Lossless panel was found. Open the Lossless badge in Music's Now Playing view and leave the panel open while requesting this diagnostic."
            case .unrecognizedFormat:
                text = "The open panel did not expose exactly one recognizable ALAC format."
            case let .reading(format):
                guard format.bitDepth != nil else {
                    alert("Music Lossless panel diagnostic", detail: "\(FormatText.rate(format.rate)) ALAC, bit depth not shown. RateCue will not infer a bit depth.")
                    return
                }
                let prompt = NSAlert()
                prompt.messageText = "Music reports \(FormatText.format(rate: format.rate, depth: format.bitDepth))"
                prompt.informativeText = """
                    Music's panel can retain a previous track's format. Only display this snapshot if you just opened the panel on the current track.

                    RateCue will show it in amber as unverified. It will not authorize a DAC rate change.
                    """
                prompt.addButton(withTitle: "Display Estimate")
                prompt.addButton(withTitle: "Cancel")
                NSApp.activate()
                if prompt.runModal() == .alertFirstButtonReturn {
                    acceptPanelReading(format, epoch: selectedEpoch, trackID: trackID, pid: pid)
                }
                return
            }
            alert("Music Lossless panel diagnostic", detail: text)
        }
    }

    /// A read cut short by something other than Music's interface leaves what was known as it was.
    func notePanelAccess(afterReadEndingWith error: Error?) {
        guard let withheld = MusicFormatPanel.accessWithheld(afterReadEndingWith: error) else { return }
        musicAccessWithheldAt = withheld ? Date() : nil
    }

    /// When macOS refused the last panel read, for as long as it still reports RateCue as trusted.
    /// Without that report the permission is missing, and nothing is being withheld.
    var musicAccessWithheld: Date? {
        MusicFormatPanel.hasAccessibilityAccess ? musicAccessWithheldAt : nil
    }

    /// macOS can report access as enabled and still hold a read back, so the last read has its say here too.
    var accessibilityAccessText: String {
        guard MusicFormatPanel.hasAccessibilityAccess else { return "not enabled" }
        guard let withheld = musicAccessWithheld else { return "enabled" }
        return "enabled, but macOS withheld the last panel read from Music (\(Self.whenText(withheld)))"
    }

    /// The state is from the last read and can be a day old, so the day is named once it is not today.
    static func whenText(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .standard)
    }

    @objc func showAccessibilityAccess() {
        if let withheld = musicAccessWithheld {
            // RateCue sends Music nothing from here: asking again would only make macOS ask again.
            alert("macOS has not let RateCue reach Music", detail: """
                \(MusicFormatPanel.accessWithheldGuidance)

                This is from RateCue's last panel read (\(Self.whenText(withheld))). If you have answered macOS since then, RateCue finds out at its next panel read.
                """)
            return
        }
        if MusicFormatPanel.hasAccessibilityAccess {
            let note = MusicFormatPanel.accessEnabledNote(for: ProcessInfo.processInfo.operatingSystemVersion)
            alert("Accessibility access enabled", detail: "macOS reports that this running RateCue build can access Music's interface. Manual panel checks only read it; the opt-in beta reader can also open and close its Lossless panel.\(note)")
            return
        }
        if MusicFormatPanel.givesAccessInSettingsOnly {
            // This macOS puts no question, so RateCue does what is left to it: it opens the place,
            // says what to do there, and says when the access has come.
            let prompt = NSAlert()
            prompt.messageText = "RateCue needs access to Music's interface"
            prompt.informativeText = """
                RateCue reads Music's Lossless panel with macOS's Accessibility access. This macOS gives it in System Settings, for one controlled app at a time, and shows no question when an app asks. Manual panel checks only read the panel; the opt-in beta reader can also open and close it.

                Select Open System Settings. \(MusicFormatPanel.accessSteps)

                RateCue says so here when the access has come.
                """
            prompt.addButton(withTitle: "Open System Settings")
            prompt.addButton(withTitle: "Cancel")
            NSApp.activate()
            if prompt.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(MusicFormatPanel.accessSettingsURL)
                appendLog("System Settings was opened for RateCue's access to Music's interface.")
                watchForMusicAccess()
            }
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Accessibility access is not enabled"
        prompt.informativeText = """
            RateCue needs Accessibility access to read Music's Lossless panel. This permission can allow an app to control other apps. Manual panel checks only read it; the opt-in beta reader can also open and close Music's Lossless panel.

            Select Request Access to ask macOS for its permission prompt. If macOS shows nothing, give the access in System Settings. \(MusicFormatPanel.accessibilityGuidance)
            """
        prompt.addButton(withTitle: "Request Access")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        if prompt.runModal() == .alertFirstButtonReturn {
            MusicFormatPanel.requestAccessibilityAccess()
        }
    }

    /// How long RateCue looks for the access after it has opened System Settings, in seconds.
    static let accessWatchedFor = 600.0

    /// Looks every two seconds for the access to come, and says when it has. One watch at a time.
    func watchForMusicAccess() {
        accessWatch?.cancel()
        accessWatch = Task { [weak self] in
            let began = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled, ProcessInfo.processInfo.systemUptime - began < Self.accessWatchedFor {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                guard MusicFormatPanel.hasAccessibilityAccess else { continue }
                self.accessWatch = nil
                self.appendLog("macOS now lets RateCue use Music's interface.")
                self.updateButton()
                self.audioRefresh.signal()
                let note = MusicFormatPanel.accessEnabledNote(for: ProcessInfo.processInfo.operatingSystemVersion)
                self.alert("RateCue has access to Music's interface", detail: "macOS reports that RateCue can now read Music's Lossless panel.\(note)")
                return
            }
            self?.accessWatch = nil
        }
    }

    @objc func readFreshMusicFormatPanel() {
        guard panelTask == nil, automaticPanelTask == nil else { return }
        let instructions = NSAlert()
        instructions.messageText = "Read Music's Lossless Panel"
        instructions.informativeText = """
            Leave the current track playing and close Music's Lossless panel. Select Start, then open the Lossless badge in Music when the menu bar says “Open Music badge”.

            If Music explicitly shows bit depth, RateCue displays it in amber as an unverified snapshot. It clears when playback or the output route changes. The separately enabled MIDI Setup Switcher may use a freshly opened panel's matching rate; the snapshot does not qualify the source format.
            """
        instructions.addButton(withTitle: "Start")
        instructions.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard instructions.runModal() == .alertFirstButtonReturn else { return }
        guard automation, let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID else {
            alert("Music is not being monitored", detail: "Enable Monitor Apple Music and start a track before reading the panel.")
            return
        }
        let selectedEpoch = epoch
        panelSnapshot = nil
        panelPrompt = "Checking Music…"
        updateButton()
        let notifyReady: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                guard self.panelTask != nil, self.epoch == selectedEpoch else { return }
                self.panelPrompt = "Open Music badge"
                self.updateButton()
            }
        }
        panelTask = Task { [weak self] in
            let worker = Task.detached {
                try MusicObserver.readFreshPanel(pid: pid, expectedTrackID: trackID, onReady: notifyReady)
            }
            let outcome = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self else { return }
            self.panelTask = nil
            self.panelPrompt = nil
            guard !Task.isCancelled else { self.updateButton(); return }
            guard self.automation, self.epoch == selectedEpoch, self.previousMusicPID == pid,
                  self.previous?.playback?.state == .playing, self.previous?.playback?.trackID == trackID else {
                self.updateButton()
                self.alert("Music changed during the panel check", detail: "No bit-depth snapshot was saved. Start the check again on the current track.")
                return
            }
            switch outcome {
            case let .success(reading):
                self.acceptPanelReading(
                    reading, epoch: selectedEpoch, trackID: trackID, pid: pid,
                    allowMIDISwitch: true
                )
            case let .failure(error):
                self.updateButton()
                self.alert("Music panel check failed", detail: error.localizedDescription)
            }
        }
    }

    @discardableResult
    private func acceptPanelReading(
        _ reading: MusicFormatPanel.Reading, epoch selectedEpoch: Epoch, trackID: String,
        pid: pid_t, automatic: Bool = false, allowMIDISwitch: Bool = false
    ) -> Bool {
        func fail(_ title: String, _ detail: String) {
            updateButton()
            if automatic {
                automaticPanelStatus = detail
                appendLog("Automatic panel read: \(detail)")
            } else {
                alert(title, detail: detail)
            }
        }
        guard automation, epoch == selectedEpoch, previousMusicPID == pid,
              previous?.playback?.state == .playing, previous?.playback?.trackID == trackID else {
            fail("Music changed during the panel check", "No bit-depth snapshot was saved because playback changed.")
            return false
        }
        guard let depth = reading.bitDepth else {
            fail("Bit depth not shown", "Music's panel did not report a bit depth. RateCue will not infer one.")
            return false
        }
        if let rate = previous?.playback?.reportedRate, rate != reading.rate {
            fail("Music format readings disagree", "The panel and track sample-rate readings differ, so no bit-depth snapshot was saved.")
            return false
        }
        panelSnapshot = PanelFormatSnapshot(format: Format(rate: reading.rate, depth: depth), epoch: selectedEpoch, trackID: trackID)
        if automatic { automaticPanelStatus = "Unverified Music panel snapshot." }
        if let context = depthContext(for: previous), let candidate = DepthCandidate(rawValue: reading.bitDepth ?? 0) {
            depthCorrelation.observe(
                DepthObservation(
                    context: context, at: ProcessInfo.processInfo.systemUptime, source: .musicPanel,
                    candidate: candidate, strength: .moderate, persistsForContext: true
                )
            )
            if allowMIDISwitch {
                let panel = Format(rate: reading.rate, depth: depth)
                let report = decoderReportForCurrentTrack
                let wait = stepUpWait.flatMap {
                    $0.explains(rate: reading.rate, depth: depth, trackID: trackID) ? $0 : nil
                }
                if MIDISetupEvidenceSource.panel.maySwitch(
                    to: panel, decoderReport: report, waitingForStepUp: wait != nil
                ) {
                    considerMIDISetupSwitch(
                        rate: reading.rate, depth: reading.bitDepth, source: .panel, boundary: playbackBoundary,
                        trackID: trackID, observedSample: previous
                    )
                } else if let wait {
                    appendLog(
                        "MIDI Setup Switcher: Music's panel reads \(FormatText.format(rate: reading.rate, depth: depth)); "
                            + "the device stays at \(FormatText.format(rate: wait.rate, depth: wait.depth)) "
                            + "for the stream Music set aside."
                    )
                } else if let report, settings.midiSetupSwitcher {
                    appendLog(
                        "MIDI Setup Switcher: Music's panel reads \(FormatText.format(rate: reading.rate, depth: depth)); "
                            + "the device follows the decoder's report of "
                            + "\(FormatText.format(rate: report.rate ?? reading.rate, depth: report.depth))."
                    )
                }
            }
        }
        updateButton()
        return true
    }
}
