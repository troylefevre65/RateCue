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
        append(version.map { "RateCue \($0)" } ?? "RateCue", line: .version)
        append("Track Format: \(display.text())", line: .trackFormat)
        // Beside the format, since it is as much a part of what the track is, and no format shows it.
        if let trackMaster { append(trackMaster.menuTitle, action: #selector(showTrackMaster)) }
        append("Evidence: \(display.certainty.rawValue)", line: .evidence)
        append(
            "Detection: rate "
                + (rateDetectionMilliseconds.map { "\($0) ms" } ?? "—")
                + "; depth "
                + (depthDetectionMilliseconds.map { "\($0) ms" } ?? "—"),
            line: .detection
        )
        if automation, sample?.playback?.state == .playing, let upNext = upNextText() {
            append("Up Next: \(upNext)", line: .upNext)
        }
        append("Status: \(status(sample: sample))", line: .status)
        // Not a warning: the format shown is right. It says why a track with a lossless stream has no bit depth.
        if display.dolbyAtmos {
            append(DolbyAtmosNote.menuTitle, action: #selector(showDolbyAtmosNote))
        }
        // These lines are warnings for a listener who has RateCue set the device, and show only then.
        if let title = OtherRateSwitchers.menuTitle(for: otherSwitchers, rateCueSwitches: rateCueSwitches) {
            append(title, action: #selector(showOtherSwitcherWarning))
        }
        if let title = MusicVolume.menuTitle(for: musicVolume, rateCueSwitches: rateCueSwitches) {
            append(title, action: #selector(showMusicVolumeWarning))
        }
        if let title = MusicLevel.menuTitle(
            for: musicLevel, rateCueSwitches: rateCueSwitches, bits: levelBits(display, sample: sample)
        ) {
            append(title, action: #selector(showMusicLevelWarning))
        }
        if logHelperNotRunning {
            append(MusicLogHelper.notRunningMenuTitle, action: #selector(showLogHelper)).toolTip =
                MusicLogHelper.notRunningToolTip
        }
        if logAccessRefused {
            append(MusicLogAccess.menuTitle, action: #selector(showLogAccessOptions))
        }
        // The panel reader is on and macOS does not let RateCue reach Music's interface. After an
        // update whose signature is new this is so until the access is given again, and without
        // the line nothing says it but a reader that reads nothing.
        if settings.autoReadMusicPanel, !MusicFormatPanel.hasAccessibilityAccess {
            append(MusicFormatPanel.accessMissingMenuTitle, action: #selector(showAccessibilityAccess))
        }
        append(
            "Preferred Device: " + (preferred?.name ?? (preferredUID == nil ? "Not selected" : "Unavailable")),
            line: .preferredDevice
        )
        let active = sample?.activeOutputs ?? []
        append(
            "Active Output: " + (active.isEmpty ? "Unconfirmed" : active.map(\.name).joined(separator: ", ")),
            line: .activeOutput
        )
        menu.addItem(.separator())

        let devices = NSMenu(title: "Select Output Device")
        for device in sample?.outputs ?? [] {
            let entry = append(device.name, action: #selector(selectDevice(_:)), to: devices)
            entry.representedObject = device.uid
            entry.state = device.uid == preferredUID ? .on : .off
            entry.toolTip = MenuToolTips.device(uid: device.uid)
        }
        if devices.items.isEmpty {
            append("No output devices", line: .noOutputDevices, to: devices)
        }
        append("Select Output Device", line: .selectOutputDevice).submenu = devices
        let keepAlertsOff = append("Keep Alerts Off the Output Device", action: #selector(toggleKeepAlertsOffOutput))
        keepAlertsOff.state = settings.keepAlertsOffOutput ? .on : .off
        keepAlertsOff.toolTip = MenuToolTips.action("toggleKeepAlertsOffOutput", now: alertsStatusText())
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
            let depthRoom = append(
                DepthRoom.optionTitle, action: #selector(toggleMIDIDepthRoom), enabled: settings.midiSetupMatchBitDepth
            )
            depthRoom.indentationLevel = 2
            depthRoom.state = settings.midiSetupDepthRoom ? .on : .off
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
            let parent = append("Switch Ahead of Track Change (Beta)", line: .switchAhead)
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
        append("Show RateCue Mark", action: #selector(toggleMark), to: displayOptions).state = settings.showMark ? .on : .off
        append("Display Options", line: .displayOptions).submenu = displayOptions
        menu.addItem(.separator())

        let musicEvidence = NSMenu(title: "Music Evidence")
        append(
            "Automatically Read Music Panel (Beta)",
            action: #selector(toggleAutomaticPanelRead), to: musicEvidence
        ).state = settings.autoReadMusicPanel ? .on : .off
        let panelAvailable = panelTask == nil && automaticPanelTask == nil
        append(
            "Read Open Music Lossless Panel…",
            action: #selector(readMusicFormatPanel), enabled: panelAvailable, to: musicEvidence
        )
        append(
            panelAvailable ? "Read Fresh Music Lossless Panel…" : "Reading Music Lossless Panel…",
            action: #selector(readFreshMusicFormatPanel), enabled: panelAvailable, to: musicEvidence
        )
        musicEvidence.addItem(.separator())
        append("Accessibility Access…", action: #selector(showAccessibilityAccess), to: musicEvidence)
        append("Log Helper…", action: #selector(showLogHelper), to: musicEvidence)
        append("Music Evidence", line: .musicEvidence).submenu = musicEvidence

        let diagnostics = NSMenu(title: "Advanced Diagnostics")
        if let resolution = depthResolution(for: sample) {
            let candidate = resolution.candidate.map { "\($0.rawValue)-bit" } ?? "unknown"
            let provenance = resolution.provenance.map(\.rawValue).joined(separator: ", ")
            let sources = provenance.isEmpty ? "no contributing observations" : provenance
            let prior = resolution.usedHighRatePrior ? "; high-rate prior" : ""
            append(
                "Bit-depth: 16-bit \(resolution.posterior16)% / 24-bit \(resolution.posterior24)%",
                line: .depthEstimate, to: diagnostics
            )
            append(
                "Correlation: \(resolution.evidenceAvailable ? "evidence" : "prior only")"
                    + " (\(candidate); \(sources)\(prior))",
                line: .depthCorrelation, to: diagnostics
            )
            append(
                "Depth prior: 16-bit \(resolution.prior16)% / 24-bit \(resolution.prior24)%",
                line: .depthPrior, to: diagnostics
            )
            for contribution in resolution.contributions {
                let candidate = contribution.candidate.map { "\($0.rawValue)-bit" } ?? "unknown"
                let ratio = contribution.likelihoodRatio.map { String(format: "%.2fx", $0) } ?? "—"
                let odds = String(format: "%+.3f", contribution.logOddsContribution)
                append(
                    "Influence: \(contribution.source) → \(candidate), "
                        + "\(contribution.strength), LR \(ratio), log-odds \(odds)",
                    line: .depthInfluence, to: diagnostics
                )
            }
        } else {
            append("Bit-depth: 50% / 50% (no current playback context)", line: .depthEstimate, to: diagnostics)
        }
        if settings.autoReadMusicPanel, let automaticPanelStatus {
            append("Automatic depth: \(automaticPanelStatus)", line: .automaticDepth, to: diagnostics)
        }
        append(
            "MIDI Setup Switcher: \(settings.midiSetupSwitcher ? "on" : "off")"
                + (midiSetupStatus.map { "; \($0)" } ?? ""),
            line: .switcherStatus, to: diagnostics
        )
        append(
            "Preferred Device Format: \(deviceFormatText(preferred))", line: .preferredDeviceFormat, to: diagnostics
        )
        if let preferred, let rate = sample?.playback?.reportedRate {
            let depths = preferred.bitDepths(at: rate)
            append(
                "Device bit depths at \(FormatText.rate(rate)): "
                    + (depths.isEmpty ? "not switchable" : depths.map(FormatText.depth).joined(separator: ", ")),
                line: .deviceBitDepths, to: diagnostics
            )
        }
        append("Digital sample integrity not established", line: .sampleIntegrity, to: diagnostics)
        append("Decoder feed: \(decoderFeedDescription)", line: .decoderFeed, to: diagnostics)
        if let upNext = upNextText() {
            append("Up Next: \(upNext)", line: .upNext, to: diagnostics)
        }
        if let sample, sample.message != status(sample: sample) {
            append("Music: \(sample.message)", line: .musicMessage, to: diagnostics)
        }
        if let resources = resourceMeter.report {
            diagnostics.addItem(.separator())
            append(resources.processorLine, toolTip: resources.explanation, to: diagnostics)
            append(resources.memoryLine, toolTip: resources.explanation, to: diagnostics)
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
                for line in snapshot.statusLines { append(line, line: .developerStatus, to: developer) }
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
                append("Agent Model", line: .agentModel, to: developer).submenu = agentModelMenu()
                append("Check Model Endpoint", action: #selector(checkDeveloperModel), to: developer)
                append("Open StreamWatch Report", action: #selector(openDeveloperReport), to: developer)
                append("Open the Week's Masters", action: #selector(openDeveloperMasters), to: developer)
                append("Copy Developer Status", action: #selector(copyDeveloperStatus), to: developer)
                append("Refresh Status", action: #selector(refreshDeveloperStatusNow), to: developer)
            } else {
                append("Checking StreamWatch services…", line: .developerChecking, to: developer)
                refreshDeveloperStatus(check: .localOnly)
            }
        } else {
            append(
                "Enable Developer Mode to show and control StreamWatch services.", line: .developerOff, to: developer
            )
        }
        diagnostics.addItem(.separator())
        append("Developer Mode…", line: .developerMode, to: diagnostics).submenu = developer
        append("Advanced Diagnostics", line: .advancedDiagnostics).submenu = diagnostics
        appendRemoteHelperMenu()
        menu.addItem(.separator())

        append("About RateCue…", action: #selector(showAbout))
        if case let .available(release, _) = updateOutcome {
            append(UpdateCheck.menuTitle(for: release), action: #selector(showAvailableUpdate))
        }
        if updateCheckInFlight {
            append("Checking for Updates…", line: .checkingForUpdates)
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
        presentation.toolTip = MenuToolTips.action(
            "togglePresentationMode",
            now: !settings.presentationMode ? nil
                : !automation ? "waiting for Monitor Apple Music to be turned on"
                : displayWake.isHeld ? "keeping the display awake" : "Music is not playing"
        )
        let login = SMAppService.mainApp.status
        let loginItem = append("Launch at Login", action: #selector(toggleLogin))
        loginItem.state = login == .enabled ? .on : login == .requiresApproval ? .mixed : .off
        loginItem.toolTip = MenuToolTips.action(
            "toggleLogin",
            now: login == .requiresApproval ? "macOS is waiting for your approval under Login Items" : nil
        )
        append("Quit RateCue", action: #selector(quit), key: "q")
    }

    /// A row that starts something. What it shows when the pointer rests on it is the text `MenuToolTips`
    /// has for the action, which a row that is not enabled keeps.
    @discardableResult
    func append(
        _ title: String, action: Selector, enabled: Bool = true, key: String = "", to targetMenu: NSMenu? = nil
    ) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: key)
        row.target = self
        row.toolTip = MenuToolTips.action(NSStringFromSelector(action))
        (targetMenu ?? menu).addItem(row)
        return row
    }

    /// A row that only shows something, or opens a submenu.
    @discardableResult
    func append(_ title: String, line: MenuToolTips.Line, to targetMenu: NSMenu? = nil) -> NSMenuItem {
        append(title, toolTip: line.text, to: targetMenu)
    }

    /// A row that shows something whose explanation is worked out where its text is.
    @discardableResult
    func append(_ title: String, toolTip: String, to targetMenu: NSMenu? = nil) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        row.toolTip = toolTip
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
        let setAside = decoderTracker.setAside(forUpcoming: upcoming)
            .map { "; Music set aside \(FormatText.format(rate: $0.rate, depth: $0.depth))" } ?? ""
        return switch (upcoming.stage, upcoming.changesCurrentItem) {
        case (.prebuffered, true): "\(format) (this track, buffering)"
        case (.prebuffered, false): "\(format) (buffered)\(setAside)"
        // What Music queued is the best variant on offer, not necessarily the one it will play.
        case (.queued, _): "≈\(format) (queued)\(setAside)"
        }
    }
}
