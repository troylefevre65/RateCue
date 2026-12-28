// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import os
import RateCuePlatform
import RateCuePolicy

// What Music says about the track's format outside its scripting interface: the decoder records
// followed as they are written, the read of Music's log for records that stream did not deliver,
// the track's kind for a file that has no decoder record, the file player's report for a track Music
// gives no rate for, and the level Music plays the track at.
extension RateCueApp {
    /// Follows Music's decoder records as they are written while monitoring is on.
    func updateDecoderFeed() {
        if automation, decoderFeed == nil {
            let feed = MusicDecoderFeed(
                onEvents: { [weak self] events in
                    Task { @MainActor [weak self] in self?.receiveDecoderEvents(events) }
                },
                onState: { [weak self] state in
                    Task { @MainActor [weak self] in self?.decoderFeedChanged(state) }
                }
            )
            decoderFeed = feed
            feed.start()
        } else if !automation, let feed = decoderFeed {
            feed.stop()
            decoderFeed = nil
            decoderFeedState = .stopped
            decoderFeedNote = nil
            // The file then says when RateCue stopped following Music's log.
            saveDecoderLabels(force: true)
            resetDecoderTracking()
        }
    }

    func resetDecoderTracking() {
        decoderTracker = DecoderLifecycleTracker()
        decoderEvidenceMemo = nil
        trackStarts = TrackStartHistory()
        decoderHistoryRead = false
        resetKeptLabels()
        filePlayerTracker = FilePlayerTracker()
        filePlayerLogged = nil
        levelTracker = MusicLevelTracker()
        pausedTrack = PausedTrack()
        musicErrorPause = MusicErrorPause()
        appliedDecoderEvidence = nil
        predictiveSwitch = nil
        settlePredictedSwitch("cancelled")
        preparedLifecycle = nil
        predictiveAttemptLifecycle = nil
        predictiveWakeAt = nil
        trackChangeHoldSince = nil
        trackArrival = nil
    }

    private func decoderFeedChanged(_ state: MusicDecoderFeed.State) {
        guard decoderFeed != nil else { return }
        decoderFeedState = state
        // A stream that starts, or starts again after failing, begins a new unbroken stretch. While it
        // is down nothing is followed, and the kept file is left as it was.
        switch state {
        case let .running(since): decoderLabelsFollowedSince = since
        case .retrying, .stopped: decoderLabelsFollowedSince = nil
        }
        if case let .retrying(reason) = state, decoderFeedNote != reason {
            decoderFeedNote = reason
            appendLog(
                reason == MusicLogAccess.administratorNeeded
                    ? "Decoder feed: \(reason) Formats stay estimates until it is."
                    : "Decoder feed: \(reason) Retrying; log backfill continues."
            )
        }
        audioRefresh.signal()
    }

