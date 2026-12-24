// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import RateCuePolicy
import Testing

/// Pause Music While the Device Switches, at a track's end: when the pause goes out, and when Music is
/// moved to the end of the track it holds so that what is left of it is not played.
struct TrackEndHoldTests {
    private struct Unanswered: Error {}

    /// Where Music stops playing the ending track: the `finish` of the track of December 20, 2026.
    private static let finish = 146.933

    /// A Music that plays on while it is asked for its position. A read takes `cost`, and the position
    /// it gives is that of the middle of the read.
    private final class PlayingMusic {
        var clock: TimeInterval
        let began: TimeInterval
        let from: Double
        let cost: TimeInterval
        var reads = 0
        var sleeps: [TimeInterval] = []

        init(at clock: TimeInterval = 1_000, from: Double, cost: TimeInterval = 0.004) {
            self.clock = clock
            began = clock
            self.from = from
            self.cost = cost
        }

        func position() -> Double {
            reads += 1
            clock += cost / 2
            let value = from + (clock - began)
            clock += cost / 2
            return value
        }

        /// What is left of the track at the clock's present time.
        var left: TimeInterval { TrackEndHoldTests.finish - (from + (clock - began)) }

        func approach(lead: TimeInterval = 0.108, limit: TimeInterval = TrackEndHold.maximumApproach) -> TimeInterval? {
            TrackEndHold.approach(
                finish: TrackEndHoldTests.finish, lead: lead, limit: limit, position: { self.position() },
                now: { self.clock }, sleep: { self.sleeps.append($0); self.clock += $0 }
            )
        }
    }

    @Test func thePauseWaitsUntilATenthOfASecondOfTheTrackIsLeft() throws {
        // The write is decided some 0.35 s before the end, and the checks before it take a moment.
        let music = PlayingMusic(from: Self.finish - 0.31)
        let left = try #require(music.approach())
        // The pause goes out with 108 ms left: Music applies it some 8 ms later.
        #expect(abs(left - 0.108) < 0.001)
        #expect(abs(music.left - 0.108) < 0.001)
        #expect(abs(music.clock - (1_000 + 0.31 - 0.108)) < 0.001)
        // Music is read again as the moment nears, and not so often that the reads delay one another.
        #expect((3...7).contains(music.reads))
        // The last part of the wait is slept in steps too short to end late.
        #expect(music.sleeps.last.map { $0 <= TrackEndHold.sleepStep } == true)

        // A read that takes as long as Music's slowest near a track's end does not move the pause.
        let slow = PlayingMusic(from: Self.finish - 0.31, cost: 0.02)
        #expect(abs(try #require(slow.approach()) - 0.108) < 0.001)
        #expect(abs(slow.left - 0.108) < 0.001)
    }

    @Test func aPauseThatCannotBeTimedGoesOutAtOnce() {
        // Less is left than the pause is aimed at: the checks before the write took long.
        let late = PlayingMusic(from: Self.finish - 0.06)
        #expect(late.approach().map { abs($0 - 0.056) < 0.001 } == true)
        #expect(late.reads == 1)
        #expect(late.sleeps.isEmpty)

        // The track has already ended by Music's position.
        let over = PlayingMusic(from: Self.finish + 0.02)
        #expect(over.approach().map { $0 < 0 } == true)
        #expect(over.sleeps.isEmpty)

        // The end lies further off than the wait may last: the prediction was wrong, and Music is
        // paused where it is, as it was before the pause was timed.
        let far = PlayingMusic(from: Self.finish - 30)
        #expect(far.approach().map { abs($0 - 29.996) < 0.001 } == true)
        #expect(far.reads == 1)
        #expect(far.sleeps.isEmpty)
        // The longest wait that is made ends with a tenth of a second left.
        let longest = PlayingMusic(from: Self.finish - 0.55)
        #expect(longest.approach().map { abs($0 - 0.108) < 0.001 } == true)
        #expect(longest.clock - longest.began <= TrackEndHold.maximumApproach)

        // Music gives no position.
        var clock = 1_000.0
        let unanswered = TrackEndHold.approach(
            finish: Self.finish, position: { throw Unanswered() }, now: { clock }, sleep: { clock += $0 }
        )
        #expect(unanswered == nil)
        #expect(clock == 1_000)
    }

