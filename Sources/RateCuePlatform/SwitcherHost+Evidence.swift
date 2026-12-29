// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os
import RateCuePolicy

/// The decoder evidence worked out for one sample of Music and one state of the tracker.
public struct DecoderEvidenceMemo {
    public struct Key: Equatable {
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

/// What came of a batch of records of Music's log, for whoever has Music looked at.
public struct DecoderIntake {
    /// A record marks a boundary: look at Music now, whether or not a look is under way.
    public var look = false
    /// A further record of a start already noted: look when no look is under way.
    public var follow = false
    /// Music gave an item a level.
    public var level = false
    /// Music paused by itself, with an error as its reason.
    public var stands = false
}

// What Music's log says of the track that plays, as far as the MIDI Setup Switcher goes by it: which
// records are the current track's, when its report reaches the switcher, and where the track ends.
extension SwitcherHost {
    /// Takes records of Music's log as they arrive: the trackers get them, a write that holds Music at a
    /// track's end is told of an item that started, and a skip or a step back is acted on.
    public func takeDecoderEvents(_ events: [MusicDecoderEvent]) -> DecoderIntake {
        var skip: (at: Date, origin: TransportCommandWatch.Origin)?
        var intake = DecoderIntake()
        for event in events {
            // Music paused by itself. That says nothing about a format either: it is said in the session
            // log and in `menu-status`, and RateCue does nothing about it.
            if musicErrorPause.take(event) {
                appendLog("Music paused by itself: its log gives an error as the reason")
                intake.stands = true
                continue
            }
            if levelTracker.ingest(event) { intake.level = true }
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
            if filePlayerTracker.ingest(event) { intake.look = true }
            if event.kind == .skipRequested || event.kind == .backRequested {
                intake.look = true
                // Music logs a command made in its window twice. The second record is the same command:
                // it starts nothing, and for a step back it tells the watch where Music is going.
                if let origin = transportCommands.origin(of: event) {
                    if event.kind == .skipRequested { skip = (event.at, origin) } else { stepBackOrigin = origin }
                }
            }
            let backAt = stepBack.note(
                event, taken: taken, age: wallClock.timeIntervalSince(event.at),
                now: uptime
            )
            if let backAt { considerBackSwitch(queued: event, requestedAt: backAt, origin: stepBackOrigin) }
            switch event.kind {
            case .queued, .queuedLossy:
                // The stream Music selects for the item a skip or a step back led to. When Music has
                // already reported that queue entry, the format can be shown now and not when the new
                // item reports, up to a second on. A look under way began before Music had got this
                // far and can come back with nothing, since Music changes the track it shows at about
                // this moment. So this asks for a look whether or not one is under way.
                if decoderTracker.isItemGoneTo(event.lifecycle) { intake.look = true }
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
                if itemStarts.isFirstRecord(of: event.lifecycle, at: event.at) { intake.look = true } else { intake.follow = true }
            }
        }
        if let skip { considerSkipSwitch(requestedAt: skip.at, origin: skip.origin) }
        return intake
    }

    /// Lets go of all that Music's log said. Music's tags are its process's own, so none of it holds for
    /// another one, nor once the log has not been followed.
    public func forgetEvidence() {
        decoderTracker = DecoderLifecycleTracker()
        decoderEvidenceMemo = nil
        trackStarts = TrackStartHistory()
        filePlayerTracker = FilePlayerTracker()
        filePlayerLogged = nil
        levelTracker = MusicLevelTracker()
        musicErrorPause = MusicErrorPause()
        appliedDecoderEvidence = nil
        answeredStream = nil
        pauses = SeenPauses()
        predictiveSwitch = nil
        settlePredictedSwitch("cancelled")
        preparedLifecycle = nil
        predictiveAttemptLifecycle = nil
        predictiveWakeAt = nil
        trackChangeHoldSince = nil
        trackArrival = nil
    }

    public func estimatedStart(of playback: Playback, trackID: String) -> Date {
        let elapsed = max(0, playback.position ?? uptime - playbackBoundary)
        return logPlaybackAnchor.startedAt(for: trackID) ?? wallClock.addingTimeInterval(-elapsed)
    }