    private func receiveDecoderEvents(_ events: [MusicDecoderEvent]) {
        guard automation, decoderFeed != nil else { return }
        var look = false
        // A further record of a start already noted. It asks for a look only when none is under way.
        var follow = false
        var skip: (at: Date, origin: TransportCommandWatch.Origin)?
        var level = false
        var stands = false
        for event in events {
            // Music paused by itself. That says nothing about a format either: it is said in the session
            // log and in `menu-status`, and RateCue does nothing about it.
            if musicErrorPause.take(event) {
                appendLog("Music paused by itself: its log gives an error as the reason")
                stands = true
                continue
            }
            if levelTracker.ingest(event) { level = true }
            // The level of a channel says nothing about a format, and starts nothing. Nor does the loudness
            // of the track it is for.
            if event.kind == .levelSet || event.kind == .loudnessInfo { continue }
            // An item has started. A write that is holding Music at a track's end is told, so that it
            // does not move Music when its pause came after that end.
            if event.kind == .reported || event.kind == .fileReported {
                heldSwitchItemStarted?.withLock { $0 = true }
            }
            let taken = decoderTracker.ingest(event)
            // A file player report is that player's audible boundary, or comes some ten seconds
            // ahead of it for an item that follows another of that player's: look at Music now.
            if filePlayerTracker.ingest(event) { look = true }
            if event.kind == .skipRequested || event.kind == .backRequested {
                look = true
                // Music logs a command made in its window twice. The second record is the same command:
                // it starts nothing, and for a step back it tells the watch where Music is going.
                if let origin = transportCommands.origin(of: event) {
                    if event.kind == .skipRequested { skip = (event.at, origin) } else { stepBackOrigin = origin }
                }
            }
            let backAt = stepBack.note(
                event, taken: taken, age: Date().timeIntervalSince(event.at),
                now: ProcessInfo.processInfo.systemUptime
            )
            if let backAt { considerBackSwitch(queued: event, requestedAt: backAt, origin: stepBackOrigin) }
            switch event.kind {
            case .queued, .queuedLossy:
                // The stream Music selects for the item a skip or a step back led to. When Music has
                // already reported that queue entry, the format can be shown now and not when the new
                // item reports, up to a second on. A look under way began before Music had got this
                // far and can come back with nothing, since Music changes the track it shows at about
                // this moment. So this asks for a look whether or not one is under way.
                if decoderTracker.isItemGoneTo(event.lifecycle) { look = true }
            case .skipRequested, .backRequested: break
            // The file player's records, which `filePlayerTracker` took above.
            case .fileReported, .filePipelineCreated, .audioQueueBuilt, .fileEndScheduled: break
            // How Music chose the item's stream. The tracker keeps it; it starts nothing.
            case .streamChosen: break
            // Taken above.
            case .levelSet, .loudnessInfo, .pausedForError: break
            // Video items order rendering every few seconds; the tracker sets those records aside.
            case .prebuffered, .prebufferedLossy, .orderedRendering, .reported:
                // The item Music holds ready behind the one playing starts nothing by reporting.
                guard taken, !decoderTracker.isPreparedItem(event.lifecycle) else { break }
                if itemStarts.isFirstRecord(of: event.lifecycle, at: event.at) { look = true } else { follow = true }
            }
        }
        if let skip { considerSkipSwitch(requestedAt: skip.at, origin: skip.origin) }
        // A level can change in the middle of a track, with nothing else to bring the display up to date.
        if level, currentMusicLevel != musicLevel || currentTrackMaster != trackMaster { updateButton() }
        // Written at once, for whoever waits for it, and Music looked at.
        if stands {
            look = true
            updateButton()
        }
        // A report is the audible boundary and a prebuffer arms the next one: look at Music now. A look
        // under way is not thrown away for it. It has what Music showed when it was asked, which may
        // already be the track these records are about, and the look asked for here follows it at
        // once. A look that began after the first record of a start is still good when the rest of
        // them arrive.
        if look || (follow && !samplingMusic) { audioRefresh.nudge() }
    }

    /// macOS refused the live stream because this account is not an administrator. The read of the
    /// log for records the stream missed is refused for the same reason, so no format can be confirmed.
    var logAccessRefused: Bool {
        decoderFeedState == .retrying(MusicLogAccess.administratorNeeded)
    }

    /// The feed follows the file the log helper keeps, not the system log itself.
    var decoderFeedUsesHelper: Bool {
        if case .helper = decoderFeed?.source { return true }
        return false
    }

    /// Starts the feed again where this account can now read Music's records: after the log helper
    /// is installed or removed.
    func restartDecoderFeed() {
        guard let feed = decoderFeed else { return }
        feed.stop()
        feed.start()
    }

    var decoderFeedDescription: String {
        switch decoderFeedState {
        case .stopped: "off"
        case let .running(since):
            logHelperNotRunning
                ? "following the log helper's file since \(since.formatted(date: .omitted, time: .standard)), "
                    + "but the helper's service is not running (\(logHelperWatch.daemon?.text ?? "unknown"))"
                : "live since \(since.formatted(date: .omitted, time: .standard))"
                    + (decoderFeedUsesHelper ? ", through the log helper" : "")
        case let .retrying(reason): "unavailable (\(reason))"
        }
    }

    private func estimatedStart(of playback: Playback, trackID: String) -> Date {
        let elapsed = max(0, playback.position ?? ProcessInfo.processInfo.systemUptime - playbackBoundary)
        return logPlaybackAnchor.startedAt(for: trackID) ?? Date().addingTimeInterval(-elapsed)
    }

