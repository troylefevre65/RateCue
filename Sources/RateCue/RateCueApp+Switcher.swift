// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform
import RateCuePolicy

// The MIDI Setup Switcher: when the device's format is written, and the writes Switch Ahead makes
// before a track boundary, on a skip and on a step back.
extension RateCueApp {
    func considerMIDISetupSwitch(
        rate: Int, depth: Int?, source: MIDISetupEvidenceSource, boundary: TimeInterval,
        trackID: String, observedSample: PlaybackSample?, trackRate: Int? = nil
    ) {
        let attempt = MIDISetupAttempt(epoch: epoch, rate: rate, depth: depth)
        // While a predicted write stands, the device is deliberately ahead of the track that is ending.
        guard predictiveSwitch?.endingTrackID != trackID else { return }
        guard settings.midiSetupSwitcher, midiSetupAttempt != attempt,
              let sample = observedSample, sample.format == nil,
              let pid = previousMusicPID,
              let preferred = sample.preferredOutput(uid: preferredUID) else { return }
        guard midiSetupSwitchTask == nil else {
            // A write is in flight. Weigh this evidence again once it settles.
            appliedDecoderEvidence = nil
            return
        }
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: trackID, rate: rate, depth: depth, source: source,
            playbackBoundary: boundary,
            observedAt: ProcessInfo.processInfo.systemUptime,
            endpoint: preferred.endpoint, trackRate: trackRate
        )
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate,
            enabled: settings.midiSetupSwitcher,
            matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: sample.playback?.state == .playing,
            routeConfirmed: sample.route == [preferred.objectID],
            device: preferred,
            now: candidate.observedAt
        )
        func report(_ status: String) {
            guard midiSetupStatus != status else { return }
            midiSetupStatus = status
            appendLog("MIDI Setup Switcher: \(status)")
            updateButton()
        }
        let target = FormatText.format(rate: rate, depth: depth)
        switch decision.reason {
        case .ready:
            break
        case .alreadyAligned:
            midiSetupAttempt = attempt
            let device = deviceFormatText(preferred)
            if predictiveSwitch != nil || preparedLifecycle.map({ $0 == appliedDecoderEvidence?.lifecycle }) == true {
                report("Device set to \(device) ahead of the track change.")
            } else if midiSetupWritten?.trackID == trackID {
                report("Device set to \(device).")
            } else {
                report("Device already at \(device); no change needed.")
            }
            return
        case .tooLate:
            report("Switch deadline passed for \(target); late evidence was not applied.")
            return
        case .unsupportedRate:
            report("The selected device cannot be set to \(FormatText.rate(rate)).")
            return
        default:
            return
        }
        guard let request = decision.request else { return }
        midiSetupAttempt = attempt
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid,
            status: "Switching to \(request.summary) from \(source.rawValue) evidence…"
        ) { [weak self] outcome in
            guard let self, self.epoch == candidate.epoch,
                  self.previous?.playback?.trackID == candidate.trackID else { return }
            if outcome.disposition == .submitted, outcome.warning == nil {
                self.midiSetupWritten = (candidate.trackID, request.summary)
                self.midiSetupStatus = "Device set to \(request.summary)."
            } else {
                self.midiSetupStatus = outcome.warning ?? "Switch did not complete."
            }
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
            if let sample = outcome.verifiedSample {
                self.previous = sample
                self.previousDevice = sample.preferredOutput(uid: preferred.uid)
            }
        }
    }

    func deviceFormatText(_ device: OutputDevice?) -> String {
        guard let device, let rate = device.nominalRate else { return FormatText.unknown }
        return FormatText.format(rate: rate, depth: device.physicalFormat?.bitDepth)
    }

    /// Runs one guarded write off the main actor. `completion` runs only if the switcher is still enabled.
    /// With `lastPlayback`, the check before the write does not ask Music anything.
    private func startMIDISetupSwitch(
        _ request: MIDISetupSwitchRequest, candidate: MIDISetupSwitchCandidate, device preferred: OutputDevice,
        pid: pid_t, status: String, holdPlayback: Bool = false, lastPlayback: Playback? = nil,
        completion: @escaping @MainActor (MIDISetupSwitcher.Outcome) -> Void
    ) {
        midiSetupSwitchToken += 1
        let token = midiSetupSwitchToken
        midiSetupSwitchIsPredictive = candidate.source.precedesPlayback
        midiSetupSwitchHoldsPlayback = holdPlayback
        midiSetupStatus = status
        appendLog("MIDI Setup Switcher: \(status)")
        updateButton()
        let activeSettings = settings
        midiSetupSwitchTask = Task {
            let worker = Task.detached(priority: .userInitiated) {
                MIDISetupSwitcher.apply(
                    request,
                    candidate: candidate,
                    device: preferred,
                    musicPID: pid,
                    settings: activeSettings,
                    observe: {
                        if let lastPlayback {
                            return PlaybackSample.collectForSkipWrite(pid: pid, lastPlayback: lastPlayback)
                        }
                        // A write made ahead of the track change has no time for a full sample.
                        return candidate.source.precedesPlayback
                            ? PlaybackSample.collectForPredictedWrite(pid: pid, endingTrackID: candidate.trackID)
                            : PlaybackSample.collect(
                                pid: pid, automation: true, folder: nil, includeRateEstimate: true
                            )
                    },
                    stillEnabled: {
                        guard let current = try? SettingsStore().read() else { return false }
                        return current.midiSetupSwitcher && current.monitorMusic
                            && current.preferredOutputUID == preferred.uid
                    },
                    hold: holdPlayback ? .music(pid: pid, device: preferred) : nil
                )
            }
            let outcome = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            // A cancelled task may finish after a newer one started; only the current one clears the slot.
            if midiSetupSwitchToken == token {
                midiSetupSwitchTask = nil
                midiSetupSwitchIsPredictive = false
                midiSetupSwitchHoldsPlayback = false
            }
            if outcome.pausedAt != nil, outcome.resumedAt == nil {
                appendLog("MIDI Setup Switcher: Music was paused for the switch and did not start again; press Play.")
            }
            guard !Task.isCancelled, settings.midiSetupSwitcher else { return }
            completion(outcome)
            // Evidence that arrived during the write is weighed against the device as it is now.
            appliedDecoderEvidence = nil
            updateButton()
            audioRefresh.signal()
        }
    }

    /// Writes the format Music has buffered for the next track shortly before the dead-reckoned boundary,
    /// so the device is already reconfigured when that track begins.
    func considerPredictiveSwitch() {
        predictiveWakeAt = nil
        guard settings.midiSetupSwitcher, let leadMilliseconds = settings.midiSetupPredictiveLeadMilliseconds,
              automation, decoderFeedState.isRunning, midiSetupSwitchTask == nil, predictiveSwitch == nil,
              let sample = previous, sample.format == nil,
              let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID, let position = playback.position, let finish = playback.finish,
              let pid = previousMusicPID, let preferred = sample.preferredOutput(uid: preferredUID),
              let upcoming = decoderTracker.upcoming(now: Date()),
              // An item Music has already reported on its other player is not switched ahead for: the
              // write is settled by the item's first report, and that one came long before.
              upcoming.stage == .prebuffered, !upcoming.changesCurrentItem, !upcoming.reported,
              predictiveAttemptLifecycle != upcoming.lifecycle else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let timing = PredictiveSwitchTiming.evaluate(
            sampleAt: sample.at, position: position, finish: finish,
            prebufferAge: Date().timeIntervalSince(upcoming.since),
            lead: Double(leadMilliseconds) / 1_000, now: now
        )
        switch timing {
        case .implausible:
            return
        case let .wait(until):
            predictiveWakeAt = until
            return
        case .missed:
            predictiveAttemptLifecycle = upcoming.lifecycle
            return
        case let .fire(boundary):
            startPredictedWrite(
                of: upcoming, endingTrackID: trackID, sample: sample, preferred: preferred, pid: pid,
                leadMilliseconds: leadMilliseconds, boundary: boundary, now: now
            )
        }
    }

    /// Music logs a skip to the next item about 200 ms before that item starts, whether the skip was made
    /// in its window or reached it from elsewhere. With Switch Ahead on, the format Music queued or
    /// buffered for the item is written at once, so the device changes as the item starts. A decoder
    /// report would change it half a second into the track.
    func considerSkipSwitch(requestedAt: Date, origin: TransportCommandWatch.Origin) {
        let now = ProcessInfo.processInfo.systemUptime
        let commandAge = Date().timeIntervalSince(requestedAt)
        guard let context = commandWriteContext(recordAge: commandAge, now: now),
              let upcoming = decoderTracker.upcoming(now: Date()), !upcoming.changesCurrentItem,
              !upcoming.reported else { return }
        let skipAt = now - max(0, commandAge)
        startPredictedWrite(
            of: upcoming, endingTrackID: context.trackID, sample: context.sample, preferred: context.preferred,
            pid: context.pid, leadMilliseconds: context.leadMilliseconds,
            boundary: skipAt + SkipSwitch.expectedStartDelay, now: now, command: (.skip, skipAt, origin)
        )
    }

    /// Music logs a step back. When that goes to the item before, and not to the start of the item
    /// playing, Music makes a new item, logs the variant it queues for it about 400 ms after the command,
    /// and starts it some 300 ms after that. With Switch Ahead on, that format is written as soon as it
    /// is logged, so the device changes before the item starts.
    func considerBackSwitch(
        queued event: MusicDecoderEvent, requestedAt backAt: TimeInterval, origin: TransportCommandWatch.Origin
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let queueingAge = Date().timeIntervalSince(event.at)
        guard let context = commandWriteContext(recordAge: queueingAge, now: now),
              decoderTracker.isNewlyQueued(event.lifecycle),
              let upcoming = decoderTracker.upcoming(now: Date()), upcoming.stage == .queued,
              upcoming.lifecycle == event.lifecycle else { return }
        let queuedAt = now - max(0, queueingAge)
        startPredictedWrite(
            of: upcoming, endingTrackID: context.trackID, sample: context.sample, preferred: context.preferred,
            pid: context.pid, leadMilliseconds: context.leadMilliseconds,
            boundary: queuedAt + SkipSwitch.expectedStartDelayAfterQueueing, now: now,
            command: (.back, backAt, origin)
        )
    }

    /// What a write made on one of Music's transport commands needs: Switch Ahead on, no other write in
    /// flight or standing, a record that arrived in time, and a recent sample of Music playing.
    private func commandWriteContext(recordAge: TimeInterval, now: TimeInterval) -> (
        sample: PlaybackSample, trackID: String, pid: pid_t, preferred: OutputDevice, leadMilliseconds: Int
    )? {
        guard settings.midiSetupSwitcher, let leadMilliseconds = settings.midiSetupPredictiveLeadMilliseconds,
              automation, decoderFeedState.isRunning, midiSetupSwitchTask == nil, predictiveSwitch == nil,
              let sample = previous, sample.format == nil,
              let playback = sample.playback, playback.state == .playing, let trackID = playback.trackID,
              let pid = previousMusicPID, let preferred = sample.preferredOutput(uid: preferredUID),
              SkipSwitch.isActionable(commandAge: recordAge, sampleAge: now - sample.at) else { return nil }
        return (sample, trackID, pid, preferred, leadMilliseconds)
    }

    private enum TransportCommand { case skip, back }

    /// Starts a write of the format expected for the next item, before that item plays: at the predicted
    /// end of the current track, or, with `command`, when Music was told to skip or to go back. Returns
    /// whether a write was started; none is needed when the device already has the format.
    @discardableResult
    private func startPredictedWrite(
        of upcoming: DecoderLifecycleTracker.Upcoming, endingTrackID trackID: String, sample: PlaybackSample,
        preferred: OutputDevice, pid: pid_t, leadMilliseconds: Int, boundary: TimeInterval, now: TimeInterval,
        command: (kind: TransportCommand, at: TimeInterval, origin: TransportCommandWatch.Origin)? = nil
    ) -> Bool {
        // The mark keeps the loop from trying a predicted boundary again on every pass. A command is a new
        // occasion each time: an item that needed no write on one skip may need one on the next, and a
        // write in flight or standing is already refused by `commandWriteContext`.
        if command == nil { predictiveAttemptLifecycle = upcoming.lifecycle }
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: trackID, rate: upcoming.rate, depth: upcoming.depth, source: .prebuffer,
            playbackBoundary: now, observedAt: now, endpoint: preferred.endpoint
        )
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: true, routeConfirmed: sample.route == [preferred.objectID], device: preferred, now: now
        )
        // Nothing to do when the next track plays in the format the device already has.
        guard decision.reason == .ready, let request = decision.request,
              let previousRate = preferred.nominalRate else { return false }
        let lifecycle = upcoming.lifecycle
        let early = Int(((boundary - now) * 1_000).rounded())
        var timing = MenuDiagnosticsSnapshot.PredictedSwitch(
            decidedAt: Date(), leadMilliseconds: leadMilliseconds,
            predictedRateHz: upcoming.rate, predictedBitDepth: upcoming.depth,
            deviceRateHzBefore: previousRate, deviceBitDepthBefore: preferred.physicalFormat?.bitDepth,
            sampleAgeMilliseconds: MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: sample.at, to: now),
            predictedBoundaryMilliseconds: early
        )
        let status: String
        timing.commandOrigin = command?.origin.rawValue
        // The log names no sender. A command its window did not log reached Music from somewhere else.
        let from = command?.origin == .elsewhere ? " from outside its window" : ""
        switch command {
        case let (.skip, at, _)?:
            timing.skipMilliseconds = MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: now, to: at)
            status = "Preparing \(request.summary) for the track skipped to, "
                + "\(MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: at, to: now)) ms after Music logged the skip\(from)…"
        case let (.back, at, _)?:
            timing.backMilliseconds = MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: now, to: at)
            status = "Preparing \(request.summary) for the track gone back to, "
                + "\(MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: at, to: now)) ms after Music logged the step back\(from)…"
        case nil:
            status = "Preparing \(request.summary) for the next track, \(early) ms before its predicted start…"
        }
        predictedSwitchRecord = PredictedSwitchRecord(timing: timing, lifecycle: lifecycle, decidedUptime: now)
        // Music answers nothing between a skip or a step back and the start of the item it goes to: asked
        // to pause, it pauses that item a tenth of a second in. Such a write therefore neither pauses Music
        // nor reads it again.
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid, status: status,
            holdPlayback: command == nil && settings.midiSetupPauseDuringSwitch,
            lastPlayback: command == nil ? nil : sample.playback
        ) { [weak self] outcome in
            guard let self else { return }
            if self.predictedSwitchRecord?.decidedUptime == now {
                self.predictedSwitchRecord?.timing.note(outcome, decidedUptime: now)
                // A write that completed is logged once the next track settles it.
                if self.predictedSwitchRecord?.timing.isPending == false { self.logPredictedSwitchTiming() }
            }
            if outcome.disposition == .submitted, outcome.warning == nil {
                self.predictiveSwitch = PredictiveSwitch(
                    lifecycle: lifecycle, endingTrackID: trackID, boundary: boundary, firedAt: now,
                    previousRate: previousRate, previousDepth: preferred.physicalFormat?.bitDepth,
                    summary: request.summary
                )
                self.midiSetupStatus = "Prepared \(request.summary) ahead of the next track; awaiting its decoder report."
            } else {
                self.midiSetupStatus = "Predicted switch did not complete: "
                    + (outcome.warning ?? "the write was not accepted.")
            }
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
        }
        return true
    }

    /// Settles a predicted write: the predicted item began, another track took over, or the current
    /// track kept playing and the device goes back to what it was.
    func resolvePredictiveSwitch() {
        notePredictedDecoderReport()
        guard let pending = predictiveSwitch, midiSetupSwitchTask == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard settings.midiSetupSwitcher, automation else {
            predictiveSwitch = nil
            settlePredictedSwitch("cancelled")
            return
        }
        if let report = decoderTracker.firstReport(of: pending.lifecycle) {
            predictiveSwitch = nil
            preparedLifecycle = pending.lifecycle
            let offset = Int(((now - max(0, Date().timeIntervalSince(report.at)) - pending.firedAt) * 1_000).rounded())
            let reported = FormatText.format(rate: report.rate, depth: report.depth)
            appendLog(
                "MIDI Setup Switcher: predicted track began \(offset) ms after the decision to write; "
                    + "decoder reports \(reported), prepared \(pending.summary)"
            )
            if let timing = predictedSwitchRecord?.timing {
                settlePredictedSwitch(predictedOutcome(of: report, for: timing))
            }
            return
        }
        guard let sample = previous, let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID else { return }
        guard trackID == pending.endingTrackID else {
            // Another track is showing; its own decoder report decides what the device needs.
            predictiveSwitch = nil
            settlePredictedSwitch("superseded")
            return
        }
        let farFromEnd = now > pending.firedAt + 1
            && (playback.finish.flatMap { finish in playback.position.map { finish - $0 > 1.5 } } ?? false)
        guard farFromEnd || now > pending.boundary + 4 else { return }
        predictiveSwitch = nil
        settlePredictedSwitch("trackChangeDidNotHappen")
        guard let pid = previousMusicPID, let preferred = sample.preferredOutput(uid: preferredUID) else { return }
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: trackID, rate: pending.previousRate, depth: pending.previousDepth,
            source: .prebuffer, playbackBoundary: now, observedAt: now, endpoint: preferred.endpoint
        )
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: true, routeConfirmed: sample.route == [preferred.objectID], device: preferred, now: now
        )
        guard decision.reason == .ready, let request = decision.request else {
            midiSetupStatus = "The predicted track change did not happen."
            appendLog("MIDI Setup Switcher: \(midiSetupStatus!)")
            return
        }
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid,
            status: "The predicted track change did not happen; restoring \(request.summary)…"
        ) { [weak self] outcome in
            guard let self else { return }
            self.midiSetupStatus = outcome.disposition == .submitted && outcome.warning == nil
                ? "Restored \(request.summary) after a predicted track change did not happen."
                : "Could not restore \(request.summary): " + (outcome.warning ?? "the write was not accepted.")
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
        }
    }

    /// Adds the next track's decoder report to the timing record, whether or not the write completed.
    private func notePredictedDecoderReport() {
        guard let record = predictedSwitchRecord, record.timing.decoderReportMilliseconds == nil,
              let report = decoderTracker.firstReport(of: record.lifecycle) else { return }
        let reportUptime = ProcessInfo.processInfo.systemUptime - max(0, Date().timeIntervalSince(report.at))
        predictedSwitchRecord?.timing.decoderReportMilliseconds =
            MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: record.decidedUptime, to: reportUptime)
        guard !record.timing.isPending else { return }
        // Music can show the next track before its decoder report arrives; the report still settles it.
        if record.timing.outcome == "superseded" {
            predictedSwitchRecord?.timing.outcome = predictedOutcome(of: report, for: record.timing)
        }
        // A write that did not complete has no later moment at which to log its timing.
        logPredictedSwitchTiming()
    }

    private func predictedOutcome(
        of report: DecoderLifecycleTracker.Stamp, for timing: MenuDiagnosticsSnapshot.PredictedSwitch
    ) -> String {
        report.rate == timing.predictedRateHz && report.depth == timing.predictedBitDepth
            ? "confirmed" : "differentFormat"
    }

    /// Closes the timing record of a predicted write that is still open.
    func settlePredictedSwitch(_ outcome: String) {
        guard predictedSwitchRecord?.timing.isPending == true else { return }
        predictedSwitchRecord?.timing.outcome = outcome
        logPredictedSwitchTiming()
    }

    private func logPredictedSwitchTiming() {
        guard let timing = predictedSwitchRecord?.timing else { return }
        appendLog("MIDI Setup Switcher: predicted switch timing: \(timing.timingText)")
    }
}
