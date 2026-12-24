// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Where Music is paused for a device switch made at a track's end, and what becomes of the part of
/// the track that is left.
///
/// Through 0.9.1 the pause went out as soon as the write was decided, the Switch Ahead time before the
/// track's end. Music stopped with the rest of the track unplayed, and played it when it was started
/// again: on December 20, 2026, eleven such pauses each left 144 to 183 ms of the ending track to play
/// after the silence, followed by a gap of about a tenth of a second before the next track. Where one
/// track runs into the next that was heard as a stutter, and it was heard again when the transition
/// was played again.
///
/// So the pause is aimed at the track's end, and what is left when Music stops is not played. Once the
/// device has changed, Music is moved to the end of the track it holds and started: it then ends that
/// track at once and begins the next from its start, about 0.2 s after it was started.
///
/// Music is moved only when it shows that it holds the ending track near its end. A pause that reaches
/// Music in the last moments of a track is applied to the next one instead, and for a quarter of a
/// second Music's answers can still describe the track that ended. Moved then, the next track would
/// jump or end.
///
/// Nor is Music moved to an end that is not the `finish` it gives for the track. The end its file
/// player schedules can lie to either side of that: see `PredictedTrackEnd`. What Music does with a
/// player position there is not known. Music is then started where it stands, a tenth of a second
/// before the end, and plays that and goes on to the next track by itself.
public enum TrackEndHold {
    /// How long before the predicted end of the track a held write is decided. The checks before the
    /// write took up to 53 ms on December 20, 2026, and the pause has to be timed after them.
    public static let decisionLead: TimeInterval = 0.35
    /// How much of the track is left when Music stops. A pause Music received 20 ms before a track's
    /// end was applied to the next track; one applied 67 ms before the end held the track.
    public static let pauseBeforeEnd: TimeInterval = 0.1
    /// Music applied a pause 5 to 16 ms after it received it, so the pause is sent a little before
    /// that much of the track is left.
    static let pauseLatency: TimeInterval = 0.008
    /// The longest wait for the moment to pause. A track's end that lies further off was predicted
    /// wrongly, and Music is paused at once, as it was before the pause was timed.
    public static let maximumApproach: TimeInterval = 0.45
    /// The last part of the wait is slept in short steps, after a last read of Music's position.
    static let finalStretch: TimeInterval = 0.035
    static let sleepStep: TimeInterval = 0.0002

    /// Music's answers trail its player after a pause. Asked at once, it took 142 and 180 ms to answer
    /// and said it was playing, and the first position it gave ran on past the track's end. So it is
    /// asked nothing until this long after the pause.
    static let answerDelay: TimeInterval = 0.15
    /// How long Music is given to show the ending track held, once it is asked.
    static let settleLimit: TimeInterval = 0.6
    static let pollInterval: TimeInterval = 0.025
    /// Two positions this far apart in time that agree this closely are a track standing still.
    static let agreementInterval: TimeInterval = 0.03
    static let agreement: TimeInterval = 0.015
    /// A held track is moved to its end when no more than this is left of it, and at least this much.
    /// More is a pause that came early, and what is left is played. Less is a track at its end, which
    /// is what Music shows of the track before when the pause was applied to the next one.
    public static let maximumRemainder: TimeInterval = 0.5
    static let minimumRemainder: TimeInterval = 0.01
    /// The wait after the move is asked for. Music logged one as complete 58 ms after the command, with
    /// the device as it was. While the device changes format the move takes longer, 575 and 581 ms, and
    /// Music takes the `play` that follows when the move is complete.
    static let moveSettle: TimeInterval = 0.08

    /// What a pause aimed at a track's end needs to know.
    public struct Target: Sendable {
        /// The track that is ending, and the position at which Music stops playing it: its `finish`,
        /// which Music gives in whole milliseconds, up to one short of the last sample, or the end
        /// Music's file player scheduled for it.
        public let trackID: String
        public let finish: Double
        /// False when `finish` is not the one Music gives for the track. Music is then not moved to
        /// it, and is started where it stands.
        public let movesToEnd: Bool
        /// True once Music's log says an item has started since the write was decided. The pause then
        /// came too late, whatever Music answers.
        public let nextItemStarted: @Sendable () -> Bool

        public init(
            trackID: String, finish: Double, movesToEnd: Bool = true,
            nextItemStarted: @escaping @Sendable () -> Bool
        ) {
            self.trackID = trackID
            self.finish = finish
            self.movesToEnd = movesToEnd
            self.nextItemStarted = nextItemStarted
        }
    }