    /// The decoder evidence for the track now showing, if the tracker holds any.
    private func currentDecoderEvidence() -> (trackID: String, reportedRate: Int, evidence: DecoderLifecycleTracker.Evidence)? {
        guard automation, let sample = previous, let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID, let reportedRate = playback.reportedRate else { return nil }
        let key = DecoderEvidenceMemo.Key(
            revision: decoderTracker.revision, sampleAt: sample.at, trackID: trackID, reportedRate: reportedRate,
            resumedAt: resumedAt, previousStart: trackStarts.previousStart
        )
        if let memo = decoderEvidenceMemo, memo.key == key {
            return memo.evidence.map { (trackID, reportedRate, $0) }
        }
        let evidence = decoderEvidence(for: sample, playback: playback, trackID: trackID)
        decoderEvidenceMemo = DecoderEvidenceMemo(key: key, evidence: evidence)
        return evidence.map { (trackID, reportedRate, $0) }
    }

    private func decoderEvidence(
        for sample: PlaybackSample, playback: Playback, trackID: String
    ) -> DecoderLifecycleTracker.Evidence? {
        // Music can show a track while it is still buffering it: the position stays at zero and the report
        // comes when the audio starts. The current position then places the start better than the anchor.
        let observedAt = Date().addingTimeInterval(-max(0, ProcessInfo.processInfo.systemUptime - sample.at))
        let arrival = trackArrival.flatMap { $0.trackID == trackID ? $0 : nil }
        // In the look that first shows a track, Music can still give the position of the one before.
        // That says nothing of this track, and would put its start minutes back.
        let positionIsOfTrackBefore = arrival.map { $0.sampleAt == sample.at && $0.timing.positionIsOfTrackBefore } ?? false
        let position = positionIsOfTrackBefore ? nil : playback.position
        let byPosition = position.map { observedAt.addingTimeInterval(-max(0, $0)) }
        let shownSince = estimatedStart(of: playback, trackID: trackID)
        let starts = [shownSince] + (byPosition.map { [$0] } ?? [])
        if let reported = starts.lazy.compactMap({
            self.decoderTracker.evidence(trackID: trackID, estimatedStart: $0, resumedAt: self.resumedAt, now: Date())
        }).first { return reported }
        // A track that follows the one before without a command begins with no report: Music reported
        // its item ahead, on its other player. That item is taken only once Music's own position says
        // the track is under way, so that a track started by hand has had time to report its own, and
        // by the start that position gives: the first sight of a track can come before its audio. A
        // track seen to follow the end of the one before was not started by hand, and is not waited for.
        let followedEnd = arrival?.timing.followedTheEnd ?? false
        guard let start = DecoderLifecycleTracker.preparedItemStart(
            position: position, observedAt: observedAt, shownSince: shownSince, followedEnd: followedEnd
        ) else { return nil }
        return decoderTracker.evidence(
            trackID: trackID, estimatedStart: start, resumedAt: resumedAt, now: Date(),
            prepared: .init(previousStart: trackStarts.previousStart, followedEnd: followedEnd)
        )
    }

    /// The report shown as confirmed: it agrees with the variant Music buffered and with Music's track rate.
    /// Music's track rate is asked once for each item. A later change of format inside that item is
    /// confirmed by the variant Music switched it to.
    func decoderConfirmation() -> DecoderConfirmation? {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence(),
              evidence.corroborated, evidence.agrees(withTrackRate: reportedRate) else { return nil }
        return DecoderConfirmation(
            trackID: trackID, rate: evidence.report.rate, depth: evidence.report.depth,
            followsConfirmedItem: evidence.report.rate != reportedRate, dolbyAtmos: evidence.dolbyAtmos
        )
    }

    /// The format Music's decoder reports for the track now showing, whether or not the stream's label
    /// backs it. Nil when there is no report, or Music's track rate does not agree with it.
    var decoderReportForCurrentTrack: Format? {
        guard let (_, reportedRate, evidence) = currentDecoderEvidence(),
              evidence.agrees(withTrackRate: reportedRate) else { return nil }
        return Format(rate: evidence.report.rate, depth: evidence.report.depth)
    }