    /// What Music answers after a pause, one look at a time. A nil state is a read Music did not
    /// answer. The last look repeats.
    private struct Look {
        var state: Playback.State? = .paused
        var track: String? = "ending"
        var position: Double? = TrackEndHoldTests.finish - 0.088
    }

    private struct Settled {
        let report: TrackEndHold.Report
        var moves: [Double] = []
        var looks = 0
        var elapsed: TimeInterval = 0
    }

    /// Runs the check 0.23 s after the pause, which is when the device has answered. A read takes 4 ms.
    /// The check asks whether Music's log says an item has started before each look and once more
    /// before the move: `startedOnCheck` is the first time, counted from 0, that the answer is yes.
    private static func settle(
        _ looks: [Look], startedOnCheck: Int? = nil, moveFails: Bool = false, movesToEnd: Bool = true
    ) -> Settled {
        let pausedAt = 1_000.0
        var clock = pausedAt + 0.23
        let began = clock
        var index = 0
        var checks = 0
        var moves: [Double] = []
        func look() -> Look { looks[min(index, looks.count - 1)] }
        let report = TrackEndHold.settle(
            finish: finish, trackID: "ending", movesToEnd: movesToEnd, pausedAt: pausedAt,
            nextItemStarted: {
                defer { checks += 1 }
                return startedOnCheck.map { checks >= $0 } ?? false
            },
            state: {
                clock += 0.004
                guard let state = look().state else {
                    index += 1
                    throw Unanswered()
                }
                // A look that is not paused asks nothing more.
                if state != .paused { index += 1 }
                return state
            },
            trackID: {
                clock += 0.004
                let track = look().track
                if track != "ending" { index += 1 }
                return track
            },
            position: {
                clock += 0.004
                defer { index += 1 }
                guard let position = look().position else { throw Unanswered() }
                return position
            },
            move: {
                if moveFails { throw Unanswered() }
                moves.append($0)
            },
            now: { clock }, sleep: { clock += $0 }
        )
        return Settled(report: report, moves: moves, looks: index, elapsed: clock - began)
    }

    @Test func aTrackHeldNearItsEndIsMovedToTheEnd() {
        // Music shows the ending track paused 88 ms short of its end, twice: as on December 20, 2026.
        let held = Self.settle([Look()])
        #expect(held.report.settlement == .movedToEnd)
        #expect(held.report.remainder.map { abs($0 - 0.088) < 0.0001 } == true)
        #expect(held.moves == [Self.finish])
        #expect(held.looks == 2)
        // Two looks, the move, and the time Music takes to complete it: about a tenth of a second.
        #expect(held.elapsed < 0.15)

        // Music's position settles within a few milliseconds of where it first stood.
        let settling = Self.settle([Look(position: Self.finish - 0.099), Look(position: Self.finish - 0.091)])
        #expect(settling.report.settlement == .movedToEnd)
        #expect(settling.report.remainder.map { abs($0 - 0.091) < 0.0001 } == true)

        // Its answers trail its player: it still says it is playing, then gives a position that ran
        // on past the end, and only then the place where it stopped.
        let trailing = Self.settle([
            Look(state: .playing), Look(position: Self.finish + 0.048), Look(position: Self.finish - 0.067),
            Look(position: Self.finish - 0.063),
        ])
        #expect(trailing.report.settlement == .movedToEnd)
        #expect(trailing.report.remainder.map { abs($0 - 0.063) < 0.0001 } == true)
        #expect(trailing.moves == [Self.finish])

        // A position that jumps is not one that stands still: the two that agree are waited for.
        let jumping = Self.settle([
            Look(position: Self.finish - 0.2), Look(position: Self.finish - 0.09), Look(position: Self.finish - 0.09),
        ])
        #expect(jumping.report.settlement == .movedToEnd)
        #expect(jumping.looks == 3)

        // Asked before Music's answers can be relied on, the check waits first.
        var clock = 1_000.02
        var sleeps: [TimeInterval] = []
        _ = TrackEndHold.settle(
            finish: Self.finish, trackID: "ending", pausedAt: 1_000, nextItemStarted: { false },
            state: { .paused }, trackID: { "ending" }, position: { Self.finish - 0.088 }, move: { _ in },
            now: { clock }, sleep: { sleeps.append($0); clock += $0 }
        )
        #expect(sleeps.first.map { abs($0 - (TrackEndHold.answerDelay - 0.02)) < 0.0001 } == true)
    }