    /// What became of a pause aimed at a track's end.
    public struct Report: Equatable, Sendable {
        public enum Settlement: String, Sendable {
            /// Music held the ending track near its end and was moved to the end.
            case movedToEnd
            /// The pause was applied after the track had ended. Music was left where it was.
            case nextTrackStarted
            /// Music did not show the ending track held near its end, or the end is one Music is not
            /// moved to, and it was left where it was.
            case notMoved
        }

        /// What was left of the track when Music stopped, by Music's position. Nil when Music gave none
        /// to go by.
        public var remainder: TimeInterval?
        public var settlement: Settlement

        public init(remainder: TimeInterval?, settlement: Settlement) {
            self.remainder = remainder
            self.settlement = settlement
        }
    }

    /// Waits until `lead` of the track is left, by Music's position, and returns what is left then.
    /// Returns at once when less is left already, when the end is further off than `limit` allows the
    /// wait to be, and, with nil, when Music gives no position.
    static func approach(
        finish: Double, lead: TimeInterval = pauseBeforeEnd + pauseLatency, limit: TimeInterval = maximumApproach,
        position: () throws -> Double, now: () -> TimeInterval, sleep: (TimeInterval) -> Void
    ) -> TimeInterval? {
        let began = now()
        while true {
            let before = now()
            guard let value = try? position(), value.isFinite else { return nil }
            let after = now()
            // The position is taken to be that of the middle of the read.
            let left = finish - value - (after - before) / 2
            let wait = left - lead
            guard wait > 0, after + wait - began <= limit else { return left }
            guard wait > finalStretch else {
                // One long sleep can end a few milliseconds late.
                let until = after + wait
                while true {
                    let remaining = until - now()
                    guard remaining > 0 else { break }
                    sleep(min(remaining, sleepStep))
                }
                return left - (now() - after)
            }
            // The estimate is as good as the last read, so Music is read again as the moment nears.
            sleep(min(wait - finalStretch + 0.005, 0.05))
        }
    }

    /// Moves Music to the end of the track it was paused in, when it shows that it holds that track
    /// near its end: paused, in the ending track, at a position short of the end that stands still,
    /// with no item started since. `pausedAt` is when the pause was sent. Without `movesToEnd` Music
    /// is asked the same and not moved: the report then says where it stands.
    static func settle(
        finish: Double, trackID endingTrackID: String, movesToEnd: Bool = true, pausedAt: TimeInterval,
        nextItemStarted: () -> Bool,
        state: () throws -> Playback.State, trackID: () throws -> String?, position: () throws -> Double,
        move: (Double) throws -> Void, now: () -> TimeInterval, sleep: (TimeInterval) -> Void
    ) -> Report {
        let early = pausedAt + answerDelay - now()
        if early > 0 { sleep(early) }
        let limit = now() + settleLimit
        var held: (position: Double, at: TimeInterval)?
        var unanswered = 0
        var remainder: TimeInterval?
        while remainder == nil {
            if nextItemStarted() { return Report(remainder: nil, settlement: .nextTrackStarted) }
            guard now() < limit, unanswered < 3 else { return Report(remainder: nil, settlement: .notMoved) }
            do {
                switch try state() {
                case .stopped:
                    return Report(remainder: nil, settlement: .notMoved)
                case .playing:
                    // The answer that trails the pause, or Music was started by someone else.
                    held = nil
                case .paused:
                    guard try trackID() == endingTrackID else {
                        return Report(remainder: nil, settlement: .nextTrackStarted)
                    }
                    let value = try position()
                    let at = now()
                    let left = finish - value
                    guard left.isFinite, left <= maximumRemainder else {
                        return Report(remainder: left.isFinite ? left : nil, settlement: .notMoved)
                    }
                    if left < minimumRemainder {
                        held = nil
                    } else if let first = held, abs(value - first.position) <= agreement {
                        if at - first.at >= agreementInterval { remainder = left }
                    } else {
                        held = (value, at)
                    }
                }
            } catch {
                unanswered += 1
            }
            if remainder == nil { sleep(pollInterval) }
        }
        guard !nextItemStarted() else { return Report(remainder: nil, settlement: .nextTrackStarted) }
        // An end that is not the `finish` Music gives: what is left of the track is played.
        guard movesToEnd else { return Report(remainder: remainder, settlement: .notMoved) }
        do {
            try move(finish)
        } catch {
            return Report(remainder: remainder, settlement: .notMoved)
        }
        sleep(moveSettle)
        return Report(remainder: remainder, settlement: .movedToEnd)
    }
}