    /// The lossless stream Music dropped the current track from, while it plays the track in one that is
    /// not lossless. MIDI Setup Switcher leaves the device as it is for that time. Nil at every other.
    var streamDroppedFrom: DecoderLifecycleTracker.Stamp? {
        guard let (_, reportedRate, evidence) = currentDecoderEvidence(),
              evidence.agrees(withTrackRate: reportedRate) else { return nil }
        return evidence.droppedFrom
    }

    /// True when the report shown as confirmed is backed by a stream label kept from an earlier run of
    /// RateCue. The conditions are those of `decoderConfirmation()`.
    var confirmationRestsOnKeptLabel: Bool {
        guard let (_, reportedRate, evidence) = currentDecoderEvidence() else { return false }
        return evidence.corroborated && evidence.agrees(withTrackRate: reportedRate) && evidence.labelFromEarlierRun
    }

    /// A report the stream's label does not back, and that the bit-depth model has no place for. It is
    /// shown as an estimate: when cues disagree, the display gives the best information in amber.
    func unconfirmedDecoderReport() -> UnconfirmedDecoderReport? {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence() else { return nil }
        return UnconfirmedDecoderReport(trackID: trackID, trackRate: reportedRate, evidence: evidence)
    }

    /// Publishes Music's decoder report for the track now showing as soon as the tracker holds it.
    func applyDecoderEvidence() {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence(),
              let context = depthContext(for: previous) else { return }
        // An item is recorded as the track's only by a look that began after Music logged it starting:
        // a look that was under way then may have come back with the track before.
        let lookBegan = previous.map { Date().addingTimeInterval(-max(0, ProcessInfo.processInfo.systemUptime - $0.at)) }
        let startLogged = itemStarts.startLogged(of: evidence.lifecycle)
        if evidence.attributable,
           lookBegan.map({ evidence.mayBeRecorded(byLookBegunAt: $0, startLogged: startLogged) }) ?? false {
            decoderTracker.attribute(
                evidence.lifecycle, to: trackID, heardSince: evidence.preparedAhead ? evidence.since : nil
            )
        }
        let applied = AppliedDecoderEvidence(context: context, lifecycle: evidence.lifecycle, report: evidence.report)
        guard applied != appliedDecoderEvidence else { return }
        guard evidence.agrees(withTrackRate: reportedRate) else {
            // Music can show the rate of a rendition it is still buffering; its report follows.
            logEvidenceStatus = "Decoder reports \(evidence.report.rate) Hz; Music's track rate is \(reportedRate) Hz."
            return
        }
        // Music's track rate vouches for an item once, when the item is confirmed for the track.
        let followsItem = evidence.report.rate != reportedRate
        if !followsItem, evidence.corroborated {
            decoderTracker.noteRateAgreement(evidence.lifecycle, trackID: trackID)
        }
        appliedDecoderEvidence = applied
        logEvidenceBackfilledEpoch = epoch
        let now = ProcessInfo.processInfo.systemUptime
        let time = evidence.report.at.formatted(date: .omitted, time: .standard)
            + (followsItem ? "; Music's track rate reads \(reportedRate) Hz" : "")
        if let depth = evidence.report.depth, let candidate = DepthCandidate(rawValue: depth) {
            depthCorrelation.observe(
                DepthObservation(
                    context: context, at: now, source: .decoderLog, candidate: candidate,
                    strength: .direct, persistsForContext: true
                )
            )
        }
        logEvidenceStatus = evidence.statusText(time: time)
        // The report time, not the moment Music's scripting interface caught up, bounds a switch. So
        // does the end of a wait for a stream Music set aside: the device was kept at that stream's
        // format until then.
        var boundary = now - max(0, Date().timeIntervalSince(evidence.since))
        if stepUpSettled == evidence.lifecycle, let released = stepUpReleasedAt { boundary = max(boundary, released) }
        considerMIDISetupSwitch(
            rate: evidence.report.rate, depth: evidence.report.depth, source: .decoder,
            boundary: boundary, trackID: trackID, observedSample: previous, trackRate: reportedRate,
            lifecycle: evidence.lifecycle, streamDropped: evidence.droppedFrom != nil
        )
    }

