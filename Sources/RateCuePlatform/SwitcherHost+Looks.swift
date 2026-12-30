// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RateCuePolicy

/// Whether a look that shows the track start over is taken as that.
public enum TrackChangeHold {
    case none, holding, released
}

/// What a look is taken as: the sample to go on with, which is the one before where the look says nothing new.
public struct LookReading {
    public let sample: PlaybackSample
    /// Music gave no answer.
    public let isUnanswered: Bool
    /// Music stands still because RateCue paused it for a write.
    public let isHeldBySwitch: Bool
    public let changeHold: TrackChangeHold

    /// True when `sample` is the one before.
    public var keepsTheOneBefore: Bool { isUnanswered || isHeldBySwitch || changeHold == .holding }
}

/// What the wait until the next look at Music ends with.
public enum LookPace: Equatable, Sendable {
    /// A look, after so many milliseconds.
    case look(afterMilliseconds: Int)
    /// A predicted write that is due before the next look: it is decided then, on the sample in hand.
    case decide(afterMilliseconds: Int)
}

// What each look at Music and the device means for the MIDI Setup Switcher: whether playback or the route
// changed, which begins a new epoch and gives up a write made for the old one, the order in which the
// evidence is then weighed, and when to look again. And what a changed option means for it.
extension SwitcherHost {
    /// RateCue itself pauses Music for a moment around a held write. That is not a change of playback.
    func isHeldBySwitch(_ observed: PlaybackSample, pid: pid_t?) -> Bool {
        midiSetupSwitchHoldsPlayback && isSwitching
            && pid != nil && pid == previousMusicPID
            && previous?.playback?.state == .playing && observed.playback?.state == .paused
    }

    /// While a device goes to another format, Music plays to no device for a moment. It was 0.09 to 0.71 seconds with a
    /// USB DAC on Dec 28, 2026, and Music can have its device back well before the new format is there. That is no other
    /// route, and no reason to give up the write that has brought it about.
    ///
    /// Not in a look that shows something new. The write is given up then, and the next one is weighed by where Music
    /// plays to: it cannot be made while that is nowhere.
    private func lostRouteToSwitch(_ observed: PlaybackSample, pid: pid_t?, _ changeHold: TrackChangeHold) -> Bool {
        isSwitching && observed.route == nil && !playbackChanged(observed, pid: pid, changeHold)
    }

    /// The track plays from its beginning again: its position has gone back there, or the wait for another track has
    /// ended with none.
    private func hasBegunAgain(_ sample: PlaybackSample, _ changeHold: TrackChangeHold) -> Bool {
        if changeHold == .released { return true }
        guard let old = previous?.playback?.position, let new = sample.playback?.position else { return false }
        return old - new > 0.5 && new >= 0 && new < 1
    }

    /// Whether a look shows other playback than the one before.
    private func playbackChanged(_ sample: PlaybackSample, pid: pid_t?, _ changeHold: TrackChangeHold) -> Bool {
        previous?.playback?.trackID != sample.playback?.trackID
            || previous?.playback?.state != sample.playback?.state
            || previous?.playback?.reportedRate != sample.playback?.reportedRate
            || previousMusicPID != pid || previous?.format != sample.format || hasBegunAgain(sample, changeHold)
    }

    /// Music can restart the position before its scripting interface shows the next track. While a decoder
    /// report says another item just began, wait briefly for the track to change instead of treating the
    /// sample as a replay of the old one. A track that really did replay is accepted once the wait ends.
    func trackChangeHold(_ observed: PlaybackSample, pid: pid_t?, at now: TimeInterval) -> TrackChangeHold {
        guard pid != nil, pid == previousMusicPID,
              let old = previous?.playback, old.state == .playing,
              let new = observed.playback, new.state == .playing,
              let trackID = new.trackID, old.trackID == trackID,
              let oldPosition = old.position, let newPosition = new.position,
              oldPosition - newPosition > 0.5, newPosition >= 0 else {
            trackChangeHoldSince = nil
            return .none
        }
        if let since = trackChangeHoldSince {
            guard now - since >= 1.5 else { return .holding }
            trackChangeHoldSince = nil
            return .released
        }
        // The look before was the first to show this track, and had the position of the one before it. The track has not
        // gone back: it has only just come, and there is no other to wait for.
        if let trackArrival, trackArrival.trackID == trackID, trackArrival.sampleAt == previous?.at,
           trackArrival.timing.positionIsOfTrackBefore { return .none }
        guard newPosition < 1.5, decoderTracker.hasUnclaimedStart(since: wallClock.addingTimeInterval(-3)),
              // A skip taken back at once: Music has gone to the same track again, and there is no change to wait for.
              !decoderTracker.beganAnew(trackID) else {
            return .none
        }
        trackChangeHoldSince = now
        return .holding
    }

