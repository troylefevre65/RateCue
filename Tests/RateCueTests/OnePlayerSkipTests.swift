// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import RateCuePolicy
import Testing

/// Music running one player, which reports an item as it is heard. A skip then goes to the item Music had
/// made before it as the next one, and Music does not always log that it started that item to play.
struct OnePlayerSkipTests {
    /// A time of day on Dec 27, 2026, as `12:00:35.479`.
    private static func t(_ clock: String) -> Date {
        let parts = clock.split(separator: ":").map { Double($0)! }
        return Date(timeIntervalSince1970: 1_798_354_800 + parts[0] * 3_600 + parts[1] * 60 + parts[2])
    }

    private static func queued(_ tag: String, _ clock: String, _ rate: Int, _ depth: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .queued, lifecycle: tag, at: t(clock), rate: rate, depth: depth)
    }

    private static func queuedLossy(_ tag: String, _ clock: String, atmos: Bool = false) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .queuedLossy, lifecycle: tag, at: t(clock), atmos: atmos)
    }

    /// Music's order to render an item.
    private static func ordered(_ tag: String, _ clock: String) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .orderedRendering, lifecycle: tag, at: t(clock))
    }

    /// The two records Music logs together as it starts to buffer an item: the one that gives a
    /// `desiredRate`, and the order, a fraction of a millisecond later.
    private static func started(
        _ tag: String, _ clock: String, _ rate: Int, _ depth: Int, plays: Bool, on player: String = one
    ) -> [MusicDecoderEvent] {
        [MusicDecoderEvent(
            kind: .prebuffered, lifecycle: tag, at: t(clock).addingTimeInterval(-0.000_3), rate: rate, depth: depth,
            player: player, plays: plays
        ), ordered(tag, clock)]
    }

    private static func reported(
        _ tag: String, _ clock: String, _ rate: Int, _ depth: Int?, on player: String? = one
    ) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .reported, lifecycle: tag, at: t(clock), rate: rate, depth: depth, player: player)
    }

    /// The two records of one command: Music's window logs it, and its player a moment later.
    private static func command(_ kind: MusicDecoderEvent.Kind, _ clock: String) -> [MusicDecoderEvent] {
        [MusicDecoderEvent(kind: kind, lifecycle: "", at: t(clock)),
         MusicDecoderEvent(kind: kind, lifecycle: "", at: t(clock).addingTimeInterval(0.000_1), fromPlayer: true)]
    }

    private static func skip(_ clock: String) -> [MusicDecoderEvent] { command(.skipRequested, clock) }

    /// Lists of records as one, in their order. They are handed over as parts and not added up: Swift 6.1, which
    /// checks the project at GitHub, gives up on a long sum of lists.
    private static func records(_ parts: [MusicDecoderEvent]...) -> [MusicDecoderEvent] { parts.flatMap { $0 } }

    private static func tracker(_ parts: [MusicDecoderEvent]...) -> DecoderLifecycleTracker {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(parts.flatMap { $0 })
        return tracker
    }

    private static let one = "P/AU"
    private static let resumed = "<0x7b30000100|I/PFB.01>"
    private static let goneTo = "<0x7b30000200|I/LGU.01>"
    private static let behind = "<0x7b30000300|I/FEX.01>"

    // As logged on Dec 27, 2026 by Music 1.7.3 on macOS 27.3.1. Music made the next item in 96 kHz. While
    // it was paused it measured a slow moment of the connection, and chose the 48 kHz stream for that
    // item. The skip came four seconds after the music went on. Music started the item with the order alone.
    private static let beforeTheSkip: [MusicDecoderEvent] = records(
        [queued(resumed, "00:57:06.340", 44_100, 16)], started(resumed, "00:57:15.659", 44_100, 16, plays: true),
        [reported(resumed, "00:57:15.691", 44_100, 16), queued(goneTo, "00:57:16.167", 96_000, 24),
         queued(goneTo, "03:43:01.522", 48_000, 24), reported(resumed, "12:00:31.627", 44_100, 16)]
    )
    private static let theSkip: [MusicDecoderEvent] = records(
        skip("12:00:34.984"),
        [ordered(goneTo, "12:00:35.440"), reported(goneTo, "12:00:35.479", 48_000, 24)]
    )
    private static let afterTheSkip: [MusicDecoderEvent] = records(
        [queuedLossy(behind, "12:00:36.256"), queued(goneTo, "12:00:41.438", 96_000, 24)],
        started(goneTo, "12:00:41.816", 96_000, 24, plays: true), [reported(goneTo, "12:00:48.685", 96_000, 24)]
    )

    @Test func theOrderToRenderAnItemIsReadAsLogged() throws {
        // The record that gives a `desiredRate` was not among Music's for this item.
        let order = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: <0x7b30000200|I/LGU.01> ordered rendering for "
            + "track 54 from 2.6e-05 to 14.848; first to display is 2.6e-05 should preroll 0"
        #expect(try #require(MusicDecoderEventParser.event(message: order, at: Self.t("12:00:35.440")))
            == Self.ordered(Self.goneTo, "12:00:35.440"))
    }

    @Test func aSkipIsFollowedToTheItemMadeBeforeItWhenMusicLogsNoStart() throws {
        // RateCue 0.11.2 gave the track no report: the item was made before the command, and nothing said
        // that Music had started it. The device followed the panel three seconds later, to 48 kHz.
        func given(_ tracker: DecoderLifecycleTracker, at clock: String) -> DecoderLifecycleTracker.Evidence? {
            tracker.evidence(trackID: "next", estimatedStart: Self.t("12:00:35.300"), now: Self.t(clock))
        }
        var tracker = Self.tracker(Self.beforeTheSkip)
        tracker.attribute(Self.resumed, to: "before")
        tracker.ingest(Self.theSkip)
        let own = try #require(given(tracker, at: "12:00:35.500"))
        #expect(own.lifecycle == Self.goneTo)
        #expect(own.report.rate == 48_000)
        #expect(own.corroborated)
        #expect(own.attributable)
        // It is still the track's when Music makes the item behind it, whether or not a look has
        // recorded it by then, and through the change of stream.
        for recorded in [false, true] {
            var later = tracker
            if recorded { later.attribute(Self.goneTo, to: "next") }
            later.ingest(Array(Self.afterTheSkip.prefix(1)))
            #expect(given(later, at: "12:00:36.400")?.lifecycle == Self.goneTo)
            later.ingest(Array(Self.afterTheSkip.dropFirst()))
            let steppedUp = try #require(given(later, at: "12:00:49.000"))
            #expect(steppedUp.lifecycle == Self.goneTo)
            #expect(steppedUp.report.rate == 96_000)
            #expect(steppedUp.corroborated)
        }
        // An item the command left is not the track's: the one that was playing.
        #expect(tracker.evidence(trackID: "next", estimatedStart: Self.t("12:00:32.000")) == nil)
    }

    @Test func theOrderSaysNothingOfTheKindWhileMusicRunsTwoPlayers() {
        // With two players Music orders the item it prepares behind the one playing, and reports it ahead.
        var tracker = Self.tracker(Self.beforeTheSkip)
        tracker.ingest(Self.reported("<0x7b30000900|I/OTH.01>", "12:00:33.000", 44_100, 16, on: "P/AU.2"))
        tracker.ingest(Self.theSkip)
        #expect(tracker.evidence(trackID: "next", estimatedStart: Self.t("12:00:35.300")) == nil)
        // Nor is an item it was preparing as the command came the one that command goes to.
        let prepared = "<0x7b30000910|I/PRE.01>"
        let left = Self.tracker([
            Self.reported("<0x7b30000920|I/ONE.01>", "13:00:00.000", 44_100, 16),
            Self.reported("<0x7b30000930|I/TWO.01>", "13:00:00.100", 44_100, 16, on: "P/AU.2"),
            Self.reported("<0x7b30000920|I/ONE.02>", "13:04:00.000", 44_100, 16),
            Self.queued(prepared, "13:04:01.000", 96_000, 24), Self.ordered(prepared, "13:04:01.500")
        ], Self.skip("13:04:01.600"), [Self.reported(prepared, "13:04:01.650", 96_000, 24, on: "P/AU.2")])
        #expect(left.evidence(trackID: "next", estimatedStart: Self.t("13:04:01.600")) == nil)
        // Nor when Music's records name no player at all.
        let unnamed = Self.tracker([
            Self.queued("A", "11:00:00.000", 44_100, 16), Self.reported("A", "11:00:00.500", 44_100, 16, on: nil),
            Self.queued("B", "11:00:01.000", 96_000, 24)
        ], Self.skip("11:01:00.000"), [
            Self.ordered("B", "11:01:00.400"), Self.reported("B", "11:01:00.450", 96_000, 24, on: nil)
        ])
        #expect(unnamed.evidence(trackID: "t", estimatedStart: Self.t("11:01:00.300")) == nil)
    }

    @Test func aSkipMadeWhileMusicIsPausedIsFollowedOnceItPlays() throws {
        // As logged at 10:07 AM on Dec 22, 2026. Music gives a `desiredRate` of 0 for an item it goes to while
        // it is paused, and logs no other start when it is told to play. RateCue left that track
        // unconfirmed and the device at 176.4 kHz. The time of the skip was not kept.
        let playing = "<0x7b30000400|I/KFA.01>", paused = "<0x7b30000500|I/LPB.01>"
        var tracker = Self.tracker(
            [Self.queued(playing, "10:07:30.441", 192_000, 24)],
            Self.started(playing, "10:07:31.093", 192_000, 24, plays: true),
            [Self.reported(playing, "10:07:31.205", 192_000, 24), Self.queued(paused, "10:07:31.892", 44_100, 24),
             Self.reported(playing, "10:07:42.648", 192_000, 24)]
        )
        tracker.attribute(playing, to: "before")
        tracker.ingest(Self.records(
            Self.skip("10:07:45.400"), Self.started(paused, "10:07:45.616", 44_100, 24, plays: false),
            Self.started(paused, "10:07:45.769", 44_100, 24, plays: false)
        ))
        // Nothing is heard yet.
        #expect(tracker.evidence(trackID: "next", estimatedStart: Self.t("10:07:46.000")) == nil)
        tracker.ingest(Self.reported(paused, "10:07:51.508", 44_100, 24))
        let own = try #require(tracker.evidence(trackID: "next", estimatedStart: Self.t("10:07:51.400")))
        #expect(own.lifecycle == paused)
        #expect(own.corroborated)
        #expect(own.attributable)
        tracker.attribute(paused, to: "next")
        // The item after it, made once it plays, is what is next.
        tracker.ingest(Self.queued("<0x7b30000600|I/OHX.01>", "10:07:52.009", 44_100, 16))
        #expect(tracker.upcoming(now: Self.t("10:07:55.000"))?.lifecycle == "<0x7b30000600|I/OHX.01>")
        #expect(tracker.evidence(trackID: "next", estimatedStart: Self.t("10:07:51.400"))?.lifecycle == paused)
    }

    @Test func aTrackThatFollowsLongAfterASkipIsConfirmedWithoutItsStartRecord() throws {
        // An item selected before the last command is played much later, as the end of a track is reached.
        // Its order comes some 16 seconds ahead. Without the record of its start it was held to have been
        // left by that command, 20 minutes before.
        let current = "<0x7b30000700|I/CUR.01>", next = "<0x7b30000800|I/HDB.02>"
        var tracker = Self.tracker(
            [Self.reported("<0x7b30000600|I/OLD.01>", "08:00:10.000", 44_100, 16),
             Self.queued(next, "08:00:11.000", 44_100, 16)],
            Self.command(.backRequested, "08:00:49.500"), [Self.queued(current, "08:00:49.900", 44_100, 16)],
            Self.started(current, "08:00:50.300", 44_100, 16, plays: true),
            [Self.reported(current, "08:00:50.350", 44_100, 16)]
        )
        tracker.attribute(current, to: "current")
        tracker.ingest([Self.ordered(next, "08:24:26.018"), Self.reported(next, "08:24:42.675", 44_100, 16)])
        #expect(tracker.evidence(trackID: "next", estimatedStart: Self.t("08:24:42.600"))?.lifecycle == next)
        // The track before keeps its own while its successor is being buffered, and after.
        #expect(tracker.evidence(trackID: "current", estimatedStart: Self.t("08:00:50.300"))?.lifecycle == current)
    }

    @Test func theItemThatFollowsTheOneASkipWentToIsKnownToo() {
        // After a step back Music makes the items of the two tracks that follow at once, so a skip finds both
        // made before it. It goes to the first, and the second follows when that has ended.
        let near = "<0x7b30001100|I/NER.02>", far = "<0x7b30001200|I/FAR.02>"
        var tracker = Self.tracker(
            Self.command(.backRequested, "09:00:00.000"),
            [Self.queued(Self.resumed, "09:00:00.400", 44_100, 16), Self.ordered(Self.resumed, "09:00:00.700"),
             Self.reported(Self.resumed, "09:00:00.750", 44_100, 16),
             Self.queued(near, "09:00:01.500", 44_100, 24), Self.queued(far, "09:00:01.507", 96_000, 24)],
            Self.skip("09:00:20.000"),
            [Self.ordered(near, "09:00:20.300"), Self.reported(near, "09:00:20.340", 44_100, 24)]
        )
        #expect(tracker.evidence(trackID: "near", estimatedStart: Self.t("09:00:20.200"))?.lifecycle == near)
        tracker.attribute(near, to: "near")
        tracker.ingest([Self.ordered(far, "09:03:44.000"), Self.reported(far, "09:04:00.000", 96_000, 24)])
        #expect(tracker.evidence(trackID: "far", estimatedStart: Self.t("09:03:59.900"))?.lifecycle == far)
        #expect(tracker.evidence(trackID: "near", estimatedStart: Self.t("09:00:20.200"))?.lifecycle == near)
    }

    // As logged at 11:47 PM on Dec 26, 2026. A step back led to a short track. Music began to buffer the
    // next item a second after that one was heard, and a skip two seconds later went to it. It was heard
    // 78 ms after the command, with nothing in between.
    private static let short = "<0x7b30000a00|I/CCJ.01>", buffered = "<0x7b30000b00|I/GWC.02>"
    private static let skipLateInATrack: [MusicDecoderEvent] = records(
        [reported("<0x7b30000c00|I/GWC.01>", "23:47:27.633", 44_100, 24)], command(.backRequested, "23:47:27.912"),
        [queued(short, "23:47:28.286", 44_100, 16)], started(short, "23:47:28.580", 44_100, 16, plays: true),
        [reported(short, "23:47:28.619", 44_100, 16), queued(buffered, "23:47:28.654", 44_100, 24)],
        started(buffered, "23:47:29.770", 44_100, 24, plays: true), skip("23:47:31.746"),
        [reported(buffered, "23:47:31.824", 44_100, 24)]
    )

    @Test func aSkipInTheLastSecondsOfATrackGoesToTheItemMusicHadBegunToBuffer() throws {
        func given(_ events: [MusicDecoderEvent]) -> DecoderLifecycleTracker.Evidence? {
            var tracker = Self.tracker(events)
            tracker.attribute(Self.short, to: "before")
            return tracker.evidence(trackID: "next", estimatedStart: Self.t("23:47:31.800"))
        }
        let own = try #require(given(Self.skipLateInATrack))
        #expect(own.lifecycle == Self.buffered)
        #expect(own.corroborated)
        #expect(own.attributable)
        // Whichever of the two records of the item's start Music logged.
        let orderAlone = Self.skipLateInATrack.filter { $0.kind != .prebuffered || $0.lifecycle != Self.buffered }
        #expect(given(orderAlone)?.lifecycle == Self.buffered)
        // And when the skip after it comes in the last seconds of that track too.
        let third = "<0x7b30000d20|I/THR.01>"
        var again = Self.tracker(Self.skipLateInATrack, [Self.queued(third, "23:47:31.900", 192_000, 24)])
        again.ingest(Self.records([Self.ordered(third, "23:47:33.000")], Self.skip("23:47:35.000")))
        again.ingest(Self.reported(third, "23:47:35.070", 192_000, 24))
        #expect(again.evidence(trackID: "third", estimatedStart: Self.t("23:47:35.000"))?.lifecycle == third)
        // Not when the item before it had not been heard since the command that led to that one. Music may
        // then still have been going to this item, and the later command leaves it.
        let notSettled = Self.skipLateInATrack.filter { $0.kind != .reported || $0.lifecycle != Self.short }
        #expect(given(notSettled) == nil)
        // And not once Music has started another item since the command.
        let another = "<0x7b30000d00|I/NEW.01>"
        #expect(given(Self.records(Self.skipLateInATrack, [Self.ordered(another, "23:47:32.100")]))?.lifecycle == Self.buffered)
        #expect(given(Self.records(Self.skipLateInATrack, [
            Self.queued(another, "23:47:32.000", 96_000, 24), Self.ordered(another, "23:47:32.100")
        ])) == nil)
        // An item ordered and left before that, which never reported, does not stand in its way.
        let leftBefore = "<0x7b30000d10|I/LFT.01>"
        #expect(given(Self.records([
            Self.queued(leftBefore, "23:47:20.000", 96_000, 24), Self.ordered(leftBefore, "23:47:27.700")
        ], Self.skipLateInATrack))?.lifecycle == Self.buffered)
    }

    @Test func theItemPlayingAsTheSkipCameIsNotTheOneItGoesTo() {
        // It reports once more as Music lets go of it. Nothing is buffered behind it yet.
        let playing = "<0x7b30001300|I/PLA.01>", next = "<0x7b30001400|I/NXT.01>"
        var tracker = Self.tracker(
            [Self.reported("<0x7b30001500|I/OLD.01>", "10:00:00.000", 44_100, 16),
             Self.queued(playing, "10:00:01.000", 96_000, 24)],
            Self.started(playing, "10:03:44.000", 96_000, 24, plays: true),
            [Self.reported(playing, "10:04:00.000", 96_000, 24), Self.queued(next, "10:04:01.000", 44_100, 16)],
            Self.skip("10:05:00.000"), [Self.reported(playing, "10:05:00.030", 96_000, 24)]
        )
        func given() -> DecoderLifecycleTracker.Evidence? {
            tracker.evidence(trackID: "next", estimatedStart: Self.t("10:05:00.000"), resumedAt: Self.t("10:05:00.050"))
        }
        #expect(given() == nil)
        tracker.ingest([Self.ordered(next, "10:05:00.300"), Self.reported(next, "10:05:00.340", 44_100, 16)])
        #expect(given()?.lifecycle == next)
    }

    @Test func anItemMusicWasStillGoingToIsLeftByTheNextSkip() throws {
        // Two skips 0.4 seconds apart, with one player. Music had started the item of the first and reports it
        // as it lets go of it. The second goes to an item made after it.
        // The item left by the first skip may report once more between the two: that is no start.
        let old = "<0x7b30000d00|I/OLD.01>"
        let first = "<0x7b30000e00|I/ONE.01>", second = "<0x7b30000f00|I/TWO.01>"
        var tracker = Self.tracker(
            [Self.reported(old, "10:00:00.000", 44_100, 16), Self.queued(first, "10:00:01.000", 96_000, 24)],
            Self.skip("10:01:00.000"),
            [Self.ordered(first, "10:01:00.350"), Self.reported(old, "10:01:00.380", 44_100, 16)],
            Self.skip("10:01:00.400"), [Self.reported(first, "10:01:00.420", 96_000, 24)]
        )
        let start = Self.t("10:01:00.500")
        #expect(tracker.evidence(trackID: "t", estimatedStart: start, now: Self.t("10:01:00.500")) == nil)
        tracker.ingest([
            Self.queued(second, "10:01:00.700", 44_100, 16), Self.ordered(second, "10:01:00.950"),
            Self.reported(second, "10:01:01.000", 44_100, 16)
        ])
        #expect(tracker.evidence(trackID: "t", estimatedStart: start, now: Self.t("10:01:01.100"))?.lifecycle == second)
    }

    @Test func aRowOfQuickSkipsLeavesEveryItemMusicWasGoingTo() {
        // Each skip comes within milliseconds of the order for the item of the one before, which reports as
        // Music lets go of it. No such report says that a track had begun, whether it comes before Music
        // orders the next item or after.
        let first = "<0x7b30000e00|I/ONE.01>", second = "<0x7b30000f00|I/TWO.01>"
        for letGoOf in ["10:01:00.420", "10:01:00.780"] {
            let tracker = Self.tracker(
                [Self.reported("<0x7b30000d00|I/OLD.01>", "10:00:00.000", 44_100, 16),
                 Self.queued(first, "10:00:01.000", 96_000, 24), Self.queued(second, "10:00:01.007", 48_000, 24)],
                Self.skip("10:01:00.000"), [Self.ordered(first, "10:01:00.390")], Self.skip("10:01:00.400"),
                [Self.reported(first, letGoOf, 96_000, 24), Self.ordered(second, "10:01:00.770")],
                Self.skip("10:01:00.800"), [Self.reported(second, "10:01:00.810", 48_000, 24)]
            )
            #expect(tracker.evidence(trackID: "t", estimatedStart: Self.t("10:01:00.800")) == nil)
        }
        // Nor does one that comes after the order: the listener chose the second item in Music's window,
        // which logs no command, as Music was going to the first.
        let chosen = Self.tracker(
            [Self.queued(first, "10:00:01.000", 96_000, 24)], Self.skip("10:01:00.000"),
            [Self.ordered(first, "10:01:00.350"), Self.queued(second, "10:01:00.360", 48_000, 24),
             Self.ordered(second, "10:01:00.370"), Self.reported(first, "10:01:00.385", 96_000, 24)],
            Self.skip("10:01:00.400"), [Self.reported(second, "10:01:00.420", 48_000, 24)]
        )
        #expect(chosen.evidence(trackID: "t", estimatedStart: Self.t("10:01:00.400")) == nil)
        // And the first item after Music was opened, which nothing had played before.
        let opened = Self.tracker(
            [Self.queued(first, "10:00:01.000", 96_000, 24), Self.ordered(first, "10:00:01.500")],
            Self.skip("10:00:01.520"), [Self.reported(first, "10:00:01.540", 96_000, 24)]
        )
        #expect(opened.evidence(trackID: "t", estimatedStart: Self.t("10:00:01.500")) == nil)
    }

    @Test func anItemMusicOrdersAnewAfterTheCommandIsTheTracks() {
        // The same two skips, and Music goes to the item all the same: it orders it once more.
        let item = "<0x7b30000e00|I/ONE.01>"
        var tracker = Self.tracker(
            [Self.reported("<0x7b30000d00|I/OLD.01>", "10:00:00.000", 44_100, 16),
             Self.queued(item, "10:00:01.000", 96_000, 24)],
            Self.skip("10:01:00.000"), [Self.ordered(item, "10:01:00.350")], Self.skip("10:01:00.400"),
            [Self.ordered(item, "10:01:00.700"), Self.reported(item, "10:01:00.750", 96_000, 24)]
        )
        let start = Self.t("10:01:00.700")
        #expect(tracker.evidence(trackID: "t", estimatedStart: start)?.lifecycle == item)
        // A read of the log brings the earlier order after the later one.
        tracker.ingest(Self.ordered(item, "10:01:00.350"))
        #expect(tracker.evidence(trackID: "t", estimatedStart: start)?.lifecycle == item)
    }

    @Test func nothingIsSaidOfABufferedItemOnceTheCommandsBeforeItHaveBeenDropped() {
        // More commands than the tracker keeps: that there was none before the item was buffered can no
        // longer be said.
        let settled = Array(Self.skipLateInATrack.dropLast(3))
        func commands(_ count: Int) -> [MusicDecoderEvent] {
            (0..<count).map { index in
                let at = Self.t("23:47:30.000").addingTimeInterval(Double(index) * 0.02)
                return MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: at, fromPlayer: true)
            }
        }
        func run(of count: Int) -> DecoderLifecycleTracker {
            Self.tracker(settled, commands(count), [Self.reported(Self.buffered, "23:47:31.824", 44_100, 24)])
        }
        let start = Self.t("23:47:31.800")
        #expect(run(of: 10).evidence(trackID: "next", estimatedStart: start)?.lifecycle == Self.buffered)
        #expect(run(of: 80).evidence(trackID: "next", estimatedStart: start) == nil)
        // A record read again is no further command, and one read late is no later for it.
        var again = run(of: 10)
        let latest = again.lastItemChangeAt
        for _ in 0..<8 { again.ingest(commands(10)) }
        again.ingest(Self.skip("23:47:20.000"))
        #expect(again.lastItemChangeAt == latest)
        #expect(again.evidence(trackID: "next", estimatedStart: start)?.lifecycle == Self.buffered)
    }

    @Test func aSkipMusicDidNotActOnSaysNothingAgainstALaterOne() {
        // Music logs a skip in the middle of a track and plays on. It buffers the next item near the end of the track,
        // and a skip in the last seconds goes to that one. The commands are made up, in the order of Music's records.
        let playing = "<0x7b30001300|I/PLA.01>", next = "<0x7b30001400|I/NXT.01>"
        func given(_ ignored: [MusicDecoderEvent], ordered: String = "10:03:00.000") -> DecoderLifecycleTracker.Evidence? {
            var tracker = Self.tracker(
                [Self.queued(playing, "10:00:00.000", 44_100, 16)], Self.started(playing, "10:00:00.300", 44_100, 16, plays: true),
                [Self.reported(playing, "10:00:00.340", 44_100, 16), Self.queued(next, "10:00:01.000", 96_000, 24)],
                ignored, [Self.ordered(next, ordered)], Self.skip("10:03:10.000"),
                [Self.reported(next, "10:03:10.080", 96_000, 24)]
            )
            tracker.attribute(playing, to: "playing")
            return tracker.evidence(trackID: "next", estimatedStart: Self.t("10:03:10.050"))
        }
        #expect(given([])?.lifecycle == next)
        #expect(given(Self.skip("10:01:30.000"))?.lifecycle == next)
        #expect(given(Self.skip("10:02:56.900"))?.lifecycle == next)
        // The same when the later one comes soon after the order: Music was not going to the item then.
        #expect(given(Self.skip("10:01:30.000"), ordered: "10:03:08.000")?.lifecycle == next)
        // Nor does one just before the order, when the item has not been heard for longer than an item Music goes to needs.
        #expect(given(Self.skip("10:02:59.500"))?.lifecycle == next)
        #expect(given(Self.skip("10:03:06.500"), ordered: "10:03:06.900")?.lifecycle == next)
        // With so little time since the order, Music may have been going to this item, which the later skip then leaves.
        #expect(given(Self.skip("10:03:06.700"), ordered: "10:03:07.100") == nil)
        // Of more commands than the tracker keeps, those that were dropped are older than that.
        let many = (0..<100).map { index in
            MusicDecoderEvent(
                kind: .skipRequested, lifecycle: "", at: Self.t("10:01:00.000").addingTimeInterval(Double(index)), fromPlayer: true
            )
        }
        #expect(given(many)?.lifecycle == next)
    }

    @Test func aTrackThatFollowsSkipsMusicDidNotActOnHasItsReport() {
        // Music logs skips near the end of a track, plays on, and the next track follows by itself. Its item was made before
        // the commands, and nothing in the records says that Music goes to it. The commands are made up.
        let playing = "<0x7b30001300|I/PLA.01>", next = "<0x7b30001400|I/NXT.01>"
        func given(
            _ records: [MusicDecoderEvent]..., heard: String = "10:03:15.000"
        ) -> DecoderLifecycleTracker.Evidence? {
            var tracker = Self.tracker(
                [Self.queued(playing, "10:00:00.000", 44_100, 16)], Self.started(playing, "10:00:00.300", 44_100, 16, plays: true),
                [Self.reported(playing, "10:00:00.340", 44_100, 16), Self.queued(next, "10:00:01.000", 96_000, 24)],
                records.flatMap { $0 }, [Self.reported(next, heard, 96_000, 24)]
            )
            tracker.attribute(playing, to: "playing")
            return tracker.evidence(trackID: "next", estimatedStart: Self.t(heard).addingTimeInterval(-0.05))
        }
        // The stream of the track changes after the command: its item starts to play once more, and is the last to do so.
        let better = Self.records(
            Self.started(playing, "10:03:06.000", 48_000, 24, plays: true), [Self.reported(playing, "10:03:06.030", 48_000, 24)]
        )
        let own = given([Self.ordered(next, "10:03:00.000")], Self.skip("10:03:03.000"), better)
        #expect(own?.lifecycle == next)
        #expect(own?.attributable == true)
        // A second command, soon after the order that came soon after the first one.
        #expect(given(Self.skip("10:02:59.000"), [Self.ordered(next, "10:03:00.000")], Self.skip("10:03:02.000"))?.lifecycle == next)
        // An item that reports within moments of such a command may be one that Music lets go of.
        #expect(given([Self.ordered(next, "10:03:00.000")], Self.skip("10:03:03.000"), better, heard: "10:03:06.000") == nil)
    }

    @Test func aSkipThatNothingCameOfSaysNothingOfTheTrack() {
        // Music logs a skip just as the next track has begun by itself, and plays on. For one that it acts on it orders an item
        // within about a second. The records are made up.
        let playing = "<0x7b30001300|I/PLA.01>", next = "<0x7b30001400|I/NXT.01>", third = "<0x7b30001500|I/THR.01>"
        func given(_ records: [MusicDecoderEvent]..., now: String) -> String? {
            var tracker = Self.tracker(
                [Self.queued(playing, "10:00:00.000", 44_100, 16)], Self.started(playing, "10:00:00.300", 44_100, 16, plays: true),
                [Self.reported(playing, "10:00:00.340", 44_100, 16), Self.queued(next, "10:00:01.000", 96_000, 24),
                 Self.ordered(next, "10:03:00.000"), Self.reported(next, "10:03:10.000", 96_000, 24),
                 Self.queued(third, "10:03:10.040", 48_000, 24)],
                records.flatMap { $0 }
            )
            tracker.attribute(playing, to: "playing")
            return tracker.evidence(trackID: "next", estimatedStart: Self.t("10:03:09.950"), now: Self.t(now))?.lifecycle
        }
        let skip = Self.skip("10:03:10.100")
        #expect(given(now: "10:03:10.200") == next)
        // Until then Music may be on its way to another item.
        #expect(given(skip, now: "10:03:11.500") == nil)
        #expect(given(skip, now: "10:03:11.650") == next)
        // It can take longer, and the track that comes then is another one.
        #expect(given(skip, [Self.ordered(third, "10:03:12.000")], now: "10:03:12.050") == nil)
        // The item that it orders minutes later is the one that follows by itself.
        #expect(given(skip, [Self.ordered(third, "10:06:00.000")], now: "10:06:00.100") == next)
        // A skip that was acted on counts, whatever came of one after it.
        #expect(given(skip, [Self.ordered(third, "10:03:11.000")], Self.skip("10:03:11.200"), now: "10:03:14.000") == nil)
        // With two players Music can have ordered the item long before the skip, and the rule says nothing there.
        #expect(given([Self.reported(third, "10:03:10.080", 48_000, 24, on: "P/AU.2")], skip, now: "10:03:14.000") == nil)
    }

    @Test func aSkipGoesToTheBufferedItemThoughMusicIgnoredOneBefore() {
        // Music ignores a skip, begins to buffer the next item a moment later as the track nears its end, and acts on a second
        // skip: that goes to the item, which is heard at once. By the records alone the first skip may have led to it, and the
        // second to another one. Music orders none, and so it did not. The records are made up.
        let playing = "<0x7b30001300|I/PLA.01>", next = "<0x7b30001400|I/NXT.01>", third = "<0x7b30001500|I/THR.01>"
        func given(_ records: [MusicDecoderEvent]..., now: String) -> String? {
            var tracker = Self.tracker(
                [Self.queued(playing, "10:00:00.000", 44_100, 16)], Self.started(playing, "10:00:00.300", 44_100, 16, plays: true),
                [Self.reported(playing, "10:00:00.340", 44_100, 16), Self.queued(next, "10:00:01.000", 96_000, 24)],
                Self.skip("10:02:59.000"), [Self.ordered(next, "10:03:00.000")], Self.skip("10:03:01.000"), records.flatMap { $0 }
            )
            tracker.attribute(playing, to: "playing")
            return tracker.evidence(trackID: "next", estimatedStart: Self.t("10:03:01.050"), now: Self.t(now))?.lifecycle
        }
        let heard = [Self.reported(next, "10:03:01.080", 96_000, 24)]
        #expect(given(heard, now: "10:03:02.400") == nil)
        #expect(given(heard, now: "10:03:02.600") == next)
        // One that has not begun is not the track's.
        #expect(given(now: "10:03:02.600") == nil)
        // And where Music orders another, the report was that of an item it let go of.
        let another = [Self.queued(third, "10:03:01.300", 48_000, 24), Self.ordered(third, "10:03:02.100")]
        #expect(given(heard, another, now: "10:03:02.600") == nil)
    }

    @Test func anItemRecordedForTheTrackBeforeIsLetGo() {
        // Two skips half a second apart. Music had started the third track's item and still named the second track to a
        // look that began after that. The commands and the times are made up.
        let first = "<0x7b30001500|I/ONE.01>", second = "<0x7b30001600|I/TWO.01>", third = "<0x7b30001700|I/THR.01>"
        var tracker = Self.tracker(
            [Self.reported(first, "11:00:00.000", 44_100, 16), Self.queued(second, "11:00:01.000", 48_000, 16)],
            Self.skip("11:01:00.000"),
            [Self.ordered(second, "11:01:00.250"), Self.reported(second, "11:01:00.290", 48_000, 16),
             Self.queued(third, "11:01:00.400", 88_200, 24)],
            Self.skip("11:01:00.500"),
            [Self.ordered(third, "11:01:00.750"), Self.reported(third, "11:01:00.790", 88_200, 24)]
        )
        tracker.attribute(first, to: "one")
        let start = Self.t("11:01:00.800"), now = Self.t("11:01:01.000")
        func given(_ trackID: String) -> String? { tracker.evidence(trackID: trackID, estimatedStart: start)?.lifecycle }
        #expect(given("two") == third)
        tracker.attribute(third, to: "two")
        tracker.noteRateAgreement(third, trackID: "two", trackRate: 88_200)
        #expect(given("three") == nil)
        // The look after it has the third track. None of these has the item let go of: another track than the one it was
        // recorded for, a track that began well after the item did, and a position that is not the new track's.
        let before = tracker.revision
        tracker.releaseItemGoneTo(at: start, recordedFor: "one", now: now)
        tracker.releaseItemGoneTo(at: Self.t("11:01:01.300"), recordedFor: "two", now: Self.t("11:01:01.400"))
        tracker.releaseItemGoneTo(at: start, recordedFor: "two", now: Self.t("11:01:03.810"))
        #expect(tracker.revision == before)
        #expect(given("three") == nil)
        tracker.releaseItemGoneTo(at: start, recordedFor: "two", now: now)
        #expect(given("three") == third)
        #expect(tracker.evidence(trackID: "three", estimatedStart: start)?.rateAgreed == false)
        // An item that no command has led to by then stays the track's.
        tracker.attribute(third, to: "three")
        tracker.releaseItemGoneTo(at: Self.t("11:02:00.000"), recordedFor: "three", now: Self.t("11:02:00.200"))
        #expect(given("four") == nil)
        #expect(given("three") == third)
        // The last look that showed the track before tells it too, however long ago that was. It began half a second before
        // the item did or later: an item that began before that is the earlier track's.
        tracker.releaseItemGoneTo(at: Self.t("11:01:01.300"), recordedFor: "three")
        #expect(given("three") == third)
        tracker.releaseItemGoneTo(at: Self.t("11:01:01.200"), recordedFor: "three")
        #expect(given("four") == third)
    }

    @Test func anItemStartedOverBeforeALookRecordedItIsTheTracks() {
        // A step back in the first moments of the queue's first track, before a look has come back. Music plays its item from
        // the start, reports it again, and logs the command in its window alone. The times are made up.
        let item = "<0x7b30001500|I/ONE.01>"
        let began = Self.records(
            [Self.queued(item, "11:00:00.000", 96_000, 24)], Self.started(item, "11:00:00.200", 96_000, 24, plays: true),
            [Self.reported(item, "11:00:00.240", 96_000, 24)]
        )
        let startedOver = MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.t("11:00:00.340"))
        let again = Self.reported(item, "11:00:00.520", 96_000, 24)
        func given(_ parts: [MusicDecoderEvent]...) -> String? {
            Self.tracker(parts.flatMap { $0 }).evidence(trackID: "one", estimatedStart: Self.t("11:00:00.500"))?.lifecycle
        }
        #expect(given(began) == item)
        // Nothing has been reported since the command yet.
        #expect(given(began, [startedOver]) == nil)
        #expect(given(began, [startedOver, again]) == item)
        // A step back that Music's player logs too goes to the item before, and leaves this one.
        #expect(given(began, Self.command(.backRequested, "11:00:00.340"), [again]) == nil)
        // An item that began long before the command is another track's, though it reports again.
        let earlier = Self.records(
            [Self.queued(item, "10:58:00.000", 96_000, 24)], Self.started(item, "10:58:00.200", 96_000, 24, plays: true),
            [Self.reported(item, "10:58:00.240", 96_000, 24)]
        )
        var recorded = Self.tracker(earlier)
        recorded.attribute(item, to: "before")
        recorded.ingest([startedOver, again])
        #expect(recorded.evidence(trackID: "one", estimatedStart: Self.t("11:00:00.500")) == nil)
    }

    @Test func anotherItemOfTheTracksEntryIsTheTracks() {
        // A skip that is taken back at once. Music starts the track over with another item of the same entry of its queue. The
        // listener has moved along it by the time of the next look, so its position gives a start long before. The times are made up.
        let item = "<0x7b30001500|I/ONE.01>", other = "<0x7b30001600|I/TWO.01>", anew = "<0x7b30001700|I/ONE.02>"
        let playing = Self.records(
            [Self.queued(item, "10:58:00.000", 88_200, 24)], Self.started(item, "10:58:00.200", 88_200, 24, plays: true),
            [Self.reported(item, "10:58:00.240", 88_200, 24)]
        )
        let skipped = Self.records(
            [Self.queued(other, "10:58:01.000", 48_000, 16)], Self.command(.skipRequested, "11:00:00.000"),
            Self.started(other, "11:00:00.220", 48_000, 16, plays: true), [Self.reported(other, "11:00:00.260", 48_000, 16)]
        )
        let takenBack = Self.records(
            Self.command(.backRequested, "11:00:00.290"), [Self.queued(anew, "11:00:00.690", 88_200, 24)],
            Self.started(anew, "11:00:01.020", 88_200, 24, plays: true), [Self.reported(anew, "11:00:01.060", 88_200, 24)]
        )
        func seen(_ parts: [MusicDecoderEvent]..., look: String) -> DecoderLifecycleTracker {
            var tracker = Self.tracker(playing)
            tracker.attribute(item, to: "one")
            tracker.ingest(parts.flatMap { $0 })
            tracker.recordItemStartedAnew(for: "one", byLookBegunAt: Self.t(look))
            return tracker
        }
        func given(_ tracker: DecoderLifecycleTracker) -> String? {
            tracker.evidence(trackID: "one", estimatedStart: Self.t("10:59:46.000"))?.lifecycle
        }
        // Music still shows the track before. What has begun is of another entry, and is not this track's.
        let between = seen(skipped, look: "11:00:00.300")
        #expect(given(between) == item)
        #expect(!between.beganAnew("one"))
        // A look that began before the item did says nothing of it.
        let before = seen(skipped, takenBack, look: "11:00:01.000")
        #expect(given(before) == item)
        let after = seen(skipped, takenBack, look: "11:00:01.100")
        #expect(given(after) == anew)
        // The track has begun anew, and no other is waited for: also once the item is recorded.
        #expect(before.beganAnew("one"))
        #expect(after.beganAnew("one"))
    }

    @Test func anItemMadeSinceAnotherWasBufferedIsWhatIsNext() {
        // Music has begun to buffer the next item when the listener moves back along the track and puts another track next.
        // It makes that one's item at once, and buffers it only towards the end of the track. The times are made up.
        let playing = "<0x7b30001300|I/PLA.01>", buffered = "<0x7b30001400|I/NXT.01>"
        let behind = "<0x7b30001800|I/BEH.01>", put = "<0x7b30001900|I/PUT.01>"
        var tracker = Self.tracker(
            [Self.queued(playing, "10:00:00.000", 44_100, 16)], Self.started(playing, "10:00:00.300", 44_100, 16, plays: true),
            [Self.reported(playing, "10:00:00.340", 44_100, 16), Self.queued(buffered, "10:00:01.000", 192_000, 24),
             Self.queued(behind, "10:00:01.007", 48_000, 24)],
            Self.started(buffered, "10:03:50.000", 192_000, 24, plays: false)
        )
        func next(_ clock: String) -> String? { tracker.upcoming(now: Self.t(clock))?.lifecycle }
        #expect(next("10:03:51.000") == buffered)
        tracker.ingest(Self.queued(put, "10:03:52.000", 96_000, 24))
        #expect(next("10:03:53.000") == put)
        tracker.ingest(Self.started(put, "10:04:40.000", 96_000, 24, plays: false))
        #expect(next("10:04:41.000") == put)
        // The item playing can buffer another stream of its own: that is heard before any other item is.
        tracker.ingest(Self.started(playing, "10:04:42.000", 48_000, 24, plays: true))
        #expect(next("10:04:43.000") == playing)
        tracker.ingest(Self.queued("<0x7b30001a00|I/OTH.01>", "10:04:44.000", 44_100, 16))
        #expect(next("10:04:45.000") == playing)
    }

    @Test func aBetterStreamMusicHadChosenForTheItemIsWhatItStepsUpTo() throws {
        var tracker = Self.tracker(Self.beforeTheSkip)
        // Known before the item plays, for the write made at the skip and for Up Next.
        let before = try #require(tracker.stepUpTarget(for: Self.goneTo))
        #expect(before.rate == 96_000)
        #expect(before.depth == 24)
        #expect(before.chosenRate == 48_000)
        #expect(before.chosenDepth == 24)
        #expect(before.at == Self.t("03:43:01.522"))
        #expect(before.leads(fromRate: 48_000, depth: 24))
        #expect(tracker.setAside(for: Self.goneTo) == before)
        tracker.ingest(Self.theSkip)
        #expect(tracker.setAside(for: Self.goneTo) == before)
        // Music takes the stream up again: nothing is set aside any more, and the item is on its way to it.
        tracker.ingest(Array(Self.afterTheSkip.prefix(2)))
        #expect(tracker.setAside(for: Self.goneTo) == nil)
        #expect(tracker.stepUpTarget(for: Self.goneTo) == before)
        tracker.ingest(Array(Self.afterTheSkip.dropFirst(2)))
        #expect(tracker.stepUpTarget(for: Self.goneTo)?.leads(fromRate: 96_000, depth: 24) == false)
        // The item that was playing has had one stream, and one Music never chose a lossless stream for
        // has none to go back to.
        #expect(tracker.stepUpTarget(for: Self.resumed) == nil)
        #expect(tracker.stepUpTarget(for: Self.behind) == nil)
        #expect(tracker.stepUpTarget(for: "<0x0|I/NON.01>") == nil)
    }

    @Test func aStreamIsOneMusicLeftOnlyWhenItChoseALesserOneBeforeTheItemPlayed() {
        let item = "<0x7b30001000|I/AAA.01>"
        func target(_ events: [MusicDecoderEvent]) -> DecoderLifecycleTracker.SetAside? {
            Self.tracker(events).stepUpTarget(for: item)
        }
        let best = Self.queued(item, "10:00:00.000", 192_000, 24)
        // Chosen at 192 kHz as it was queued, and started in the 48 kHz stream.
        let lesser = Self.started(item, "10:03:00.000", 48_000, 24, plays: true)
        #expect(target(Self.records([best], lesser))?.rate == 192_000)
        #expect(target(Self.records([best], lesser, [Self.reported(item, "10:03:00.100", 48_000, 24)]))?.chosenRate == 48_000)
        // The same rate at a lesser depth, and a stream that is not lossless.
        #expect(target([best, Self.queued(item, "10:01:00.000", 192_000, 16)])?.depth == 24)
        let lossy = target([best, Self.queuedLossy(item, "10:01:00.000")])
        #expect(lossy?.rate == 192_000)
        #expect(lossy?.chosenRate == nil)
        #expect(lossy?.leads(fromRate: 48_000, depth: nil) == true)
        // Not a Dolby Atmos stream: Music does not step up from one.
        #expect(target([best, Self.queuedLossy(item, "10:01:00.000", atmos: true)]) == nil)
        // Not when the last choice is as good as any, or better.
        #expect(target([best]) == nil)
        #expect(target([best, Self.queued(item, "10:01:00.000", 192_000, 24)]) == nil)
        #expect(target([Self.queued(item, "09:59:00.000", 48_000, 24), best]) == nil)
        // The order to render an item repeats the last choice, and is none of its own.
        #expect(target([best, Self.queued(item, "10:01:00.000", 48_000, 24), Self.ordered(item, "10:03:00.000")])?.at
            == Self.t("10:01:00.000"))
        // A lesser stream Music goes to once the item plays is a drop, and not the one it began in.
        let playing = [best, Self.reported(item, "10:03:00.000", 192_000, 24)]
        #expect(target(Self.records(playing, [Self.queued(item, "10:04:00.000", 48_000, 24)])) == nil)
        // A step on the way leaves it standing. A drop while it waits for the step up ends it.
        let waiting = Self.records([best], lesser, [Self.reported(item, "10:03:00.100", 48_000, 24)])
        #expect(target(Self.records(waiting, [Self.queued(item, "10:03:05.000", 96_000, 24)]))?.rate == 192_000)
        #expect(target(Self.records(waiting, [Self.queuedLossy(item, "10:03:05.000")])) == nil)
        // So does a stream better than any it had chosen before.
        #expect(target(Self.records(waiting, [Self.queued(item, "10:03:05.000", 384_000, 24)])) == nil)
        // Music can log the choice an item begins in a moment after its report.
        let reported = Self.reported(item, "10:03:00.000", 48_000, 24)
        #expect(target([best, reported, Self.queued(item, "10:03:00.150", 48_000, 24)])?.chosenRate == 48_000)
    }

    @Test func theStreamMusicLeftIsKnownAfterARestartOfRateCue() throws {
        // RateCue was replaced at 11:53 AM. What Music chose, and when, is what it keeps between two runs.
        let kept = Self.tracker(Array(Self.beforeTheSkip.dropLast())).labels
        var tracker = DecoderLifecycleTracker()
        tracker.restore(kept)
        #expect(tracker.stepUpTarget(for: Self.goneTo)?.rate == 96_000)
        // What is next is known once the log for the time between the two runs has been read.
        #expect(tracker.upcoming(now: Self.t("12:00:35.000")) == nil)
        tracker.confirmEarlierLabelsAreCurrent(since: Self.t("00:03:00.000"))
        tracker.ingest(Self.reported(Self.resumed, "12:00:31.627", 44_100, 16))
        #expect(tracker.upcoming(now: Self.t("12:00:35.000"))?.lifecycle == Self.goneTo)
        tracker.ingest(Self.theSkip)
        let own = try #require(tracker.evidence(trackID: "next", estimatedStart: Self.t("12:00:35.300")))
        #expect(own.lifecycle == Self.goneTo)
        #expect(own.corroborated)
        #expect(own.labelFromEarlierRun)
    }

    @Test func whatMusicQueuedIsNextHoweverLongTheMusicWasPaused() throws {
        // Eight hours after Music last chose a stream for the item: the device is prepared at the skip, for
        // the stream the track goes up to.
        let tracker = Self.tracker(Self.beforeTheSkip, Array(Self.theSkip.prefix(2)))
        let upcoming = try #require(tracker.upcoming(now: Self.t("12:00:34.990")))
        #expect(upcoming.lifecycle == Self.goneTo)
        #expect(upcoming.stage == .queued)
        #expect(upcoming.rate == 48_000)
        #expect(!upcoming.changesCurrentItem)
        #expect(tracker.setAside(forUpcoming: upcoming)?.rate == 96_000)
        #expect(tracker.setAside(forUpcoming: upcoming)?.depth == 24)
        // Days are no different, and neither is a Dolby Atmos stream.
        #expect(tracker.upcoming(now: Self.t("12:00:34.990").addingTimeInterval(3 * 86_400))?.lifecycle == Self.goneTo)
        let atmos = Self.tracker([
            Self.reported(Self.resumed, "01:00:00.000", 44_100, 16),
            Self.queuedLossy(Self.goneTo, "01:00:01.000", atmos: true)
        ])
        #expect(atmos.upcomingDolbyAtmos(now: Self.t("12:00:00.000"))?.lifecycle == Self.goneTo)
    }

    @Test func aPanelReadingDoesNotTakeBackADeviceKeptForTheStreamMusicStepsUpTo() {
        // The track plays at 48 kHz, and the panel says so. The device is at 96 kHz on purpose.
        let panel = Format(rate: 48_000, depth: 24)
        #expect(MIDISetupEvidenceSource.panel.maySwitch(to: panel, decoderReport: panel))
        #expect(!MIDISetupEvidenceSource.panel.maySwitch(to: panel, decoderReport: panel, waitingForStepUp: true))
        #expect(!MIDISetupEvidenceSource.panel.maySwitch(to: panel, decoderReport: nil, waitingForStepUp: true))
        // The rule is about the panel alone.
        #expect(MIDISetupEvidenceSource.decoder.maySwitch(to: panel, decoderReport: nil, waitingForStepUp: true))

        var wait = StepUpWait(
            lifecycle: Self.goneTo, rate: 96_000, depth: 24, startedRate: 48_000, startedDepth: 24, since: 100
        )
        // Before the item is known to be the track's, a stream the wait goes on through says it is.
        #expect(wait.explains(rate: 48_000, depth: 24, trackID: "next"))
        #expect(wait.explains(rate: 88_200, depth: 24, trackID: "next"))
        #expect(!wait.explains(rate: 44_100, depth: 16, trackID: "next"))
        // From then on it is the track that counts, whatever the panel reads.
        wait.trackID = "next"
        #expect(wait.explains(rate: 44_100, depth: 16, trackID: "next"))
        #expect(!wait.explains(rate: 48_000, depth: 24, trackID: "another"))
    }
}