    /// Reads the log around the track start for records the live stream did not deliver: the app or the
    /// stream started after them, or the stream is unavailable.
    func scheduleLogEvidenceRead() {
        let now = ProcessInfo.processInfo.systemUptime
        guard logEvidenceTask == nil,
              now >= nextLogEvidenceProbeAt,
              logEvidenceBackfilledEpoch != epoch,
              logEvidenceAttempts < MusicLogProbeTiming.maximumAttempts,
              automation, let pid = previousMusicPID,
              let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID, playback.reportedRate != nil else { return }
        let estimatedStart = estimatedStart(of: playback, trackID: trackID)
        if case let .running(since) = decoderFeedState,
           since < estimatedStart.addingTimeInterval(-DecoderLifecycleTracker.startTolerance),
           resumedAt.map({ since < $0.addingTimeInterval(-DecoderLifecycleTracker.startTolerance) }) ?? true {
            // The stream covered this track from before it began. One late read guards against a dropped record.
            guard now >= playbackBoundary + 3 else {
                nextLogEvidenceProbeAt = playbackBoundary + 3
                return
            }
            guard logEvidenceAttempts == 0 else {
                logEvidenceBackfilledEpoch = epoch
                if appliedDecoderEvidence?.context != depthContext(for: previous) {
                    logEvidenceStatus = "No rate-consistent decoder report for the current track."
                }
                return
            }
        }
        let selectedEpoch = epoch
        logEvidenceAttempts += 1
        let attempt = logEvidenceAttempts
        trace(.probeStarted, epoch: selectedEpoch, attempt: attempt)
        // Music running two players reported the item now playing during the track before, and the
        // item that played then during the one before that. The first read for a tracker goes back
        // far enough to find both, so that the next track can be given the item prepared for it. It
        // is sent once, whatever comes of it.
        let reach = decoderHistoryRead ? 30 : DecoderLabelStore.maximumGap
        let formatsEnd = estimatedStart.addingTimeInterval(30)
        // Music can change the level of a track at any time in it. What it did before RateCue was
        // opened is in no live record, so for the level alone that first read goes on to now.
        let end = decoderHistoryRead ? formatsEnd : max(formatsEnd, Date())
        decoderHistoryRead = true
        logEvidenceTask = Task { [weak self] in
            let outcome = await Task.detached {
                Result {
                    try MusicLogEvidenceReader.collectEvents(from: estimatedStart.addingTimeInterval(-reach), to: end)
                }
            }.value
            guard let self else { return }
            self.logEvidenceTask = nil
            defer { self.audioRefresh.signal() }
            guard !Task.isCancelled, self.automation, self.previousMusicPID == pid else {
                self.trace(.probeCompleted, epoch: selectedEpoch, attempt: attempt, probeOutcome: .discarded)
                return
            }
            switch outcome {
            case let .success(read):
                self.logEvidenceFailures = 0
                // Records stay useful to the tracker even when playback has moved on since the read began.
                let events = read.filter { $0.at <= formatsEnd }
                self.decoderTracker.ingest(events)
                self.filePlayerTracker.ingest(events)
                self.levelTracker.ingest(read)
                guard self.epoch == selectedEpoch, self.previous?.playback?.trackID == trackID,
                      self.previous?.playback?.state == .playing else {
                    self.trace(.probeCompleted, epoch: selectedEpoch, attempt: attempt, probeOutcome: .discarded)
                    return
                }
                self.applyDecoderEvidence()
                let selected = self.logEvidenceBackfilledEpoch == selectedEpoch ? self.appliedDecoderEvidence : nil
                if self.firstTrackTrace != nil {
                    self.trace(
                        .probeCompleted, epoch: selectedEpoch, attempt: attempt,
                        probeOutcome: selected == nil ? .noSelection : .selected,
                        parsedEventCount: events.count,
                        eligibleEventCount: events.filter { $0.kind == .reported }.count,
                        selectedLogWallOffsetMilliseconds: selected.flatMap {
                            self.firstTrackTrace?.logWallOffset($0.report.at)
                        },
                        depth: selected?.report.depth
                    )
                }
                if selected == nil {
                    self.logEvidenceStatus = "No current rate-consistent decoder format event in backfill."
                    if self.logEvidenceAttempts >= MusicLogProbeTiming.maximumAttempts {
                        self.logEvidenceBackfilledEpoch = selectedEpoch
                    } else if let next = MusicLogProbeTiming.nextProbe(
                        after: ProcessInfo.processInfo.systemUptime, attempts: self.logEvidenceAttempts
                    ) {
                        self.nextLogEvidenceProbeAt = next
                    }
                }
                self.updateButton()
            case let .failure(error):
                self.trace(.probeCompleted, epoch: selectedEpoch, attempt: attempt, probeOutcome: .failed)
                self.logEvidenceFailures += 1
                self.nextLogEvidenceProbeAt = ProcessInfo.processInfo.systemUptime
                    + (self.logEvidenceFailures == 1 ? 12 : 57)
                let message = "Music log read failed: \(error.localizedDescription)"
                self.logEvidenceStatus = message
                self.appendLog(message)
                if self.logEvidenceAttempts >= MusicLogProbeTiming.maximumAttempts {
                    self.logEvidenceBackfilledEpoch = selectedEpoch
                }
            }
        }
    }

