// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform
import RateCuePolicy
import ServiceManagement

// The menu, built each time it opens, and the lines of text only it shows.
extension RateCueApp {
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshOtherSwitchers(force: true)
        sampleResources(force: true)
        let sample = previous
        let preferred = previousDevice
        let display = formatDisplay()
        menu.removeAllItems()

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        append(version.map { "RateCue \($0)" } ?? "RateCue")
        append("Track Format: \(display.text())")
        append("Evidence: \(display.certainty.rawValue)")
        append(
            "Detection: rate "
                + (rateDetectionMilliseconds.map { "\($0) ms" } ?? "—")
                + "; depth "
                + (depthDetectionMilliseconds.map { "\($0) ms" } ?? "—")
        )
        if automation, sample?.playback?.state == .playing, let upNext = upNextText() {
            append("Up Next: \(upNext)")
        }
        append("Status: \(status(sample: sample))")
        // Not a warning: the format shown is right. It says why a track with a lossless stream has no bit depth.
        if display.dolbyAtmos {
            append(DolbyAtmosNote.menuTitle, action: #selector(showDolbyAtmosNote)).toolTip = DolbyAtmosNote.toolTip
        }
        // Both lines are warnings for a listener who has RateCue set the device, and show only then.
        if let title = OtherRateSwitchers.menuTitle(for: otherSwitchers, rateCueSwitches: rateCueSwitches) {
            append(title, action: #selector(showOtherSwitcherWarning))
        }
        if let title = MusicVolume.menuTitle(for: musicVolume, rateCueSwitches: rateCueSwitches) {
            append(title, action: #selector(showMusicVolumeWarning)).toolTip = MusicVolume.toolTip
        }
        if logHelperNotRunning {
            append(MusicLogHelper.notRunningMenuTitle, action: #selector(showLogHelper)).toolTip =
                MusicLogHelper.notRunningToolTip
        }
        if logAccessRefused {
            append(MusicLogAccess.menuTitle, action: #selector(showLogAccessOptions)).toolTip = MusicLogAccess.toolTip
        }
        append("Preferred Device: " + (preferred?.name ?? (preferredUID == nil ? "Not selected" : "Unavailable")))
        let active = sample?.activeOutputs ?? []
        append("Active Output: " + (active.isEmpty ? "Unconfirmed" : active.map(\.name).joined(separator: ", ")))
        menu.addItem(.separator())

        let devices = NSMenu(title: "Select Output Device")
        for device in sample?.outputs ?? [] {
            let entry = NSMenuItem(title: device.name, action: #selector(selectDevice(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = device.uid
            entry.state = device.uid == preferredUID ? .on : .off
            entry.toolTip = device.uid
            devices.addItem(entry)
        }
        if devices.items.isEmpty {
            devices.addItem(NSMenuItem(title: "No output devices", action: nil, keyEquivalent: ""))
        }
        append("Select Output Device").submenu = devices
        let keepAlertsOff = append("Keep Alerts Off the Output Device", action: #selector(toggleKeepAlertsOffOutput))
        keepAlertsOff.state = settings.keepAlertsOffOutput ? .on : .off
        keepAlertsOff.toolTip = "When macOS plays alerts and sound effects through the device chosen above, "
            + "RateCue sends them to this Mac's built-in output. Now: " + alertsStatusText() + "."
        append("Monitor Apple Music", action: #selector(toggleAutomation)).state = automation ? .on : .off
        let canAutoSwitch = !qualifiedConfigurations.isEmpty
        if canAutoSwitch {
            append("Auto Switch Sample Rate", action: #selector(toggleAutomatic)).state =
                automatic ? .on : .off
        }
        append(
            "MIDI Setup Switcher (Beta)",
            action: #selector(toggleMIDISetupSwitcher)
        ).state = settings.midiSetupSwitcher ? .on : .off
        if settings.midiSetupSwitcher {
            let matchDepth = append("Match Bit Depth", action: #selector(toggleMIDIMatchBitDepth))
            matchDepth.indentationLevel = 1
            matchDepth.state = settings.midiSetupMatchBitDepth ? .on : .off
            let predictive = NSMenu(title: "Switch Ahead of Track Change")
            let lead = settings.midiSetupPredictiveLeadMilliseconds
            for choice in [nil] + RateCueSettings.predictiveLeadChoices.map(Optional.some) {
                let title = switch choice {
                case nil: "Off"
                case 0?: "At the Predicted Track End"
                case let value?: "\(value) ms Before the Predicted Track End"
                }
                let entry = append(title, action: #selector(selectPredictiveLead(_:)), to: predictive)
                entry.tag = choice ?? -1
                entry.state = choice == lead ? .on : .off
            }
            predictive.addItem(.separator())
            append(
                "Pause Music While the Device Switches (Beta)",
                action: #selector(togglePauseDuringSwitch), to: predictive
            ).state = settings.midiSetupPauseDuringSwitch ? .on : .off
            let parent = append("Switch Ahead of Track Change (Beta)")
            parent.indentationLevel = 1
            parent.submenu = predictive
            let stepUp = append(
                "Switch for the Stream Music Steps Up To (Beta)", action: #selector(toggleSwitchForStepUp)
            )
            stepUp.indentationLevel = 1
            stepUp.state = settings.midiSetupSwitchForStepUp ? .on : .off
        }

        let displayOptions = NSMenu(title: "Display Options")
        append("Show Sample Rate", action: #selector(toggleRate), to: displayOptions).state = showRate ? .on : .off
        append("Show Bit Depth", action: #selector(toggleDepth), to: displayOptions).state = showDepth ? .on : .off
        append("Display Options").submenu = displayOptions
        menu.addItem(.separator())

        let musicEvidence = NSMenu(title: "Music Evidence")
        append(
            "Automatically Read Music Panel (Beta)",
            action: #selector(toggleAutomaticPanelRead), to: musicEvidence
        ).state = settings.autoReadMusicPanel ? .on : .off
        let panelAvailable = panelTask == nil && automaticPanelTask == nil
        append(
            "Read Open Music Lossless Panel…",
            action: panelAvailable ? #selector(readMusicFormatPanel) : nil, to: musicEvidence
        )
        append(
            panelAvailable ? "Read Fresh Music Lossless Panel…" : "Reading Music Lossless Panel…",
            action: panelAvailable ? #selector(readFreshMusicFormatPanel) : nil, to: musicEvidence
        )
        musicEvidence.addItem(.separator())
        append("Accessibility Access…", action: #selector(showAccessibilityAccess), to: musicEvidence)
        append("Log Helper…", action: #selector(showLogHelper), to: musicEvidence).toolTip = MusicLogHelper.menuToolTip
        append("Music Evidence").submenu = musicEvidence

        let verification = NSMenu(title: "Verification")
        verification.addItem(NSMenuItem(
            title: profile == nil ? "No calibrated profile for the preferred device" : verifier.description,
            action: nil, keyEquivalent: ""
        ))
        if let profile {
            if profile.camera?.isValid == true {
                let camera = NSMenuItem(
                    title: "Verify DAC LEDs with Camera", action: #selector(toggleCamera), keyEquivalent: ""
                )
                camera.target = self
                camera.state = defaults.bool(forKey: "cameraVerification") ? .on : .off
                verification.addItem(camera)
            }
            if profile.microphone?.isValid == true {
                let relay = NSMenuItem(
                    title: "Confirm DAC Relay with Microphone", action: #selector(toggleRelay), keyEquivalent: ""
                )
                relay.target = self
                relay.state = defaults.bool(forKey: "relayVerification") ? .on : .off
                verification.addItem(relay)
            }
        }
        verification.addItem(NSMenuItem(
            title: "Digital sample integrity not established", action: nil, keyEquivalent: ""
        ))
        append("Verification").submenu = verification

        let diagnostics = NSMenu(title: "Advanced Diagnostics")
        if let resolution = depthResolution(for: sample) {
            let candidate = resolution.candidate.map { "\($0.rawValue)-bit" } ?? "unknown"
            let provenance = resolution.provenance.map(\.rawValue).joined(separator: ", ")
            let sources = provenance.isEmpty ? "no contributing observations" : provenance
            let prior = resolution.usedHighRatePrior ? "; high-rate prior" : ""
            append(
                "Bit-depth: 16-bit \(resolution.posterior16)% / 24-bit \(resolution.posterior24)%",
                to: diagnostics
            )
            append(
                "Correlation: \(resolution.evidenceAvailable ? "evidence" : "prior only")"
                    + " (\(candidate); \(sources)\(prior))",
                to: diagnostics
            )
            append(
                "Depth prior: 16-bit \(resolution.prior16)% / 24-bit \(resolution.prior24)%",
                to: diagnostics
            )
            for contribution in resolution.contributions {
                let candidate = contribution.candidate.map { "\($0.rawValue)-bit" } ?? "unknown"
                let ratio = contribution.likelihoodRatio.map { String(format: "%.2fx", $0) } ?? "—"
                let odds = String(format: "%+.3f", contribution.logOddsContribution)
                append(
                    "Influence: \(contribution.source) → \(candidate), "
                        + "\(contribution.strength), LR \(ratio), log-odds \(odds)",
                    to: diagnostics
                )
            }
        } else {
            append("Bit-depth: 50% / 50% (no current playback context)", to: diagnostics)
        }
        if settings.autoReadMusicPanel, let automaticPanelStatus {
            append("Automatic depth: \(automaticPanelStatus)", to: diagnostics)
        }
        append(
            "MIDI Setup Switcher: \(settings.midiSetupSwitcher ? "on" : "off")"
                + (midiSetupStatus.map { "; \($0)" } ?? ""),
            to: diagnostics
        )
        append("Preferred Device Format: \(deviceFormatText(preferred))", to: diagnostics)
        if let preferred, let rate = sample?.playback?.reportedRate {
            let depths = preferred.bitDepths(at: rate)
            append(
                "Device bit depths at \(FormatText.rate(rate)): "
                    + (depths.isEmpty ? "not switchable" : depths.map(FormatText.depth).joined(separator: ", ")),
                to: diagnostics
            )
        }
        append("Decoder feed: \(decoderFeedDescription)", to: diagnostics)
        if let upNext = upNextText() {
            append("Up Next: \(upNext)", to: diagnostics)
        }
        if let sample, sample.message != status(sample: sample) {
            append("Music: \(sample.message)", to: diagnostics)
        }
        if let resources = resourceMeter.report {
            diagnostics.addItem(.separator())
            append(resources.processorLine, to: diagnostics).toolTip = resources.explanation
            append(resources.memoryLine, to: diagnostics).toolTip = resources.explanation
        }
        diagnostics.addItem(.separator())
        append("Logs…", action: #selector(showLogs), to: diagnostics)
        append("Copy Diagnostics", action: #selector(copyDiagnostics), to: diagnostics)
        if firstTrackTraceEnabled {
            if firstTrackTrace != nil {
                append("Copy First-Track Trace (Beta)", action: #selector(copyFirstTrackTrace), to: diagnostics)
                append("Delete First-Track Trace / Stop Capture", action: #selector(deleteFirstTrackTrace), to: diagnostics)
            }
            append("Restart First-Track Capture", action: #selector(restartFirstTrackTrace), to: diagnostics)
        }
        append("Qualification Snapshot…", action: #selector(showQualificationSnapshot), to: diagnostics)
        diagnostics.addItem(.separator())
        append("Choose Authorized Local Audio…", action: #selector(chooseLocalAudio), to: diagnostics)
        if approvedFolder != nil {
            append("Stop Inspecting Local Audio Files", action: #selector(removeFolder), to: diagnostics)
        }
        let developer = NSMenu(title: "Developer Mode")
        append(
            "Developer Mode (Beta)",
            action: #selector(toggleDeveloperMode), to: developer
        ).state = settings.developerMode ? .on : .off
        developer.addItem(.separator())
        if settings.developerMode {
            if let snapshot = developerStatus {
                for line in snapshot.statusLines { append(line, to: developer) }
                developer.addItem(.separator())
                append(
                    snapshot.collector.running ? "Stop Collector" : "Start Collector",
                    action: #selector(toggleDeveloperCollector), to: developer
                )
                append("Restart Collector", action: #selector(restartDeveloperCollector), to: developer)
                append(
                    snapshot.agent.running ? "Stop Agent" : "Start Agent",
                    action: #selector(toggleDeveloperAgent), to: developer
                )
                append("Restart Agent", action: #selector(restartDeveloperAgent), to: developer)
                append("Agent Model", to: developer).submenu = agentModelMenu()
                append("Check Model Endpoint", action: #selector(checkDeveloperModel), to: developer)
                append("Open StreamWatch Report", action: #selector(openDeveloperReport), to: developer)
                append("Copy Developer Status", action: #selector(copyDeveloperStatus), to: developer)
                append("Refresh Status", action: #selector(refreshDeveloperStatusNow), to: developer)
            } else {
                append("Checking StreamWatch services…", to: developer)
                refreshDeveloperStatus(check: .localOnly)
            }
        } else {
            append("Enable Developer Mode to show and control StreamWatch services.", to: developer)
        }
        diagnostics.addItem(.separator())
        append("Developer Mode…", to: diagnostics).submenu = developer
        append("Advanced Diagnostics").submenu = diagnostics
        menu.addItem(.separator())

        append("About RateCue…", action: #selector(showAbout))
        if case let .available(release, _) = updateOutcome {
            append(UpdateCheck.menuTitle(for: release), action: #selector(showAvailableUpdate))
        }
        if updateCheckInFlight {
            append("Checking for Updates…")
        } else {
            append("Check for Updates…", action: #selector(checkForUpdates))
        }
        append("Help…", action: #selector(showHelp))
        append("Credits…", action: #selector(showCredits))
        menu.addItem(.separator())
        append("Check for Updates Automatically", action: #selector(toggleAutomaticUpdateCheck)).state =
            settings.automaticUpdateCheck ? .on : .off
        let presentation = append(
            "Presentation Mode (Keep Display Awake While Music Plays)", action: #selector(togglePresentationMode)
        )
        presentation.state = settings.presentationMode ? .on : .off
        presentation.toolTip = !settings.presentationMode ? nil
            : !automation ? "Waiting for Monitor Apple Music to be turned on."
            : displayWake.isHeld ? "Keeping the display awake." : "Music is not playing."
        let login = SMAppService.mainApp.status
        append("Launch at Login", action: #selector(toggleLogin)).state =
            login == .enabled ? .on : login == .requiresApproval ? .mixed : .off
        append("Quit RateCue", action: #selector(quit), key: "q")
    }

    @discardableResult
    func append(
        _ title: String, action: Selector? = nil, key: String = "", to targetMenu: NSMenu? = nil
    ) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
        row.target = self
        (targetMenu ?? menu).addItem(row)
        return row
    }

    func alertsStatusText() -> String {
        AlertsOutput.statusText(
            enabled: settings.keepAlertsOffOutput, decision: alertsDecision,
            alerts: alertsDeviceName, chosen: previousDevice?.name
        )
    }

    /// What plays next, by Music's decoder records: a lossless variant with its rate and depth, or a
    /// Dolby Atmos stream. Nil when the records do not say.
    func upNextText(now: Date = Date()) -> String? {
        decoderTracker.upcoming(now: now).map(upcomingText) ?? decoderTracker.upcomingDolbyAtmos(now: now)?.text
    }

    @objc func showDolbyAtmosNote() {
        alert(DolbyAtmosNote.title, detail: DolbyAtmosNote.detail)
    }

    func upcomingText(_ upcoming: DecoderLifecycleTracker.Upcoming) -> String {
        let format = FormatText.format(rate: upcoming.rate, depth: upcoming.depth)
        // A better stream Music set aside for the item, which it is expected to switch to some
        // seconds into the track. Shown whether or not the device is set for it.
        let setAside = decoderTracker.setAside(for: upcoming.lifecycle)
            .flatMap { $0.chosenRate == upcoming.rate && $0.chosenDepth == upcoming.depth ? $0 : nil }
            .map { "; Music set aside \(FormatText.format(rate: $0.rate, depth: $0.depth))" } ?? ""
        return switch (upcoming.stage, upcoming.changesCurrentItem) {
        case (.prebuffered, true): "\(format) (this track, buffering)"
        case (.prebuffered, false): "\(format) (buffered)\(setAside)"
        // What Music queued is the best variant on offer, not necessarily the one it will play.
        case (.queued, _): "≈\(format) (queued)\(setAside)"
        }
    }
}