    /// The decoder evidence for the track now showing, if the tracker holds any.
    public func currentDecoderEvidence() -> (trackID: String, reportedRate: Int, evidence: DecoderLifecycleTracker.Evidence)? {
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

    public func decoderEvidence(
        for sample: PlaybackSample, playback: Playback, trackID: String
    ) -> DecoderLifecycleTracker.Evidence? {
        // Music can show a track while it is still buffering it: the position stays at zero and the report
        // comes when the audio starts. The current position then places the start better than the anchor.
        let observedAt = wallClock.addingTimeInterval(-max(0, uptime - sample.at))
        let arrival = trackArrival.flatMap { $0.trackID == trackID ? $0 : nil }
        // In the look that first shows a track, Music can still give the position of the one before.
        // That says nothing of this track, and would put its start minutes back.
        let positionIsOfTrackBefore = arrival.map { $0.sampleAt == sample.at && $0.timing.positionIsOfTrackBefore } ?? false
        let position = positionIsOfTrackBefore ? nil : playback.position
        let byPosition = position.map { observedAt.addingTimeInterval(-max(0, $0)) }
        let shownSince = estimatedStart(of: playback, trackID: trackID)
        let starts = [shownSince] + (byPosition.map { [$0] } ?? [])
        if let reported = starts.lazy.compactMap({
            self.decoderTracker.evidence(trackID: trackID, estimatedStart: $0, resumedAt: self.resumedAt, now: self.wallClock)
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
            trackID: trackID, estimatedStart: start, resumedAt: resumedAt, now: wallClock,
            prepared: .init(previousStart: trackStarts.previousStart, followedEnd: followedEnd)
        )
    }


    /// What a depth is known for: the track that plays, and the device it is heard on.
    public func depthContext(for sample: PlaybackSample?) -> DepthContext? {
        guard let trackID = sample?.playback?.trackID else { return nil }
        let routeID = sample?.route?.map(String.init).joined(separator: ",")
            ?? sample?.preferredOutput(uid: preferredUID)?.endpoint
            ?? previousDevice?.endpoint
            ?? "unconfirmed"
        guard !routeID.isEmpty else { return nil }
        return DepthContext(epoch: epoch, trackID: trackID, routeID: routeID)
    }

    /// Publishes Music's decoder report for the track now showing as soon as the tracker holds it.
    public func applyDecoderEvidence() {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence(),
              let context = depthContext(for: previous) else { return }
        // An item is recorded as the track's only by a look that began after Music logged it starting:
        // a look that was under way then may have come back with the track before.
        let lookBegan = previous.map { wallClock.addingTimeInterval(-max(0, uptime - $0.at)) }
        let startLogged = itemStarts.startLogged(of: evidence.lifecycle)
        if evidence.attributable,
           lookBegan.map({ evidence.mayBeRecorded(byLookBegunAt: $0, startLogged: startLogged) }) ?? false {
            decoderTracker.attribute(
                evidence.lifecycle, to: trackID, heardSince: evidence.preparedAhead ? evidence.since : nil
            )
        }
        // Music's track rate vouches for an item once, when the item is confirmed for the track. That is asked at each
        // look and not only as a report is weighed: the look that weighs it can be one that may not record the item yet,
        // and only an item that was vouched for is followed when Music goes on to another stream inside the track.
        if decoderTracker.noteRateAgreement(evidence.lifecycle, trackID: trackID, trackRate: reportedRate),
           evidence.report.rate != reportedRate {
            // An earlier stream of the item vouches for it, and the one that plays now is followed from here on.
            return applyDecoderEvidence()
        }
        let applied = AppliedDecoderEvidence(context: context, lifecycle: evidence.lifecycle, report: evidence.report)
        guard applied != appliedDecoderEvidence else { return }
        guard evidence.agrees(withTrackRate: reportedRate) else {
            // Music can show the rate of a rendition it is still buffering; its report follows.
            logEvidenceStatus = "Decoder reports \(evidence.report.rate) Hz; Music's track rate is \(reportedRate) Hz."
            return
        }
        let followsItem = evidence.report.rate != reportedRate
        appliedDecoderEvidence = applied
        logEvidenceBackfilledEpoch = epoch
        let now = uptime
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
        var boundary = now - max(0, wallClock.timeIntervalSince(evidence.since))
        // A pause can come in a stream's first moments, before RateCue has set the device for it or seen that it need not. The
        // stream's time is then counted without that pause. A pause that RateCue did not see counts as time that was played:
        // the device is not changed in the middle of a track that was there before RateCue was opened.
        let stream = ItemStream(lifecycle: evidence.lifecycle, rate: evidence.report.rate, depth: evidence.report.depth)
        if answeredStream != stream { boundary += pauses.seconds(since: evidence.since) }
        if stepUpSettled == evidence.lifecycle, let released = stepUpReleasedAt { boundary = max(boundary, released) }
        considerMIDISetupSwitch(
            rate: evidence.report.rate, depth: evidence.report.depth, source: .decoder,
            boundary: boundary, trackID: trackID, observedSample: previous, trackRate: reportedRate,
            lifecycle: evidence.lifecycle, streamDropped: evidence.droppedFrom != nil
        )
    }


    /// The file player's report for the track now showing, if the tracker holds one. The report is tied
    /// to the track by its time, as a decoder report is.
    public func currentFilePlayerEvidence() -> (trackID: String, evidence: FilePlayerTracker.Evidence)? {
        guard automation, let sample = previous, let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID else { return nil }
        let observedAt = wallClock.addingTimeInterval(-max(0, uptime - sample.at))
        let starts = [estimatedStart(of: playback, trackID: trackID)]
            + (playback.position.map { [observedAt.addingTimeInterval(-max(0, $0))] } ?? [])
        guard let evidence = starts.lazy.compactMap({
            self.filePlayerTracker.evidence(trackID: trackID, estimatedStart: $0)
        }).first else { return nil }
        return (trackID, evidence)
    }


    /// Where the track now showing ends, for a write made ahead of the next one: the end Music's file
    /// player scheduled for it, when that player is playing it, and Music's own `finish` otherwise.
    /// See `PredictedTrackEnd`.
    public func predictedTrackEnd(musicFinish: Double) -> PredictedTrackEnd {
        PredictedTrackEnd(
            musicFinish: musicFinish, filePlayer: currentFilePlayerEvidence()?.evidence,
            streamReportedAt: decoderTracker.latestReportAt
        )
    }


    /// The level Music plays the current track at: that of the item its decoder reported for the track,
    /// or its file player. Nil while nothing plays, when Music's log did not say, and when Music's track
    /// rate does not agree with the report, which may then be another track's.
    public var currentMusicLevel: Double? { currentLevelledItem.flatMap { levelTracker.level(of: $0) } }


    /// Music's tag for the item that the decoder or the file player reported for the current track.
    public var currentLevelledItem: String? {
        guard let (_, reportedRate, evidence) = currentDecoderEvidence() else {
            return currentFilePlayerEvidence()?.evidence.lifecycle
        }
        return evidence.agrees(withTrackRate: reportedRate) ? evidence.lifecycle : nil
    }


    /// What the display shows from Music's file player: its report for a track Music's scripting
    /// interface gives no rate for. A track with a rate is shown from that rate, as it was before.
    public var currentFilePlayerCue: FilePlayerCue? {
        guard previous?.playback?.reportedRate == nil,
              let (trackID, evidence) = currentFilePlayerEvidence() else { return nil }
        return FilePlayerCue(trackID: trackID, codec: evidence.codec, rate: evidence.rate)
    }

    /// Records the file player's report as the current track's, so that it stays the track's across a
    /// pause, a seek and a restart. When the report is what the display shows, the session log says so
    /// once. Nothing here gives MIDI Setup Switcher a format: what reaches it from the file player is
    /// the end scheduled for the item, through `predictedTrackEnd(musicFinish:)`.
    public func applyFilePlayerEvidence() {
        guard let (trackID, evidence) = currentFilePlayerEvidence() else { return }
        if evidence.attributable { filePlayerTracker.attribute(evidence.lifecycle, to: trackID) }
        guard let cue = currentFilePlayerCue else { return }
        logEvidenceStatus = "None: Music plays this track with its file player, which logs no decoder report."
        let line = "File player: \(cue.statusText)"
        guard filePlayerLogged != "\(trackID)|\(line)" else { return }
        filePlayerLogged = "\(trackID)|\(line)"
        appendLog(line)
    }

    /// The level Music has set for the item that follows on the audio queue playing now. `end` is when the
    /// track playing is expected to end.
    public func followingMusicLevel(endingAt end: TimeInterval) -> Double? {
        currentDecoderEvidence().flatMap { _, _, evidence in
            levelTracker.level(
                following: evidence.lifecycle,
                endingAt: wallClock.addingTimeInterval(end - uptime)
            )
        }
    }
}