    /// The kind Music gives for the track now playing, if it was read.
    var currentTrackKind: TrackKindCue? {
        guard let cue = trackKindCue, let playback = previous?.playback, playback.state == .playing,
              playback.trackID == cue.trackID else { return nil }
        return cue
    }

    /// Reads Music's description of the track's file, once, for a track left with nothing but its rate
    /// after the search for a decoder report has ended. Music plays a file the listener uploaded, matched
    /// or bought outside its streaming player and logs no report for it. A stream has its report within
    /// about a second of starting, so this is not sent for one.
    func scheduleTrackKindRead() {
        // The cheap tests come first: for a track with a decoder report this returns at the fifth line.
        guard trackKindTask == nil, automation, logEvidenceBackfilledEpoch == epoch,
              let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID, trackKindReadFor != trackID,
              appliedDecoderEvidence?.context != depthContext(for: previous),
              ProcessInfo.processInfo.systemUptime >= trackKindRetryAt,
              formatDisplay().certainty == .estimated else { return }
        trackKindTask = Task { [weak self] in
            let outcome = await Task.detached { Result { try MusicObserver.trackKind(pid: pid) } }.value
            guard let self else { return }
            self.trackKindTask = nil
            guard !Task.isCancelled, self.automation, self.previousMusicPID == pid else { return }
            switch outcome {
            case let .success(cue?) where cue.trackID == trackID:
                self.trackKindReadFor = trackID
                self.trackKindCue = cue
                self.appendLog("Track kind: \(cue.statusText)")
                self.updateButton()
            case .success:
                // The track changed during the read. The next pass reads the new one if it needs it.
                break
            case .failure:
                self.trackKindRetryAt = ProcessInfo.processInfo.systemUptime + 10
            }
        }
    }

    /// The file player's report for the track now showing, if the tracker holds one. The report is tied
    /// to the track by its time, as a decoder report is.
    private func currentFilePlayerEvidence() -> (trackID: String, evidence: FilePlayerTracker.Evidence)? {
        guard automation, let sample = previous, let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID else { return nil }
        let observedAt = Date().addingTimeInterval(-max(0, ProcessInfo.processInfo.systemUptime - sample.at))
        let starts = [estimatedStart(of: playback, trackID: trackID)]
            + (playback.position.map { [observedAt.addingTimeInterval(-max(0, $0))] } ?? [])
        guard let evidence = starts.lazy.compactMap({
            self.filePlayerTracker.evidence(trackID: trackID, estimatedStart: $0)
        }).first else { return nil }
        return (trackID, evidence)
    }

    /// What the display shows from Music's file player: its report for a track Music's scripting
    /// interface gives no rate for. A track with a rate is shown from that rate, as it was before.
    var currentFilePlayerCue: FilePlayerCue? {
        guard previous?.playback?.reportedRate == nil,
              let (trackID, evidence) = currentFilePlayerEvidence() else { return nil }
        return FilePlayerCue(trackID: trackID, codec: evidence.codec, rate: evidence.rate)
    }

    /// Where the track now showing ends, for a write made ahead of the next one: the end Music's file
    /// player scheduled for it, when that player is playing it, and Music's own `finish` otherwise.
    /// See `PredictedTrackEnd`.
    func predictedTrackEnd(musicFinish: Double) -> PredictedTrackEnd {
        PredictedTrackEnd(
            musicFinish: musicFinish, filePlayer: currentFilePlayerEvidence()?.evidence,
            streamReportedAt: decoderTracker.latestReportAt
        )
    }

