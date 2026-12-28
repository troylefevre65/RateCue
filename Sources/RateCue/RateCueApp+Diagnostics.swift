// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform
import RateCuePolicy

// What the app reports about itself: the first-track trace, the snapshot the command line and the
// MCP helper read, Copy Diagnostics, the log and the qualification snapshot.
extension RateCueApp {
    /// Records the existing alignment state when it changes; it never influences that state.
    func traceAlignment() {
        guard firstTrackTrace != nil else { return }
        let state: FirstTrackTrace.Alignment = switch model.state {
        case .idle: .idle
        case .unavailable: .unavailable
        case .unknown: .unknown
        case .unsupportedRoute: .unsupportedRoute
        case .monitorOnly: .monitorOnly
        case .unsupportedRate: .unsupportedRate
        case .unavailableReadback: .unavailableReadback
        case .off: .off
        case .aligning: .aligning
        case .aligned: .aligned
        case .failed: .failed
        case .drift: .drift
        }
        let target = currentFormat.rate.flatMap { (1...768_000).contains($0) ? $0 : nil }
        let signature = "\(state.rawValue)|\(target ?? 0)|\(epoch.playback)|\(epoch.route)"
        guard signature != tracedAlignment else { return }
        tracedAlignment = signature
        trace(.alignment, epoch: epoch, alignmentState: state, targetRateHz: target)
    }

    func traceSample(
        _ sample: PlaybackSample, availableAt: TimeInterval,
        disposition: FirstTrackTrace.Disposition, trackChanged: Bool, processChanged: Bool
    ) {
        guard let recorder = firstTrackTrace else { return }
        let state = sample.playback.flatMap { FirstTrackTrace.State(rawValue: $0.state.rawValue) } ?? .unavailable
        trace(
            .sample, epoch: epoch, collectionStartMilliseconds: recorder.milliseconds(at: sample.at),
            availableAtMilliseconds: recorder.milliseconds(at: availableAt),
            state: state, disposition: disposition, reportedRateHz: sample.playback?.reportedRate,
            trackChanged: trackChanged, processChanged: processChanged
        )
    }

    func trace(
        _ kind: FirstTrackTrace.Kind, epoch: Epoch, collectionStartMilliseconds: Int? = nil,
        availableAtMilliseconds: Int? = nil,
        state: FirstTrackTrace.State? = nil, disposition: FirstTrackTrace.Disposition? = nil,
        reportedRateHz: Int? = nil, trackChanged: Bool? = nil, processChanged: Bool? = nil, attempt: Int? = nil,
        probeOutcome: FirstTrackTrace.ProbeOutcome? = nil, parsedEventCount: Int? = nil,
        eligibleEventCount: Int? = nil, selectedLogWallOffsetMilliseconds: Int? = nil,
        depth: Int? = nil, depthSource: FirstTrackTrace.DepthSource? = nil,
        alignmentState: FirstTrackTrace.Alignment? = nil, targetRateHz: Int? = nil
    ) {
        guard let recorder = firstTrackTrace else { return }
        firstTrackTrace?.append(.init(
            kind: kind, atMilliseconds: recorder.milliseconds(at: ProcessInfo.processInfo.systemUptime),
            playbackGeneration: Int(epoch.playback), routeGeneration: Int(epoch.route),
            collectionStartMilliseconds: collectionStartMilliseconds, availableAtMilliseconds: availableAtMilliseconds,
            state: state,
            disposition: disposition, reportedRateHz: reportedRateHz, trackChanged: trackChanged,
            processChanged: processChanged,
            attempt: attempt, probeOutcome: probeOutcome, parsedEventCount: parsedEventCount,
            eligibleEventCount: eligibleEventCount,
            selectedLogWallOffsetMilliseconds: selectedLogWallOffsetMilliseconds,
            depth: depth, depthSource: depthSource, alignmentState: alignmentState, targetRateHz: targetRateHz
        ))
    }