    /// What a look that came back at `now` is taken as. Where that is the look before, it is what Music said then: the
    /// devices are as they are now. RateCue may have set one since.
    public func reading(of observed: PlaybackSample, pid: pid_t?, at now: TimeInterval) -> LookReading {
        let holdPlayback = observationHold.retainPrevious(
            observedPlaybackAvailable: observed.playback != nil,
            sameProcess: pid != nil && pid == previousMusicPID,
            previousWasPlaying: previous?.playback?.state == .playing, lookedAt: observed.at
        )
        let changeHold: TrackChangeHold = holdPlayback
            ? .none : trackChangeHold(observed, pid: pid, at: now)
        // RateCue itself pauses Music for a moment around a held write. That is not a change of playback.
        let switchHold = isHeldBySwitch(observed, pid: pid)
        let sample: PlaybackSample
        if holdPlayback { appendLog("Holding current playback through transient Music observation failure") }
        if holdPlayback || switchHold || changeHold == .holding, let previous {
            sample = previous.with(outputs: observed.outputs)
        } else if let route = previous?.route, lostRouteToSwitch(observed, pid: pid, changeHold) {
            sample = observed.with(route: route)
        } else {
            sample = observed
        }
        // Said once for a run of such looks, so that a Music that goes on not answering does not fill the log.
        if observed.rateKept, previous?.rateKept != true {
            appendLog("Music left the track's sample rate unanswered in one look; kept the rate it gave before")
        }
        return LookReading(
            sample: sample, isUnanswered: holdPlayback, isHeldBySwitch: switchHold, changeHold: changeHold
        )
    }

    /// Takes the sample a look ends with, before it becomes `previous`, and gives the chosen device as it is in
    /// that sample. `preferencesChanged` is true for the first look after the options were changed.
    public func takeLook(_ look: LookReading, pid: pid_t?, preferencesChanged: Bool) -> OutputDevice? {
        let sample = look.sample
        if let playback = sample.playback {
            pauses.note(playback.state, isAnotherTrack: playback.trackID != lastPlayingTrackID, at: wallClock)
        }
        if sample.playback?.state == .playing, let trackID = sample.playback?.trackID {
            if previous?.playback?.state != .playing {
                // Music logs the format again when a track resumes; a different track is matched by its start. One that
                // was skipped to in the pause reports as Music resumes too, and can have been moved along there.
                resumedAt = lastPlayingTrackID == nil || lastPlayingTrackID == trackID
                    || previous?.playback?.pausedIn == trackID ? wallClock : nil
            } else if lastPlayingTrackID != trackID {
                resumedAt = nil
            }
            // A look that had the track before while this one played already may have recorded this one's item for it.
            if let earlier = lastPlayingTrackID, earlier != trackID, let lastPlayingTrackSeenAt {
                decoderTracker.releaseItemGoneTo(at: lastPlayingTrackSeenAt, recordedFor: earlier)
            }
            lastPlayingTrackID = trackID
            let seenAt = wallClock.addingTimeInterval(-max(0, uptime - sample.at))
            lastPlayingTrackSeenAt = seenAt
            decoderTracker.recordItemStartedAnew(for: trackID, byLookBegunAt: seenAt)
        }
        let hasBegunAgain = hasBegunAgain(sample, look.changeHold)
        let playbackChanged = playbackChanged(sample, pid: pid, look.changeHold)
        if look.changeHold != .holding {
            logPlaybackAnchor.observe(
                sample.playback, at: wallClock,
                restarted: hasBegunAgain || previousMusicPID != pid
            )
            if sample.playback?.state == .playing, let trackID = sample.playback?.trackID,
               let startedAt = logPlaybackAnchor.startedAt(for: trackID) {
                trackStarts.note(trackID: trackID, startedAt: startedAt)
            }
        }
        if previous?.playback?.reportedRate != sample.playback?.reportedRate {
            trackRateChanged()
        }
        let preferred = sample.preferredOutput(uid: preferredUID)
        follow(device: preferred, musicPID: pid)
        let deviceChosen = previousDevice?.objectID != preferred?.objectID || previousDevice?.uid != preferred?.uid
            || preferencesChanged
        let routeChanged = previous?.route != sample.route || deviceChosen
        if playbackChanged || routeChanged || previous == nil {
            // A predicted write is meant to span the track change; everything else is tied to its epoch.
            if !midiSetupSwitchIsPredictive {
                cancelSwitch()
                midiSetupStatus = nil
            }
            midiSetupAttempt = nil
            epochWillChange()
            let trackChanged = if let old = previous?.playback?.trackID, let new = sample.playback?.trackID {
                old != new
            } else { false }
            trackArrival = nil
            if trackChanged, let before = previous, before.playback?.state == .playing,
               sample.playback?.state == .playing {
                let timing = TrackChangeTiming(
                    remainingBefore: TrackChangeTiming.remaining(
                        position: before.playback?.position, finish: before.playback?.finish,
                        sampleAge: sample.at - before.at
                    ),
                    positionNow: sample.playback?.position, sinceLastSample: sample.at - before.at,
                    positionBefore: TrackChangeTiming.carried(
                        position: before.playback?.position, sampleAge: sample.at - before.at
                    )
                )
                appendLog(timing.logLine)
                // How the track came to be showing decides how soon the item Music prepared for it is taken.
                if let trackID = sample.playback?.trackID { trackArrival = (trackID, sample.at, timing) }
                // After quick skips the look before can have come back with the track before while this one played
                // already. What was recorded then for that one is this track's.
                if let position = timing.positionNow, let earlier = before.playback?.trackID {
                    decoderTracker.releaseItemGoneTo(
                        at: wallClock.addingTimeInterval(-max(0, uptime - sample.at) - position), recordedFor: earlier,
                        now: wallClock
                    )
                }
            }
            playbackBoundary = sample.at
            epoch = Epoch(playback: epoch.playback + (playbackChanged ? 1 : 0), route: epoch.route + (routeChanged ? 1 : 0))
            epochBegan(sample, before: previous, deviceChosen: deviceChosen)
        }
        if let lateWrite, lateWrite.hasArrived(on: preferred, at: uptime) {
            // The track that plays was weighed against the format the device had before. It is weighed again.
            self.lateWrite = nil
            midiSetupAttempt = nil
            appliedDecoderEvidence = nil
            answeredStream = nil
            // Or the next track has not come, and the device is prepared for it from here on: it is set back if none comes.
            // A look in a pause names no track.
            let shown = sample.playback?.trackID
            if predictiveSwitch == nil, let ahead = lateWrite.ahead, shown == nil || shown == ahead.endingTrackID {
                predictiveSwitch = ahead
            }
        }
        return preferred
    }

