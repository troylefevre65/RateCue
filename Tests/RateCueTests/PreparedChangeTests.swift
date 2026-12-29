// SPDX-License-Identifier: GPL-3.0-only
import Foundation
@testable import RateCuePlatform
import Testing

/// When RateCue takes the change of tracks that it prepared the device for not to come, and sets the
/// device back. All times are in seconds from the write.
@Suite struct PreparedChangeTests {
    /// The skip of December 27, 2026, 1:51:45 PM, on the Mac mini: the write 2 ms after Music logged it,
    /// 198 ms before the next track was expected.
    private static func afterTheSkip(
        lookedAt: Double, answersSince: Double? = -60, left: Double? = 140.8, now: Double
    ) -> Bool {
        PreparedChange.isNotComing(
            onCommand: true, firedAt: 0, boundary: 0.198, lookedAt: lookedAt, answersSince: answersSince, left: left, now: now
        )
    }

    @Test func aSkipIsNotCalledOffWhileMusicIsStartingTheNextTrack() {
        // Music was asked 0.87 s after the skip, and said that the track before played with 140.8 s to go.
        // RateCue set the device back at 1.03 s. The next track was heard at 2.14 s.
        #expect(!Self.afterTheSkip(lookedAt: 0.87, now: 1.03))
        // The latest first report after a command in the month to that day came after 3.72 s.
        for looked in stride(from: 0.1, through: 3.8, by: 0.1) {
            #expect(!Self.afterTheSkip(lookedAt: looked, now: looked + 0.05), "\(looked)")
        }
    }

    @Test func aSkipThatMusicDoesNotActOnIsCalledOffOnceItIsAskedAfterFourSeconds() {
        #expect(!Self.afterTheSkip(lookedAt: 4.19, now: 4.25))
        #expect(Self.afterTheSkip(lookedAt: 4.21, now: 4.25))
        // Also where Music gives no position.
        #expect(Self.afterTheSkip(lookedAt: 4.21, left: nil, now: 4.25))
    }

    /// Music answers again as the next track begins, and names the one before for a moment longer. One that goes on naming it
    /// for a second has not acted on the skip.
    @Test func aSkipIsNotCalledOffByTheFirstLookThatMusicAnswersAgain() {
        #expect(!Self.afterTheSkip(lookedAt: 6.1, answersSince: 6.1, now: 6.15))
        #expect(!Self.afterTheSkip(lookedAt: 7, answersSince: 6.1, now: 7.05))
        #expect(Self.afterTheSkip(lookedAt: 7.2, answersSince: 6.1, now: 7.25))
        // It has answered since before the wait was over, and does not now.
        #expect(Self.afterTheSkip(lookedAt: 4.21, answersSince: 1.5, now: 4.25))
        #expect(!Self.afterTheSkip(lookedAt: 4.21, answersSince: nil, now: 4.9))
    }

    /// Music can answer nothing for as long as a stream takes to come. The last look is an old one then.
    @Test func anOldLookCallsNothingOffHoweverLongAgoTheSkipWas() {
        #expect(!Self.afterTheSkip(lookedAt: 0.87, now: 4.5))
        #expect(!Self.afterTheSkip(lookedAt: 0.87, now: 60))
        #expect(!Self.afterTheSkip(lookedAt: -0.55, now: 60))
    }

    private static func atTheEnd(lookedAt: Double, left: Double?, now: Double, boundary: Double = 0.37) -> Bool {
        PreparedChange.isNotComing(
            onCommand: false, firedAt: 0, boundary: boundary, lookedAt: lookedAt, answersSince: nil, left: left, now: now
        )
    }

    @Test func aTrackMovedBackBeforeItsEndIsCalledOffAfterASecond() {
        #expect(Self.atTheEnd(lookedAt: 0.95, left: 90, now: 1.01))
        #expect(!Self.atTheEnd(lookedAt: 0.9, left: 90, now: 0.99))
        // Near its end it was not moved back: Music is slow to go on.
        #expect(!Self.atTheEnd(lookedAt: 0.95, left: 1.5, now: 1.01))
        #expect(!Self.atTheEnd(lookedAt: 0.95, left: nil, now: 1.01))
    }

    @Test func aTrackStillPlayingFourSecondsAfterItsEndIsCalledOffToo() {
        #expect(!Self.atTheEnd(lookedAt: 4.3, left: 0, now: 4.36))
        #expect(Self.atTheEnd(lookedAt: 4.3, left: 0, now: 4.38))
        #expect(Self.atTheEnd(lookedAt: 0.2, left: nil, now: 4.38))
    }

    // MARK: - A skip taken back

    private static let playing = "<0x7b30000100|I/PFB.01>"
    private static let skippedTo = "<0x7b30000200|I/LGU.01>"
    private static let begunAnew = "<0x7b30000300|I/FEX.01>"

    private static func t(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_798_354_800 + seconds) }

    private static func queued(_ tag: String, _ at: Double, _ rate: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .queued, lifecycle: tag, at: t(at), rate: rate, depth: 24)
    }

    private static func reported(_ tag: String, _ at: Double, _ rate: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .reported, lifecycle: tag, at: t(at), rate: rate, depth: 24, player: "P/AU")
    }

    private static func command(_ kind: MusicDecoderEvent.Kind, _ at: Double) -> [MusicDecoderEvent] {
        [MusicDecoderEvent(kind: kind, lifecycle: "", at: t(at)),
         MusicDecoderEvent(kind: kind, lifecycle: "", at: t(at + 0.000_1), fromPlayer: true)]
    }

    /// The write is made 2 ms after a skip at 10 s, and the step back follows after 0.6 s. Music has then
    /// made an item for the track it goes back to, and the one skipped to is never heard.
    private static func takenBack() -> DecoderLifecycleTracker {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([queued(playing, 0, 44_100), reported(playing, 0.5, 44_100), queued(skippedTo, 1, 96_000)])
        tracker.ingest(command(.skipRequested, 10))
        tracker.ingest(command(.backRequested, 10.6))
        tracker.ingest([queued(begunAnew, 10.65, 44_100)])
        return tracker
    }

    @Test func theTrackBeforeHasBegunAnewOnceItsNewItemReports() {
        var tracker = Self.takenBack()
        #expect(!tracker.began(Self.begunAnew, madeAfter: Self.t(10.002)))
        tracker.ingest([Self.reported(Self.begunAnew, 11.6, 44_100)])
        #expect(tracker.began(Self.begunAnew, madeAfter: Self.t(10.002)))
    }

    /// An item that was just starting when the skip came can still log its report after it, and one that
    /// plays reports again when Music changes its stream. Neither says that a track has begun anew.
    @Test func aReportOfAnItemMadeBeforeTheSkipDoesNotSaySo() {
        var tracker = Self.takenBack()
        tracker.ingest([Self.reported(Self.playing, 10.05, 48_000), Self.reported(Self.skippedTo, 11.1, 96_000)])
        #expect(!tracker.began(Self.playing, madeAfter: Self.t(10.002)))
        #expect(!tracker.began(Self.skippedTo, madeAfter: Self.t(10.002)))
        #expect(!tracker.began("<0x7b30000400|I/NEW.01>", madeAfter: Self.t(10.002)))
    }
}