    func publishMenuDiagnostics(display: FormatDisplay, title: String) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastMenuDiagnosticsAt >= 0.25 else { return }
        lastMenuDiagnosticsAt = now
        let resolution = depthResolution(for: previous)
        let snapshot = MenuDiagnosticsSnapshot(
            snapshotAt: Date(),
            processIdentifier: ProcessInfo.processInfo.processIdentifier,
            menuTitle: title,
            certainty: display.certaintyForOthers(monitoring: automation, refused: previous?.refused == true),
            correlationScore: resolution?.score ?? 0,
            correlatedDepth: resolution?.candidate?.rawValue,
            correlationConflict: resolution?.conflict ?? false,
            usedHighRatePrior: resolution?.usedHighRatePrior ?? false,
            correlationProvenance: resolution?.provenance.map(\.rawValue) ?? [],
            playbackState: previous?.playback?.state.rawValue,
            automaticPanelStatus: automaticPanelStatus,
            logEvidenceStatus: logEvidenceStatus,
            mostLikelyDepth: (resolution?.posterior24 ?? 50) > (resolution?.posterior16 ?? 50) ? 24 : 16,
            publicationStatus: {
                guard let resolution else { return "noContext" }
                if resolution.candidate != nil { return "published" }
                if resolution.conflict { return "withheldForConflict" }
                if !resolution.evidenceAvailable { return "priorOnly" }
                return "belowNinetyPercentThreshold"
            }(),
            posterior16: resolution?.posterior16 ?? 50,
            posterior24: resolution?.posterior24 ?? 50,
            evidenceAvailable: resolution?.evidenceAvailable ?? false,
            correlationModelVersion: resolution?.modelVersion ?? 1,
            prior16: resolution?.prior16 ?? 50,
            prior24: resolution?.prior24 ?? 50,
            unroundedProbability24: resolution?.unroundedProbability24 ?? 0.5,
            contributions: resolution?.contributions.map {
                MenuDiagnosticsSnapshot.Contribution(
                    source: $0.source,
                    candidate: $0.candidate?.rawValue,
                    strength: $0.strength,
                    likelihoodRatio: $0.likelihoodRatio,
                    logOddsContribution: $0.logOddsContribution
                )
            } ?? [],
            rateDetectionMilliseconds: rateDetectionMilliseconds,
            depthDetectionMilliseconds: depthDetectionMilliseconds,
            decoderFeed: {
                switch decoderFeedState {
                case .stopped: "off"
                case .running: "live"
                case .retrying: "retrying"
                }
            }(),
            upcoming: decoderTracker.upcoming(now: Date()).map { upcoming in
                MenuDiagnosticsSnapshot.Upcoming(
                    stage: upcoming.stage.rawValue, rateHz: upcoming.rate, bitDepth: upcoming.depth,
                    changesCurrentItem: upcoming.changesCurrentItem,
                    // What the Up Next line says after "Music set aside".
                    setAside: decoderTracker.setAside(forUpcoming: upcoming).map {
                        .init(rateHz: $0.rate, bitDepth: $0.depth)
                    }
                )
            },
            deviceRateHz: previousDevice?.nominalRate,
            deviceBitDepth: previousDevice?.physicalFormat?.bitDepth,
            midiSetupStatus: midiSetupStatus,
            displayRateHz: display.format.rate,
            displayBitDepth: display.format.depth,
            displayLossy: display.lossy,
            certaintyLevel: display.certainty.level,
            predictedSwitch: predictedSwitchRecord?.timing,
            displayKeptAwake: displayWake.isHeld,
            otherRateSwitchers: otherSwitchers,
            resourceUse: resourceMeter.report,
            trackKind: currentTrackKind?.kind,
            availableUpdateVersion: {
                guard case let .available(release, _) = updateOutcome else { return nil }
                return release.version.description
            }(),
            alertsOnOutputDevice: alertsOnOutputDevice,
            filePlayerCodec: currentFilePlayerCue?.codec,
            musicVolume: musicVolume,
            soundCheckLevel: MusicLevel.percent(musicLevel ?? pausedMusicLevel),
            bitsKept: levelBits(display, sample: previous)?.kept,
            master: trackMaster,
            switchesDevice: rateCueSwitches,
            labelFromEarlierRun: display.certainty == .decoderConfirmed && confirmationRestsOnKeptLabel,
            keptStreamLabels: keptLabelsReport,
            logHelper: decoderFeedUsesHelper ? logHelperWatch.daemon.map { $0.isRunning ? "running" : "notRunning" } : nil,
            displayDolbyAtmos: display.dolbyAtmos,
            upcomingDolbyAtmos: decoderTracker.upcomingDolbyAtmos(now: Date())?.stage.rawValue,
            // The device is ahead of the track on purpose while this wait is under way.
            stepUpWait: stepUpWait.map { MenuDiagnosticsSnapshot.StepUp($0) },
            // And it is left as it was while Music plays a lossy stream it dropped the track to.
            droppedFrom: display.lossy && !display.dolbyAtmos
                ? streamDroppedFrom.flatMap { from in from.depth.map { .init(rateHz: from.rate, bitDepth: $0) } }
                : nil,
            // And, by an option, it has more bits than the track where Music changes the level of its tracks.
            depthRoom: hasDepthRoom(display) ? true : nil,
            deviceMatch: deviceMatch(display, sample: previous),
            pausedForErrorAt: musicErrorPause.at
        )
        let stepUpSignature = "\(snapshot.upcoming?.setAside.map { "\($0.rateHz):\($0.bitDepth)" } ?? "")|"
            + (snapshot.stepUpWait.map {
                "\($0.rateHz):\($0.bitDepth):\($0.startsAtRateHz):\($0.startsAtBitDepth ?? 0)|"
            } ?? "|")
            + (snapshot.droppedFrom.map { "\($0.rateHz):\($0.bitDepth)|" } ?? "|")
        let dolbyAtmosSignature = "\(snapshot.displayDolbyAtmos ?? false)|\(snapshot.upcomingDolbyAtmos ?? "")|"
            + "\(snapshot.depthRoom ?? false)|\(snapshot.deviceMatchText ?? "")|"
            + "\(snapshot.pausedForErrorAt?.timeIntervalSince1970 ?? 0)|"
            + "\(snapshot.bitsKept ?? 0)|\(snapshot.masterLoudness ?? 0)|\(snapshot.masterTruePeak ?? 0)|"
        let signature = "\(snapshot.menuTitle)|\(snapshot.certainty)|\(snapshot.posterior16)|\(snapshot.posterior24)|"
            + "\(displayWake.isHeld)|\(otherSwitchers.joined(separator: ","))|"
            + "\(alertsOnOutputDevice.map(String.init) ?? "")|\(musicVolume ?? -1)|\(snapshot.soundCheckLevel ?? -1)|"
            + "\(snapshot.evidenceAvailable)|\(snapshot.correlationConflict)|\(snapshot.publicationStatus)|"
            + "\(snapshot.correlationProvenance.joined(separator: ","))|"
            + "\(snapshot.automaticPanelStatus ?? "")|\(snapshot.logEvidenceStatus)|"
            + "\(snapshot.playbackState ?? "")|"
            + "\(snapshot.rateDetectionMilliseconds ?? -1)|\(snapshot.depthDetectionMilliseconds ?? -1)|"
            + "\(snapshot.decoderFeed ?? "")|\(snapshot.upcoming?.stage ?? "")|\(snapshot.upcoming?.rateHz ?? 0)|"
            + "\(snapshot.upcoming?.bitDepth ?? 0)|\(snapshot.deviceRateHz ?? 0)|\(snapshot.deviceBitDepth ?? 0)|"
            + "\(snapshot.midiSetupStatus ?? "")|\(snapshot.trackKind ?? "")|\(snapshot.availableUpdateVersion ?? "")|"
            + "\(snapshot.filePlayerCodec ?? "")|"
            + "\(rateCueSwitches)|\(snapshot.labelFromEarlierRun ?? false)|"
            + "\(snapshot.keptStreamLabels.map { "\($0.items):\($0.use)" } ?? "")|\(snapshot.logHelper ?? "")|"
            + dolbyAtmosSignature
            + stepUpSignature
            + "\(snapshot.predictedSwitch.map { "\($0.decidedAt.timeIntervalSince1970):\($0.timingText)" } ?? "")|"
            + "\(snapshot.contributions.map { "\($0.source):\($0.candidate ?? 0):\($0.logOddsContribution)" }.joined(separator: ","))"
        guard signature != lastMenuDiagnosticsSignature || now - lastMenuDiagnosticsWriteAt >= 2 else { return }
        do {
            try menuDiagnostics.write(snapshot)
            lastMenuDiagnosticsSignature = signature
            lastMenuDiagnosticsWriteAt = now
            menuDiagnosticsError = nil
        } catch {
            let message = error.localizedDescription
            if menuDiagnosticsError != message {
                appendLog("Could not publish menu diagnostics: \(message)")
                menuDiagnosticsError = message
            }
        }
    }

    @objc func showLogs() {
        alert("RateCue session diagnostics", detail: logs.isEmpty ? "No events yet." : logs.suffix(16).joined(separator: "\n"))
    }

    private func depthDiagnosticText() -> String {
        guard let resolution = depthResolution(for: previous) else { return "unavailable" }
        let contributions = resolution.contributions.map { contribution in
            let candidate = contribution.candidate.map { "\($0.rawValue)-bit" } ?? "unknown"
            let ratio = contribution.likelihoodRatio.map { String(format: "%.2fx", $0) } ?? "—"
            let odds = String(format: "%+.3f", contribution.logOddsContribution)
            return "\(contribution.source): \(candidate), \(contribution.strength), LR \(ratio), log-odds \(odds)"
        }.joined(separator: "; ")
        let mostLikely = resolution.posterior16 == resolution.posterior24
            ? "tied"
            : resolution.posterior16 > resolution.posterior24 ? "16-bit" : "24-bit"
        let candidate = if let candidate = resolution.candidate {
            "\(candidate.rawValue)-bit"
        } else if resolution.conflict {
            "withheld (conflict)"
        } else if !resolution.evidenceAvailable {
            "withheld (prior only)"
        } else {
            "withheld (below 90%)"
        }
        return "16-bit \(resolution.posterior16)% / 24-bit \(resolution.posterior24)%; "
            + "model \(resolution.modelVersion); most likely \(mostLikely); candidate \(candidate); "
            + "conflict \(resolution.conflict); evidence available \(resolution.evidenceAvailable); "
            + "prior \(resolution.prior16)/\(resolution.prior24); contributions: \(contributions)"
    }

    @objc func deleteFirstTrackTrace() {
        if firstTrackTrace != nil { appendLog("First-track capture stopped; its buffer was dropped") }
        firstTrackTrace = nil
    }

    /// Drops any buffered trace and waits for the next accepted playing sample.
    @objc func restartFirstTrackTrace() {
        guard firstTrackTraceEnabled else { return }
        appendLog("First-track capture restarted; waiting for playback")
        firstTrackTrace = FirstTrackTraceRecorder(startedAt: ProcessInfo.processInfo.systemUptime, wallStart: Date())
        tracedDisplay = nil
        tracedAlignment = nil
    }

    @objc func copyFirstTrackTrace() {
        guard let recorder = firstTrackTrace else { return }
        do {
            let data = try recorder.snapshot(at: ProcessInfo.processInfo.systemUptime).encoded()
            guard let text = String(data: data, encoding: .utf8) else { return }
            NSPasteboard.general.clearContents()
            if !NSPasteboard.general.setString(text, forType: .string) {
                alert("Could not copy first-track trace", detail: "The clipboard could not accept the trace.")
            }
        } catch {
            alert("Could not export first-track trace", detail: "The bounded trace failed validation.")
        }
    }

    func diagnosticsText() -> String {
        let display = formatDisplay()
        return """
            Track format: \(display.text())
            Evidence: \(display.certainty.rawValue)
            Rate detection: \(rateDetectionMilliseconds.map { "\($0) ms" } ?? "—")
            Depth detection: \(depthDetectionMilliseconds.map { "\($0) ms" } ?? "—")
            Bit-depth posterior: \(depthDiagnosticText())
            Music monitoring: \(automation ? "on" : "off")
            Accessibility access: \(accessibilityAccessText)
            Automatic panel reading: \(settings.autoReadMusicPanel ? "on" : "off")
            Automatic depth: \(automaticPanelStatus ?? "No automatic check result")
            MIDI Setup Switcher: \(settings.midiSetupSwitcher ? "on" : "off")\(midiSetupStatus.map { "; \($0)" } ?? "")
            Match bit depth: \(settings.midiSetupMatchBitDepth ? "on" : "off")
            At least \(DepthRoom.bitDepth) bits when Music changes the level: \(settings.midiSetupDepthRoom ? "on" : "off")
            Switch ahead of track change: \(settings.midiSetupPredictiveLeadMilliseconds.map { "\($0) ms early" } ?? "off")
            Pause Music while the device switches: \(settings.midiSetupPauseDuringSwitch ? "on" : "off")
            Switch for the stream Music steps up to: \(stepUpDiagnosticText)
            Last predicted switch: \(predictedSwitchRecord?.timing.timingText ?? "none")
            Preferred device format: \(deviceFormatText(previousDevice))
            Decoder feed: \(decoderFeedDescription)
            Log helper: \(MusicLogHelper.briefStatus())\(logHelperWatch.daemon.map { "; service \($0.text)" } ?? "")
            Up next: \(upNextText() ?? "unknown")
            Decoder evidence: \(logEvidenceStatus)
            Kept stream labels: \(keptLabelsDescription)
            Track kind: \(currentTrackKind?.statusText ?? "not read; it is read when a track has no decoder report")
            File player: \(currentFilePlayerCue?.statusText ?? "no report in use; one is used when Music gives no rate for a track")
            Presentation Mode: \(settings.presentationMode ? "on" : "off")\(displayWake.isHeld ? "; keeping the display awake" : "")
            Keep alerts off the output device: \(alertsStatusText())
            Other rate switchers running: \(otherSwitchers.isEmpty ? "none" : otherSwitchers.joined(separator: ", "))
            Music digital volume: \(MusicVolume.diagnosticsText(musicVolume))
            Level of the track, by Music's Sound Check: \(MusicLevel.diagnosticsText(musicLevel ?? pausedMusicLevel))
            Bits of the track at the device: \(levelBits(formatDisplay(), sample: previous)?.text ?? "not known")
            Master of the track: \(TrackMaster.diagnosticsText(trackMaster))
            \((resourceMeter.report?.diagnosticsLines ?? ["Processor and memory: no reading"]).joined(separator: "\n"))
            Status: \(status(sample: previous))
            """
    }

    @objc func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString(diagnosticsText(), forType: .string) {
            alert("Could not copy diagnostics", detail: "The clipboard could not accept the diagnostic text.")
        }
    }

    func qualificationSnapshot() -> QualificationSnapshot {
        let sample = appliedPreferenceGeneration == preferenceGeneration ? previous : nil
        let outputs = sample?.activeOutputs ?? []
        return QualificationSnapshot(
            status: sample == nil ? "No current observation" : status(sample: sample),
            music: sample?.message ?? "No observation yet",
            observationAgeMilliseconds: sample.map { Int(max(0, ProcessInfo.processInfo.systemUptime - $0.at) * 1_000) },
            playbackState: sample?.playback?.state.rawValue,
            activeOutputs: outputs.map(\.name), sourceRateHz: sample == nil ? nil : currentFormat.rate,
            sourceBitDepth: sample == nil ? nil : currentFormat.depth,
            preferredDeviceRateHz: sample == nil ? nil : previousDevice?.nominalRate,
            autoSwitchEnabled: automatic
        )
    }

    @objc func showQualificationSnapshot() {
        let snapshot = qualificationSnapshot()
        let route = snapshot.activeOutputs.isEmpty ? "Unconfirmed" : snapshot.activeOutputs.joined(separator: ", ")
        let rate = snapshot.sourceRateHz.map(FormatText.rate) ?? "Unknown"
        let depth = snapshot.sourceBitDepth.map(FormatText.depth) ?? "Unknown"
        let deviceRate = snapshot.preferredDeviceRateHz.map(FormatText.rate) ?? "Unknown"
        let text = """
            Status: \(snapshot.status)
            Music: \(snapshot.music)
            Active Output: \(route)
            Source Rate / Bit Depth: \(rate) / \(depth)
            Preferred Device Rate: \(deviceRate)
            """
        let prompt = NSAlert()
        prompt.messageText = "RateCue qualification snapshot"
        prompt.informativeText = text
        prompt.addButton(withTitle: "Done")
        prompt.addButton(withTitle: "Copy")
        prompt.addButton(withTitle: "Save JSON…")
        NSApp.activate()
        switch prompt.runModal() {
        case .alertSecondButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .alertThirdButtonReturn:
            saveQualificationSnapshot(snapshot)
        default:
            break
        }
    }

    private func saveQualificationSnapshot(_ snapshot: QualificationSnapshot) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "RateCue-qualification.json"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(snapshot).write(to: url, options: .atomic)
            } catch {
                self?.alert("Could not save qualification snapshot", detail: error.localizedDescription)
            }
        }
    }
}