    /// Records the file player's report as the current track's, so that it stays the track's across a
    /// pause, a seek and a restart. When the report is what the display shows, the session log says so
    /// once. Nothing here gives MIDI Setup Switcher a format: what reaches it from the file player is
    /// the end scheduled for the item, through `predictedTrackEnd(musicFinish:)`.
    func applyFilePlayerEvidence() {
        guard let (trackID, evidence) = currentFilePlayerEvidence() else { return }
        if evidence.attributable { filePlayerTracker.attribute(evidence.lifecycle, to: trackID) }
        guard let cue = currentFilePlayerCue else { return }
        logEvidenceStatus = "None: Music plays this track with its file player, which logs no decoder report."
        let line = "File player: \(cue.statusText)"
        guard filePlayerLogged != "\(trackID)|\(line)" else { return }
        filePlayerLogged = "\(trackID)|\(line)"
        appendLog(line)
    }

    /// Reads the log once around the start of a track Music gives no rate for, when the tracker holds
    /// no file player report for it: RateCue or the stream started after the report was written, or
    /// the stream dropped it. A stream has its rate within a pass or two, so this is not sent for one.
    func scheduleFilePlayerRead() {
        guard filePlayerReadTask == nil, filePlayerReadEpoch != epoch, automation,
              let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID, playback.reportedRate == nil,
              ProcessInfo.processInfo.systemUptime >= playbackBoundary + 3,
              currentFilePlayerEvidence() == nil else { return }
        filePlayerReadEpoch = epoch
        let estimatedStart = estimatedStart(of: playback, trackID: trackID)
        filePlayerReadTask = Task { [weak self] in
            let outcome = await Task.detached {
                Result { try MusicLogEvidenceReader.collectEvents(around: estimatedStart, radius: 30) }
            }.value
            guard let self else { return }
            self.filePlayerReadTask = nil
            guard !Task.isCancelled, self.automation, self.previousMusicPID == pid,
                  case let .success(events) = outcome else { return }
            self.filePlayerTracker.ingest(events)
            self.levelTracker.ingest(events)
            self.audioRefresh.signal()
        }
    }

    /// The level Music plays the current track at: that of the item its decoder reported for the track,
    /// or its file player. Nil while nothing plays, when Music's log did not say, and when Music's track
    /// rate does not agree with the report, which may then be another track's.
    var currentMusicLevel: Double? { currentLevelledItem.flatMap { levelTracker.level(of: $0) } }

    /// How the current track was mastered. Nil where its level would be not known either.
    var currentTrackMaster: TrackMaster? { currentLevelledItem.flatMap { levelTracker.master(of: $0) } }

    /// The level Music has for the track it is paused in. The menu shows none in a pause: this is for
    /// `menu-status` and Copy Diagnostics. Nil while a track plays, and where its level was not known.
    var pausedMusicLevel: Double? {
        pausedTrack.item(for: previous?.playback).flatMap { levelTracker.level(paused: $0) }
    }

    /// Music's tag for the item that the decoder or the file player reported for the current track.
    var currentLevelledItem: String? {
        guard let (_, reportedRate, evidence) = currentDecoderEvidence() else {
            return currentFilePlayerEvidence()?.evidence.lifecycle
        }
        return evidence.agrees(withTrackRate: reportedRate) ? evidence.lifecycle : nil
    }

    /// The level Music has set for the item that follows on the audio queue playing now. `end` is when the
    /// track playing is expected to end.
    func followingMusicLevel(endingAt end: TimeInterval) -> Double? {
        currentDecoderEvidence().flatMap { _, _, evidence in
            levelTracker.level(
                following: evidence.lifecycle,
                endingAt: Date().addingTimeInterval(end - ProcessInfo.processInfo.systemUptime)
            )
        }
    }
}

/// The decoder evidence worked out for one sample of Music and one state of the tracker.
struct DecoderEvidenceMemo {
    struct Key: Equatable {
        let revision: UInt64
        let sampleAt: TimeInterval
        let trackID: String
        let reportedRate: Int
        let resumedAt: Date?
        let previousStart: Date?
    }

    let key: Key
    let evidence: DecoderLifecycleTracker.Evidence?
}