    @Test func musicIsNotMovedWhenThePauseCameAfterTheTracksEnd() {
        // Music's log says an item has started. Whatever Music answers, it is left where it is: for
        // a quarter of a second its answers can still describe the track that ended.
        let logged = Self.settle([Look()], startedOnCheck: 0)
        #expect(logged.report == .init(remainder: nil, settlement: .nextTrackStarted))
        #expect(logged.moves.isEmpty)
        #expect(logged.looks == 0)

        // The log says so between the two looks, or after them and before the move.
        let between = Self.settle([Look()], startedOnCheck: 1)
        #expect(between.report.settlement == .nextTrackStarted)
        #expect(between.moves.isEmpty)
        let lastMoment = Self.settle([Look()], startedOnCheck: 2)
        #expect(lastMoment.report.settlement == .nextTrackStarted)
        #expect(lastMoment.moves.isEmpty)

        // Without the log: Music shows another track paused.
        let another = Self.settle([Look(track: "next", position: 0.024)])
        #expect(another.report == .init(remainder: nil, settlement: .nextTrackStarted))
        #expect(another.moves.isEmpty)

        // What Music answered 145 ms after such a pause: still playing, the track that ended, at its end.
        // Then the next track, paused 24 ms in.
        let trailing = Self.settle([
            Look(state: .playing, position: Self.finish), Look(track: "next", position: 0.024),
        ])
        #expect(trailing.report.settlement == .nextTrackStarted)
        #expect(trailing.moves.isEmpty)

        // The track that ended, shown paused at its end and never short of it.
        let atEnd = Self.settle([Look(position: Self.finish)])
        #expect(atEnd.report == .init(remainder: nil, settlement: .notMoved))
        #expect(atEnd.moves.isEmpty)
        #expect(atEnd.elapsed >= TrackEndHold.settleLimit)

        // The same track is next, as with Repeat One: Music is 24 ms into it, not near its end.
        let again = Self.settle([Look(position: 0.024)])
        #expect(again.report.settlement == .notMoved)
        #expect(again.moves.isEmpty)
    }

    @Test func musicIsNotMovedUnlessItShowsTheTrackHeldNearItsEnd() {
        // Paused well before the end: what is left is played, as it was before.
        let early = Self.settle([Look(position: Self.finish - 0.8)])
        #expect(early.report.settlement == .notMoved)
        #expect(early.report.remainder.map { abs($0 - 0.8) < 0.0001 } == true)
        #expect(early.moves.isEmpty)
        #expect(early.looks == 1)

        // A position that keeps moving is a track that is not held.
        let moving = Self.settle((0..<40).map { Look(position: Self.finish - 0.45 + Double($0) * 0.02) })
        #expect(moving.report.settlement == .notMoved)
        #expect(moving.moves.isEmpty)

        // Music goes on saying it is playing.
        let playing = Self.settle([Look(state: .playing)])
        #expect(playing.report == .init(remainder: nil, settlement: .notMoved))
        #expect(playing.elapsed >= TrackEndHold.settleLimit)
        #expect(playing.elapsed < TrackEndHold.settleLimit + 0.1)

        // The listener stopped Music.
        #expect(Self.settle([Look(state: .stopped)]).report.settlement == .notMoved)

        // Music does not answer: three reads without one end the check.
        let silent = Self.settle([Look(state: nil)])
        #expect(silent.report.settlement == .notMoved)
        #expect(silent.looks == 3)
        #expect(Self.settle([Look(position: nil)]).report.settlement == .notMoved)
        // One read without an answer is tried again.
        let once = Self.settle([Look(state: nil), Look(), Look()])
        #expect(once.report.settlement == .movedToEnd)

        // Music refuses the move: it is started again where it is, and the timing says so.
        let refused = Self.settle([Look()], moveFails: true)
        #expect(refused.report.settlement == .notMoved)
        #expect(refused.report.remainder.map { abs($0 - 0.088) < 0.0001 } == true)
    }

