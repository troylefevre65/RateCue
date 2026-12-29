// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import Testing

/// Music running two players: one plays the current item and the other holds the item prepared to
/// play next, which reports while the current one is still playing.
struct TwoPlayerTests {
    /// A time of day on the day the records were captured, as `17:18:53.841`.
    private static func t(_ clock: String) -> Date {
        let parts = clock.split(separator: ":").map { Double($0)! }
        return Date(timeIntervalSince1970: 1_797_033_600 + parts[0] * 3_600 + parts[1] * 60 + parts[2])
    }

    // Verbatim records from Music on macOS 27.2.1, captured 2026-12-10 on a MacBook Air. They carry no
    // track metadata. A track was started with a skip at 17:18:53 and reported on player `P/DN`. Six
    // seconds later Music selected the next track's item and reported it on player `P/DN.2`. Music's
    // scripting interface showed that next track at 17:23:05, and Music logged nothing for it then. Six
    // seconds after that, Music reported the item of the track after it, on `P/DN` again.
    private static let startedSelection = "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
        + "fpfs_ReportVariantSwitchStart: [0x7c4308f800]: <0x7c3f9e8e00> I/FRH.02: (408): starting switch up from "
        + "[<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 2):[0x7c43c9fc00] "
        + "[Peak/Avg 1862255/1762633] [AudioOnly] [AudioGroup audio-alac-stereo-48000-24] [alac] "
        + "[StableID bce3e6b26...b748de7]>]"
    private static let startedBuffering = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical]"
        + "[0x7c4308f800|P/DN]: <0x7c3f9e8e00|I/FRH.02>: (408): playback switches; startTime nan desiredRate is "
        + "1.000000 rate 0.000000 at currentTime 0.000000 track 1 first image 0 Variant [<FigAlternate( 2):"
        + "[0x7c43c9fc00] [Peak/Avg 1862255/1762633] [AudioOnly] [AudioGroup audio-alac-stereo-48000-24] [alac] "
        + "[StableID bce3e6b26...b748de7]>]"
    private static let startedReport = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7c4308f800|P/DN]: <0x7c3f9e8e00|I/FRH.02>: [AudioFormat qlac is  decodable] [AudioChannels 2] "
        + "[Spatialization Eligible yes] [Client permits multi: yes, stereo: no] [Spatialization no] "
        + "[StereoSpatialization no] [Rendition Lossless] [SampleRate 48000] [BitDepth 24] [Immersive rendering no]"
    private static let preparedSelection = "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
        + "fpfs_ReportVariantSwitchStart: [0x7c4308f800]: <0x7c395e2a00> I/DDU.01: (409): starting switch up from "
        + "[<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 1):[0x7c44ba1680] "
        + "[Peak/Avg 929980/808789] [AudioOnly] [AudioGroup audio-alac-stereo-44100-16] [alac] [StableID rtc3gprbu]>]"
    private static let preparedOrdering = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: <0x7c395e2a00|I/DDU.01> "
        + "ordered rendering for track 3 from 0 to 0; first to display is 0 should preroll 0"
    private static let preparedReport = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7c44444000|P/DN.2]: <0x7c395e2a00|I/DDU.01>: [AudioFormat qlac is  decodable] [AudioChannels 2] "
        + "[Spatialization Eligible yes] [Client permits multi: yes, stereo: no] [Spatialization no] "
        + "[StereoSpatialization no] [Rendition Lossless] [SampleRate 44100] [BitDepth 16] [Immersive rendering no]"
    private static let nextSelection = "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
        + "fpfs_ReportVariantSwitchStart: [0x7c44444000]: <0x7c3742dc00> I/GWU.01: (452): starting switch up from "
        + "[<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 1):[0x7c43c9f980] "
        + "[Peak/Avg 968487/919187] [AudioOnly] [AudioGroup audio-alac-stereo-44100-16] [alac] [StableID nzyhkozok]>]"
    private static let nextOrdering = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: <0x7c3742dc00|I/GWU.01> "
        + "ordered rendering for track 3 from 0 to 0; first to display is 0 should preroll 0"
    private static let nextReport = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7c4308f800|P/DN]: <0x7c3742dc00|I/GWU.01>: [AudioFormat qlac is  decodable] [AudioChannels 2] "
        + "[Spatialization Eligible yes] [Client permits multi: yes, stereo: no] [Spatialization no] "
        + "[StereoSpatialization no] [Rendition Lossless] [SampleRate 44100] [BitDepth 16] [Immersive rendering no]"
    // A track started over at 17:36:38: the item playing reports, and 42 ms later the prepared one does.
    private static let restartedReport = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7c4308f800|P/DN]: <0x7c3c97dc00|I/FOX.03>: [AudioFormat qc+3 is  decodable] [AudioChannels 16] "
        + "[Spatialization Eligible yes] [Client permits multi: yes, stereo: no] [Spatialization yes] "
        + "[StereoSpatialization no] [Rendition Multichannel] [SampleRate 48000] [BitDepth 0] [Immersive rendering no]"
    private static let restartedPreparedReport = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: "
        + "[QE Critical][0x7c44444000|P/DN.2]: <0x7c39be0e00|I/SGL.03>: [AudioFormat qlac is  decodable] "
        + "[AudioChannels 2] [Spatialization Eligible yes] [Client permits multi: yes, stereo: no] [Spatialization no] "
        + "[StereoSpatialization no] [Rendition Lossless] [SampleRate 44100] [BitDepth 16] [Immersive rendering no]"

    private static let started = "<0x7c3f9e8e00|I/FRH.02>"
    private static let prepared = "<0x7c395e2a00|I/DDU.01>"
    private static let next = "<0x7c3742dc00|I/GWU.01>"

    private static func parsed(_ message: String, _ clock: String) throws -> MusicDecoderEvent {
        try #require(MusicDecoderEventParser.event(message: message, at: t(clock)))
    }

    /// The records of the track started by hand and of the item prepared behind it, as logged.
    private static func loggedTracker() throws -> DecoderLifecycleTracker {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            try parsed(startedSelection, "17:18:53.392"), try parsed(startedBuffering, "17:18:53.807"),
            try parsed(startedReport, "17:18:53.841"), try parsed(preparedSelection, "17:18:59.676"),
            try parsed(preparedOrdering, "17:19:00.411"), try parsed(preparedReport, "17:19:00.497")
        ])
        return tracker
    }

    private static func reported(
        _ tag: String, _ clock: String, _ rate: Int, _ depth: Int?, on player: String?, atmos: Bool = false
    ) -> MusicDecoderEvent {
        MusicDecoderEvent(
            kind: .reported, lifecycle: tag, at: t(clock), rate: rate, depth: depth, atmos: atmos, player: player
        )
    }

    private static func queued(_ tag: String, _ clock: String, _ rate: Int, _ depth: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .queued, lifecycle: tag, at: t(clock), rate: rate, depth: depth)
    }

    private static func context(_ previousStart: String?) -> DecoderLifecycleTracker.PreparedItemContext {
        .init(previousStart: previousStart.map(t))
    }

    @Test func parserReadsThePlayerOfAReportAndOfABufferingStart() throws {
        #expect(MusicDecoderEventParser.version >= 10)
        #expect(try Self.parsed(Self.startedBuffering, "17:18:53.807") == MusicDecoderEvent(
            kind: .prebuffered, lifecycle: Self.started, at: Self.t("17:18:53.807"), rate: 48_000, depth: 24,
            player: "P/DN", plays: true
        ))
        #expect(try Self.parsed(Self.preparedReport, "17:19:00.497") == MusicDecoderEvent(
            kind: .reported, lifecycle: Self.prepared, at: Self.t("17:19:00.497"), rate: 44_100, depth: 16,
            player: "P/DN.2"
        ))
        // The selection and the ordering name no player.
        #expect(try Self.parsed(Self.preparedSelection, "17:18:59.676").player == nil)
        #expect(try Self.parsed(Self.preparedOrdering, "17:19:00.411").player == nil)
        // A tag that is not one is not read, and the record is still taken.
        let odd = Self.preparedReport.replacingOccurrences(of: "|P/DN.2]", with: "|Q/DN.2]")
        #expect(MusicDecoderEventParser.event(message: odd, at: Self.t("17:19:00.497"))
            == MusicDecoderEvent(kind: .reported, lifecycle: Self.prepared, at: Self.t("17:19:00.497"), rate: 44_100, depth: 16))
    }

    @Test func aTrackThatPlaysOnIsGivenTheItemMusicPreparedForIt() throws {
        var tracker = try Self.loggedTracker()
        // The track started by hand: its item reported as it began.
        let first = try #require(tracker.evidence(trackID: "first", estimatedStart: Self.t("17:18:53.900")))
        #expect(first.lifecycle == Self.started)
        #expect(first.attributable)
        #expect(!first.preparedAhead)
        tracker.attribute(first.lifecycle, to: "first")
        // The item prepared behind it does not unsettle it, with or without the rule for prepared items.
        #expect(tracker.evidence(trackID: "first", estimatedStart: Self.t("17:18:53.900"))?.lifecycle == Self.started)
        #expect(tracker.evidence(
            trackID: "first", estimatedStart: Self.t("17:18:53.900"), prepared: Self.context(nil)
        )?.lifecycle == Self.started)

        // Music shows the next track at 17:23:05 and logs nothing. Without the rule there is no evidence,
        // as there was none before it.
        let start = Self.t("17:23:05.000")
        #expect(tracker.evidence(trackID: "second", estimatedStart: start) == nil)
        let second = try #require(
            tracker.evidence(trackID: "second", estimatedStart: start, prepared: Self.context("17:18:53.900"))
        )
        #expect(second.lifecycle == Self.prepared)
        #expect(second.report.rate == 44_100)
        #expect(second.report.depth == 16)
        #expect(second.report.at == Self.t("17:19:00.497"))
        // The label Music logged when it selected the item backs the report, as for any item.
        #expect(second.corroborated)
        #expect(second.selection == .variant(rate: 44_100, depth: 16))
        #expect(second.attributable)
        // The format began to be heard when the track did, not when Music reported the item.
        #expect(second.preparedAhead)
        #expect(second.since == start)
        #expect(second.agrees(withTrackRate: 44_100))
        #expect(second.statusText(time: "5:19:00 PM")
            == "decoder 44100 Hz / 16-bit at 5:19:00 PM, when Music prepared the item ahead of this track")

        // Recorded as the track's, it stays its evidence, and the item prepared next does not replace it.
        tracker.attribute(second.lifecycle, to: "second", heardSince: second.since)
        tracker.ingest([
            try Self.parsed(Self.nextSelection, "17:23:10.462"), try Self.parsed(Self.nextOrdering, "17:23:11.018"),
            try Self.parsed(Self.nextReport, "17:23:11.121")
        ])
        let later = try #require(tracker.evidence(trackID: "second", estimatedStart: start))
        #expect(later.lifecycle == Self.prepared)
        #expect(later.preparedAhead)
        #expect(later.since == start)
        // And the track after it is given the item prepared during this one.
        let third = try #require(tracker.evidence(
            trackID: "third", estimatedStart: Self.t("17:26:11.000"), prepared: Self.context("17:23:05.000")
        ))
        #expect(third.lifecycle == Self.next)
        #expect(third.since == Self.t("17:26:11.000"))
    }

    @Test func aPreparedItemIsNotTakenWithoutMusicsRecordsShowingItWasPrepared() throws {
        let start = Self.t("17:23:05.000")
        func item(_ tracker: DecoderLifecycleTracker, previousStart: String? = "17:18:53.900") -> String? {
            tracker.evidence(trackID: "second", estimatedStart: start, prepared: Self.context(previousStart))?.lifecycle
        }
        var claimed = try Self.loggedTracker()
        claimed.attribute(Self.started, to: "first")
        #expect(item(claimed) == Self.prepared)
        // The item that was playing is known by the track that claimed it: the time is not needed.
        #expect(item(claimed, previousStart: nil) == Self.prepared)

        // No track claimed the item that was playing, as after RateCue starts. The two as logged began
        // 6.7 seconds apart, as a track started by hand and the item prepared behind it do: the second
        // is the prepared one, and when the track before began does not come into it.
        let unclaimed = try Self.loggedTracker()
        #expect(item(unclaimed) == Self.prepared)
        #expect(item(unclaimed, previousStart: nil) == Self.prepared)
        var pair = DecoderLifecycleTracker()
        pair.ingest([
            Self.reported("C", "17:18:53.841", 48_000, 24, on: "P/DN"), Self.reported("N", "17:18:54.100", 44_100, 16, on: "P/DN.2")
        ])
        #expect(item(pair) == "N")
        #expect(item(pair, previousStart: nil) == "N")
        // Two that began minutes apart did not begin together. The times then have to say which was
        // playing: it had begun to report by the time the track before began, and the other began
        // once that track was under way.
        var chain = DecoderLifecycleTracker()
        chain.ingest([
            Self.reported("K", "17:15:00.000", 48_000, 24, on: "P/DN"), Self.reported("N", "17:19:00.497", 44_100, 16, on: "P/DN.2")
        ])
        #expect(item(chain, previousStart: "17:18:55.000") == "N")
        #expect(item(chain, previousStart: nil) == nil)
        // Both began during the track before: neither is known to have been the one playing.
        #expect(item(chain, previousStart: "17:14:00.000") == nil)
        // The later one began with the track before, not behind it.
        #expect(item(chain, previousStart: "17:19:00.000") == nil)

        // A skip or a step back around the start: the track was started by hand, and its own item reports.
        var skipped = claimed
        skipped.ingest(MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("17:23:04.700")))
        #expect(item(skipped) == nil)
        var steppedBack = claimed
        steppedBack.ingest(MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.t("17:23:05.900"), fromPlayer: true))
        #expect(item(steppedBack) == nil)
        // A command long before does not count.
        var earlier = claimed
        earlier.ingest(MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("17:18:53.268")))
        #expect(item(earlier) == Self.prepared)

        // Music has made an item since that has not reported: a track chosen in Music's window.
        var chosen = claimed
        chosen.ingest(Self.queued("<0x9|I/NEW.01>", "17:23:04.800", 96_000, 24))
        #expect(item(chosen) == nil)
        // Once it reports, it is the track's by the time of its report.
        chosen.ingest(Self.reported("<0x9|I/NEW.01>", "17:23:05.300", 96_000, 24, on: "P/DN"))
        #expect(item(chosen) == "<0x9|I/NEW.01>")

        // Another item has reported on the prepared item's player since: Music replaced it.
        var replaced = claimed
        replaced.ingest(Self.reported("<0x9|I/NEW.01>", "17:20:00.000", 96_000, 24, on: "P/DN.2"))
        replaced.attribute("<0x9|I/NEW.01>", to: "other")
        #expect(item(replaced) == nil)

        // And so does an item that takes its player after the track began: the prepared one is gone.
        var displaced = claimed
        displaced.ingest(Self.reported("<0x9|I/NEW.01>", "17:23:20.000", 96_000, 24, on: "P/DN.2"))
        #expect(item(displaced) == nil)
        // One that takes the other player then is the item Music prepares next, and changes nothing.
        var followed = claimed
        followed.ingest(Self.reported("<0x9|I/NEW.01>", "17:23:11.121", 96_000, 24, on: "P/DN"))
        #expect(item(followed) == Self.prepared)

        // The item that reported last was claimed by another track.
        var taken = claimed
        taken.attribute(Self.prepared, to: "other")
        #expect(item(taken) == nil)

        // One player, as Music logged every item before: an earlier item is never taken for a later track.
        var onePlayer = DecoderLifecycleTracker()
        onePlayer.ingest([
            Self.reported("A", "17:18:53.841", 48_000, 24, on: "P/ZA"), Self.reported("B", "17:19:00.497", 44_100, 16, on: "P/ZA")
        ])
        onePlayer.attribute("A", to: "first")
        #expect(item(onePlayer) == nil)
        // And records that name no player.
        var unnamed = DecoderLifecycleTracker()
        unnamed.ingest([
            Self.reported("A", "17:18:53.841", 48_000, 24, on: nil), Self.reported("B", "17:19:00.497", 44_100, 16, on: nil)
        ])
        unnamed.attribute("A", to: "first")
        #expect(item(unnamed) == nil)
    }

    @Test func theItemPlayingMayReportAgainWithoutChangingWhichIsPrepared() throws {
        // Music changes the stream of the item playing, a minute in, and reports that item by itself.
        // It is then the last to have reported, and the other is still the one prepared.
        var tracker = try Self.loggedTracker()
        tracker.attribute(Self.started, to: "first")
        tracker.ingest(Self.reported(Self.started, "17:20:00.000", 44_100, 16, on: "P/DN"))
        #expect(tracker.upcoming(now: Self.t("17:20:05.000"))?.lifecycle == Self.prepared)
        #expect(tracker.evidence(
            trackID: "second", estimatedStart: Self.t("17:23:05.000"), prepared: Self.context("17:18:53.900")
        )?.lifecycle == Self.prepared)

        // A track started by hand leaves the item prepared before it on the other player until Music
        // prepares another. That one last reported before the track's own item began: it is not next,
        // and not the item of the track after.
        var stale = DecoderLifecycleTracker()
        stale.ingest([
            Self.reported("old", "17:10:00.000", 96_000, 24, on: "P/DN.2"), Self.reported("C", "17:18:53.841", 48_000, 24, on: "P/DN")
        ])
        stale.attribute("C", to: "first")
        #expect(stale.upcoming(now: Self.t("17:18:55.000")) == nil)
        #expect(stale.evidence(
            trackID: "second", estimatedStart: Self.t("17:23:05.000"), prepared: Self.context("17:18:53.900")
        ) == nil)
    }

    @Test func ofTwoItemsThatReportTogetherTheFirstIsTheTracks() throws {
        // A track started by hand at 17:35:47: its item reported on one player and, 150 ms later, the
        // item prepared behind it reported on the other, in another format.
        let pair = [
            Self.reported("C", "17:35:47.983", 48_000, nil, on: "P/DN", atmos: true),
            Self.reported("N", "17:35:48.133", 44_100, 16, on: "P/DN.2")
        ]
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(pair)
        // Wherever in the pair the start is estimated, the first is the track's and can be recorded as such.
        for start in ["17:35:47.900", "17:35:48.060", "17:35:48.300", "17:35:49.500"] {
            let evidence = try #require(tracker.evidence(trackID: "t", estimatedStart: Self.t(start)))
            #expect(evidence.lifecycle == "C")
            #expect(evidence.attributable)
        }
        // On one player, or with no player named, two such items cannot be told apart, as before.
        for player in ["P/ZA", nil] {
            var single = DecoderLifecycleTracker()
            single.ingest([
                Self.reported("C", "17:35:47.983", 48_000, nil, on: player, atmos: true),
                Self.reported("N", "17:35:48.133", 44_100, 16, on: player)
            ])
            #expect(single.evidence(trackID: "t", estimatedStart: Self.t("17:35:48.060")) == nil)
        }
        // The prepared item reports a second or more after the one playing as often as not. It is
        // still not the track's, however much nearer the estimated start it is.
        var late = DecoderLifecycleTracker()
        late.ingest([
            Self.reported("C", "17:16:04.753", 44_100, 16, on: "P/DN"), Self.reported("N", "17:16:06.417", 48_000, 24, on: "P/DN.2")
        ])
        #expect(late.evidence(trackID: "t", estimatedStart: Self.t("17:16:06.300"))?.lifecycle == "C")

        // Once the track has its item, what reports on the other player is never taken in its place.
        tracker.attribute("C", to: "t")
        #expect(tracker.evidence(trackID: "t", estimatedStart: Self.t("17:35:48.133"))?.lifecycle == "C")
        // A new item on the track's own player is the track played again, as before.
        tracker.ingest(Self.reported("C2", "17:40:00.000", 48_000, nil, on: "P/DN", atmos: true))
        #expect(tracker.evidence(trackID: "t", estimatedStart: Self.t("17:40:00.100"))?.lifecycle == "C2")
    }

    // A Dolby Atmos track reached by four steps back in three seconds, at 18:08:54 to 18:08:57, as
    // logged. Each step made an item for the track gone back to and one for the track after it.
    private static let steppedToSelection = "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
        + "fpfs_ReportVariantSwitchStart: [0x7c44444000]: <0x7c395dce00> I/GVS.01: (779): starting switch up from "
        + "[<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 3):[0x7c451eaf80] "
        + "[Peak/Avg 771234/770146] [AudioOnly] [AudioGroup audio-atmos-2768] [ec-3] [StableID 7eb4016ba...ad0db21]>]"
    private static let steppedToBuffering = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical]"
        + "[0x7c44444000|P/DN.2]: <0x7c395dce00|I/GVS.01>: (779): playback switches; startTime nan desiredRate is "
        + "1.000000 rate 0.000000 at currentTime 0.000000 track 1 first image 0 Variant [<FigAlternate( 3):"
        + "[0x7c451eaf80] [Peak/Avg 771234/770146] [AudioOnly] [AudioGroup audio-atmos-2768] [ec-3] "
        + "[StableID 7eb4016ba...ad0db21]>]"
    private static let steppedToReport = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7c44444000|P/DN.2]: <0x7c395dce00|I/GVS.01>: [AudioFormat qc+3 is  decodable] [AudioChannels 16] "
        + "[Spatialization Eligible yes] [Client permits multi: yes, stereo: no] [Spatialization yes] "
        + "[StereoSpatialization no] [Rendition Multichannel] [SampleRate 48000] [BitDepth 0] [Immersive rendering no]"

    @Test func anItemMusicReplacedInARunOfSkipsIsNotTakenForTheTrackItEndsOn() throws {
        // The items that reported in those three seconds, with their players and formats as logged.
        // Those on `P/DN.2` were each the track gone back to, and those on `P/DN` the one after it.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported("<0x1|I/ECN.01>", "18:08:54.334", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x2|I/YUL.01>", "18:08:55.102", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x3|I/MHQ.01>", "18:08:56.008", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x4|I/YUL.02>", "18:08:56.275", 44_100, 16, on: "P/DN"),
            try Self.parsed(Self.steppedToSelection, "18:08:56.634"),
            try Self.parsed(Self.steppedToBuffering, "18:08:57.106"),
            try Self.parsed(Self.steppedToReport, "18:08:57.161"),
            Self.reported("<0x5|I/MHQ.02>", "18:08:57.343", 44_100, 16, on: "P/DN")
        ])
        for event in [
            ("18:08:54.413", false), ("18:08:54.413", true), ("18:08:55.313", false), ("18:08:55.313", true),
            ("18:08:56.263", false), ("18:08:56.263", true)
        ] {
            tracker.ingest(MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.t(event.0), fromPlayer: event.1))
        }
        // All six reported within the tolerance of the track's start. Four were replaced on their own
        // players before it. Of the two that hold the players, the first is the track's.
        for start in ["18:08:57.100", "18:08:57.250", "18:08:57.900"] {
            for prepared in [nil, Self.context("18:08:56.000")] as [DecoderLifecycleTracker.PreparedItemContext?] {
                let evidence = try #require(
                    tracker.evidence(trackID: "atmos", estimatedStart: Self.t(start), prepared: prepared)
                )
                #expect(evidence.lifecycle == "<0x7c395dce00|I/GVS.01>")
                #expect(evidence.attributable)
                #expect(evidence.corroborated)
                #expect(evidence.dolbyAtmos)
                #expect(evidence.report.rate == 48_000)
                #expect(!evidence.preparedAhead)
            }
        }
        // And what is next is the item prepared behind it, once the track has its own.
        tracker.attribute("<0x7c395dce00|I/GVS.01>", to: "atmos")
        #expect(tracker.upcoming(now: Self.t("18:08:58.000"))?.lifecycle == "<0x5|I/MHQ.02>")

        // Read before the last two reports arrived, the item that then held the first player was the
        // track gone back to at that moment, and the one behind it was not.
        var earlier = DecoderLifecycleTracker()
        earlier.ingest([
            Self.reported("<0x1|I/ECN.01>", "18:08:54.334", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x2|I/YUL.01>", "18:08:55.102", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x3|I/MHQ.01>", "18:08:56.008", 44_100, 24, on: "P/DN.2"),
            Self.reported("<0x4|I/YUL.02>", "18:08:56.275", 44_100, 16, on: "P/DN")
        ])
        #expect(earlier.evidence(trackID: "t", estimatedStart: Self.t("18:08:56.100"))?.lifecycle == "<0x3|I/MHQ.01>")
    }

    @Test func theItemOfTheStepBeforeIsNotTakenWhileTheTrackGoneToHasNotReported() throws {
        // Four steps back in four seconds, at 18:14:24 to 18:14:28, as logged: the last went to a Dolby
        // Atmos track. Music's scripting interface showed that track before its item reported, when
        // the two items of the step before still held the players.
        func back(_ clock: String) -> [MusicDecoderEvent] {
            [false, true].map { MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.t(clock), fromPlayer: $0) }
        }
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(back("18:14:25.596") + [
            Self.reported("<0x1|I/PQE.01>", "18:14:26.419", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x2|I/ZKU.02>", "18:14:26.696", 44_100, 16, on: "P/DN")
        ] + back("18:14:26.812") + [
            Self.reported("<0x3|I/NHS.01>", "18:14:27.518", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x4|I/PQE.02>", "18:14:27.849", 44_100, 16, on: "P/DN")
        ])
        // Before the last step, the track gone to then has its item.
        #expect(tracker.evidence(trackID: "third", estimatedStart: Self.t("18:14:27.500"))?.lifecycle == "<0x3|I/NHS.01>")
        // Music logs the last step. From then on that item is not the item of whatever plays.
        tracker.ingest(back("18:14:27.912"))
        #expect(tracker.evidence(trackID: "atmos", estimatedStart: Self.t("18:14:28.000")) == nil)
        tracker.ingest(MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x5|I/SKG.01>", at: Self.t("18:14:28.257"), atmos: true))
        #expect(tracker.evidence(trackID: "atmos", estimatedStart: Self.t("18:14:28.300")) == nil)
        #expect(tracker.evidence(
            trackID: "atmos", estimatedStart: Self.t("18:14:28.000"), prepared: Self.context("18:14:27.500")
        ) == nil)
        // The track's own item reports, and the item prepared behind it.
        tracker.ingest([
            MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: "<0x5|I/SKG.01>", at: Self.t("18:14:28.654"), atmos: true, player: "P/DN.2"),
            Self.reported("<0x5|I/SKG.01>", "18:14:28.702", 48_000, nil, on: "P/DN.2", atmos: true),
            Self.reported("<0x6|I/NHS.02>", "18:14:28.937", 44_100, 16, on: "P/DN")
        ])
        for start in ["18:14:28.000", "18:14:28.700"] {
            let evidence = try #require(tracker.evidence(trackID: "atmos", estimatedStart: Self.t(start)))
            #expect(evidence.lifecycle == "<0x5|I/SKG.01>")
            #expect(evidence.dolbyAtmos)
            #expect(evidence.corroborated)
        }

        // An item recorded as the track's by mistake, and since replaced on its player, does not keep
        // the track from the item that reported at its start, nearer the estimate though it is.
        var mistaken = tracker
        mistaken.attribute("<0x3|I/NHS.01>", to: "atmos")
        #expect(mistaken.evidence(trackID: "atmos", estimatedStart: Self.t("18:14:28.000"))?.lifecycle == "<0x5|I/SKG.01>")
        // With nothing at the start to take its place, the recorded item stands, as before.
        var alone = DecoderLifecycleTracker()
        alone.ingest([
            Self.reported("<0x3|I/NHS.01>", "18:14:27.518", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x4|I/PQE.02>", "18:14:27.849", 44_100, 16, on: "P/DN"),
            Self.reported("<0x7|I/OLD.01>", "18:20:00.000", 96_000, 24, on: "P/DN.2")
        ])
        alone.attribute("<0x3|I/NHS.01>", to: "t")
        alone.attribute("<0x7|I/OLD.01>", to: "other")
        #expect(alone.evidence(trackID: "t", estimatedStart: Self.t("18:25:00.000"))?.lifecycle == "<0x3|I/NHS.01>")
    }

    @Test func anItemMadeBeforeACommandThatLeavesItIsNotTheTrackGoneTo() throws {
        // As logged at 18:24:12, in a run of steps back less than a second apart. Music selected the
        // item to prepare behind the track just gone to, was told to step back again 117 ms later, and
        // reported that item 24 ms after the command. The item for the track then gone to was
        // selected half a second on and reported a second on.
        // Music's window logs a step back, and its player logs it too when it goes to the item before.
        func back(_ clock: String, player: Bool = true) -> [MusicDecoderEvent] {
            (player ? [false, true] : [false]).map {
                MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.t(clock), fromPlayer: $0)
            }
        }
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(back("18:24:11.413") + [
            Self.queued("<0x1|I/ATC.01>", "18:24:11.791", 44_100, 24),
            Self.reported("<0x1|I/ATC.01>", "18:24:12.126", 44_100, 24, on: "P/DN"),
            Self.queued("<0x2|I/TEB.03>", "18:24:12.145", 44_100, 16)
        ] + back("18:24:12.262") + [
            Self.reported("<0x2|I/TEB.03>", "18:24:12.286", 44_100, 16, on: "P/DN.2")
        ])
        // Music shows the track gone to. The item that reported since the command was made before it.
        for start in ["18:24:12.300", "18:24:12.700"] {
            #expect(tracker.evidence(trackID: "gone-to", estimatedStart: Self.t(start)) == nil)
        }
        tracker.ingest([
            Self.queued("<0x3|I/FLO.01>", "18:24:12.720", 44_100, 16),
            Self.reported("<0x3|I/FLO.01>", "18:24:13.224", 44_100, 16, on: "P/DN")
        ])
        #expect(tracker.evidence(trackID: "gone-to", estimatedStart: Self.t("18:24:13.200"))?.lifecycle == "<0x3|I/FLO.01>")

        // Had the earlier item been recorded as the track's, it would still hold its player, and the
        // track's own item would look like one prepared behind it. The command says otherwise.
        var mistaken = tracker
        mistaken.attribute("<0x2|I/TEB.03>", to: "gone-to")
        #expect(mistaken.evidence(trackID: "gone-to", estimatedStart: Self.t("18:24:13.200"))?.lifecycle == "<0x3|I/FLO.01>")

        // A step back that only Music's window logs starts the item playing over. That item was made
        // before the command, and is still the track's when it reports again.
        var startedOver = DecoderLifecycleTracker()
        startedOver.ingest([
            Self.queued("C", "18:30:00.000", 44_100, 16), Self.reported("C", "18:30:00.400", 44_100, 16, on: "P/DN"),
            Self.queued("N", "18:30:00.500", 96_000, 24), Self.reported("N", "18:30:00.800", 96_000, 24, on: "P/DN.2")
        ] + back("18:31:00.000", player: false) + [
            Self.reported("C", "18:31:00.300", 44_100, 16, on: "P/DN"), Self.reported("N", "18:31:00.340", 96_000, 24, on: "P/DN.2")
        ])
        #expect(startedOver.lastItemChangeAt == nil)
        #expect(startedOver.evidence(trackID: "t", estimatedStart: Self.t("18:31:00.300"))?.lifecycle == "C")
        // A skip from anywhere, which only Music's player logs, leaves the item as a step to the item before does.
        var skipped = DecoderLifecycleTracker()
        skipped.ingest([
            Self.reported("C", "18:30:00.400", 44_100, 16, on: "P/DN"),
            Self.queued("N", "18:30:00.450", 96_000, 24),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("18:30:00.500"), fromPlayer: true),
            Self.reported("N", "18:30:00.520", 96_000, 24, on: "P/DN.2")
        ])
        #expect(skipped.lastItemChangeAt == Self.t("18:30:00.500"))
        #expect(skipped.evidence(trackID: "t", estimatedStart: Self.t("18:30:00.600")) == nil)
        // An item first seen after the command is taken as made after it.
        skipped.ingest(Self.reported("X", "18:30:00.900", 44_100, 24, on: "P/DN"))
        #expect(skipped.evidence(trackID: "t", estimatedStart: Self.t("18:30:00.900"))?.lifecycle == "X")
    }

    @Test func anItemThatReportsOnceTheTrackIsUnderWayIsThePreparedOneNotTheTracks() throws {
        // As logged at 18:18: a track followed the one before without a command at about 18:18:16.5,
        // and Music reported the item of the track after it at 18:18:18.888, some two seconds in and
        // inside the tolerance of the start.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported("K", "18:14:28.702", 48_000, nil, on: "P/DN.2", atmos: true),
            Self.reported("L", "18:14:28.937", 44_100, 16, on: "P/DN"),
            Self.queued("N", "18:18:18.120", 44_100, 24),
            Self.reported("N", "18:18:18.888", 44_100, 24, on: "P/DN.2")
        ])
        tracker.attribute("K", to: "first")
        let start = Self.t("18:18:16.500")
        // It is not taken for the track, whenever the track is looked at: nothing answered its report.
        #expect(tracker.evidence(trackID: "second", estimatedStart: start) == nil)
        // The track is given the item prepared for it, as if the other had not reported yet.
        let second = try #require(
            tracker.evidence(trackID: "second", estimatedStart: start, prepared: Self.context("18:14:28.700"))
        )
        #expect(second.lifecycle == "L")
        #expect(second.report.depth == 16)
        #expect(second.preparedAhead)
        // Without the item that was playing being known, nothing is shown for the track. It is not
        // given the next track's format.
        var unknown = DecoderLifecycleTracker()
        unknown.ingest([
            Self.reported("L", "18:14:28.937", 44_100, 16, on: "P/DN"), Self.reported("N", "18:18:18.888", 44_100, 24, on: "P/DN.2")
        ])
        #expect(unknown.evidence(trackID: "second", estimatedStart: start, prepared: Self.context(nil)) == nil)

        // A track started by hand whose item reports late is answered by the item prepared behind it,
        // and is the track's from then on.
        var handStarted = DecoderLifecycleTracker()
        handStarted.ingest([
            Self.reported("old", "18:10:00.000", 44_100, 16, on: "P/DN"),
            Self.reported("C", "18:18:18.000", 96_000, 24, on: "P/DN.2")
        ])
        #expect(handStarted.evidence(trackID: "t", estimatedStart: start) == nil)
        handStarted.ingest(Self.reported("N", "18:18:18.400", 44_100, 16, on: "P/DN"))
        #expect(handStarted.evidence(trackID: "t", estimatedStart: start)?.lifecycle == "C")
        // One that reports as the track begins needs no answer: the last track of a queue has none.
        var onTime = DecoderLifecycleTracker()
        onTime.ingest([
            Self.reported("old", "18:10:00.000", 44_100, 16, on: "P/DN"),
            Self.reported("C", "18:18:16.900", 96_000, 24, on: "P/DN.2")
        ])
        #expect(onTime.evidence(trackID: "t", estimatedStart: start)?.lifecycle == "C")
        // With one player, an item that reports within the tolerance is the track's, as before.
        var onePlayer = DecoderLifecycleTracker()
        onePlayer.ingest([
            Self.reported("old", "18:10:00.000", 44_100, 16, on: "P/ZA"), Self.reported("C", "18:18:18.888", 96_000, 24, on: "P/ZA")
        ])
        #expect(onePlayer.evidence(trackID: "t", estimatedStart: start)?.lifecycle == "C")
    }

    @Test func theItemASkipLedToIsTheTracksHoweverLateItReports() throws {
        // A skip at 18:57:47, as logged. Music counted the track's position from the command, selected
        // the item 0.2 seconds later and reported it 0.94 seconds after the command, with nothing from
        // the other player for another 2.4 seconds.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported("<0x1|I/OLD.01>", "18:55:00.000", 44_100, 16, on: "P/DN"),
            Self.reported("<0x2|I/SLN.01>", "18:55:06.000", 44_100, 24, on: "P/DN.2"),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("18:57:47.478")),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("18:57:47.478"), fromPlayer: true),
            Self.queued("<0x3|I/SLN.02>", "18:57:47.685", 44_100, 24),
            MusicDecoderEvent(
                kind: .prebuffered, lifecycle: "<0x3|I/SLN.02>", at: Self.t("18:57:48.032"), rate: 44_100, depth: 24,
                player: "P/DN"
            ),
            Self.reported("<0x3|I/SLN.02>", "18:57:48.416", 44_100, 24, on: "P/DN")
        ])
        // The start Music's position gives is the command. The report is 0.9 seconds after it.
        let evidence = try #require(tracker.evidence(trackID: "t", estimatedStart: Self.t("18:57:47.520")))
        #expect(evidence.lifecycle == "<0x3|I/SLN.02>")
        #expect(evidence.attributable)
        #expect(evidence.corroborated)

        // Without the command the same report is one that came once the track was under way, and
        // waits for the other player's item to answer it.
        var unprompted = DecoderLifecycleTracker()
        unprompted.ingest([
            Self.reported("<0x1|I/OLD.01>", "18:55:00.000", 44_100, 16, on: "P/DN"),
            Self.reported("<0x2|I/SLN.01>", "18:55:06.000", 44_100, 24, on: "P/DN.2"),
            Self.queued("<0x3|I/SLN.02>", "18:57:47.685", 44_100, 24),
            Self.reported("<0x3|I/SLN.02>", "18:57:48.416", 44_100, 24, on: "P/DN")
        ])
        #expect(unprompted.evidence(trackID: "t", estimatedStart: Self.t("18:57:47.520")) == nil)
        // The second item Music makes after the command is the one prepared behind the first.
        var second = tracker
        second.ingest([
            Self.queued("<0x4|I/SQD.01>", "18:57:49.658", 44_100, 16),
            Self.reported("<0x4|I/SQD.01>", "18:57:50.784", 44_100, 16, on: "P/DN.2")
        ])
        #expect(second.evidence(trackID: "t", estimatedStart: Self.t("18:57:47.520"))?.lifecycle == "<0x3|I/SLN.02>")
        // A command long before this track began says nothing about it.
        var stale = unprompted
        stale.ingest(MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("18:50:00.000")))
        #expect(stale.evidence(trackID: "t", estimatedStart: Self.t("18:57:47.520")) == nil)
    }

    @Test func aSkipToTheTrackMusicHadPreparedShowsItsFormatBeforeTheNewItemReports() throws {
        // As logged at 19:58. A Dolby Atmos track was playing, and Music had prepared the next track's
        // item and reported it at 19:58:06. A skip at 19:58:09.508 led to that track: Music selected a
        // new item for the same queue entry 0.2 seconds later and reported it 0.86 seconds after the
        // command. RateCue showed the track 0.69 seconds before it showed the bit depth.
        let playing = "<0x7c44444000|I/ZXT.02>", prepared = "<0x7c3b94aa00|I/JBI.01>", new = "<0x7c3ff81c00|I/JBI.02>"
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported(playing, "19:58:04.705", 48_000, nil, on: "P/DN.2", atmos: true),
            Self.queued(prepared, "19:58:05.085", 44_100, 24),
            Self.reported(prepared, "19:58:06.285", 44_100, 24, on: "P/DN")
        ])
        tracker.attribute(playing, to: "atmos")
        tracker.ingest([
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("19:58:09.508")),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("19:58:09.508"), fromPlayer: true)
        ])
        let start = Self.t("19:58:09.550")
        // The command alone says nothing about which stream the new item will have.
        #expect(tracker.evidence(trackID: "next", estimatedStart: start) == nil)
        #expect(!tracker.isItemGoneTo(prepared))

        // Music selects the same stream for the new item: its earlier report of the entry stands.
        tracker.ingest(Self.queued(new, "19:58:09.722", 44_100, 24))
        #expect(tracker.isItemGoneTo(new))
        let early = try #require(tracker.evidence(trackID: "next", estimatedStart: start))
        #expect(early.lifecycle == prepared)
        #expect(early.report.rate == 44_100)
        #expect(early.report.depth == 24)
        #expect(early.report.at == Self.t("19:58:06.285"))
        #expect(early.corroborated)
        // It stands in for the new item, and is not recorded as the track's.
        #expect(!early.attributable)
        #expect(early.preparedAhead)
        #expect(early.since == start)
        #expect(early.agrees(withTrackRate: 44_100))
        #expect(early.statusText(time: "7:58:06 PM")
            == "decoder 44100 Hz / 24-bit at 7:58:06 PM, when Music prepared the item ahead of this track")

        // It stands while Music buffers the new item, and gives way to that item's own report.
        tracker.ingest(MusicDecoderEvent(
            kind: .prebuffered, lifecycle: new, at: Self.t("19:58:09.963"), rate: 44_100, depth: 24, player: "P/DN.2"
        ))
        #expect(tracker.evidence(trackID: "next", estimatedStart: start)?.lifecycle == prepared)
        tracker.ingest(Self.reported(new, "19:58:10.369", 44_100, 24, on: "P/DN.2"))
        let reported = try #require(tracker.evidence(trackID: "next", estimatedStart: start))
        #expect(reported.lifecycle == new)
        #expect(!reported.preparedAhead)
        #expect(reported.corroborated)
        #expect(reported.attributable)
        tracker.attribute(reported.lifecycle, to: "next")

        // The prepared item still holds its player, and reports again behind the one playing when the
        // track is resumed. It was never the track's, and the track keeps its own item.
        tracker.ingest([
            Self.reported(new, "19:58:12.100", 44_100, 24, on: "P/DN.2"),
            Self.reported(prepared, "19:58:12.130", 44_100, 24, on: "P/DN")
        ])
        let resumed = try #require(tracker.evidence(
            trackID: "next", estimatedStart: start, resumedAt: Self.t("19:58:12.090")
        ))
        #expect(resumed.lifecycle == new)
        #expect(resumed.report.at == Self.t("19:58:12.100"))
    }

    @Test func aBufferingStartThatNamesAnotherStreamWithdrawsTheEarlierReport() throws {
        // Music can select one stream for an item and begin to buffer another. The earlier report
        // stands only while the latest record of the new item names its stream.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported("<0x0|I/ZXT.02>", "19:58:04.705", 48_000, nil, on: "P/DN.2", atmos: true),
            Self.queued("<0x1|I/JBI.01>", "19:58:05.085", 44_100, 24),
            Self.reported("<0x1|I/JBI.01>", "19:58:06.285", 44_100, 24, on: "P/DN"),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("19:58:09.508")),
            Self.queued("<0x2|I/JBI.02>", "19:58:09.722", 44_100, 24)
        ])
        let start = Self.t("19:58:09.550")
        #expect(tracker.evidence(trackID: "next", estimatedStart: start)?.lifecycle == "<0x1|I/JBI.01>")
        // A track that began long after the command is not the one the command led to.
        #expect(tracker.evidence(trackID: "later", estimatedStart: Self.t("19:58:14.000")) == nil)
        tracker.ingest(MusicDecoderEvent(
            kind: .prebuffered, lifecycle: "<0x2|I/JBI.02>", at: Self.t("19:58:09.963"), rate: 44_100, depth: 16,
            player: "P/DN.2"
        ))
        #expect(tracker.evidence(trackID: "next", estimatedStart: start) == nil)
    }

    @Test func anEarlierReportStandsOnlyForTheSameQueueEntryAndTheSameStream() throws {
        func tracker(
            prepared: String = "<0x1|I/JBI.01>", new: String = "<0x2|I/JBI.02>", rate: Int = 44_100, depth: Int = 24,
            claimedBy: String? = nil
        ) -> DecoderLifecycleTracker {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest([
                Self.reported("<0x0|I/ZXT.02>", "19:58:04.705", 48_000, nil, on: "P/DN.2", atmos: true),
                Self.queued(prepared, "19:58:05.085", 44_100, 24),
                Self.reported(prepared, "19:58:06.285", 44_100, 24, on: "P/DN"),
                MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("19:58:09.508"), fromPlayer: true),
                Self.queued(new, "19:58:09.722", rate, depth)
            ])
            tracker.attribute("<0x0|I/ZXT.02>", to: "atmos")
            if let claimedBy { tracker.attribute(prepared, to: claimedBy) }
            return tracker
        }
        func item(_ tracker: DecoderLifecycleTracker) -> String? {
            tracker.evidence(trackID: "next", estimatedStart: Self.t("19:58:09.550"))?.lifecycle
        }
        #expect(item(tracker()) == "<0x1|I/JBI.01>")
        // The item the skip led to is of another queue entry: the report is of another track.
        #expect(item(tracker(new: "<0x2|I/UQE.01>")) == nil)
        // Music selected another stream for the new item: the earlier report is not of it.
        #expect(item(tracker(rate: 96_000)) == nil)
        #expect(item(tracker(depth: 16)) == nil)
        // Another track has claimed the earlier item.
        #expect(item(tracker(claimedBy: "other")) == nil)
        #expect(item(tracker(claimedBy: "next")) == "<0x1|I/JBI.01>")
        // Tags that are not written as Music writes them belong to no entry.
        #expect(item(tracker(prepared: "prepared", new: "new")) == nil)

        // A Dolby Atmos track prepared and then skipped to is named at once.
        var atmos = DecoderLifecycleTracker()
        atmos.ingest([
            Self.reported("<0x0|I/WRV.01>", "17:35:39.887", 44_100, 16, on: "P/DN"),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x1|I/FOX.02>", at: Self.t("17:35:39.907"), atmos: true),
            Self.reported("<0x1|I/FOX.02>", "17:35:40.261", 48_000, nil, on: "P/DN.2", atmos: true),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("17:35:47.382")),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x2|I/FOX.03>", at: Self.t("17:35:47.554"), atmos: true)
        ])
        atmos.attribute("<0x0|I/WRV.01>", to: "first")
        let named = try #require(atmos.evidence(trackID: "next", estimatedStart: Self.t("17:35:47.400")))
        #expect(named.lifecycle == "<0x1|I/FOX.02>")
        #expect(named.dolbyAtmos)
        #expect(named.corroborated)
        // A lossy selection for the new item where the entry was reported as Dolby Atmos is another stream.
        var lossy = DecoderLifecycleTracker()
        lossy.ingest([
            Self.reported("<0x0|I/WRV.01>", "17:35:39.887", 44_100, 16, on: "P/DN"),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x1|I/FOX.02>", at: Self.t("17:35:39.907"), atmos: true),
            Self.reported("<0x1|I/FOX.02>", "17:35:40.261", 48_000, nil, on: "P/DN.2", atmos: true),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("17:35:47.382")),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x2|I/FOX.03>", at: Self.t("17:35:47.554"))
        ])
        #expect(lossy.evidence(trackID: "next", estimatedStart: Self.t("17:35:47.400")) == nil)

        // As logged at 16:51, the one skip of 64 that evening where the entry's earlier report was not
        // what the new item reported: Music had prepared the track's lossy stream, and selected and
        // reported the lossless one for the item the skip made. The log holds no label for the
        // prepared item, which alone withholds its report. With a label, the selection withholds it.
        func preparedLossy(labelled: Bool) -> DecoderLifecycleTracker {
            var tracker = DecoderLifecycleTracker()
            if labelled {
                tracker.ingest(MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x1|I/VNX.01>", at: Self.t("16:50:56.900")))
            }
            tracker.ingest([
                Self.reported("<0x0|I/DJS.01>", "16:50:57.086", 44_100, 16, on: "P/DN"),
                Self.reported("<0x1|I/VNX.01>", "16:50:57.129", 44_100, nil, on: "P/DN.2"),
                MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("16:51:06.557")),
                MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("16:51:06.557"), fromPlayer: true),
                Self.queued("<0x2|I/VNX.02>", "16:51:06.686", 44_100, 16)
            ])
            return tracker
        }
        for labelled in [false, true] {
            var tracker = preparedLossy(labelled: labelled)
            #expect(tracker.evidence(trackID: "next", estimatedStart: Self.t("16:51:06.600")) == nil)
            tracker.ingest(Self.reported("<0x2|I/VNX.02>", "16:51:07.005", 44_100, 16, on: "P/DN"))
            let reported = try #require(tracker.evidence(trackID: "next", estimatedStart: Self.t("16:51:06.600")))
            #expect(reported.lifecycle == "<0x2|I/VNX.02>")
            #expect(reported.report.depth == 16)
        }
        // Had Music selected the lossy stream again for the new item, the labelled report would stand.
        var lossyAgain = DecoderLifecycleTracker()
        lossyAgain.ingest([
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x1|I/VNX.01>", at: Self.t("16:50:56.900")),
            Self.reported("<0x0|I/DJS.01>", "16:50:57.086", 44_100, 16, on: "P/DN"),
            Self.reported("<0x1|I/VNX.01>", "16:50:57.129", 44_100, nil, on: "P/DN.2"),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("16:51:06.557")),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x2|I/VNX.02>", at: Self.t("16:51:06.686"))
        ])
        let lossyEarly = try #require(lossyAgain.evidence(trackID: "next", estimatedStart: Self.t("16:51:06.600")))
        #expect(lossyEarly.lifecycle == "<0x1|I/VNX.01>")
        #expect(lossyEarly.report.depth == nil)
        #expect(!lossyEarly.dolbyAtmos)
        #expect(lossyEarly.corroborated)

        // The entry and the item's number, as Music writes them.
        #expect(DecoderLifecycleTracker.queueEntry(of: "<0x7c3c97dc00|I/FOX.03>")?.code == "FOX")
        #expect(DecoderLifecycleTracker.queueEntry(of: "<0x7c3c97dc00|I/FOX.03>")?.item == 3)
        #expect(DecoderLifecycleTracker.queueEntry(of: "<0x7c3c97dc00|I/FOX>") == nil)
        #expect(DecoderLifecycleTracker.queueEntry(of: "<0x7c3c97dc00|I/.03>") == nil)
        #expect(DecoderLifecycleTracker.queueEntry(of: "FOX.03") == nil)
    }

    @Test func anEarlierReportStandsOnlyForTheItemMusicHoldsPrepared() throws {
        // The rule is for two players and for the item that still holds one of them.
        func tracker(_ events: [MusicDecoderEvent]) -> DecoderLifecycleTracker {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest(events)
            return tracker
        }
        let start = Self.t("19:58:09.550")
        let skip = MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("19:58:09.508"))
        let playing = Self.reported("<0x0|I/ZXT.02>", "19:58:04.705", 48_000, 24, on: "P/DN.2")
        let prepared = [
            Self.queued("<0x1|I/JBI.01>", "19:58:05.085", 44_100, 24),
            Self.reported("<0x1|I/JBI.01>", "19:58:06.285", 44_100, 24, on: "P/DN")
        ]
        let new = Self.queued("<0x2|I/JBI.02>", "19:58:09.722", 44_100, 24)
        #expect(tracker([playing] + prepared + [skip, new]).evidence(trackID: "next", estimatedStart: start)?.lifecycle
            == "<0x1|I/JBI.01>")

        // One player. Music reports an item only as it plays there, and the first item it makes after
        // going back is for the track it left: an earlier report of that entry is of another track.
        let onePlayer = [
            Self.queued("<0x1|I/JBI.01>", "19:58:05.085", 44_100, 24),
            Self.reported("<0x1|I/JBI.01>", "19:58:06.285", 44_100, 24, on: "P/ZA"),
            MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.t("19:58:09.508"), fromPlayer: true),
            new
        ]
        #expect(tracker(onePlayer).evidence(trackID: "before", estimatedStart: start) == nil)
        // Records that name no player say nothing about who holds one.
        let noPlayer = [
            Self.reported("<0x0|I/ZXT.02>", "19:58:04.705", 48_000, 24, on: nil),
            Self.queued("<0x1|I/JBI.01>", "19:58:05.085", 44_100, 24),
            Self.reported("<0x1|I/JBI.01>", "19:58:06.285", 44_100, 24, on: nil), skip, new
        ]
        #expect(tracker(noPlayer).evidence(trackID: "next", estimatedStart: start) == nil)

        // Another item has reported on the earlier item's player since: Music replaced it, and what
        // it prepared then is not known to be this track.
        let replaced = [playing] + prepared + [
            Self.queued("<0x3|I/UQE.01>", "19:58:07.000", 44_100, 16),
            Self.reported("<0x3|I/UQE.01>", "19:58:07.900", 44_100, 16, on: "P/DN"), skip, new
        ]
        #expect(tracker(replaced).evidence(trackID: "next", estimatedStart: start) == nil)
    }

    @Test func aTrackStartedOverReportsBothItemsAndKeepsItsOwn() throws {
        // The restart as logged: the item playing, then the prepared one.
        let restart = [
            try Self.parsed(Self.restartedReport, "17:36:38.533"), try Self.parsed(Self.restartedPreparedReport, "17:36:38.575")
        ]
        let playing = "<0x7c3c97dc00|I/FOX.03>", behind = "<0x7c39be0e00|I/SGL.03>"
        // RateCue was following the track: it has the item, and the pair changes nothing.
        var followed = DecoderLifecycleTracker()
        followed.ingest([
            MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: playing, at: Self.t("17:35:47.937"), atmos: true, player: "P/DN"),
            Self.reported(playing, "17:35:47.983", 48_000, nil, on: "P/DN", atmos: true),
            Self.reported(behind, "17:35:48.133", 44_100, 16, on: "P/DN.2")
        ])
        followed.attribute(playing, to: "t")
        followed.ingest(restart)
        for resumedAt in [nil, Self.t("17:36:38.500")] as [Date?] {
            let evidence = try #require(
                followed.evidence(trackID: "t", estimatedStart: Self.t("17:36:38.500"), resumedAt: resumedAt)
            )
            #expect(evidence.lifecycle == playing)
            #expect(evidence.dolbyAtmos)
            #expect(!evidence.preparedAhead)
        }

        // RateCue started in the middle of the track and reads the pair as the first it knows of either.
        var fresh = DecoderLifecycleTracker()
        fresh.ingest(restart)
        #expect(fresh.evidence(trackID: "t", estimatedStart: Self.t("17:36:38.500"))?.lifecycle == playing)
        // Resumed after a pause, both report just as the track resumes: the first is still the track's.
        #expect(fresh.evidence(
            trackID: "t", estimatedStart: Self.t("17:30:00.000"), resumedAt: Self.t("17:36:38.500")
        )?.lifecycle == playing)

        // RateCue started later still and read Music's log from further back: neither report of the
        // restart is the first it knows of. The pair marks the start all the same.
        var history = DecoderLifecycleTracker()
        history.ingest([
            Self.reported(playing, "17:35:47.983", 48_000, nil, on: "P/DN", atmos: true),
            Self.reported(behind, "17:35:48.133", 44_100, 16, on: "P/DN.2")
        ] + restart)
        let restarted = try #require(history.evidence(trackID: "t", estimatedStart: Self.t("17:36:38.500")))
        #expect(restarted.lifecycle == playing)
        #expect(restarted.attributable)
        #expect(!restarted.preparedAhead)
        // An item that reports again by itself, as when Music changes its stream, marks no start.
        var alone = DecoderLifecycleTracker()
        alone.ingest([
            Self.reported(playing, "17:35:47.983", 48_000, nil, on: "P/DN", atmos: true),
            Self.reported(behind, "17:35:48.133", 44_100, 16, on: "P/DN.2"),
            Self.reported(playing, "17:36:38.533", 48_000, nil, on: "P/DN", atmos: true)
        ])
        #expect(alone.evidence(trackID: "t", estimatedStart: Self.t("17:36:38.500")) == nil)
        // Nor do two items that report again on one player, as Music logged every item before: the
        // rule is for two players, and without them nothing here has changed.
        var onePlayer = DecoderLifecycleTracker()
        onePlayer.ingest([
            Self.reported(playing, "17:35:47.983", 48_000, nil, on: "P/ZA", atmos: true),
            Self.reported(behind, "17:35:48.133", 44_100, 16, on: "P/ZA"),
            Self.reported(playing, "17:36:38.533", 48_000, nil, on: "P/ZA", atmos: true),
            Self.reported(behind, "17:36:38.575", 44_100, 16, on: "P/ZA")
        ])
        #expect(onePlayer.evidence(trackID: "t", estimatedStart: Self.t("17:36:38.500")) == nil)
    }

    @Test func upNextIsTheItemMusicHasReportedOnItsOtherPlayer() throws {
        var tracker = try Self.loggedTracker()
        // Until a track has the item playing, nothing says which of the two is the one prepared.
        #expect(tracker.upcoming(now: Self.t("17:19:05.000")) == nil)
        tracker.attribute(Self.started, to: "first")
        let upcoming = try #require(tracker.upcoming(now: Self.t("17:19:05.000")))
        #expect(upcoming == DecoderLifecycleTracker.Upcoming(
            stage: .prebuffered, lifecycle: Self.prepared, rate: 44_100, depth: 16, since: Self.t("17:19:00.497"),
            changesCurrentItem: false, reported: true
        ))
        #expect(tracker.upcomingDolbyAtmos(now: Self.t("17:19:05.000")) == nil)

        // The track changes and the prepared item is recorded as its own: nothing is next until Music
        // prepares another item, six seconds in.
        tracker.attribute(Self.prepared, to: "second", heardSince: Self.t("17:23:05.000"))
        #expect(tracker.upcoming(now: Self.t("17:23:06.000")) == nil)
        tracker.ingest([
            try Self.parsed(Self.nextSelection, "17:23:10.462"), try Self.parsed(Self.nextOrdering, "17:23:11.018"),
            try Self.parsed(Self.nextReport, "17:23:11.121")
        ])
        #expect(tracker.upcoming(now: Self.t("17:23:12.000"))?.lifecycle == Self.next)
        #expect(tracker.upcoming(now: Self.t("17:23:12.000"))?.reported == true)

        // A skip makes a new item, selected after the prepared one last reported: that one is next,
        // from its selection, as before.
        tracker.ingest(Self.queued("<0x9|I/NEW.01>", "17:24:00.000", 96_000, 24))
        let skippedTo = try #require(tracker.upcoming(now: Self.t("17:24:00.100")))
        #expect(skippedTo.lifecycle == "<0x9|I/NEW.01>")
        #expect(skippedTo.stage == .queued)
        #expect(!skippedTo.reported)
    }

    @Test func aPreparedDolbyAtmosItemIsNamedAsWhatIsNextAndWhenItPlays() throws {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported("C", "17:00:00.000", 44_100, 16, on: "P/DN"),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "N", at: Self.t("17:00:05.000"), atmos: true),
            Self.reported("N", "17:00:06.000", 48_000, nil, on: "P/DN.2", atmos: true)
        ])
        tracker.attribute("C", to: "first")
        let next = try #require(tracker.upcomingDolbyAtmos(now: Self.t("17:00:10.000")))
        #expect(next == .init(
            stage: .prebuffered, lifecycle: "N", since: Self.t("17:00:06.000"), changesCurrentItem: false, reported: true
        ))
        #expect(next.text == "Dolby Atmos (buffered)")
        #expect(tracker.upcoming(now: Self.t("17:00:10.000")) == nil)

        let playing = try #require(tracker.evidence(
            trackID: "second", estimatedStart: Self.t("17:04:00.000"), prepared: Self.context("17:00:00.000")
        ))
        #expect(playing.lifecycle == "N")
        #expect(playing.corroborated)
        #expect(playing.dolbyAtmos)
        #expect(playing.preparedAhead)
        #expect(playing.statusText(time: "5:00:06 PM")
            == "decoder 48000 Hz, Dolby Atmos, at 5:00:06 PM, when Music prepared the item ahead of this track")

        // Any other stream that is not lossless says nothing about what is next, as before.
        var lossy = DecoderLifecycleTracker()
        lossy.ingest([
            Self.reported("C", "17:00:00.000", 44_100, 16, on: "P/DN"), Self.reported("N", "17:00:06.000", 44_100, nil, on: "P/DN.2")
        ])
        lossy.attribute("C", to: "first")
        #expect(lossy.upcoming(now: Self.t("17:00:10.000")) == nil)
        #expect(lossy.upcomingDolbyAtmos(now: Self.t("17:00:10.000")) == nil)
    }

    @Test func aChangeOfRenditionInAPreparedItemIsTimedByItsOwnReport() throws {
        var tracker = try Self.loggedTracker()
        tracker.attribute(Self.started, to: "first")
        let start = Self.t("17:23:05.000")
        let second = try #require(
            tracker.evidence(trackID: "second", estimatedStart: start, prepared: Self.context("17:18:53.900"))
        )
        tracker.attribute(second.lifecycle, to: "second", heardSince: second.since)
        // Music changes the item to another variant a minute into the track and reports it then.
        tracker.ingest([
            MusicDecoderEvent(
                kind: .prebuffered, lifecycle: Self.prepared, at: Self.t("17:24:00.000"), rate: 96_000, depth: 24,
                player: "P/DN.2"
            ),
            Self.reported(Self.prepared, "17:24:05.000", 96_000, 24, on: "P/DN.2")
        ])
        let changed = try #require(tracker.evidence(trackID: "second", estimatedStart: start))
        #expect(changed.report.rate == 96_000)
        #expect(changed.since == Self.t("17:24:05.000"))
        #expect(!changed.preparedAhead)
        #expect(changed.corroborated)
    }

    @Test func aPreparedItemThatReportsAgainIsNoLongerSaidToHaveBeenPreparedAhead() throws {
        var tracker = try Self.loggedTracker()
        tracker.attribute(Self.started, to: "first")
        let start = Self.t("17:23:05.000")
        let second = try #require(
            tracker.evidence(trackID: "second", estimatedStart: start, prepared: Self.context("17:18:53.900"))
        )
        tracker.attribute(second.lifecycle, to: "second", heardSince: second.since)
        // The track is started over a minute in: its item reports again, in the same format.
        tracker.ingest(Self.reported(Self.prepared, "17:24:10.000", 44_100, 16, on: "P/DN.2"))
        let again = try #require(tracker.evidence(trackID: "second", estimatedStart: Self.t("17:24:10.000")))
        #expect(again.lifecycle == Self.prepared)
        #expect(again.report.at == Self.t("17:24:10.000"))
        // The report is of its own time now. The format has still been heard since the track began.
        #expect(!again.preparedAhead)
        #expect(again.since == start)
        #expect(again.statusText(time: "5:24:10 PM") == "decoder 44100 Hz / 16-bit at 5:24:10 PM")
    }

    @Test func theItemMusicPreparesNextShowsWhichItemIsPlaying() throws {
        // As logged from 18:37 to 18:45: three tracks, each following the one before without a command,
        // and RateCue started during the third with no track recorded for any item. Music reported
        // each track's item a few seconds into the track before it.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported("<0x1|I/JBF.01>", "18:37:15.305", 48_000, 24, on: "P/DN.2"),
            Self.reported("<0x2|I/MVV.01>", "18:40:48.063", 44_100, 16, on: "P/DN")
        ])
        let start = Self.t("18:44:55.300")
        func item(_ tracker: DecoderLifecycleTracker) -> String? {
            tracker.evidence(trackID: "third", estimatedStart: start, prepared: Self.context(nil))?.lifecycle
        }
        // Two items that began minutes apart, and nothing to say which was playing.
        #expect(item(tracker) == nil)
        // Music prepares the next item, seven seconds into the track, on the player of the first of the
        // two. That one had been playing, so the second is what plays now.
        tracker.ingest([
            Self.queued("<0x3|I/HIA.01>", "18:45:01.422", 44_100, 16),
            Self.reported("<0x3|I/HIA.01>", "18:45:02.207", 44_100, 16, on: "P/DN.2")
        ])
        #expect(item(tracker) == "<0x2|I/MVV.01>")
        let evidence = try #require(
            tracker.evidence(trackID: "third", estimatedStart: start, prepared: Self.context(nil))
        )
        #expect(evidence.preparedAhead)
        #expect(evidence.since == start)
        #expect(evidence.attributable)
        // Without the rule for prepared items, nothing: the item prepared next is not the track's.
        #expect(tracker.evidence(trackID: "third", estimatedStart: start) == nil)
        tracker.attribute(evidence.lifecycle, to: "third", heardSince: evidence.since)
        #expect(tracker.upcoming(now: Self.t("18:45:10.000"))?.lifecycle == "<0x3|I/HIA.01>")

        // An item that came on the player of the second proves nothing: it took that item's place.
        var samePlayer = DecoderLifecycleTracker()
        samePlayer.ingest([
            Self.reported("<0x1|I/JBF.01>", "18:37:15.305", 48_000, 24, on: "P/DN.2"),
            Self.reported("<0x2|I/MVV.01>", "18:40:48.063", 44_100, 16, on: "P/DN"),
            Self.reported("<0x3|I/HIA.01>", "18:45:02.207", 44_100, 16, on: "P/DN")
        ])
        #expect(item(samePlayer) == nil)
        // Nor does one that came long after the track began, or two of them.
        var late = DecoderLifecycleTracker()
        late.ingest([
            Self.reported("<0x1|I/JBF.01>", "18:37:15.305", 48_000, 24, on: "P/DN.2"),
            Self.reported("<0x2|I/MVV.01>", "18:40:48.063", 44_100, 16, on: "P/DN"),
            Self.reported("<0x3|I/HIA.01>", "18:45:41.000", 44_100, 16, on: "P/DN.2")
        ])
        #expect(item(late) == nil)
        var two = tracker
        two = DecoderLifecycleTracker()
        two.ingest([
            Self.reported("<0x1|I/JBF.01>", "18:37:15.305", 48_000, 24, on: "P/DN.2"),
            Self.reported("<0x2|I/MVV.01>", "18:40:48.063", 44_100, 16, on: "P/DN"),
            Self.reported("<0x3|I/HIA.01>", "18:45:02.207", 44_100, 16, on: "P/DN.2"),
            Self.reported("<0x4|I/XYZ.01>", "18:45:04.000", 96_000, 24, on: "P/DN.2")
        ])
        #expect(item(two) == nil)
    }

    @Test func theItemMusicPreparesNextMayComeManySecondsIntoATrackMixedIntoTheOneBefore() throws {
        // As logged from 20:35 to 20:44. Three tracks followed one another without a command. Music
        // showed the third at 20:44:01.95 with the one before still 4.78 seconds from its end and the
        // third already 5.21 seconds in by its own position, which puts its start at 20:43:56.74. It
        // reported the item it prepared next 13.69 seconds after that start. RateCue had been started
        // 68 seconds before that start, during the second track, and held no track for any item:
        // started during the third, it would have had no more.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.queued("<0x7c3b540000|I/RAX.01>", "20:35:41.058", 44_100, 16),
            Self.reported("<0x7c3b540000|I/RAX.01>", "20:35:42.295", 44_100, 16, on: "P/DN"),
            Self.queued("<0x7c3bb92a00|I/HPN.01>", "20:40:34.995", 44_100, 16),
            Self.reported("<0x7c3bb92a00|I/HPN.01>", "20:40:37.634", 44_100, 16, on: "P/DN.2")
        ])
        let start = Self.t("20:43:56.740")
        func item(_ tracker: DecoderLifecycleTracker, start: Date = start) -> String? {
            tracker.evidence(trackID: "third", estimatedStart: start, prepared: Self.context(nil))?.lifecycle
        }
        // Until Music prepares the next item there is nothing to say which of the two is playing.
        #expect(item(tracker) == nil)
        tracker.ingest([
            Self.queued("<0x7c3b540000|I/ZPR.01>", "20:44:07.701", 44_100, 16),
            Self.reported("<0x7c3b540000|I/ZPR.01>", "20:44:10.434", 44_100, 16, on: "P/DN")
        ])
        // It came on the player of the first of the two, 13.69 seconds in: the second is what plays.
        #expect(item(tracker) == "<0x7c3bb92a00|I/HPN.01>")
        #expect(DecoderLifecycleTracker.preparedNextDelay == 45)
        // By a start more than 45 seconds before that report, the item proves nothing.
        #expect(item(tracker, start: Self.t("20:43:25.000")) == nil)
        #expect(item(tracker, start: Self.t("20:43:26.000")) == "<0x7c3bb92a00|I/HPN.01>")
        // And it is not itself taken for the track, by the same start or by Music's first sight of it.
        #expect(tracker.evidence(trackID: "third", estimatedStart: start) == nil)
        #expect(tracker.evidence(trackID: "third", estimatedStart: Self.t("20:44:01.950")) == nil)
    }

    @Test func theItemMusicPreparesNextCameTwentySecondsIntoATrackShownThirteenSecondsIn() throws {
        // As logged from 20:47 to 20:54. Music showed a track at 20:54:38.54 that was already 13.03
        // seconds in by its own position, with the one before 4.51 seconds from its end: its start is
        // 20:54:25.51. The item prepared next reported 20.38 seconds after that start. Both that item
        // and the one playing were of a lossy stream by then: Music had changed the stream of the item
        // playing a few seconds before.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.queued("<0x7c3bb92a00|I/GAE.01>", "20:47:42.813", 44_100, 16),
            Self.reported("<0x7c3bb92a00|I/GAE.01>", "20:47:44.002", 44_100, 16, on: "P/DN.2"),
            Self.queued("<0x7c3b540000|I/CFD.01>", "20:51:15.354", 48_000, 24),
            Self.reported("<0x7c3b540000|I/CFD.01>", "20:51:19.287", 48_000, 24, on: "P/DN")
        ])
        let start = Self.t("20:54:25.510")
        func evidence(_ tracker: DecoderLifecycleTracker) -> DecoderLifecycleTracker.Evidence? {
            tracker.evidence(trackID: "now", estimatedStart: start, prepared: Self.context(nil))
        }
        #expect(evidence(tracker) == nil)
        tracker.ingest([
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x7c3b540000|I/CFD.01>", at: Self.t("20:54:35.845")),
            MusicDecoderEvent(
                kind: .prebufferedLossy, lifecycle: "<0x7c3b540000|I/CFD.01>", at: Self.t("20:54:37.582"), player: "P/DN"
            ),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x7c3bb92a00|I/FHV.01>", at: Self.t("20:54:43.861")),
            Self.reported("<0x7c3b540000|I/CFD.01>", "20:54:44.597", 48_000, nil, on: "P/DN")
        ])
        // The item playing has reported again, by itself, and nothing has been prepared yet.
        #expect(evidence(tracker) == nil)
        tracker.ingest(Self.reported("<0x7c3bb92a00|I/FHV.01>", "20:54:45.889", 44_100, nil, on: "P/DN.2"))
        let found = try #require(evidence(tracker))
        #expect(found.lifecycle == "<0x7c3b540000|I/CFD.01>")
        #expect(found.report.rate == 48_000)
        #expect(found.report.depth == nil)
        #expect(found.corroborated)
    }

    @Test func theItemPlayingMayReportAgainAfterMusicPreparedTheNextOne() throws {
        // As logged from 20:51 to 21:04. Music showed a track at 20:59:05.64 that was 5.19 seconds in:
        // its start is 20:59:00.45. Music had prepared it as a lossy stream, and reported the item it
        // prepared next 13.3 seconds in. Nearly five minutes later it changed the stream of the item
        // playing to lossless, and that item reported again. RateCue started after that has the
        // records below and no track for any item.
        let before = "<0x7c3b540000|I/CFD.01>", playing = "<0x7c3bb92a00|I/FHV.01>", next = "<0x7c3b540000|I/QPJ.01>"
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.queued(before, "20:51:15.354", 48_000, 24),
            Self.reported(before, "20:51:19.287", 48_000, 24, on: "P/DN"),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: before, at: Self.t("20:54:35.845")),
            MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: before, at: Self.t("20:54:37.582"), player: "P/DN"),
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: playing, at: Self.t("20:54:43.861")),
            Self.reported(before, "20:54:44.597", 48_000, nil, on: "P/DN"),
            Self.reported(playing, "20:54:45.889", 44_100, nil, on: "P/DN.2"),
            Self.queued(next, "20:59:10.823", 44_100, 16),
            Self.reported(next, "20:59:13.772", 44_100, 16, on: "P/DN")
        ])
        let start = Self.t("20:59:00.450")
        func evidence(_ tracker: DecoderLifecycleTracker) -> DecoderLifecycleTracker.Evidence? {
            tracker.evidence(trackID: "now", estimatedStart: start, prepared: Self.context(nil))
        }
        // Started before the stream changed: the item playing, as the lossy stream Music prepared.
        let lossy = try #require(evidence(tracker))
        #expect(lossy.lifecycle == playing)
        #expect(lossy.report.depth == nil)
        #expect(lossy.preparedAhead)

        tracker.ingest([
            Self.queued(playing, "21:03:50.407", 44_100, 24),
            MusicDecoderEvent(
                kind: .prebuffered, lifecycle: playing, at: Self.t("21:03:53.563"), rate: 44_100, depth: 24, player: "P/DN.2"
            ),
            Self.reported(playing, "21:04:00.567", 44_100, 24, on: "P/DN.2")
        ])
        // Started after it: the same item, with the report of the stream it plays now.
        let lossless = try #require(evidence(tracker))
        #expect(lossless.lifecycle == playing)
        #expect(lossless.report.rate == 44_100)
        #expect(lossless.report.depth == 24)
        #expect(lossless.report.at == Self.t("21:04:00.567"))
        #expect(lossless.corroborated)
        #expect(!lossless.preparedAhead)

        // The same when the track was paused and resumed: both items report again, the one playing
        // first and the one prepared a moment later.
        var resumed = tracker
        resumed.ingest([
            Self.reported(playing, "21:05:10.000", 44_100, 24, on: "P/DN.2"),
            Self.reported(next, "21:05:10.040", 44_100, 16, on: "P/DN")
        ])
        #expect(evidence(resumed)?.lifecycle == playing)
        #expect(evidence(resumed)?.report.at == Self.t("21:05:10.000"))
    }

    @Test func anItemAnsweredWithinSecondsIsNotTheItemMusicPreparedNext() throws {
        // One item began to report into the track, on the player of the item that had been playing,
        // and the other player's item reported 40 ms after it: the two reports of a track started by
        // hand. It shows nothing about a track that changed without a command.
        func tracker(answerAfter seconds: TimeInterval?) -> DecoderLifecycleTracker {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest([
                Self.reported("<0x1|I/JBF.01>", "18:37:15.305", 48_000, 24, on: "P/DN.2"),
                Self.reported("<0x2|I/MVV.01>", "18:40:48.063", 44_100, 16, on: "P/DN"),
                Self.reported("<0x3|I/HIA.01>", "18:45:02.207", 44_100, 16, on: "P/DN.2")
            ])
            if let seconds {
                tracker.ingest(MusicDecoderEvent(
                    kind: .reported, lifecycle: "<0x2|I/MVV.01>", at: Self.t("18:45:02.207").addingTimeInterval(seconds),
                    rate: 44_100, depth: 16, player: "P/DN"
                ))
            }
            return tracker
        }
        func item(_ tracker: DecoderLifecycleTracker) -> String? {
            tracker.evidence(
                trackID: "third", estimatedStart: Self.t("18:44:55.300"), prepared: Self.context(nil)
            )?.lifecycle
        }
        #expect(item(tracker(answerAfter: nil)) == "<0x2|I/MVV.01>")
        #expect(item(tracker(answerAfter: 0.04)) == nil)
        #expect(item(tracker(answerAfter: DecoderLifecycleTracker.preparedFollowTime)) == nil)
        // A report that comes later than an answer does is the item playing reporting again.
        #expect(item(tracker(answerAfter: DecoderLifecycleTracker.preparedFollowTime + 1)) == "<0x2|I/MVV.01>")
        #expect(item(tracker(answerAfter: 290)) == "<0x2|I/MVV.01>")
    }

    // As logged from 21:47 to 21:56 on the same day, with RateCue 0.8.1 running. A Dolby Atmos track
    // played to its end with nothing mixed into it. Music showed the next track at 21:56:25.47, with
    // the one before 0.15 seconds past its end, and for that one look gave the old track's position
    // for it: 198.61 seconds. It selected the item it prepares next 0.48 seconds later and reported
    // it 5.5 seconds after that: the stream was slow to arrive, and a second later Music changed the
    // item playing to a lossy stream. RateCue 0.8.1 showed an amber estimate for 6.2 seconds.
    private static let endedAtmos = "<0x7c3b949c00|I/CIT.01>"
    private static let followedItem = "<0x7c3b541c00|I/RTB.01>"
    private static let preparedLate = "<0x7c3b94aa00|I/VBO.01>"
    /// The last moment the track before was seen playing: the look before the one that showed the next.
    private static let followedShownSince = t("21:56:25.135")

    /// The two items that held Music's players when the Dolby Atmos track ended, as RateCue held them.
    private static func trackerAtTheEndOfATrack() -> DecoderLifecycleTracker {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            MusicDecoderEvent(kind: .queuedLossy, lifecycle: endedAtmos, at: t("21:47:27.255"), atmos: true),
            reported(endedAtmos, "21:47:28.352", 48_000, nil, on: "P/DN", atmos: true),
            queued(followedItem, "21:53:13.650", 44_100, 16),
            reported(followedItem, "21:53:14.716", 44_100, 16, on: "P/DN.2")
        ])
        tracker.attribute(endedAtmos, to: "atmos", heardSince: t("21:53:06.879"))
        return tracker
    }

    private static func followed(
        _ tracker: DecoderLifecycleTracker, start: Date = followedShownSince, followedEnd: Bool
    ) -> DecoderLifecycleTracker.Evidence? {
        tracker.evidence(
            trackID: "next", estimatedStart: start,
            prepared: .init(previousStart: t("21:53:09.940"), followedEnd: followedEnd)
        )
    }

    @Test func aTrackThatFollowsTheEndOfTheOneBeforeIsGivenItsItemWithoutWaiting() throws {
        var tracker = Self.trackerAtTheEndOfATrack()
        // The first look. The old track's position, taken as this track's, puts its start 198.61
        // seconds back, at the start of the track before: nothing had been prepared for that.
        #expect(Self.followed(tracker, start: Self.t("21:56:25.465").addingTimeInterval(-198.61), followedEnd: true) == nil)
        // By the last moment the track before was seen playing, the item Music had prepared is the track's.
        let found = try #require(Self.followed(tracker, followedEnd: true))
        #expect(found.lifecycle == Self.followedItem)
        #expect(found.report.rate == 44_100)
        #expect(found.report.depth == 16)
        #expect(found.attributable)
        #expect(found.corroborated)
        #expect(found.preparedAhead)
        #expect(found.since == Self.followedShownSince)

        // Music then makes the item it prepares next. A track that may have been started by hand waits
        // for it: it may be the track's own. This one was not, and the item was made after it began.
        let unedited = tracker
        tracker.ingest(Self.queued(Self.preparedLate, "21:56:25.945", 44_100, 16))
        let byPosition = Self.t("21:56:24.800")
        #expect(Self.followed(tracker, start: byPosition, followedEnd: false) == nil)
        #expect(Self.followed(tracker, start: byPosition, followedEnd: true)?.lifecycle == Self.followedItem)
        #expect(Self.followed(tracker, followedEnd: true)?.lifecycle == Self.followedItem)

        // An item made before the track began is waited for all the same: the queue was changed, or
        // a track started, in the moments before the end.
        var edited = unedited
        edited.ingest(Self.queued("<0x7c3b94aa00|I/NEW.01>", "21:56:24.900", 44_100, 24))
        #expect(Self.followed(edited, followedEnd: true) == nil)
        // And a track a command led to has its own item, whatever was seen of the one before.
        var skipped = unedited
        skipped.ingest(MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("21:56:25.200")))
        #expect(Self.followed(skipped, followedEnd: true) == nil)

        // The item Music prepared next reported 5.5 seconds on, on the player of the item that had
        // played. From then the rule for any track gives the same item: 0.8.1 showed it at this point.
        tracker.ingest(Self.reported(Self.preparedLate, "21:56:31.463", 44_100, 16, on: "P/DN"))
        #expect(Self.followed(tracker, start: byPosition, followedEnd: false)?.lifecycle == Self.followedItem)
        // The item prepared next is not taken for the track, before the track's item is recorded or after.
        #expect(tracker.evidence(trackID: "next", estimatedStart: byPosition) == nil)
        tracker.attribute(Self.followedItem, to: "next", heardSince: Self.followedShownSince)
        #expect(tracker.evidence(trackID: "next", estimatedStart: byPosition)?.lifecycle == Self.followedItem)
    }

    @Test func aTrackStartedByHandAsTheOneBeforeEndedGetsItsOwnItemOnceThatReports() throws {
        // What the rule above risks. A track started by hand in the last moments of the one before
        // looks, for one look, like a track that followed its end, and is given the item Music had
        // prepared for another track. Music's track rate must agree for that to be shown. The track's
        // own item then reports as its audio starts, and replaces it: at once on the prepared item's
        // player, and on the other player once the item prepared behind it has reported too.
        let own = "<0x7c3b94aa00|I/OWN.01>", behind = "<0x7c3b541c00|I/BHD.01>"
        let start = Self.t("21:56:25.300")
        func shown(_ tracker: DecoderLifecycleTracker) -> String? {
            tracker.evidence(trackID: "next", estimatedStart: start)?.lifecycle
        }
        var taken = Self.trackerAtTheEndOfATrack()
        taken.attribute(Self.followedItem, to: "next", heardSince: Self.followedShownSince)
        #expect(shown(taken) == Self.followedItem)

        var onItsPlayer = taken
        onItsPlayer.ingest([
            Self.queued(own, "21:56:25.400", 44_100, 24),
            Self.reported(own, "21:56:25.900", 44_100, 24, on: "P/DN.2")
        ])
        #expect(shown(onItsPlayer) == own)

        var onTheOther = taken
        onTheOther.ingest([
            Self.queued(own, "21:56:25.400", 44_100, 24),
            Self.reported(own, "21:56:25.900", 44_100, 24, on: "P/DN")
        ])
        // The prepared item still holds its player, and is taken for the one playing until Music
        // replaces it there.
        #expect(shown(onTheOther) == Self.followedItem)
        onTheOther.ingest([
            Self.queued(behind, "21:56:26.400", 44_100, 16),
            Self.reported(behind, "21:56:27.900", 44_100, 16, on: "P/DN.2")
        ])
        #expect(shown(onTheOther) == own)
    }

    @Test func howATrackCameToBeShowingSaysWhenItsPreparedItemIsTaken() {
        // As logged at 21:56:25: the track before 0.15 seconds past its end, and Music still giving
        // its position with the new track.
        let logged = TrackChangeTiming(
            remainingBefore: -0.15, positionNow: 198.61, sinceLastSample: 0.43, positionBefore: 198.61
        )
        #expect(logged.followedTheEnd)
        #expect(logged.positionIsOfTrackBefore)
        // A track mixed into the one before is shown seconds in, with that one still short of its end.
        let mixed = TrackChangeTiming(
            remainingBefore: 4.90, positionNow: 5.08, sinceLastSample: 0.42, positionBefore: 251.3
        )
        #expect(!mixed.followedTheEnd)
        #expect(!mixed.positionIsOfTrackBefore)
        // The nearest to its end that the track before a mixed one came that evening.
        #expect(!TrackChangeTiming(remainingBefore: 0.56, positionNow: 1.39, sinceLastSample: 0.42).followedTheEnd)
        #expect(TrackChangeTiming.endTolerance == 0.25)
        #expect(TrackChangeTiming(remainingBefore: 0.25, positionNow: 0.1, sinceLastSample: 0.42).followedTheEnd)
        #expect(!TrackChangeTiming(remainingBefore: 0.26, positionNow: 0.1, sinceLastSample: 0.42).followedTheEnd)
        // A track cut short by one started by hand had time left.
        #expect(!TrackChangeTiming(remainingBefore: 93.2, positionNow: 0.2, sinceLastSample: 0.42).followedTheEnd)
        // Music gave no position or no end for the track before: nothing is known of how it ended.
        #expect(!TrackChangeTiming(remainingBefore: nil, positionNow: 0.2, sinceLastSample: 0.42).followedTheEnd)
        // Nor is it when RateCue had not looked for a while. One look Music refused is allowed for.
        #expect(!TrackChangeTiming(remainingBefore: -7, positionNow: 0.2, sinceLastSample: 10).followedTheEnd)
        #expect(TrackChangeTiming(remainingBefore: -0.6, positionNow: 0.2, sinceLastSample: 0.83).followedTheEnd)

        // A position of the track's own, in the same place.
        #expect(!TrackChangeTiming(
            remainingBefore: -0.15, positionNow: 0.12, sinceLastSample: 0.43, positionBefore: 198.61
        ).positionIsOfTrackBefore)
        // Two tracks started one after the other stand at about the same place. The second position
        // is the new track's: less time has gone by on it than since the last look.
        #expect(!TrackChangeTiming(
            remainingBefore: 200, positionNow: 0.3, sinceLastSample: 0.42, positionBefore: 0.6
        ).positionIsOfTrackBefore)
        #expect(!TrackChangeTiming(remainingBefore: nil, positionNow: 198.61, sinceLastSample: 0.43).positionIsOfTrackBefore)
        #expect(TrackChangeTiming.carried(position: 198.25, sampleAge: 0.5) == 198.75)
        #expect(TrackChangeTiming.carried(position: 10, sampleAge: -1) == 10)
        #expect(TrackChangeTiming.carried(position: nil, sampleAge: 0.5) == nil)

        // Where the look for the prepared item starts from, and when it may be made.
        let seen = Self.t("21:56:25.465")
        func start(_ position: Double?, followedEnd: Bool) -> Date? {
            DecoderLifecycleTracker.preparedItemStart(
                position: position, observedAt: seen, shownSince: Self.followedShownSince, followedEnd: followedEnd
            )
        }
        // A track that may have been started by hand is waited for, until its own position says it
        // is under way.
        #expect(start(0.5, followedEnd: false) == nil)
        #expect(start(nil, followedEnd: false) == nil)
        #expect(start(0.75, followedEnd: false) == seen.addingTimeInterval(-0.75))
        #expect(start(5.08, followedEnd: false) == seen.addingTimeInterval(-5.08))
        // One that followed the end of the track before is not.
        #expect(start(0, followedEnd: true) == seen)
        #expect(start(0.5, followedEnd: true) == seen.addingTimeInterval(-0.5))
        #expect(start(6.2, followedEnd: true) == seen.addingTimeInterval(-6.2))
        // With no position of its own, it began when the track before was last seen playing.
        #expect(start(nil, followedEnd: true) == Self.followedShownSince)
        #expect(start(.nan, followedEnd: true) == Self.followedShownSince)
        #expect(start(-1, followedEnd: false) == nil)
    }

    @Test func theItemPreparedBehindATrackIsNotAStartToLookFor() throws {
        var tracker = try Self.loggedTracker()
        // Before a track has the item playing, either of the two may be a start.
        #expect(tracker.hasUnclaimedStart(since: Self.t("17:18:53.000")))
        tracker.attribute(Self.started, to: "first")
        // The other is the item prepared behind it: it reported, and nothing began to play.
        #expect(!tracker.hasUnclaimedStart(since: Self.t("17:18:59.000")))
        // An item on the player of the one playing is a start: a track chosen by hand.
        tracker.ingest(Self.reported("<0x9|I/NEW.01>", "17:20:00.000", 96_000, 24, on: "P/DN"))
        #expect(tracker.hasUnclaimedStart(since: Self.t("17:19:59.000")))
    }

    @Test func theTrackerCountsItsChangesAndNotWhatChangesNothing() throws {
        var tracker = try Self.loggedTracker()
        let ingested = tracker.revision
        #expect(ingested > 0)
        tracker.attribute(Self.started, to: "first")
        let attributed = tracker.revision
        #expect(attributed == ingested + 1)
        // Asked again on every pass: the same item for the same track changes nothing.
        tracker.attribute(Self.started, to: "first")
        tracker.noteRateAgreement(Self.started, trackID: "other", trackRate: 48_000)
        tracker.noteRateAgreement(Self.started, trackID: "first", trackRate: 44_100)
        #expect(tracker.revision == attributed)
        tracker.noteRateAgreement(Self.started, trackID: "first", trackRate: 48_000)
        tracker.noteRateAgreement(Self.started, trackID: "first", trackRate: 48_000)
        #expect(tracker.revision == attributed + 1)
        // A prepared item recorded with the start of its track, then asked again with the same.
        tracker.attribute(Self.prepared, to: "second", heardSince: Self.t("17:23:05.000"))
        tracker.attribute(Self.prepared, to: "second", heardSince: Self.t("17:23:05.000"))
        tracker.attribute(Self.prepared, to: "second")
        #expect(tracker.revision == attributed + 2)
        // A command is a change: it ends what was playing.
        tracker.ingest(MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("17:24:00.000")))
        #expect(tracker.revision == attributed + 3)
    }

    @Test func aChangeOfTrackIsTimedForTheSessionLog() {
        // What is left of a track by Music's position, when the next look comes.
        #expect(TrackChangeTiming.remaining(position: 238.5, finish: 240, sampleAge: 0.5) == 1)
        #expect(TrackChangeTiming.remaining(position: 240, finish: 240, sampleAge: 0.5) == -0.5)
        #expect(TrackChangeTiming.remaining(position: nil, finish: 240, sampleAge: 0) == nil)
        #expect(TrackChangeTiming.remaining(position: 239.9, finish: nil, sampleAge: 0) == nil)
        #expect(TrackChangeTiming.remaining(position: 239.9, finish: 0, sampleAge: 0) == nil)
        #expect(TrackChangeTiming.remaining(position: .nan, finish: 240, sampleAge: 0) == nil)

        #expect(TrackChangeTiming(remainingBefore: 0.31, positionNow: 1.04, sinceLastSample: 0.045).logLine
            == "Track change seen: the track before had 0.31 s left; this one was 1.04 s in; 0.04 s since the last look.")
        #expect(TrackChangeTiming(remainingBefore: -0.5, positionNow: nil, sinceLastSample: 0.3).logLine
            == "Track change seen: the track before was 0.50 s past its end; this one gave no position; 0.30 s since the last look.")
        #expect(TrackChangeTiming(remainingBefore: nil, positionNow: 0, sinceLastSample: 0.3).logLine
            == "Track change seen: the track before gave no position; this one was 0.00 s in; 0.30 s since the last look.")
    }

    // As logged at 09:55:10 on Dec 11, 2026: the buffering start of the item Music played after a run
    // of seven skips, and at 09:54:43 that of an item it prepared behind the one playing.
    private static let playedStart = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical]"
        + "[0x7c44444000|P/DN.2]: <0x7c3bc4aa00|I/VHC.01>: (1794): playback switches; startTime nan desiredRate is "
        + "1.000000 rate 0.000000 at currentTime 0.000000 track 1 first image 0 Variant [<FigAlternate( 1):"
        + "[0x7c4526d180] [Peak/Avg 1075018/981470] [AudioOnly] [AudioGroup audio-alac-stereo-44100-16] [alac] "
        + "[StableID 7fd369aab...d6846cf]>]"
    private static let preparedStart = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical]"
        + "[0x7c4308f800|P/DN]: <0x7c3b542a00|I/BEI.01>: (1771): playback switches; startTime nan desiredRate is "
        + "0.000000 rate 0.000000 at currentTime 0.000000 track 1 first image 0 Variant [<FigAlternate( 1):"
        + "[0x7c428b8c80] [Peak/Avg 1768576/1656778] [AudioOnly] [AudioGroup audio-alac-stereo-44100-24] [alac] "
        + "[StableID 7hmxxnevh]>]"

    @Test func aBufferingStartSaysWhetherMusicMeansTheItemToPlay() throws {
        #expect(try Self.parsed(Self.playedStart, "09:55:10.261") == MusicDecoderEvent(
            kind: .prebuffered, lifecycle: "<0x7c3bc4aa00|I/VHC.01>", at: Self.t("09:55:10.261"), rate: 44_100,
            depth: 16, player: "P/DN.2", plays: true
        ))
        #expect(try Self.parsed(Self.preparedStart, "09:54:43.869") == MusicDecoderEvent(
            kind: .prebuffered, lifecycle: "<0x7c3b542a00|I/BEI.01>", at: Self.t("09:54:43.869"), rate: 44_100,
            depth: 24, player: "P/DN", plays: false
        ))
        // A record that does not give the rate says nothing either way, and neither does any other record.
        let silent = Self.playedStart.replacingOccurrences(of: "desiredRate is 1.000000 ", with: "")
        #expect(try Self.parsed(silent, "09:55:10.261").plays == nil)
        #expect(try Self.parsed(Self.startedReport, "17:18:53.841").plays == nil)
    }

    /// Music's records from 09:55:09.344 to 09:55:10.289 on Dec 11, 2026: the last four of seven
    /// skips made in 1.8 seconds, and the item Music then played. `plays` is what the buffering
    /// start of that item says of it.
    private static func trackerAfterSkipsMusicDidNotActOn(plays: Bool?) -> DecoderLifecycleTracker {
        func skip(_ clock: String) -> [MusicDecoderEvent] {
            [MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: t(clock)),
             MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: t(clock), fromPlayer: true)]
        }
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(skip("09:55:09.188"))
        tracker.ingest(queued(skippedPast, "09:55:09.344", 44_100, 16))
        tracker.ingest(skip("09:55:09.567"))
        tracker.ingest(queued(played, "09:55:09.912", 44_100, 16))
        // Music logged these two and acted on neither.
        tracker.ingest(skip("09:55:09.921"))
        tracker.ingest(skip("09:55:10.188"))
        tracker.ingest(MusicDecoderEvent(
            kind: .prebuffered, lifecycle: played, at: t("09:55:10.261"), rate: 44_100, depth: 16, player: "P/DN.2",
            plays: plays
        ))
        tracker.ingest(reported(played, "09:55:10.289", 44_100, 16, on: "P/DN.2"))
        return tracker
    }

    private static let skippedPast = "<0x7c3b541c00|I/FIP.01>"
    private static let played = "<0x7c3bc4aa00|I/VHC.01>"
    private static let preparedBehind = "<0x7c37464000|I/XEZ.01>"

    @Test func anItemMusicStartsToPlayAfterASkipItDidNotActOnIsTheTracks() throws {
        // RateCue showed 44.1 kHz / 24-bit as confirmed from 09:55:11 to 09:55:23, while Music played
        // the 16-bit item: the listener then stepped back, and Music started that item over. The
        // tracker had set the item aside as made before a command, and taken the first item made
        // after the command, which Music had prepared behind it, for the track's.
        let shownSince = Self.t("09:55:09.600")
        func given(_ tracker: DecoderLifecycleTracker, at clock: String) -> DecoderLifecycleTracker.Evidence? {
            tracker.evidence(trackID: "playing", estimatedStart: shownSince, now: Self.t(clock))
        }
        var tracker = Self.trackerAfterSkipsMusicDidNotActOn(plays: true)
        let own = try #require(given(tracker, at: "09:55:10.400"))
        #expect(own.lifecycle == Self.played)
        #expect(own.report.depth == 16)
        #expect(own.attributable)
        // The item Music prepares behind it is the first it makes after the last command. It is
        // not the one Music started to play, and is not taken for the track.
        tracker.ingest(Self.queued(Self.preparedBehind, "09:55:10.718", 44_100, 24))
        #expect(given(tracker, at: "09:55:10.800")?.lifecycle == Self.played)
        tracker.ingest(Self.reported(Self.preparedBehind, "09:55:11.345", 44_100, 24, on: "P/DN"))
        #expect(given(tracker, at: "09:55:11.460")?.lifecycle == Self.played)
        tracker.attribute(Self.played, to: "playing")
        #expect(given(tracker, at: "09:55:12.000")?.lifecycle == Self.played)

        // What 0.8.1 gave, and what is still given when the buffering start does not say whether
        // the item is to play: nothing at the item's own report, and then the item prepared behind.
        var silent = Self.trackerAfterSkipsMusicDidNotActOn(plays: nil)
        #expect(given(silent, at: "09:55:10.400") == nil)
        silent.ingest(Self.queued(Self.preparedBehind, "09:55:10.718", 44_100, 24))
        silent.ingest(Self.reported(Self.preparedBehind, "09:55:11.345", 44_100, 24, on: "P/DN"))
        #expect(given(silent, at: "09:55:11.460")?.lifecycle == Self.preparedBehind)
    }

    @Test func anItemMusicStartedBeforeASkipIsStillSetAsideByIt() throws {
        // The rule the change leaves alone. An item Music had started to play before a command can
        // report a moment after it, as Music lets go of it, and is not what plays after the command.
        let letGo = "<0x7c3b541c00|I/QYW.02>", goneTo = "<0x7c3bc4aa00|I/FIP.01>"
        func skip(_ clock: String) -> [MusicDecoderEvent] {
            [MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t(clock)),
             MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t(clock), fromPlayer: true)]
        }
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(skip("09:55:08.388"))
        tracker.ingest(Self.queued(letGo, "09:55:08.537", 44_100, 16))
        tracker.ingest(MusicDecoderEvent(
            kind: .prebuffered, lifecycle: letGo, at: Self.t("09:55:08.825"), rate: 44_100, depth: 16,
            player: "P/DN.2", plays: true
        ))
        tracker.ingest(skip("09:55:08.840"))
        tracker.ingest(Self.reported(letGo, "09:55:08.860", 44_100, 16, on: "P/DN.2"))
        let start = Self.t("09:55:08.900")
        #expect(tracker.evidence(trackID: "next", estimatedStart: start, now: Self.t("09:55:09.000")) == nil)
        // Music then starts the item the command led to, on its other player. That one is the
        // track's, though the item let go reported first and still holds its player.
        tracker.ingest(Self.queued(goneTo, "09:55:09.050", 44_100, 24))
        tracker.ingest(MusicDecoderEvent(
            kind: .prebuffered, lifecycle: goneTo, at: Self.t("09:55:09.300"), rate: 44_100, depth: 24,
            player: "P/DN", plays: true
        ))
        tracker.ingest(Self.reported(goneTo, "09:55:09.330", 44_100, 24, on: "P/DN"))
        #expect(tracker.evidence(trackID: "next", estimatedStart: start, now: Self.t("09:55:09.450"))?.lifecycle == goneTo)
    }

    @Test func anItemIsRecordedOnlyByALookThatBeganAfterMusicLoggedItStarting() throws {
        // As logged and traced at 09:35:41 on Dec 11, 2026, at the end of 22 skips made in four
        // seconds. Music started the item for one track, was skipped on, and started the item for the
        // next 0.8 seconds later. Its scripting interface went on showing the first track until about
        // then. A look begun at 42.154 came back with nothing at 42.427, while Music changed the
        // track it showed, and the look begun at 42.436 came back with the track then playing.
        let earlier = "<0x7c3b541c00|I/UHQ.01>", last = "<0x7c3b949c00|I/TMP.01>"
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.queued(earlier, "09:35:41.280", 44_100, 16),
            Self.reported(earlier, "09:35:41.571", 44_100, 16, on: "P/DN.2"),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("09:35:41.855")),
            MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.t("09:35:41.855"), fromPlayer: true),
            Self.queued(last, "09:35:41.945", 44_100, 16),
            Self.reported(last, "09:35:42.392", 44_100, 16, on: "P/DN.2")
        ])
        var watch = ItemStartWatch()
        let startIsFirst = watch.isFirstRecord(of: last, at: Self.t("09:35:42.362"))
        let reportIsFirst = watch.isFirstRecord(of: last, at: Self.t("09:35:42.392"))
        #expect(startIsFirst)
        #expect(!reportIsFirst)
        #expect(watch.startLogged(of: last) == Self.t("09:35:42.362"))
        #expect(watch.startLogged(of: earlier) == nil)

        // Music's records cannot say which of the two tracks the last item is: the track still
        // showing was reached by a skip a moment before, as the track playing was.
        let shown = try #require(tracker.evidence(trackID: "shown", estimatedStart: Self.t("09:35:41.693")))
        #expect(shown.lifecycle == last)
        #expect(shown.attributable)
        // The look that was under way when the item started may show its report and not record it.
        #expect(!shown.mayBeRecorded(byLookBegunAt: Self.t("09:35:42.154"), startLogged: watch.startLogged(of: last)))
        // The next look began after the start, and has the track that is playing.
        let playing = try #require(tracker.evidence(trackID: "playing", estimatedStart: Self.t("09:35:42.470")))
        #expect(playing.lifecycle == last)
        #expect(playing.attributable)
        #expect(playing.mayBeRecorded(byLookBegunAt: Self.t("09:35:42.436"), startLogged: watch.startLogged(of: last)))

        // What was seen with the item recorded by the first of those looks: nothing was left for the
        // track playing, which stayed an estimate until the listener moved on.
        var mistaken = tracker
        mistaken.attribute(last, to: "shown")
        #expect(mistaken.evidence(trackID: "playing", estimatedStart: Self.t("09:35:42.470")) == nil)
        tracker.attribute(last, to: "playing")
        #expect(tracker.evidence(trackID: "playing", estimatedStart: Self.t("09:35:42.470"))?.lifecycle == last)

        // A start RateCue did not see arrive, as when the records came from a read of the log: the
        // report stands in for it.
        #expect(!playing.mayBeRecorded(byLookBegunAt: Self.t("09:35:42.380")))
        #expect(playing.mayBeRecorded(byLookBegunAt: Self.t("09:35:42.392")))
        // A look that began between the first record of the start and the report is good: it began
        // after Music had started the item.
        #expect(playing.mayBeRecorded(byLookBegunAt: Self.t("09:35:42.370"), startLogged: Self.t("09:35:42.362")))
        // An item Music prepared minutes before is recorded by the look that first shows its track.
        #expect(playing.mayBeRecorded(byLookBegunAt: Self.t("09:40:00.000"), startLogged: nil))
    }

    @Test func onlyTheFirstRecordOfAnItemStartingCallsForANewLook() throws {
        // A skip at 18:49:09, as logged: the item started, was ordered to render and reported within
        // 26 ms, and the item prepared behind it was ordered and reported half a second on.
        var watch = ItemStartWatch()
        func first(_ lifecycle: String, _ clock: String) -> Bool {
            watch.isFirstRecord(of: lifecycle, at: Self.t(clock))
        }
        #expect(first("<0x1|I/DPT.02>", "18:49:09.615"))
        #expect(!first("<0x1|I/DPT.02>", "18:49:09.615"))
        #expect(!first("<0x1|I/DPT.02>", "18:49:09.641"))
        // Another item is a start of its own, and so is the first after it.
        #expect(first("<0x2|I/XQE.01>", "18:49:10.400"))
        #expect(!first("<0x2|I/XQE.01>", "18:49:10.450"))
        #expect(first("<0x1|I/DPT.02>", "18:49:10.500"))
        // The same item more than a second later is starting again: started over, or resumed.
        #expect(first("<0x1|I/DPT.02>", "18:49:12.000"))

        // The item Music holds ready behind the one playing is known as such once a track has the other.
        var tracker = try Self.loggedTracker()
        #expect(!tracker.isPreparedItem(Self.prepared))
        tracker.attribute(Self.started, to: "first")
        #expect(tracker.isPreparedItem(Self.prepared))
        #expect(!tracker.isPreparedItem(Self.started))
        #expect(!tracker.isPreparedItem("<0x9|I/NONE.01>"))
    }

    @Test func theStartOfTheTrackBeforeIsKeptThroughARestartOfTheCurrentOne() {
        var history = TrackStartHistory()
        #expect(history.previousStart == nil)
        history.note(trackID: "a", startedAt: Self.t("17:00:00.000"))
        #expect(history.previousStart == nil)
        history.note(trackID: "b", startedAt: Self.t("17:04:00.000"))
        #expect(history.previousStart == Self.t("17:00:00.000"))
        // The same track seen again, or started over: the track before is the same one.
        history.note(trackID: "b", startedAt: Self.t("17:04:00.200"))
        history.note(trackID: "b", startedAt: Self.t("17:06:00.000"))
        #expect(history.previousStart == Self.t("17:00:00.000"))
        // The next track: the one before it began when it first began, not when it was started over.
        history.note(trackID: "c", startedAt: Self.t("17:08:00.000"))
        #expect(history.previousStart == Self.t("17:04:00.000"))
    }
}