    /// Decoder evidence first: a report that already arrived should reach the display and the switcher
    /// in the same pass that first sees its track. Not in a pass whose look came back with nothing:
    /// Music gives no answer while it changes the track it shows, and a report that arrived
    /// meanwhile would be given to the track seen before.
    public func weighEvidence(lookHadAnswer: Bool) {
        resolveStepUpWait()
        if lookHadAnswer { applyDecoderEvidence() }
        applyFilePlayerEvidence()
        resolvePredictiveSwitch()
        considerPredictiveSwitch()
    }

    // MARK: When to look again

    /// While a write holds Music, Music is asked nothing else: it answers one question at a time, and the
    /// write times its pause by the answers.
    public var isHoldingMusic: Bool { midiSetupSwitchHoldsPlayback && isSwitching }

    /// The milliseconds between two looks while nothing asks for one sooner.
    public var regularLookInterval: Int {
        previous?.playback?.state == .playing ? 300 : automation && previous?.playback != nil ? 500 : 1_000
    }

    /// When to look next, `regular` milliseconds from now or sooner.
    public func pace(regular: Int) -> LookPace {
        var interval = regular
        // Around a track boundary Music's scripting interface lags its decoder: look again quickly
        // while a new item has begun that no track has claimed, or a predicted write is due or pending.
        if automation, previous?.playback?.state == .playing {
            if trackChangeHoldSince != nil
                || decoderTracker.hasUnclaimedStart(since: wallClock.addingTimeInterval(-2)) {
                interval = min(interval, 40)
            }
            if predictiveSwitch != nil { interval = min(interval, 100) }
            if let wake = predictiveWakeAt, let sample = previous {
                let now = uptime
                func milliseconds(until time: TimeInterval) -> Int { Int(((time - now) * 1_000).rounded(.up)) }
                switch PredictiveSwitchApproach.plan(wake: wake, sampleAt: sample.at, sampleCost: sampleCost) {
                case let .decide(at):
                    let delay = max(1, milliseconds(until: at))
                    // A shorter wait that is due for another reason keeps its turn.
                    guard delay <= max(interval, 320) else { break }
                    return .decide(afterMilliseconds: delay)
                case let .sample(by):
                    interval = min(interval, max(15, milliseconds(until: by)))
                }
            }
        } else if automation, previousMusicPID != nil, previous?.playback == nil,
                  decoderTracker.hasUnclaimedStart(since: wallClock.addingTimeInterval(-2)) {
            // Music has given several looks in a row no answer, just as a new item began. A device is set for it within
            // two seconds after that or not at all, so the next look does not wait for its turn.
            interval = min(interval, 40)
        }
        return .look(afterMilliseconds: interval)
    }

    // MARK: The options

    /// Called before `next` takes the place of `settings`: a write in flight or standing that the listener has
    /// switched off is given up, and the track that plays is weighed again where the device can be given
    /// something else for it.
    public func optionsChange(to next: RateCueSettings) {
        if next.stopsSwitch(comparedTo: settings) {
            cancelSwitch()
            midiSetupSwitchIsPredictive = false
            predictiveSwitch = nil
            settlePredictedSwitch("cancelled")
        }
        if next.weighsTrackAgain(comparedTo: settings) {
            midiSetupAttempt = nil
            midiSetupStatus = nil
            midiSetupWritten = nil
            depthRoom = DepthRoom()
            predictiveAttemptLifecycle = nil
            predictiveWakeAt = nil
            stepUpWait = nil
            // Let the current evidence be weighed again under the new options.
            appliedDecoderEvidence = nil
        }
    }
}