    @Test func musicIsNotMovedToAnEndThatIsNotItsOwnFinishAndIsStartedWhereItStands() {
        // The end is the one Music's file player scheduled, 1.80 s past the `finish` Music gives, as
        // on December 24, 2026, or some 3 s short of it. Music shows the track held 88 ms before
        // that end: it is asked the same, and its position is not set.
        let held = Self.settle([Look()], movesToEnd: false)
        #expect(held.report.settlement == .notMoved)
        #expect(held.report.remainder.map { abs($0 - 0.088) < 0.0001 } == true)
        #expect(held.moves.isEmpty)
        #expect(held.looks == 2)
        // The timing then says where Music was paused, and that it was not moved.
        var timing = MenuDiagnosticsSnapshot.PredictedSwitch(
            decidedAt: Date(timeIntervalSince1970: 1_798_132_870), leadMilliseconds: 150,
            predictedRateHz: 192_000, predictedBitDepth: 24, deviceRateHzBefore: 44_100, deviceBitDepthBefore: 16,
            sampleAgeMilliseconds: 139, predictedBoundaryMilliseconds: 382
        )
        timing.pauseAimedAtTrackEnd = true
        var outcome = MIDISetupSwitcher.Outcome(
            disposition: .submitted, readback: RateReadback(rate: 192_000, at: 1_000.552, depth: 24),
            warning: nil, verifiedSample: nil
        )
        outcome.pausedAt = 1_000.323
        outcome.trackEnd = held.report
        timing.note(outcome, decidedUptime: 1_000)
        #expect(timing.pauseOutcome == "notMoved")
        #expect(timing.timingText.contains("; Music paused +323 ms, 88 ms before the track's end, and not moved to the end;"))

        // Music is then started with `play`, once, as after any pause RateCue made.
        var plays = 0
        var reads = 0
        let resumed = MusicObserver.resumeAfterHold(
            state: {
                defer { reads += 1 }
                return reads == 0 ? .paused : .playing
            },
            position: { Self.finish - 0.088 }, play: { plays += 1 }, sleep: { _ in }
        )
        #expect(resumed)
        #expect(plays == 1)

        // A pause that came after the track's end is still seen for what it is.
        let late = Self.settle([Look()], startedOnCheck: 2, movesToEnd: false)
        #expect(late.report == .init(remainder: nil, settlement: .nextTrackStarted))
        #expect(late.moves.isEmpty)
        #expect(Self.settle([Look(track: "next", position: 0.024)], movesToEnd: false).report.settlement == .nextTrackStarted)

        // An end that is Music's own finish: the position is set, as it was.
        let own = Self.settle([Look()], movesToEnd: true)
        #expect(own.report.settlement == .movedToEnd)
        #expect(own.moves == [Self.finish])
        // A target is one Music is moved to unless it says otherwise.
        #expect(TrackEndHold.Target(trackID: "ending", finish: Self.finish, nextItemStarted: { false }).movesToEnd)
        #expect(!TrackEndHold.Target(
            trackID: "ending", finish: Self.finish, movesToEnd: false, nextItemStarted: { false }
        ).movesToEnd)
    }

    @Test func aWriteThatWaitsForThePauseHasThatMuchLongerToComplete() {
        func candidate(writeDelay: TimeInterval) -> MIDISetupSwitchCandidate {
            MIDISetupSwitchCandidate(
                epoch: Epoch(playback: 4, route: 8), trackID: "ending", rate: 44_100, depth: 16, source: .prebuffer,
                playbackBoundary: 1_000, observedAt: 1_000, endpoint: "dac", writeDelay: writeDelay
            )
        }
        #expect(candidate(writeDelay: 0).deadline == 1_000.5)
        #expect(candidate(writeDelay: TrackEndHold.maximumApproach).deadline == 1_000.5 + TrackEndHold.maximumApproach)
        #expect(candidate(writeDelay: -1).deadline == 1_000.5)
        // The write is decided early enough to wait for the pause, and no earlier than a prediction may be.
        #expect(TrackEndHold.decisionLead > TrackEndHold.pauseBeforeEnd + 0.15)
        #expect(TrackEndHold.decisionLead <= PredictiveSwitchTiming.maximumLead)
        #expect(TrackEndHold.decisionLead + PredictiveSwitchTiming.tolerance + 0.05 <= TrackEndHold.maximumApproach + TrackEndHold.pauseBeforeEnd)
    }

    @Test func theTimingRecordSaysWhereMusicWasPausedAndWhetherItWasMoved() throws {
        func record() -> MenuDiagnosticsSnapshot.PredictedSwitch {
            var timing = MenuDiagnosticsSnapshot.PredictedSwitch(
                decidedAt: Date(timeIntervalSince1970: 1_797_614_799), leadMilliseconds: 150,
                predictedRateHz: 44_100, predictedBitDepth: 16, deviceRateHzBefore: 96_000, deviceBitDepthBefore: 24,
                sampleAgeMilliseconds: 139, predictedBoundaryMilliseconds: 382
            )
            timing.pauseAimedAtTrackEnd = true
            return timing
        }
        func outcome(_ report: TrackEndHold.Report?) -> MIDISetupSwitcher.Outcome {
            var outcome = MIDISetupSwitcher.Outcome(
                disposition: .submitted, readback: RateReadback(rate: 44_100, at: 1_000.552, depth: 16),
                warning: nil, verifiedSample: nil
            )
            outcome.pausedAt = 1_000.323
            outcome.resumedAt = 1_001.326
            outcome.writeStartedAt = 1_000.323
            outcome.writeReturnedAt = 1_000.335
            outcome.trackEnd = report
            return outcome
        }

        // The write of December 20, 2026, from 96 kHz / 24-bit to 44.1 kHz / 16-bit.
        var moved = record()
        moved.note(outcome(.init(remainder: 0.0883, settlement: .movedToEnd)), decidedUptime: 1_000)
        #expect(moved.pausedBeforeEndMilliseconds == 88)
        #expect(moved.pauseOutcome == "movedToEnd")
        moved.decoderReportMilliseconds = 1_414
        moved.outcome = "confirmed"
        #expect(moved.timingText == "pause aimed at the track's end; decided 382 ms before the predicted boundary "
            + "from a sample 139 ms old; Music paused +323 ms, 88 ms before the track's end, and moved to the end; "
            + "write started +323 ms, returned +335 ms; readback +552 ms; Music resumed +1326 ms; "
            + "decoder report +1414 ms; confirmed")

        var late = record()
        late.note(outcome(.init(remainder: nil, settlement: .nextTrackStarted)), decidedUptime: 1_000)
        #expect(late.pausedBeforeEndMilliseconds == nil)
        #expect(late.pauseOutcome == "nextTrackStarted")
        #expect(late.timingText.contains("; Music paused +323 ms, after the next track had started; write started"))

        var early = record()
        early.note(outcome(.init(remainder: 0.8, settlement: .notMoved)), decidedUptime: 1_000)
        #expect(early.timingText.contains(
            "; Music paused +323 ms, 800 ms before the track's end, and not moved to the end; write started"
        ))
        var unknown = record()
        unknown.note(outcome(.init(remainder: nil, settlement: .notMoved)), decidedUptime: 1_000)
        #expect(unknown.timingText.contains("; Music paused +323 ms and not moved to the end; write started"))

        // A pause that was not made says nothing of the track's end.
        var unheld = record()
        var plain = outcome(nil)
        plain.pausedAt = nil
        plain.resumedAt = nil
        unheld.note(plain, decidedUptime: 1_000)
        #expect(unheld.pauseOutcome == nil)
        #expect(unheld.timingText.hasPrefix(
            "pause aimed at the track's end; decided 382 ms before the predicted boundary from a sample 139 ms old; "
                + "write started +323 ms"
        ))

        // The new fields are kept through the snapshot, and a record written before them still reads.
        let data = try JSONEncoder().encode(moved)
        #expect(try JSONDecoder().decode(MenuDiagnosticsSnapshot.PredictedSwitch.self, from: data) == moved)
        var older = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["pauseAimedAtTrackEnd", "pausedBeforeEndMilliseconds", "pauseOutcome"] {
            #expect(older.removeValue(forKey: key) != nil)
        }
        let decoded = try JSONDecoder().decode(
            MenuDiagnosticsSnapshot.PredictedSwitch.self, from: JSONSerialization.data(withJSONObject: older)
        )
        #expect(decoded.pauseOutcome == nil)
        #expect(decoded.timingText.hasPrefix("lead setting 150 ms; decided 382 ms before the predicted boundary "))
        #expect(decoded.timingText.contains("; Music paused +323 ms; write started +323 ms"))
    }
}
