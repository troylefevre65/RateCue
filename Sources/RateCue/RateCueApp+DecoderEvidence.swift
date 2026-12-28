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
        forgetEvidence()
        decoderHistoryRead = false
        resetKeptLabels()
        pausedTrack = PausedTrack()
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
        let taken = takeDecoderEvents(events)
        var look = taken.look
        // A level can change in the middle of a track, with nothing else to bring the display up to date.
        if taken.level, currentMusicLevel != musicLevel || currentTrackMaster != trackMaster { updateButton() }
        // Written at once, for whoever waits for it, and Music looked at.
        if taken.stands {
            look = true
            updateButton()
        }
        // A report is the audible boundary and a prebuffer arms the next one: look at Music now. A look
        // under way is not thrown away for it. It has what Music showed when it was asked, which may
        // already be the track these records are about, and the look asked for here follows it at
        // once. A look that began after the first record of a start is still good when the rest of
        // them arrive.
        if look || (taken.follow && !samplingMusic) { audioRefresh.nudge() }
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

    /// How the current track was mastered. Nil where its level would be not known either.
    var currentTrackMaster: TrackMaster? { currentLevelledItem.flatMap { levelTracker.master(of: $0) } }

    /// The level Music has for the track it is paused in. The menu shows none in a pause: this is for
    /// `menu-status` and Copy Diagnostics. Nil while a track plays, and where its level was not known.
    var pausedMusicLevel: Double? {
        pausedTrack.item(for: previous?.playback).flatMap { levelTracker.level(paused: $0) }
    }

}

