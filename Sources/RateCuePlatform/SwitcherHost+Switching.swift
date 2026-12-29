// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os
import RateCuePolicy

/// One of Music's transport commands that a write is made on.
private enum TransportCommand { case skip, back }

// The MIDI Setup Switcher: when the device's format is written, and the writes Switch Ahead makes
// before a track boundary, on a skip and on a step back.
extension SwitcherHost {
    /// `lifecycle` is the item a decoder report is of. With Switch for the Stream Music Steps Up To, an
    /// item that began in a lesser stream than the best Music listed for it is given the device format
    /// of the best one, for as long as `StepUpWait` allows. `streamDropped` is true for a report of the
    /// lossy stream Music dropped the track to from a lossless one: the device is then left as it is.
    public func considerMIDISetupSwitch(
        rate reportedRate: Int, depth reportedDepth: Int?, source: MIDISetupEvidenceSource, boundary: TimeInterval,
        trackID: String, observedSample: PlaybackSample?, trackRate: Int? = nil, lifecycle: String? = nil,
        streamDropped: Bool = false
    ) {
        // While a predicted write stands, the device is deliberately ahead of the track that is ending.
        if let pending = predictiveSwitch, pending.endingTrackID == trackID {
            // Unless that track has begun anew since, as after a skip taken back before the next one was
            // heard. Its own decoder report decides then, as it does for another track.
            let decidedAt = wallClock.addingTimeInterval(pending.firedAt - uptime)
            guard let lifecycle, lifecycle != pending.lifecycle,
                  decoderTracker.began(lifecycle, madeAfter: decidedAt) else { return }
            predictiveSwitch = nil
            settlePredictedSwitch("superseded")
        }
        guard settings.midiSetupSwitcher,
              let sample = observedSample, sample.format == nil,
              let pid = previousMusicPID,
              let preferred = sample.preferredOutput(uid: preferredUID) else { return }
        let wait = source == .decoder
            ? lifecycle.flatMap {
                stepUpWait(for: $0, rate: reportedRate, depth: reportedDepth, device: preferred, trackID: trackID)
            }
            : nil
        let rate = wait?.rate ?? reportedRate
        let depth = wait.map { Optional($0.depth) } ?? reportedDepth
        // Music's track rate is that of the stream the item began in, not of the one the device is given.
        let trackRate = wait == nil ? trackRate : trackRate ?? reportedRate
        let began = FormatText.format(rate: reportedRate, depth: reportedDepth)
        let attempt = MIDISetupAttempt(epoch: epoch, rate: rate, depth: depth, at: wallClock)
        let stream = lifecycle.map { ItemStream(lifecycle: $0, rate: reportedRate, depth: reportedDepth) }
        // A track that the listener left in its first moments and came back to at once is in the same epoch, since its
        // position has hardly moved. Music has made another item for it, and what was done for the one before says
        // nothing of the device now.
        let isAnotherGo = midiSetupAttempt.flatMap { last in
            lifecycle.map { decoderTracker.began($0, madeAfter: last.at) }
        } ?? false
        guard midiSetupAttempt != attempt || isAnotherGo else { return }
        guard !isSwitching else {
            // A write is in flight. Weigh this evidence again once it settles.
            appliedDecoderEvidence = nil
            return
        }
        let now = uptime
        // An option the listener has just changed is carried out in the middle of a track, but not in its
        // last moments: the next one is prepared for then.
        let askedFor = listenersChoice.counts(for: source, remaining: TrackChangeTiming.remaining(
            position: sample.playback?.position, finish: sample.playback?.finish, sampleAge: now - sample.at
        ))
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: trackID, rate: rate, depth: depth, source: source,
            playbackBoundary: boundary, observedAt: now,
            endpoint: preferred.endpoint, trackRate: trackRate,
            // With a wait, the device is set for the stream Music set aside, not for the one it plays.
            streamDropped: wait == nil && streamDropped, askedFor: askedFor
        )
        depthRoom.weigh(item: lifecycle, level: currentMusicLevel, volume: musicVolume, isOn: settings.givesDepthRoom)
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate,
            enabled: settings.midiSetupSwitcher,
            matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: sample.playback?.state == .playing,
            routeConfirmed: sample.route == [preferred.objectID],
            device: preferred,
            now: candidate.observedAt,
            room: depthRoom
        )
        depthRoom.note(decision, on: preferred)
        if askedFor { listenersChoice.settle(by: decision.reason) }
        switch decision.reason {
        case .alreadyAligned, .streamDropped, .roomLater, .tooLate, .unsupportedRate, .unsupportedDevice:
            answeredStream = stream ?? answeredStream
        default: break
        }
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
                + roomNote(rate: rate, depth: depth, device: preferred, deviceDepth: preferred.physicalFormat?.bitDepth)
            if let wait {
                stepUpWait = wait
                report("Device is at \(device) for the stream Music set aside; the track began at \(began).")
            } else if predictiveSwitch != nil || preparedLifecycle.map({ $0 == appliedDecoderEvidence?.lifecycle }) == true {
                report("Device set to \(device) ahead of the track change.")
            } else if midiSetupWritten?.trackID == trackID {
                report("Device set to \(device).")
            } else {
                report("Device already at \(device); no change needed.")
            }
            return
        case .streamDropped:
            // Recorded as weighed, so that the lossless stream is weighed again when Music returns to it.
            midiSetupAttempt = attempt
            report("Music dropped the track to a lossy stream at \(target); "
                + "the device was left at \(deviceFormatText(preferred)).")
            return
        case .roomLater:
            midiSetupAttempt = attempt
            report("Device already at \(deviceFormatText(preferred)). Music changes the level of the track; "
                + "the device is given room for that with its next change, not while the track plays.")
            return
        case .tooLate:
            report("Switch deadline passed for \(target); late evidence was not applied.")
            return
        case .unsupportedRate:
            report("The selected device cannot be set to \(FormatText.rate(rate)).")
            return
        case .unavailable:
            // The device gives no format, as one may while it still changes to that of the track before. Music's
            // log says once what a track is, so this is weighed again at the next look.
            appliedDecoderEvidence = nil
            return
        default:
            return
        }
        guard let request = decision.request else { return }
        midiSetupAttempt = attempt
        let room = roomNote(rate: rate, depth: depth, device: preferred, deviceDepth: request.depth)
        // Said in the session log, so that a device set in the middle of a track is explained.
        let reason = if wait != nil {
            "for the stream Music set aside; the track began at \(began)"
        } else if askedFor {
            "from \(source.rawValue) evidence, as the option was changed"
        } else {
            "from \(source.rawValue) evidence"
        }
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid,
            status: "Switching to \(request.summary)\(room) \(reason)…"
        ) { [weak self] outcome in
            guard let self, self.epoch == candidate.epoch,
                  self.previous?.playback?.trackID == candidate.trackID else { return }
            if outcome.writeStartedAt != nil { self.answeredStream = stream ?? self.answeredStream }
            if outcome.disposition == .submitted, outcome.warning == nil {
                self.midiSetupWritten = (candidate.trackID, request.summary)
                self.midiSetupStatus = wait == nil
                    ? "Device set to \(request.summary)."
                    : "Device set to \(request.summary) for the stream Music set aside."
                if let wait, self.stepUpSettled != wait.lifecycle { self.stepUpWait = wait }
            } else {
                self.midiSetupStatus = outcome.warning ?? "Switch did not complete."
                // Nothing was written: just then Music gave no answer, or played to no device. The track is weighed again,
                // for as long as a write may still be made for it.
                if outcome.writeStartedAt == nil, self.midiSetupAttempt == attempt { self.midiSetupAttempt = nil }
                if let wait {
                    // The device did not take that format. The decoder's report is followed from here,
                    // and is not held to this attempt.
                    self.stepUpSettled = wait.lifecycle
                    self.stepUpReleasedAt = nil
                    if self.midiSetupAttempt == attempt { self.midiSetupAttempt = nil }
                }
            }
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
            if let sample = outcome.verifiedSample {
                self.previous = sample
                self.previousDevice = sample.preferredOutput(uid: preferred.uid)
            }
        }
    }

    public func deviceFormatText(_ device: OutputDevice?) -> String {
        guard let device, let rate = device.nominalRate else { return FormatText.unknown }
        return FormatText.format(rate: rate, depth: device.physicalFormat?.bitDepth)
    }

    /// What the session log says of a device that is at more bits than the track, for `DepthRoom`.
    private func roomNote(rate: Int, depth: Int?, device: OutputDevice, deviceDepth: Int?) -> String {
        DepthRoom.logNote(
            trackDepth: depth, rate: rate, device: device, deviceDepth: deviceDepth,
            matchBitDepth: settings.midiSetupMatchBitDepth
        )
    }

    /// Has one guarded write made. `completion` runs only if the switcher is still enabled.
    /// With `lastPlayback`, the check before the write does not ask Music anything. With `trackEnd`, a
    /// write that holds playback pauses Music at the end of that track.
    private func startMIDISetupSwitch(
        _ request: MIDISetupSwitchRequest, candidate: MIDISetupSwitchCandidate, device preferred: OutputDevice,
        pid: pid_t, status: String, holdPlayback: Bool = false, trackEnd: TrackEndHold.Target? = nil,
        lastPlayback: Playback? = nil,
        completion: @escaping @MainActor (MIDISetupSwitcher.Outcome) -> Void
    ) {
        midiSetupSwitchToken += 1
        let token = midiSetupSwitchToken
        midiSetupSwitchIsPredictive = candidate.source.precedesPlayback
        midiSetupSwitchHoldsPlayback = holdPlayback
        midiSetupStatus = status
        appendLog("MIDI Setup Switcher: \(status)")
        updateButton()
        let work = SwitchWork(
            request: request, candidate: candidate, device: preferred, pid: pid, settings: settings,
            holdsPlayback: holdPlayback, trackEnd: trackEnd, lastPlayback: lastPlayback
        )
        run(work) { outcome, wasCancelled in
            // A cancelled task may finish after a newer one started; only the current one clears the slot.
            if self.midiSetupSwitchToken == token {
                self.switchIsOver()
                self.midiSetupSwitchIsPredictive = false
                self.midiSetupSwitchHoldsPlayback = false
                self.heldSwitchItemStarted = nil
            }
            if outcome.pausedAt != nil, outcome.resumedAt == nil {
                self.appendLog("MIDI Setup Switcher: Music was paused for the switch and did not start again; press Play.")
            }
            if outcome.disposition == .submitted, wasCancelled || outcome.warning != nil {
                self.lateWrite = LateWrite(
                    device: preferred.uid, rate: request.rate, depth: request.depth, givenUpAt: self.uptime
                )
                self.lookAgain()
            }
            guard !wasCancelled, self.settings.midiSetupSwitcher else { return }
            completion(outcome)
            // Evidence that arrived during the write is weighed against the device as it is now.
            self.appliedDecoderEvidence = nil
            self.updateButton()
            self.lookAgain()
        }
    }

    /// Writes the format Music has buffered for the next track shortly before the dead-reckoned boundary,
    /// so the device is already reconfigured when that track begins. After a track Music plays with
    /// its file player, the format is the one Music queued for the next track, and the boundary is
    /// the end that player scheduled.
    public func considerPredictiveSwitch() {
        predictiveWakeAt = nil
        guard settings.midiSetupSwitcher, let leadMilliseconds = settings.midiSetupPredictiveLeadMilliseconds,
              automation, decoderFeedRuns, !isSwitching, predictiveSwitch == nil,
              let sample = previous, sample.format == nil,
              let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID, let position = playback.position, let musicFinish = playback.finish,
              let pid = previousMusicPID, let preferred = sample.preferredOutput(uid: preferredUID),
              let upcoming = decoderTracker.upcoming(now: wallClock),
              // An item Music has already reported on its other player is not switched ahead for: the
              // write is settled by the item's first report, and that one came long before.
              !upcoming.changesCurrentItem, !upcoming.reported,
              predictiveAttemptLifecycle != upcoming.lifecycle else { return }
        // While its file player plays, Music only queues the item that follows, and the file does not
        // always end at the `finish` Music gives. An item that is only queued is taken after such a
        // track alone, when Music queued it during that track, and the end is then the one the file
        // player scheduled.
        let end = predictedTrackEnd(musicFinish: musicFinish)
        guard end.accepts(upcoming.stage, since: upcoming.since) else { return }
        let now = uptime
        // A write that pauses Music is decided early enough to time the pause to the track's end. The
        // Switch Ahead setting does not place it.
        let lead = settings.midiSetupPauseDuringSwitch
            ? TrackEndHold.decisionLead : Double(leadMilliseconds) / 1_000
        let timing = PredictiveSwitchTiming.evaluate(
            sampleAt: sample.at, position: position, finish: end.finish,
            prebufferAge: wallClock.timeIntervalSince(upcoming.since),
            lead: lead, now: now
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
                leadMilliseconds: leadMilliseconds, boundary: boundary, now: now, trackEnd: end
            )
        }
    }

    /// Music logs a skip to the next item about 200 ms before that item starts, whether the skip was made
    /// in its window or reached it from elsewhere. With Switch Ahead on, the format Music queued or
    /// buffered for the item is written at once, so the device changes as the item starts. A decoder
    /// report would change it half a second into the track.
    public func considerSkipSwitch(requestedAt: Date, origin: TransportCommandWatch.Origin) {
        let now = uptime
        let commandAge = wallClock.timeIntervalSince(requestedAt)
        guard let context = commandWriteContext(recordAge: commandAge, now: now),
              let upcoming = decoderTracker.upcoming(now: wallClock), !upcoming.changesCurrentItem,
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
    public func considerBackSwitch(
        queued event: MusicDecoderEvent, requestedAt backAt: TimeInterval, origin: TransportCommandWatch.Origin
    ) {
        let now = uptime
        let queueingAge = wallClock.timeIntervalSince(event.at)
        guard let context = commandWriteContext(recordAge: queueingAge, now: now),
              decoderTracker.isNewlyQueued(event.lifecycle),
              let upcoming = decoderTracker.upcoming(now: wallClock), upcoming.stage == .queued,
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
              automation, decoderFeedRuns, !isSwitching, predictiveSwitch == nil,
              let sample = previous, sample.format == nil,
              let playback = sample.playback, playback.state == .playing, let trackID = playback.trackID,
              let pid = previousMusicPID, let preferred = sample.preferredOutput(uid: preferredUID),
              SkipSwitch.isActionable(commandAge: recordAge, sampleAge: now - sample.at) else { return nil }
        return (sample, trackID, pid, preferred, leadMilliseconds)
    }

    /// Starts a write of the format expected for the next item, before that item plays: at the predicted
    /// end of the current track, or, with `command`, when Music was told to skip or to go back. Returns
    /// whether a write was started; none is needed when the device already has the format. `trackEnd` is
    /// where Music stops playing the ending track: with Pause Music While the Device Switches, Music is
    /// paused there.
    @discardableResult
    private func startPredictedWrite(
        of upcoming: DecoderLifecycleTracker.Upcoming, endingTrackID trackID: String, sample: PlaybackSample,
        preferred: OutputDevice, pid: pid_t, leadMilliseconds: Int, boundary: TimeInterval, now: TimeInterval,
        trackEnd end: PredictedTrackEnd? = nil,
        command: (kind: TransportCommand, at: TimeInterval, origin: TransportCommandWatch.Origin)? = nil
    ) -> Bool {
        // The mark keeps the loop from trying a predicted boundary again on every pass. A command is a new
        // occasion each time: an item that needed no write on one skip may need one on the next, and a
        // write in flight or standing is already refused by `commandWriteContext`.
        if command == nil { predictiveAttemptLifecycle = upcoming.lifecycle }
        // With Switch for the Stream Music Steps Up To, an item Music will start in a lesser stream than
        // the best it listed is prepared for the best one.
        let wait = stepUpWait(
            for: upcoming.lifecycle, rate: upcoming.rate, depth: upcoming.depth, device: preferred, since: boundary
        )
        let rate = wait?.rate ?? upcoming.rate
        let depth = wait?.depth ?? upcoming.depth
        // Music answers nothing between a skip or a step back and the start of the item it goes to: asked
        // to pause, it pauses that item a tenth of a second in. Such a write therefore neither pauses Music
        // nor reads it again.
        let holdPlayback = command == nil && settings.midiSetupPauseDuringSwitch
        // The pause is aimed at the track's end, and the write waits for it. Music's log says whether an
        // item starts meanwhile, which the write asks from its own thread.
        var trackEnd: TrackEndHold.Target?
        var itemStarted: OSAllocatedUnfairLock<Bool>?
        if holdPlayback, let end {
            let started = OSAllocatedUnfairLock(initialState: false)
            itemStarted = started
            // Music is not moved to an end that is not the `finish` it gives.
            trackEnd = TrackEndHold.Target(
                trackID: trackID, finish: end.finish, movesToEnd: end.movesToEnd,
                nextItemStarted: { started.withLock { $0 } }
            )
        }
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: trackID, rate: rate, depth: depth, source: .prebuffer,
            playbackBoundary: now, observedAt: now, endpoint: preferred.endpoint,
            writeDelay: trackEnd == nil ? 0 : TrackEndHold.maximumApproach
        )
        // Music's log has the level of the next item before the track ends: on the audio queue made for it, or
        // on the one that is playing when it follows on that. After a skip or a step back Music has yet to set
        // it, and until then it is taken to go on as it does with the item that is playing.
        let level = levelTracker.level(prepared: upcoming.lifecycle)
            ?? (command == nil ? followingMusicLevel(endingAt: boundary) : nil)
        let roomBefore = depthRoom.given
        depthRoom.weigh(
            item: upcoming.lifecycle, level: level, before: currentMusicLevel, volume: musicVolume,
            isOn: settings.givesDepthRoom
        )
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: true, routeConfirmed: sample.route == [preferred.objectID], device: preferred, now: now,
            room: depthRoom
        )
        depthRoom.note(decision, on: preferred)
        // Nothing to do when the next track plays in the format the device already has.
        guard decision.reason == .ready, let request = decision.request,
              let previousRate = preferred.nominalRate else { return false }
        let lifecycle = upcoming.lifecycle
        let early = Int(((boundary - now) * 1_000).rounded())
        var timing = MenuDiagnosticsSnapshot.PredictedSwitch(
            decidedAt: wallClock, leadMilliseconds: leadMilliseconds,
            predictedRateHz: rate, predictedBitDepth: depth,
            deviceRateHzBefore: previousRate, deviceBitDepthBefore: preferred.physicalFormat?.bitDepth,
            sampleAgeMilliseconds: MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: sample.at, to: now),
            predictedBoundaryMilliseconds: early
        )
        if wait != nil {
            timing.startsAtRateHz = upcoming.rate
            timing.startsAtBitDepth = upcoming.depth
        }
        if let itemStarted {
            timing.pauseAimedAtTrackEnd = true
            // Any item that starts from here on means the pause came after the track's end.
            heldSwitchItemStarted = itemStarted
        }
        // Said in the session log, so that a device set above the format the track begins in is explained.
        let setAside = (wait == nil ? ""
            : " (the stream Music set aside; the track begins at \(FormatText.format(rate: upcoming.rate, depth: upcoming.depth)))")
            + roomNote(rate: rate, depth: depth, device: preferred, deviceDepth: request.depth)
        let status: String
        timing.commandOrigin = command?.origin.rawValue
        // The log names no sender. A command its window did not log reached Music from somewhere else.
        let from = command?.origin == .elsewhere ? " from outside its window" : ""
        switch command {
        case let (.skip, at, _)?:
            timing.skipMilliseconds = MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: now, to: at)
            status = "Preparing \(request.summary)\(setAside) for the track skipped to, "
                + "\(MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: at, to: now)) ms after Music logged the skip\(from)…"
        case let (.back, at, _)?:
            timing.backMilliseconds = MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: now, to: at)
            status = "Preparing \(request.summary)\(setAside) for the track gone back to, "
                + "\(MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: at, to: now)) ms after Music logged the step back\(from)…"
        case nil:
            // The log says when the end is the file player's, and when Music will not be moved to it.
            let pausing = switch trackEnd?.movesToEnd {
            case nil: "…"
            case true?: ", pausing Music at the track's end…"
            case false?: ", pausing Music at the track's end and starting it where it stops…"
            }
            status = "Preparing \(request.summary)\(setAside) for the next track, \(early) ms before its predicted start"
                + (end?.logNote ?? "") + pausing
        }
        predictedSwitchRecord = PredictedSwitchRecord(timing: timing, lifecycle: lifecycle, decidedUptime: now)
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid, status: status,
            holdPlayback: holdPlayback, trackEnd: trackEnd,
            lastPlayback: command == nil ? nil : sample.playback
        ) { [weak self] outcome in
            guard let self else { return }
            if self.predictedSwitchRecord?.decidedUptime == now {
                self.predictedSwitchRecord?.timing.note(outcome, decidedUptime: now)
                // A write that completed is logged once the next track settles it.
                if self.predictedSwitchRecord?.timing.isPending == false { self.logPredictedSwitchTiming() }
            }
            func prepared(as found: RateReadback) -> PredictiveSwitch? {
                PreparedDevice(before: preferred, room: roomBefore, readback: found).map { device in
                    PredictiveSwitch(
                        lifecycle: lifecycle, endingTrackID: trackID, boundary: boundary, firedAt: now,
                        device: device, summary: request.summary, onCommand: command != nil,
                        filePlayerEnd: end.flatMap { $0.fromFilePlayer ? $0.finish : nil }
                    )
                }
            }
            if outcome.disposition == .submitted, outcome.warning == nil, let ready = outcome.readback.flatMap(prepared) {
                self.predictiveSwitch = ready
                if let wait, self.stepUpSettled != wait.lifecycle { self.stepUpWait = wait }
                self.midiSetupStatus = "Prepared \(request.summary) ahead of the next track; awaiting its decoder report."
            } else {
                // A device that is slow to change can still come to that format.
                if outcome.disposition == .submitted {
                    self.lateWrite?.ahead = prepared(as: RateReadback(rate: request.rate, at: self.uptime, depth: request.depth))
                }
                self.midiSetupStatus = "Predicted switch did not complete: "
                    + (outcome.warning ?? "the write was not accepted.")
            }
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
        }
        return true
    }

    /// Settles a predicted write: the predicted item began, another track took over, another device was
    /// chosen, or the current track kept playing and the device goes back to what it was.
    public func resolvePredictiveSwitch() {
        notePredictedDecoderReport()
        guard let pending = predictiveSwitch, !isSwitching else { return }
        let now = uptime
        let resolution = pending.resolution(
            switching: settings.midiSetupSwitcher && automation,
            report: decoderTracker.firstReport(of: pending.lifecycle),
            sample: previous, answersSince: observationHold.answersSince, chosenUID: preferredUID, now: now
        )
        guard resolution != .standing else { return }
        predictiveSwitch = nil
        switch resolution {
        case .standing:
            return
        case .cancelled:
            settlePredictedSwitch("cancelled")
            return
        case .superseded:
            settlePredictedSwitch("superseded")
            return
        case .otherDevice:
            settlePredictedSwitch("cancelled")
            if stepUpWait?.lifecycle == pending.lifecycle { stepUpWait = nil }
            // What the decoder said of the track that plays was kept from the device while this stood.
            appliedDecoderEvidence = nil
            appendLog("MIDI Setup Switcher: another output device was chosen; the one prepared for the next track is left as it is")
            return
        case let .began(report):
            preparedLifecycle = pending.lifecycle
            let offset = Int(((now - max(0, wallClock.timeIntervalSince(report.at)) - pending.firedAt) * 1_000).rounded())
            let reported = FormatText.format(rate: report.rate, depth: report.depth)
            appendLog(
                "MIDI Setup Switcher: predicted track began \(offset) ms after the decision to write; "
                    + "decoder reports \(reported), prepared \(pending.summary)"
            )
            if let timing = predictedSwitchRecord?.timing {
                settlePredictedSwitch(predictedOutcome(of: report, for: timing))
            }
            return
        case .giveBack, .leave:
            settlePredictedSwitch("trackChangeDidNotHappen")
            if stepUpWait?.lifecycle == pending.lifecycle { stepUpWait = nil }
        }
        guard let pid = previousMusicPID, let sample = previous,
              let preferred = sample.preferredOutput(uid: preferredUID) else { return }
        guard resolution == .giveBack else {
            midiSetupStatus = "The predicted track change did not happen. The device is at \(deviceFormatText(preferred)), "
                + "which was not set by RateCue, and is left so."
            appendLog("MIDI Setup Switcher: \(midiSetupStatus!)")
            return
        }
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: pending.endingTrackID, rate: pending.device.rateBefore, depth: pending.device.depthBefore,
            source: .prebuffer, playbackBoundary: now, observedAt: now, endpoint: preferred.endpoint
        )
        // The track is played to its end after all. A device that was only given more bits for it keeps them.
        depthRoom.weigh(item: nil, level: nil, volume: nil, isOn: settings.givesDepthRoom)
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: true, routeConfirmed: sample.route == [preferred.objectID], device: preferred, now: now,
            room: depthRoom
        )
        depthRoom.note(decision, on: preferred)
        guard decision.reason == .ready, let request = decision.request else {
            midiSetupStatus = "The predicted track change did not happen."
            appendLog("MIDI Setup Switcher: \(midiSetupStatus!)")
            return
        }
        if settings.givesDepthRoom { depthRoom.giveBack(pending.device.roomBefore) }
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid,
            status: "The predicted track change did not happen; restoring \(request.summary)…"
        ) { [weak self] outcome in
            guard let self else { return }
            self.midiSetupStatus = outcome.disposition == .submitted && outcome.warning == nil
                ? "Restored \(request.summary) after a predicted track change did not happen."
                : "Could not restore \(request.summary): " + (outcome.warning ?? "the write was not accepted.")
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
            // Nothing was written, as when Music was paused a moment before. The device still has what was prepared, and
            // is given back what it had once the track plays on.
            if outcome.writeStartedAt == nil, self.predictiveSwitch == nil { self.predictiveSwitch = pending }
        }
    }

    /// Adds the next track's decoder report to the timing record, whether or not the write completed.
    private func notePredictedDecoderReport() {
        guard let record = predictedSwitchRecord, record.timing.decoderReportMilliseconds == nil,
              let report = decoderTracker.firstReport(of: record.lifecycle) else { return }
        let reportUptime = uptime - max(0, wallClock.timeIntervalSince(report.at))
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

    /// A write made for a stream Music set aside is confirmed by the track beginning in the stream
    /// Music chose for it, as well as by its beginning in the one written.
    private func predictedOutcome(
        of report: DecoderLifecycleTracker.Stamp, for timing: MenuDiagnosticsSnapshot.PredictedSwitch
    ) -> String {
        let written = report.rate == timing.predictedRateHz && report.depth == timing.predictedBitDepth
        let expected = timing.startsAtRateHz.map { report.rate == $0 && report.depth == timing.startsAtBitDepth } ?? false
        return written || expected ? "confirmed" : "differentFormat"
    }

    /// The wait that gives an item the device format of the stream Music set aside for it: the one
    /// under way for the item, or a new one when Music's log says it set aside a better stream than
    /// the one of `rate` and `depth`, which the item begins in. `depth` is nil for a stream that is
    /// not lossless. Nil with the option off, for an item
    /// whose wait has ended, when the device cannot take the format, and once the wait would be over.
    /// `since` is when the item is expected to begin, for one that has not: otherwise the wait runs
    /// from its first decoder report.
    private func stepUpWait(
        for lifecycle: String, rate: Int, depth: Int?, device: OutputDevice, since: TimeInterval? = nil,
        trackID: String? = nil
    ) -> StepUpWait? {
        guard settings.midiSetupSwitchForStepUp, stepUpSettled != lifecycle else { return nil }
        let now = uptime
        if var wait = stepUpWait, wait.lifecycle == lifecycle {
            guard wait.began(rate: rate, depth: depth) || wait.isOnTheWay(rate: rate, depth: depth),
                  now - wait.since <= StepUpWait.maximumWait else { return nil }
            if let trackID { wait.trackID = trackID }
            return wait
        }
        // The item plays the stream Music chose to start it, which need not be lossless, or one between
        // that and the stream set aside.
        guard let aside = decoderTracker.stepUpTarget(for: lifecycle), aside.leads(fromRate: rate, depth: depth),
              device.supports(aside.rate) else { return nil }
        let began = since ?? decoderTracker.firstReport(of: lifecycle).map {
            now - max(0, wallClock.timeIntervalSince($0.at))
        } ?? now
        guard now - began <= StepUpWait.maximumWait else { return nil }
        return StepUpWait(
            lifecycle: lifecycle, rate: aside.rate, depth: aside.depth, startedRate: rate,
            startedDepth: depth, since: began, trackID: trackID
        )
    }

    /// The option, and while a wait is under way, what the device is set for.
    public var stepUpDiagnosticText: String {
        guard settings.midiSetupSwitchForStepUp else { return "off" }
        guard let wait = stepUpWait else { return "on" }
        return "on; device set for \(FormatText.format(rate: wait.rate, depth: wait.depth)), which Music set aside "
            + "for an item it begins at \(FormatText.format(rate: wait.startedRate, depth: wait.startedDepth))"
    }

    /// Ends the wait for a stream Music set aside: Music stepped up to it, the item went to another
    /// stream, another track took its place, or the wait ran out and the device follows the decoder.
    public func resolveStepUpWait() {
        guard let wait = stepUpWait else { return }
        let now = uptime
        let item = decoderTracker.lifecycles.first { $0.tag == wait.lifecycle }
        let report = item?.lastReport
        let target = FormatText.format(rate: wait.rate, depth: wait.depth)
        func end(releasing: Bool, _ status: String?) {
            stepUpWait = nil
            stepUpSettled = wait.lifecycle
            stepUpReleasedAt = releasing ? now : nil
            // Released, the device is set from the decoder's report, which is weighed again for that.
            if releasing { appliedDecoderEvidence = nil }
            guard let status else { return }
            midiSetupStatus = status
            appendLog("MIDI Setup Switcher: \(status)")
            updateButton()
        }
        guard settings.midiSetupSwitcher, settings.midiSetupSwitchForStepUp, automation else {
            end(releasing: report != nil, nil)
            return
        }
        if let confirmed = wait.trackID {
            // Once the item is known to be a track's, another track showing, or another item reporting
            // for the track, ends the wait without a word: that item's own report decides.
            let showing = previous?.playback?.trackID
            let playing = appliedDecoderEvidence?.lifecycle
            if (showing != nil && showing != confirmed) || (playing != nil && playing != wait.lifecycle) {
                stepUpWait = nil
                return
            }
        }
        switch wait.state(reportedRate: report?.rate, reportedDepth: report?.depth, now: now) {
        case .waiting:
            return
        case .arrived:
            let seconds = item?.firstReport.flatMap { first in report.map { $0.at.timeIntervalSince(first.at) } } ?? 0
            end(
                releasing: false,
                seconds < 0.05
                    ? "The track began at \(target), the stream Music had set aside."
                    : "Music stepped up to \(target) \(String(format: "%.1f", seconds)) s into the track; "
                        + "the device was already set for it."
            )
        case .overtaken:
            // The item went to a stream that is neither. Its report is applied as any other.
            end(releasing: false, nil)
        case .expired:
            // An item that never began to play leaves nothing to put right.
            guard report != nil else {
                stepUpWait = nil
                return
            }
            end(
                releasing: true,
                "Music did not step up to \(target) within \(Int(StepUpWait.maximumWait)) s; "
                    + "the device follows the decoder."
            )
        }
    }

    /// Closes the timing record of a predicted write that is still open.
    public func settlePredictedSwitch(_ outcome: String) {
        guard predictedSwitchRecord?.timing.isPending == true else { return }
        predictedSwitchRecord?.timing.outcome = outcome
        logPredictedSwitchTiming()
    }

    private func logPredictedSwitchTiming() {
        guard let timing = predictedSwitchRecord?.timing else { return }
        appendLog("MIDI Setup Switcher: predicted switch timing: \(timing.timingText)")
    }
}
