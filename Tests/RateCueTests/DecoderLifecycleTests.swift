// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import Testing

struct DecoderLifecycleTests {
    private static let base = Date(timeIntervalSince1970: 1_795_985_000)

    private static func at(_ offset: TimeInterval) -> Date { base.addingTimeInterval(offset) }

    private static func queued(_ tag: String, _ offset: TimeInterval, _ rate: Int, _ depth: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .queued, lifecycle: tag, at: at(offset), rate: rate, depth: depth)
    }

    private static func prebuffered(_ tag: String, _ offset: TimeInterval, _ rate: Int, _ depth: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .prebuffered, lifecycle: tag, at: at(offset), rate: rate, depth: depth)
    }

    private static func reported(_ tag: String, _ offset: TimeInterval, _ rate: Int, _ depth: Int?) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .reported, lifecycle: tag, at: at(offset), rate: rate, depth: depth)
    }

    private static func ordered(_ tag: String, _ offset: TimeInterval) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .orderedRendering, lifecycle: tag, at: at(offset))
    }

    // Verbatim records from Music on macOS 27.2, captured 2026-11-29. They carry no track metadata.
    private static let startRecord = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical][0x7ba4dfe400|P/ZA]: "
        + "<0x7bb728aa00|I/BPP.01>: (2171): playback switches; startTime nan desiredRate is 1.000000 rate 0.000000 "
        + "at currentTime 0.000000 track 1 first image 0 Variant [<FigAlternate( 1):[0x7bb649d680] "
        + "[Peak/Avg 1140470/1001241] [AudioOnly] [AudioGroup audio-alac-stereo-44100-16] [alac] [StableID n01zzn8g8]>]"
    private static let reportRecord = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7ba4dfe400|P/ZA]: <0x7bb728aa00|I/BPP.01>: [AudioFormat qlac is  decodable] [AudioChannels 2] "
        + "[Spatialization Eligible yes] [Client permits multi: no, stereo: no] [Spatialization no] "
        + "[StereoSpatialization no] [Rendition Lossless] [SampleRate 44100] [BitDepth 16] [Immersive rendering no]"
    private static let queuedRecord = "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
        + "fpfs_ReportVariantSwitchStart: [0x7ba4dfe400]: <0x7bb5e55c00> I/DSN.01: (2172): starting switch up from "
        + "[<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 1):[0x7bb66e2f80] "
        + "[Peak/Avg 1014500/915939] [AudioOnly] [AudioGroup audio-alac-stereo-96000-24] [alac] [StableID 1qog90n7l]>]"
    // The neighbouring record. Music logs its variant as a private field, shown here as a Mac without a
    // log-privacy profile writes it.
    private static let highestRecord = "<<<< FigStreamPlayer >>>> fpfsi_logHighestEligibleAlternate: [QE Critical]"
        + "[0x7ba4dfe400|P/ZA]: <0x7bb5e55c00|I/DSN.01>: Highest peak bitrate Alternate\n<private> "

    @Test func parsesTheThreeRecognizedRecords() {
        let start = MusicDecoderEventParser.event(message: Self.startRecord, at: Self.base)
        #expect(start == MusicDecoderEvent(
            kind: .prebuffered, lifecycle: "<0x7bb728aa00|I/BPP.01>", at: Self.base, rate: 44_100, depth: 16,
            player: "P/ZA", plays: true
        ))
        let report = MusicDecoderEventParser.event(message: Self.reportRecord, at: Self.base)
        #expect(report == MusicDecoderEvent(
            kind: .reported, lifecycle: "<0x7bb728aa00|I/BPP.01>", at: Self.base, rate: 44_100, depth: 16,
            player: "P/ZA"
        ))
        let queued = MusicDecoderEventParser.event(message: Self.queuedRecord, at: Self.base)
        #expect(queued == MusicDecoderEvent(
            kind: .queued, lifecycle: "<0x7bb5e55c00|I/DSN.01>", at: Self.base, rate: 96_000, depth: 24
        ))
    }

    @Test func lossyAndUnrecognizedRecordsDegradeSafely() {
        // A lossy rendition reports a zero depth: the rate stands, the depth is unknown.
        let lossy = Self.reportRecord.replacingOccurrences(of: "[BitDepth 16]", with: "[BitDepth 0]")
        let report = MusicDecoderEventParser.event(message: lossy, at: Self.base)
        #expect(report?.kind == .reported)
        #expect(report?.rate == 44_100)
        #expect(report?.depth == nil)

        let aac = Self.startRecord.replacingOccurrences(
            of: "[AudioGroup audio-alac-stereo-44100-16] [alac]", with: "[AudioGroup audio-stereo-256] [mp4a.40.2]"
        )
        #expect(MusicDecoderEventParser.event(message: aac, at: Self.base)?.kind == .prebufferedLossy)
        #expect(MusicDecoderEventParser.event(message: aac, at: Self.base)?.rate == nil)

        let ignored = [
            // Video items such as animated artwork have no audio group.
            "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical][0x7ba4dfe400|P/ZA]: <0x7bb1|I/KPN.02>: "
                + "(2171): playback switches; startTime nan desiredRate is 1.000000 track 2 first image 1",
            // A start record that is neither of the two recognized ones.
            "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: <0x7bb728aa00|I/BPP.01> prerolling track 1",
            // The record that orders rendering names an item, or it is not read.
            Self.orderingRecord.replacingOccurrences(of: "<0x7b2aa0c000|I/ZFY.04> ", with: ""),
            Self.reportRecord.replacingOccurrences(of: "<0x7bb728aa00|I/BPP.01>: ", with: ""),
            Self.reportRecord.replacingOccurrences(of: "[SampleRate 44100]", with: "[SampleRate nope]"),
            Self.reportRecord.replacingOccurrences(of: "[SampleRate 44100]", with: "[SampleRate 999999]"),
            Self.queuedRecord.replacingOccurrences(of: "audio-alac-stereo-96000-24", with: "audio-alac-stereo-96000-12"),
            Self.startRecord.replacingOccurrences(of: "audio-alac-stereo-44100-16", with: "audio-alac-stereo-44100-12"),
            Self.queuedRecord.replacingOccurrences(of: "<0x7bb5e55c00> I/DSN.01: ", with: ""),
            Self.queuedRecord.replacingOccurrences(of: "] to [", with: "] and ["),
            // The private-field record is not read, with or without its variant.
            Self.highestRecord,
            Self.highestRecord.replacingOccurrences(
                of: "<private>", with: "<FigAlternate( 1):[0x7bb66e2f80] [AudioGroup audio-alac-stereo-96000-24] [alac]>"
            ),
            "AudioGroup audio-alac-stereo-96000-24]",
            Self.startRecord + String(repeating: "x", count: MusicDecoderEventParser.maximumMessageLength)
        ]
        for message in ignored {
            #expect(MusicDecoderEventParser.event(message: message, at: Self.base) == nil)
        }
    }

    @Test func skipCommandIsRecognizedWhollyAndNamesNoItem() throws {
        // Music's record of a skip to the next item, verbatim, macOS 27.2, 2026-12-04.
        let skip = MusicDecoderEventParser.event(message: "play> cmd> skipNext command", at: Self.base)
        #expect(skip == MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.base))
        #expect(MusicDecoderEventParser.skipCommand == "play> cmd> skipNext command")
        // Music's player logs the same command a moment later, and alone when the command came from
        // outside Music's window. Verbatim, macOS 27.2, 2026-12-05, from the iTunes Remote app on iOS.
        let player = MusicDecoderEventParser.event(message: "play> mpc> cmd> skipNext", at: Self.base)
        #expect(player == MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.base, fromPlayer: true))
        #expect(player != skip)
        #expect(MusicDecoderEventParser.playerSkipCommand == "play> mpc> cmd> skipNext")
        // Only the whole record counts: other commands and text that merely contains it do not.
        for message in [
            "play> mpc> cmd> skipNext command", "play> mpc> cmd> setPosition 0.00", "play> mpc> cmd> stop",
            "play> cmd> setPosition command", "play> cmd> pause command (ae_Pause)",
            "play> cmd> skipNext command for something", " play> cmd> skipNext command", "skipNext"
        ] {
            #expect(MusicDecoderEventParser.event(message: message, at: Self.base) == nil)
        }
        // The stream asks for exactly those records, and delivers them like any other.
        #expect(MusicDecoderEventParser.predicate.contains(#"eventMessage == "play> cmd> skipNext command""#))
        #expect(MusicDecoderEventParser.predicate.contains(#"eventMessage == "play> mpc> cmd> skipNext""#))
        let line = try JSONSerialization.data(withJSONObject: [
            "timestamp": "2026-12-04 10:46:20.367000-0700", "eventMessage": "play> cmd> skipNext command"
        ])
        #expect(MusicDecoderEventParser.LineParser().event(line: line)?.kind == .skipRequested)

        // It belongs to no item: the tracker keeps nothing for it, and what is queued next is unchanged.
        var tracker = DecoderLifecycleTracker()
        let next = "<0x2|I/BBB.01>"
        tracker.ingest([
            Self.prebuffered("<0x1|I/AAA.01>", 0, 44_100, 16), Self.reported("<0x1|I/AAA.01>", 0.1, 44_100, 16),
            Self.queued(next, 0.5, 44_100, 24)
        ])
        let before = tracker
        tracker.ingest(MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: Self.at(40)))
        #expect(tracker.lifecycles == before.lifecycles)
        // The format a skip is written from: what Music queued for the next item during this track.
        let upcoming = tracker.upcoming(now: Self.at(40))
        #expect(upcoming?.stage == .queued)
        #expect(upcoming?.lifecycle == next)
        #expect(upcoming?.rate == 44_100)
        #expect(upcoming?.depth == 24)
        #expect(upcoming?.changesCurrentItem == false)
        // Skipped again before Music has queued anything after the new item: there is nothing to write from.
        tracker.ingest([Self.prebuffered(next, 40.2, 44_100, 24), Self.reported(next, 40.25, 44_100, 24)])
        #expect(tracker.upcoming(now: Self.at(40.4)) == nil)
    }

    @Test func stepBackIsRecognizedAndTheItemQueuedAfterItIsNew() throws {
        // Music's record of a step back, verbatim, macOS 27.2, 2026-12-04.
        let back = MusicDecoderEventParser.event(message: "play> cmd> goBack command", at: Self.base)
        #expect(back == MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.base))
        #expect(MusicDecoderEventParser.predicate.contains(#"eventMessage == "play> cmd> goBack command""#))
        // The player's record of a step back that goes to the item before. Verbatim, 2026-12-05.
        let player = MusicDecoderEventParser.event(message: "play> mpc> cmd> skipPrevious", at: Self.base)
        #expect(player == MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.base, fromPlayer: true))
        #expect(MusicDecoderEventParser.predicate.contains(#"eventMessage == "play> mpc> cmd> skipPrevious""#))
        for message in [
            "play> cmd> goBack command ", "play> mpc> cmd> goBack", "play> mpc> cmd> skipPrevious ", "goBack"
        ] {
            #expect(MusicDecoderEventParser.event(message: message, at: Self.base) == nil)
        }

        // Recorded 2026-12-04 from 12:04:46: a 192 kHz track, a step back that restarted it, and a second
        // that went to the 44.1 kHz track before it.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.prebuffered("XEJ", 46.642, 192_000, 24), Self.reported("XEJ", 47.411, 192_000, 24),
            Self.queued("PAF", 47.907, 96_000, 24),
            // The first step back, at 54.670, starts the same item again.
            Self.prebuffered("XEJ", 54.902, 192_000, 24), Self.reported("XEJ", 54.948, 192_000, 24),
        ])
        let before = tracker
        tracker.ingest(MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: Self.at(56.004)))
        #expect(tracker.lifecycles == before.lifecycles)
        #expect(tracker.upcoming(now: Self.at(56.1))?.lifecycle == "PAF")
        // The second makes a new item for the track before, and logs its variant before starting it.
        tracker.ingest(Self.queued("SDE", 56.337, 44_100, 16))
        #expect(tracker.isNewlyQueued("SDE"))
        #expect(tracker.upcoming(now: Self.at(56.34)) == DecoderLifecycleTracker.Upcoming(
            stage: .queued, lifecycle: "SDE", rate: 44_100, depth: 16, since: Self.at(56.337),
            changesCurrentItem: false
        ))
        tracker.ingest([Self.prebuffered("SDE", 56.696, 44_100, 16), Self.reported("SDE", 56.732, 44_100, 16)])
        #expect(!tracker.isNewlyQueued("SDE"))
        // Then it queues the two items that follow. One of them it had queued before: that is no new item.
        tracker.ingest([Self.queued("PAF", 56.760, 96_000, 24), Self.queued("XEJ2", 56.768, 192_000, 24)])
        #expect(!tracker.isNewlyQueued("PAF"))
        #expect(tracker.isNewlyQueued("XEJ2"))
        #expect(!tracker.isNewlyQueued("nothing"))
        #expect(tracker.upcoming(now: Self.at(57))?.lifecycle == "XEJ2")
    }

    @Test func itemQueuedDuringTheTrackBeforeIsNextWhenNothingWasQueuedSince() {
        // Recorded 2026-12-04 from 12:01:50. After a step back Music queued the two items that follow.
        // When the nearer one began it queued nothing more, and the other was the next to play.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.queued("OLD", 40, 96_000, 24),
            Self.prebuffered("YKU", 50.685, 44_100, 16), Self.reported("YKU", 50.727, 44_100, 16),
            Self.queued("GCH", 50.752, 44_100, 16), Self.queued("AAE", 50.760, 48_000, 24),
        ])
        #expect(tracker.upcoming(now: Self.at(55))?.lifecycle == "AAE")
        tracker.ingest([Self.ordered("AAE", 57.122), Self.reported("AAE", 58.072, 48_000, 24)])
        // Music queues the item after a new one within a second. Until then nothing is assumed.
        #expect(tracker.upcoming(now: Self.at(59)) == nil)
        #expect(tracker.upcoming(now: Self.at(166)) == DecoderLifecycleTracker.Upcoming(
            stage: .queued, lifecycle: "GCH", rate: 44_100, depth: 16, since: Self.at(50.752),
            changesCurrentItem: false
        ))
        // An item queued after the current one began comes first, as before.
        var requeued = tracker
        requeued.ingest(Self.queued("NEW", 60, 88_200, 24))
        #expect(requeued.upcoming(now: Self.at(166))?.lifecycle == "NEW")
        // Once it plays, the item queued two tracks earlier is not taken for the next one.
        tracker.ingest([Self.ordered("GCH", 166.499), Self.reported("GCH", 166.541, 44_100, 16)])
        #expect(tracker.upcoming(now: Self.at(170)) == nil)
    }

    // Verbatim from Music on macOS 27.2, captured 2026-12-04: the only buffering record of an item Music
    // had queued again after going back a track.
    private static let orderingRecord = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: <0x7b2aa0c000|I/ZFY.04> "
        + "ordered rendering for track 3 from 1e-06 to 14.848; first to display is 1e-06 should preroll 0"

    @Test func orderedRenderingStartsBufferingInTheVariantMusicQueued() {
        let ordering = MusicDecoderEventParser.event(message: Self.orderingRecord, at: Self.base)
        #expect(ordering == MusicDecoderEvent(
            kind: .orderedRendering, lifecycle: "<0x7b2aa0c000|I/ZFY.04>", at: Self.base
        ))
        // The record that names the variant is read as before.
        #expect(MusicDecoderEventParser.event(message: Self.startRecord, at: Self.base)?.kind == .prebuffered)

        // Recorded 2026-12-04 from 11:33:22: back to a 44.1 kHz track, a seek to near its end, and a
        // 96 kHz track after it whose buffering Music logged without naming a variant.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.prebuffered("JKQ", 22.683, 44_100, 16), Self.reported("JKQ", 22.721, 44_100, 16),
            Self.queued("ZFY", 22.744, 96_000, 24),
        ])
        #expect(tracker.upcoming(now: Self.at(30))?.stage == .queued)
        // The seek orders the playing item's rendering again. That says nothing new.
        let seekTaken = tracker.ingest(Self.ordered("JKQ", 33.512))
        #expect(!seekTaken)
        tracker.ingest(Self.reported("JKQ", 33.556, 44_100, 16))
        let bufferingTaken = tracker.ingest(Self.ordered("ZFY", 33.618))
        #expect(bufferingTaken)
        #expect(tracker.upcoming(now: Self.at(40)) == DecoderLifecycleTracker.Upcoming(
            stage: .prebuffered, lifecycle: "ZFY", rate: 96_000, depth: 24, since: Self.at(33.618),
            changesCurrentItem: false
        ))
        // The stream and a backfill may both deliver it.
        let repeatTaken = tracker.ingest(Self.ordered("ZFY", 33.618))
        #expect(!repeatTaken)
        tracker.ingest(Self.reported("ZFY", 49.950, 96_000, 24))
        #expect(tracker.upcoming(now: Self.at(50)) == nil)
        #expect(tracker.evidence(trackID: "next", estimatedStart: Self.at(49.9))?.corroborated == true)

        // Logged with its companion, in either order, the variant Music names is the one that stands.
        for namedFirst in [true, false] {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest(Self.queued("NXT", 1, 96_000, 24))
            let named = Self.prebuffered("NXT", 10, 48_000, 24), unnamed = Self.ordered("NXT", 10.002)
            tracker.ingest(namedFirst ? [named, unnamed] : [unnamed, named])
            let upcoming = tracker.upcoming(now: Self.at(12))
            #expect(upcoming?.rate == 48_000)
            #expect(upcoming?.since == Self.at(10))
        }

        // Video items log the record too. An item Music never queued with a variant is not followed.
        var video = DecoderLifecycleTracker()
        let videoTaken = video.ingest(Self.ordered("VID", 1))
        #expect(!videoTaken)
        #expect(video.lifecycles.isEmpty)
        // A lossy selection stays lossy.
        var lossy = DecoderLifecycleTracker()
        lossy.ingest(MusicDecoderEvent(kind: .queuedLossy, lifecycle: "LSY", at: Self.at(1)))
        let lossyTaken = lossy.ingest(Self.ordered("LSY", 10))
        #expect(!lossyTaken)
        #expect(lossy.upcoming(now: Self.at(12)) == nil)
    }

    @Test func selectionRecordNamesTheItemAndTheVariantSwitchedTo() {
        // A change of rendition names both variants; the one after "to" is the one selected.
        let stepUp = Self.queuedRecord.replacingOccurrences(
            of: "from [<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>]",
            with: "from [<FigAlternate( 2):[0x7bb4c9d400] [Peak/Avg 1696170/1657808] [AudioOnly] "
                + "[AudioGroup audio-alac-stereo-48000-24] [alac] [StableID abc]>]"
        ).replacingOccurrences(of: "audio-alac-stereo-96000-24] [alac] [StableID 1qog90n7l]", with: "audio-alac-stereo-192000-24] [alac] [StableID def]")
        let event = MusicDecoderEventParser.event(message: stepUp, at: Self.base)
        #expect(event == MusicDecoderEvent(
            kind: .queued, lifecycle: "<0x7bb5e55c00|I/DSN.01>", at: Self.base, rate: 192_000, depth: 24
        ))
        // Falling back to a lossy variant is a selection too, with no format.
        let lossy = Self.queuedRecord.replacingOccurrences(
            of: "[AudioGroup audio-alac-stereo-96000-24] [alac]", with: "[AudioGroup audio-stereo-256] [mp4a.40.2]"
        )
        #expect(MusicDecoderEventParser.event(message: lossy, at: Self.base)
            == MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x7bb5e55c00|I/DSN.01>", at: Self.base))
        // The tag it builds is the one the buffering and report records carry for the same item.
        #expect(MusicDecoderEventParser.event(message: Self.reportRecord.replacingOccurrences(
            of: "<0x7bb728aa00|I/BPP.01>", with: "<0x7bb5e55c00|I/DSN.01>"
        ), at: Self.base)?.lifecycle == event?.lifecycle)
        // Nothing this parser reads is a private field: the predicate does not ask for the record that has one.
        #expect(!MusicDecoderEventParser.predicate.contains("fpfsi_logHighestEligibleAlternate"))
        #expect(MusicDecoderEventParser.predicate.contains("fpfs_ReportVariantSwitchStart"))
    }

    @Test func parsesStreamLinesAndShowArraysWithTheSameTimestamps() throws {
        let record: [String: Any] = [
            "timestamp": "2026-11-29 13:35:15.667462-0700", "eventMessage": Self.reportRecord,
            "processImagePath": "/System/Applications/Music.app/Contents/MacOS/Music", "messageType": "Default"
        ]
        let line = try JSONSerialization.data(withJSONObject: record)
        let parser = MusicDecoderEventParser.LineParser()
        let event = try #require(parser.event(line: line))
        #expect(event.kind == .reported)
        #expect(abs(event.at.timeIntervalSince1970 - 1_795_984_515.667) < 0.001)
        // `log stream` begins with a plain-text line; partial or foreign lines are skipped.
        #expect(parser.event(line: Data(#"Filtering the log data using "process == "Music"""#.utf8)) == nil)
        #expect(parser.event(line: Data(#"{"timestamp":"2026-11-29 13:35:15.667462-0700","eventMess"#.utf8)) == nil)
        #expect(parser.event(line: Data(#"{"timestamp":"yesterday","eventMessage":"x"}"#.utf8)) == nil)

        let later: [String: Any] = ["timestamp": "2026-11-29 13:35:16.523946-0700", "eventMessage": Self.queuedRecord]
        let events = try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: [later, record]))
        #expect(events.map(\.kind) == [.reported, .queued])
        #expect(events[0].at == event.at)
    }

    @Test func followsANaturalTransitionFromQueueToBoundary() {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(Self.reported("<0x1|I/AAA.01>", 0, 44_100, 16))
        tracker.attribute("<0x1|I/AAA.01>", to: "a")
        #expect(tracker.upcoming(now: Self.at(0.5)) == nil)

        // About a second into a track Music queues the next item and logs its best variant.
        tracker.ingest(Self.queued("<0x2|I/BBB.01>", 0.9, 96_000, 24))
        let queued = tracker.upcoming(now: Self.at(60))
        #expect(queued?.stage == .queued)
        #expect(queued?.rate == 96_000)
        #expect(queued?.depth == 24)

        // Several seconds before the boundary it starts buffering the variant it will play.
        tracker.ingest(Self.prebuffered("<0x2|I/BBB.01>", 220, 96_000, 24))
        let buffered = tracker.upcoming(now: Self.at(230))
        #expect(buffered == DecoderLifecycleTracker.Upcoming(
            stage: .prebuffered, lifecycle: "<0x2|I/BBB.01>", rate: 96_000, depth: 24, since: Self.at(220),
            changesCurrentItem: false
        ))
        #expect(!tracker.hasUnclaimedStart(since: Self.at(200)))
        #expect(tracker.firstReport(of: "<0x2|I/BBB.01>") == nil)

        // The report is the audible boundary. Until Music's scripting interface catches up, the old
        // track keeps its own evidence and the new item is an unclaimed start.
        tracker.ingest(Self.reported("<0x2|I/BBB.01>", 238.2, 96_000, 24))
        #expect(tracker.hasUnclaimedStart(since: Self.at(236)))
        #expect(tracker.upcoming(now: Self.at(238.3)) == nil)
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(0))?.report.rate == 44_100)
        let next = tracker.evidence(trackID: "b", estimatedStart: Self.at(238.3))
        #expect(next?.lifecycle == "<0x2|I/BBB.01>")
        #expect(next?.report == DecoderLifecycleTracker.Stamp(at: Self.at(238.2), rate: 96_000, depth: 24))
        #expect(next?.attributable == true)
        tracker.attribute("<0x2|I/BBB.01>", to: "b")
        #expect(!tracker.hasUnclaimedStart(since: Self.at(236)))
        #expect(tracker.firstReport(of: "<0x2|I/BBB.01>")?.rate == 96_000)
        // Once claimed, the item cannot be evidence for the track before it.
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(238.3))?.lifecycle == "<0x1|I/AAA.01>")
    }

    @Test func settledTrackIsToldFromTheEndingTrackThatReportedAgainJustBeforeIt() {
        // Recorded on 2026-12-04: RateCue paused Music a quarter of a second before a track change. Music
        // started the ending 16-bit track again when it resumed, 256 ms before the 24-bit track began.
        // RateCue was then restarted, so its tracker never saw the ending track begin.
        let ending = "<0x1|I/UGO.01>"
        let next = "<0x2|I/BKP.01>"
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.prebuffered(next, 18.951, 44_100, 24),
            Self.prebuffered(ending, 35.531, 44_100, 16),
            Self.reported(ending, 35.650, 44_100, 16),
            Self.reported(next, 35.906, 44_100, 24),
            Self.reported(next, 35.907, 44_100, 24)
        ])
        func evidence(after seconds: TimeInterval?) -> DecoderLifecycleTracker.Evidence? {
            tracker.evidence(trackID: "t", estimatedStart: Self.at(35.9), now: seconds.map { Self.at(35.9 + $0) })
        }
        // Two formats a quarter of a second apart: no evidence while Music may still show the ending track.
        #expect(evidence(after: nil) == nil)
        #expect(evidence(after: 1) == nil)
        // The track has been showing for a while. The item buffered 17 s ahead, which reported last and
        // in the variant it buffered, is the gapless successor.
        let settled = evidence(after: 84)
        #expect(settled?.lifecycle == next)
        #expect(settled?.report.depth == 24)
        #expect(settled?.corroborated == true)
        // This is not strong enough to record the lifecycle as the track's.
        #expect(settled?.attributable == false)

        // Reports that interleave do not say which item is rendering.
        var interleaved = tracker
        interleaved.ingest(Self.reported(ending, 36.2, 44_100, 16))
        #expect(interleaved.evidence(trackID: "t", estimatedStart: Self.at(35.9), now: Self.at(120)) == nil)

        // Two items started on the spot, as in a rapid double skip, stay withheld however long they show.
        var skips = DecoderLifecycleTracker()
        skips.ingest([
            Self.prebuffered(ending, 35.531, 44_100, 16),
            Self.reported(ending, 35.650, 44_100, 16),
            Self.prebuffered(next, 35.870, 44_100, 24),
            Self.reported(next, 35.906, 44_100, 24)
        ])
        #expect(skips.evidence(trackID: "t", estimatedStart: Self.at(35.9), now: Self.at(120)) == nil)

        // So does a successor whose buffering was not seen, or that reported another variant.
        var unseen = DecoderLifecycleTracker()
        unseen.ingest([Self.reported(ending, 35.650, 44_100, 16), Self.reported(next, 35.906, 44_100, 24)])
        #expect(unseen.evidence(trackID: "t", estimatedStart: Self.at(35.9), now: Self.at(120)) == nil)
        var differing = DecoderLifecycleTracker()
        differing.ingest([
            Self.prebuffered(next, 18.951, 48_000, 24),
            Self.reported(ending, 35.650, 44_100, 16),
            Self.reported(next, 35.906, 44_100, 24)
        ])
        #expect(differing.evidence(trackID: "t", estimatedStart: Self.at(35.9), now: Self.at(120)) == nil)
    }

    @Test func chosenVariantOverridesTheQueuedBestVariant() {
        // Observed: an item queued as 192 kHz was buffered and played at 48 kHz.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported("<0x1|I/AAA.01>", 0, 44_100, 16),
            Self.queued("<0x2|I/BBB.01>", 1, 192_000, 24),
            Self.prebuffered("<0x2|I/BBB.01>", 200, 48_000, 24)
        ])
        let upcoming = tracker.upcoming(now: Self.at(210))
        #expect(upcoming?.stage == .prebuffered)
        #expect(upcoming?.rate == 48_000)
    }

    @Test func overtakenAndLossyPredictionsAreDropped() {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.reported("<0x1|I/AAA.01>", 0, 44_100, 16),
            Self.queued("<0x2|I/BBB.01>", 1, 96_000, 24),
            Self.prebuffered("<0x2|I/BBB.01>", 200, 96_000, 24)
        ])
        #expect(tracker.upcoming(now: Self.at(205))?.lifecycle == "<0x2|I/BBB.01>")
        // The listener picks another track: the buffered item was overtaken and is no longer next.
        tracker.ingest([
            Self.prebuffered("<0x3|I/CCC.01>", 206.00, 44_100, 24),
            Self.reported("<0x3|I/CCC.01>", 206.04, 44_100, 24)
        ])
        #expect(tracker.upcoming(now: Self.at(207)) == nil)
        // A buffered variant older than fifteen minutes is not trusted either.
        tracker.ingest(Self.prebuffered("<0x4|I/DDD.01>", 300, 88_200, 24))
        #expect(tracker.upcoming(now: Self.at(310))?.rate == 88_200)
        #expect(tracker.upcoming(now: Self.at(1_300)) == nil)
        // Music falling back to a lossy variant cancels the lossless prediction for that item.
        tracker.ingest(MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: "<0x4|I/DDD.01>", at: Self.at(320)))
        #expect(tracker.upcoming(now: Self.at(321)) == nil)
        // A change of rendition is predicted only for the item rendering now.
        tracker.ingest(Self.prebuffered("<0x1|I/AAA.01>", 330, 192_000, 24))
        #expect(tracker.upcoming(now: Self.at(331)) == nil)
        tracker.ingest(Self.prebuffered("<0x3|I/CCC.01>", 340, 192_000, 24))
        #expect(tracker.upcoming(now: Self.at(341))?.changesCurrentItem == true)
    }

    // The item Music reported as 32-bit on 2026-12-04: the records above with that item's values. Its label
    // says 16-bit, and its average bit rate is one that a 16-bit or a 24-bit stream at 44.1 kHz cannot have.
    @Test func reportTheLabelDoesNotBackIsKeptAsAnEstimateWithWhatTheLabelSays() throws {
        let start = Self.startRecord.replacingOccurrences(of: "[Peak/Avg 1140470/1001241]", with: "[Peak/Avg 2346352/2307880]")
        let report = Self.reportRecord.replacingOccurrences(of: "[BitDepth 16]", with: "[BitDepth 32]")
        #expect(start != Self.startRecord && report != Self.reportRecord)
        let events = [
            try #require(MusicDecoderEventParser.event(message: start, at: Self.at(0))),
            try #require(MusicDecoderEventParser.event(message: report, at: Self.at(20)))
        ]
        #expect(events[0].depth == 16)
        #expect(events[1].depth == 32)
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(events)
        let disputed = try #require(tracker.evidence(trackID: "t", estimatedStart: Self.at(20)))
        #expect(!disputed.corroborated)
        #expect(disputed.report.depth == 32)
        #expect(disputed.selection == .variant(rate: 44_100, depth: 16))
        #expect(disputed.selectionText == "the stream's label says 44.1 kHz / 16-bit")
        #expect(disputed.statusText(time: "2:01:00 PM")
            == "decoder 44100 Hz / 32-bit at 2:01:00 PM; shown as an estimate: the stream's label says 44.1 kHz / 16-bit")
        // The bit-depth model weighs 16 bits against 24 and has no place for 32, so the report itself is shown.
        #expect(UnconfirmedDecoderReport(trackID: "t", trackRate: 44_100, evidence: disputed)
            == UnconfirmedDecoderReport(trackID: "t", rate: 44_100, depth: 32))
        // Music's track rate has to stand behind it.
        #expect(UnconfirmedDecoderReport(trackID: "t", trackRate: 48_000, evidence: disputed) == nil)

        func evidence(_ events: [MusicDecoderEvent]) throws -> DecoderLifecycleTracker.Evidence {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest(events)
            return try #require(tracker.evidence(trackID: "t", estimatedStart: Self.at(20)))
        }
        func shown(_ evidence: DecoderLifecycleTracker.Evidence, rate: Int = 44_100) -> UnconfirmedDecoderReport? {
            UnconfirmedDecoderReport(trackID: "t", trackRate: rate, evidence: evidence)
        }
        let tag = "<0x1|I/AAA.01>"

        // Label and report agree on 32 bits: that is confirmed, and there is nothing to estimate.
        let agreed = try evidence([Self.prebuffered(tag, 0, 44_100, 32), Self.reported(tag, 20, 44_100, 32)])
        #expect(agreed.corroborated)
        #expect(agreed.statusText(time: "noon") == "decoder 44100 Hz / 32-bit at noon")
        #expect(shown(agreed) == nil)

        // A 16- or 24-bit report the label does not back goes to the bit-depth model, which shows it.
        let modelled = try evidence([Self.prebuffered(tag, 0, 96_000, 24), Self.reported(tag, 20, 96_000, 16)])
        #expect(!modelled.corroborated)
        #expect(shown(modelled, rate: 96_000) == nil)
        #expect(modelled.statusText(time: "noon")
            == "decoder 96000 Hz / 16-bit at noon; shown as an estimate: the stream's label says 96 kHz / 24-bit")

        // No label was seen: the app started in the middle of the track.
        let unseen = try evidence([Self.reported(tag, 20, 44_100, 32)])
        #expect(unseen.selection == .unseen)
        #expect(unseen.selectionText == "the stream's label was not seen")
        #expect(shown(unseen)?.depth == 32)

        // A rendition that is not lossless under a lossless label.
        let lossyReport = try evidence([Self.prebuffered(tag, 0, 44_100, 16), Self.reported(tag, 20, 44_100, nil)])
        #expect(lossyReport.statusText(time: "noon")
            == "decoder 44100 Hz, not lossless, at noon; shown as an estimate: the stream's label says 44.1 kHz / 16-bit")
        #expect(shown(lossyReport) == UnconfirmedDecoderReport(trackID: "t", rate: 44_100, depth: nil))

        // A lossless report under a label that is not lossless, at a depth the model does not weigh either.
        let lossyStart = MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: tag, at: Self.at(0))
        let lossyLabel = try evidence([lossyStart, Self.reported(tag, 20, 44_100, 20)])
        #expect(lossyLabel.selection == .lossy)
        #expect(lossyLabel.selectionText == "the stream's label is not lossless")
        #expect(shown(lossyLabel)?.depth == 20)

        // The variant Music logged when it queued the item stands in when it names none at buffering.
        let queuedOnly = try evidence([Self.queued(tag, 0, 44_100, 16), Self.reported(tag, 20, 44_100, 32)])
        #expect(queuedOnly.selection == .variant(rate: 44_100, depth: 16))
        #expect(shown(queuedOnly)?.depth == 32)
    }

    @Test func reportIsCorroboratedByTheVariantMusicBuffered() {
        func evidence(_ events: [MusicDecoderEvent], start: TimeInterval = 20) -> DecoderLifecycleTracker.Evidence? {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest(events)
            return tracker.evidence(trackID: "t", estimatedStart: Self.at(start))
        }
        let tag = "<0x1|I/AAA.01>"
        // Stream selection and rendering agree: the report can be shown as confirmed.
        #expect(evidence([Self.prebuffered(tag, 0, 96_000, 24), Self.reported(tag, 20, 96_000, 24)])?.corroborated == true)
        // A skip logs both within a few milliseconds, sometimes the report first.
        #expect(evidence([Self.reported(tag, 20, 96_000, 24), Self.prebuffered(tag, 20.1, 96_000, 24)])?.corroborated == true)
        // The buffering start was not seen (the app started mid-track): an estimate, not a confirmation.
        #expect(evidence([Self.reported(tag, 20, 96_000, 24)])?.corroborated == false)
        // The two records disagree about rate or depth.
        #expect(evidence([Self.prebuffered(tag, 0, 96_000, 24), Self.reported(tag, 20, 96_000, 16)])?.corroborated == false)
        #expect(evidence([Self.prebuffered(tag, 0, 192_000, 24), Self.reported(tag, 20, 48_000, 24)])?.corroborated == false)
        // A lossy rendition is corroborated by a lossy variant, and contradicted by a lossless one.
        let lossyStart = MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: tag, at: Self.at(0))
        #expect(evidence([lossyStart, Self.reported(tag, 20, 44_100, nil)])?.corroborated == true)
        #expect(evidence([Self.prebuffered(tag, 0, 44_100, 16), Self.reported(tag, 20, 44_100, nil)])?.corroborated == false)
        #expect(evidence([lossyStart, Self.reported(tag, 20, 44_100, 16)])?.corroborated == false)

        // A change of rendition inside the track: each report is checked against the variant buffered for it,
        // and the variant buffered for the next one does not unsettle the one playing now.
        let first = [Self.prebuffered(tag, 0, 48_000, 24), Self.reported(tag, 20, 48_000, 24)]
        let buffering = first + [Self.prebuffered(tag, 27, 192_000, 24)]
        #expect(evidence(buffering)?.report.rate == 48_000)
        #expect(evidence(buffering)?.corroborated == true)
        let changed = buffering + [Self.reported(tag, 34, 192_000, 24)]
        #expect(evidence(changed)?.report.rate == 192_000)
        #expect(evidence(changed)?.corroborated == true)
        // A pause logs the same variant again; the confirmation stands through the resume.
        let resumed = first + [Self.prebuffered(tag, 60, 48_000, 24), Self.reported(tag, 75, 48_000, 24)]
        #expect(evidence(resumed)?.corroborated == true)
    }

    @Test func confirmedItemIsFollowedThroughAChangeOfFormatMusicsTrackRateDoesNotShow() {
        // Recorded 2026-12-04, the first track after a restart of the Mac. Music began it as lossy AAC at
        // 48 kHz, switched the item to 48 kHz / 24-bit and then 192 kHz / 24-bit within two seconds, and
        // rendered 192 kHz eight seconds in. Its track rate read 48 kHz throughout. The track was then
        // started again and went through the same two renditions.
        let tag = "<0x1|I/FHX.01>"
        let lossyStart = MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: tag, at: Self.at(18.016))
        var tracker = DecoderLifecycleTracker()
        func evidence() -> DecoderLifecycleTracker.Evidence? {
            tracker.evidence(trackID: "first", estimatedStart: Self.at(18.1), now: Self.at(60))
        }
        tracker.ingest([lossyStart, Self.reported(tag, 18.152, 48_000, nil)])
        var start = evidence()
        #expect(start?.corroborated == true)
        #expect(start?.rateAgreed == false)
        #expect(start?.agrees(withTrackRate: 48_000) == true)
        #expect(start?.agrees(withTrackRate: 44_100) == false)
        tracker.attribute(tag, to: "first")

        // Without the earlier agreement, a report at another rate than Music's track rate does not stand.
        var unvouched = tracker
        unvouched.ingest([Self.prebuffered(tag, 20.126, 192_000, 24), Self.reported(tag, 26.120, 192_000, 24)])
        let stranger = unvouched.evidence(trackID: "first", estimatedStart: Self.at(18.1), now: Self.at(60))
        #expect(stranger?.report.rate == 192_000)
        #expect(stranger?.corroborated == true)
        #expect(stranger?.agrees(withTrackRate: 48_000) == false)
        // The stream the item began in still gives it, when Music goes on to the better one before a look has come back.
        // A rate the item has not played at does not, and once it is on record it is not noted again.
        let isNoted = [44_100, 48_000, 48_000].map { unvouched.noteRateAgreement(tag, trackID: "first", trackRate: $0) }
        #expect(isNoted == [false, true, false])
        let vouchedFor = unvouched.evidence(trackID: "first", estimatedStart: Self.at(18.1), now: Self.at(60))
        #expect(vouchedFor?.report.rate == 192_000)
        #expect(vouchedFor?.agrees(withTrackRate: 48_000) == true)

        // Agreement is recorded only for the track the item belongs to.
        tracker.noteRateAgreement(tag, trackID: "another", trackRate: 48_000)
        #expect(evidence()?.rateAgreed == false)
        tracker.noteRateAgreement(tag, trackID: "first", trackRate: 48_000)
        start = evidence()
        #expect(start?.rateAgreed == true)

        // The item is switched to 48 kHz / 24-bit and to 192 kHz / 24-bit. Until it renders one of them,
        // the lossy rendition is still what plays, and it is still corroborated.
        tracker.ingest([Self.prebuffered(tag, 19.324, 48_000, 24), Self.prebuffered(tag, 20.126, 192_000, 24)])
        #expect(evidence()?.report.depth == nil)
        #expect(evidence()?.corroborated == true)

        // It renders 192 kHz / 24-bit: the variant Music switched it to. Music's track rate still reads 48 kHz.
        tracker.ingest(Self.reported(tag, 26.120, 192_000, 24))
        let steppedUp = evidence()
        #expect(steppedUp?.report == .init(at: Self.at(26.120), rate: 192_000, depth: 24))
        #expect(steppedUp?.corroborated == true)
        #expect(steppedUp?.agrees(withTrackRate: 48_000) == true)
        #expect(steppedUp?.agrees(withTrackRate: 192_000) == true)

        // Started again, it renders the lossy opening without a record of a switch back: no confirmation,
        // although the rate is the one Music gives.
        tracker.ingest(Self.reported(tag, 47.713, 48_000, nil))
        let restarted = evidence()
        #expect(restarted?.report.depth == nil)
        #expect(restarted?.corroborated == false)
        // Then 192 kHz / 24-bit again, which is the variant it was last switched to.
        tracker.ingest(Self.reported(tag, 54.888, 192_000, 24))
        #expect(evidence()?.corroborated == true)
        #expect(evidence()?.agrees(withTrackRate: 48_000) == true)

        // A report that contradicts the variant Music switched the item to is not followed.
        var contradicted = tracker
        contradicted.ingest(Self.reported(tag, 70, 96_000, 24))
        let odd = contradicted.evidence(trackID: "first", estimatedStart: Self.at(18.1), now: Self.at(80))
        #expect(odd?.report.rate == 96_000)
        #expect(odd?.agrees(withTrackRate: 48_000) == false)

        // Another play of the same track is another item, and Music's track rate is asked again.
        let replay = "<0x2|I/FHY.01>"
        tracker.ingest([Self.prebuffered(replay, 300, 192_000, 24), Self.reported(replay, 300.1, 192_000, 24)])
        let again = tracker.evidence(trackID: "first", estimatedStart: Self.at(300), now: Self.at(310))
        #expect(again?.lifecycle == replay)
        #expect(again?.rateAgreed == false)
        #expect(again?.agrees(withTrackRate: 48_000) == false)
    }

    @Test func aStreamVouchesForItsItemOnlyWhereMusicHadSelectedIt() {
        // An item is recorded for its track, and Music's track rate is 48 kHz. The times are made up.
        let tag = "<0x1|I/VCH.01>"
        func isVouchedFor(_ events: [MusicDecoderEvent]) -> Bool {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest(events)
            tracker.attribute(tag, to: "track")
            return tracker.noteRateAgreement(tag, trackID: "track", trackRate: 48_000)
        }
        let better = [Self.prebuffered(tag, 20.2, 192_000, 24), Self.reported(tag, 20.3, 192_000, 24)]
        // The stream was buffered ahead, or logged a moment after its report, or is known from the queue alone.
        #expect(isVouchedFor([Self.prebuffered(tag, 19.9, 48_000, 24), Self.reported(tag, 20, 48_000, 24)] + better))
        #expect(isVouchedFor([Self.reported(tag, 20, 48_000, 24), Self.prebuffered(tag, 20.1, 48_000, 24)] + better))
        #expect(isVouchedFor([Self.queued(tag, 2, 48_000, 24), Self.reported(tag, 20, 48_000, 24)]))
        // Music had selected another stream for it, or none that was seen. Or it went to that one and did not play it.
        #expect(!isVouchedFor([Self.prebuffered(tag, 19.9, 96_000, 24), Self.reported(tag, 20, 48_000, 24)] + better))
        #expect(!isVouchedFor([Self.reported(tag, 20, 48_000, 24)]))
        #expect(!isVouchedFor([Self.prebuffered(tag, 19.9, 48_000, 24)] + better))
    }

    @Test func queueingRecordCorroboratesWhenMusicLogsNoBufferingRecord() {
        func corroborated(_ events: [MusicDecoderEvent]) -> Bool? {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest(events)
            return tracker.evidence(trackID: "t", estimatedStart: Self.at(495))?.corroborated
        }
        let tag = "<0x7bb73b2a00|I/LRF.01>"
        // Observed live on 2026-11-29: an item queued eight minutes ahead, then only an "ordered rendering"
        // line at buffering (which carries no variant), then the report.
        #expect(corroborated([Self.queued(tag, 0, 44_100, 16), Self.reported(tag, 495, 44_100, 16)]) == true)
        // The queued variant is the best on offer, not always the one played: a mismatch is not a confirmation.
        #expect(corroborated([Self.queued(tag, 0, 192_000, 24), Self.reported(tag, 495, 48_000, 24)]) == false)
        #expect(corroborated([Self.queued(tag, 0, 44_100, 16), Self.reported(tag, 495, 44_100, nil)]) == false)
        // A lossy selection corroborates a lossy report, and contradicts a lossless one.
        let lossySelection = MusicDecoderEvent(kind: .queuedLossy, lifecycle: tag, at: Self.at(10))
        #expect(corroborated([lossySelection, Self.reported(tag, 495, 44_100, nil)]) == true)
        #expect(corroborated([Self.queued(tag, 0, 44_100, 16), lossySelection, Self.reported(tag, 495, 44_100, 16)]) == false)
        // A buffering record, when there is one, decides, whatever was logged at queueing.
        #expect(corroborated([
            Self.queued(tag, 0, 192_000, 24), Self.prebuffered(tag, 480, 48_000, 24), Self.reported(tag, 495, 48_000, 24)
        ]) == true)
        #expect(corroborated([
            Self.queued(tag, 0, 44_100, 16),
            MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: tag, at: Self.at(480)),
            Self.reported(tag, 495, 44_100, 16)
        ]) == false)
        // A queueing record logged again after the track began neither confirms nor unsettles it.
        #expect(corroborated([
            Self.queued(tag, 0, 44_100, 16), Self.reported(tag, 495, 44_100, 16), Self.queued(tag, 520, 192_000, 24)
        ]) == true)
        #expect(corroborated([Self.reported(tag, 495, 44_100, 16), Self.queued(tag, 520, 44_100, 16)]) == false)
    }

    @Test func pausingTheCurrentItemIsNotAnUpcomingChange() {
        // Observed live: on pause Music logs a buffering start for the item that is playing, with the
        // variant it is already rendering, and reports it again on resume.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            Self.prebuffered("<0x1|I/API.01>", 0, 44_100, 16),
            Self.reported("<0x1|I/API.01>", 24, 44_100, 16),
            Self.queued("<0x2|I/DOI.01>", 25, 44_100, 24),
            Self.prebuffered("<0x1|I/API.01>", 29, 44_100, 16)
        ])
        // While paused, what is next is still the queued item, not the one already playing.
        let paused = tracker.upcoming(now: Self.at(30))
        #expect(paused?.stage == .queued)
        #expect(paused?.lifecycle == "<0x2|I/DOI.01>")
        tracker.ingest(Self.reported("<0x1|I/API.01>", 36, 44_100, 16))
        #expect(tracker.upcoming(now: Self.at(37))?.lifecycle == "<0x2|I/DOI.01>")
    }

    @Test func ingestionIsIdempotentOrderIndependentAndBounded() {
        let events = [
            Self.prebuffered("<0x1|I/AAA.01>", 0, 48_000, 24),
            Self.reported("<0x1|I/AAA.01>", 20, 48_000, 24),
            Self.reported("<0x1|I/AAA.01>", 20.002, 48_000, 24),
            Self.prebuffered("<0x1|I/AAA.01>", 27, 192_000, 24),
            Self.reported("<0x1|I/AAA.01>", 34, 192_000, 24)
        ]
        var ordered = DecoderLifecycleTracker()
        ordered.ingest(events)
        // The live stream and a backfill deliver the same records, in any order.
        var shuffled = DecoderLifecycleTracker()
        shuffled.ingest(events.reversed())
        shuffled.ingest(events)
        #expect(ordered.lifecycles == shuffled.lifecycles)
        let lifecycle = ordered.lifecycles[0]
        #expect(lifecycle.firstReport?.rate == 48_000)
        #expect(lifecycle.lastReport?.rate == 192_000)
        #expect(lifecycle.formatSince == Self.at(34))

        var crowded = DecoderLifecycleTracker()
        crowded.ingest(Self.reported("<0x0|I/KEEP.01>", 10_000, 44_100, 16))
        for index in 1...200 {
            crowded.ingest(Self.reported("<0x\(index)|I/ZZZ.01>", TimeInterval(index), 44_100, 16))
        }
        #expect(crowded.lifecycles.count == DecoderLifecycleTracker.capacity)
        // The most recently active lifecycles survive, whatever order they arrived in.
        #expect(crowded.lifecycles.contains { $0.tag == "<0x0|I/KEEP.01>" })
        #expect(crowded.lifecycles.contains { $0.tag == "<0x200|I/ZZZ.01>" })
        #expect(!crowded.lifecycles.contains { $0.tag == "<0x1|I/ZZZ.01>" })

        var chatty = DecoderLifecycleTracker()
        for index in 0..<100 {
            chatty.ingest(Self.reported("<0x1|I/AAA.01>", TimeInterval(index * 10), 44_100, 16))
        }
        // The first report anchors the track; later ones are bounded.
        #expect(chatty.lifecycles[0].firstReport?.at == Self.at(0))
        #expect(chatty.lifecycles[0].lastReport?.at == Self.at(990))
        #expect(chatty.lifecycles[0].formatSince == Self.at(0))
    }

    @Test func musicProcessIsFollowedThroughAnEmptyLookup() {
        var follower = MusicProcessFollower()
        var alive: Set<pid_t> = [385]
        #expect(follower.resolve(lookup: nil, isMusic: alive.contains) == nil)
        #expect(follower.resolve(lookup: 385, isMusic: alive.contains) == 385)
        // The lookup returns nothing for a pass while Music keeps running: same process, no restart.
        #expect(follower.resolve(lookup: nil, isMusic: alive.contains) == 385)
        #expect(follower.consecutiveFallbacks == 1)
        #expect(follower.resolve(lookup: nil, isMusic: alive.contains) == 385)
        #expect(follower.consecutiveFallbacks == 2)
        #expect(follower.resolve(lookup: 385, isMusic: alive.contains) == 385)
        #expect(follower.consecutiveFallbacks == 0)
        // Music really quit: the process is gone, so nothing is followed.
        alive = []
        #expect(follower.resolve(lookup: nil, isMusic: alive.contains) == nil)
        #expect(follower.processID == nil)
        // A relaunch is a different process.
        #expect(follower.resolve(lookup: 912, isMusic: alive.contains) == 912)
        // The kernel check identifies Music by its executable, not by being alive.
        #expect(!MusicProcessFollower.isMusic(getpid()))
        #expect(!MusicProcessFollower.isMusic(0))
        #expect(!MusicProcessFollower.isMusic(-1))
    }

    @Test func automaticPanelReadsBackOff() {
        let delays = (1...8).map { MusicFormatPanel.automaticRetryDelay(attempts: $0, depthNotShown: false) }
        #expect(delays == [2, 4, 8, 16, 32, 60, 60, 60])
        #expect(MusicFormatPanel.automaticRetryDelay(attempts: 0, depthNotShown: false) == 2)
        // A panel that was read and shows no depth will not change within the track.
        #expect(MusicFormatPanel.automaticRetryDelay(attempts: 1, depthNotShown: true) == 120)
    }

    private final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [MusicDecoderEvent] = []
        private var states: [MusicDecoderFeed.State] = []

        func add(_ batch: [MusicDecoderEvent]) { lock.withLock { events.append(contentsOf: batch) } }
        func add(_ state: MusicDecoderFeed.State) { lock.withLock { states.append(state) } }
        var snapshot: ([MusicDecoderEvent], [MusicDecoderFeed.State]) { lock.withLock { (events, states) } }
    }

    private static func wait(for condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }

    @Test func feedDeliversStreamedRecordsAndRestartsAnEndedStream() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func line(_ message: String, _ time: String) throws -> String {
            String(decoding: try JSONSerialization.data(
                withJSONObject: ["timestamp": "2026-11-29 \(time)-0700", "eventMessage": message]
            ), as: UTF8.self)
        }
        let output = [
            #"Filtering the log data using "process == "Music"""#,
            try line(Self.startRecord, "13:35:04.215039"),
            "not a record",
            try line(Self.reportRecord, "13:35:15.667462"),
            try line(Self.queuedRecord, "13:35:16.523946")
        ].joined(separator: "\n") + "\n"
        let records = directory.appendingPathComponent("records.ndjson")
        try output.write(to: records, atomically: true, encoding: .utf8)
        // A stream that delivers its records and stays open, as `log stream` does.
        let collector = Collector()
        let feed = MusicDecoderFeed(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "cat '\(records.path)'; exec sleep 30"],
            onEvents: { collector.add($0) }, onState: { collector.add($0) }
        )
        feed.start()
        #expect(Self.wait { collector.snapshot.0.count >= 3 })
        let (events, states) = collector.snapshot
        #expect(events.prefix(3).map(\.kind) == [.prebuffered, .reported, .queued])
        #expect(events.first?.lifecycle == "<0x7bb728aa00|I/BPP.01>")
        #expect(states.first?.isRunning == true)
        feed.stopAndWait()
        // Stopping is final: no retry, no further records.
        Thread.sleep(forTimeInterval: 0.2)
        #expect(collector.snapshot.0.count == 3)

        // A stream that ends on its own is reported and, after a pause, started again.
        let restarting = Collector()
        let second = MusicDecoderFeed(
            executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "cat '\(records.path)'"],
            onEvents: { restarting.add($0) }, onState: { restarting.add($0) }
        )
        second.start()
        #expect(Self.wait {
            restarting.snapshot.1.contains { if case .retrying = $0 { true } else { false } }
        })
        #expect(restarting.snapshot.0.count == 3)
        #expect(Self.wait { restarting.snapshot.1.filter(\.isRunning).count >= 2 })
        second.stopAndWait()
    }

    @Test func feedSaysWhyTheLogToolRefused() {
        // `log stream` from a standard account: one line on standard error, then exit 77.
        let collector = Collector()
        let feed = MusicDecoderFeed(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo \"log: Must be admin to run 'stream' command\" >&2; exit 77"],
            onEvents: { collector.add($0) }, onState: { collector.add($0) }
        )
        feed.start()
        #expect(Self.wait { collector.snapshot.1.contains(.retrying(MusicLogAccess.administratorNeeded)) })
        feed.stopAndWait()

        // The reason is read the first time, every time: none is lost between the two pipes' readers.
        for _ in 0..<40 {
            let each = Collector()
            let again = MusicDecoderFeed(
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "echo \"log: Must be admin to run 'stream' command\" >&2; exit 77"],
                onEvents: { each.add($0) }, onState: { each.add($0) }
            )
            again.start()
            #expect(Self.wait { each.snapshot.1.contains { if case .retrying = $0 { true } else { false } } })
            again.stopAndWait()
            #expect(each.snapshot.1.first { !$0.isRunning } == .retrying(MusicLogAccess.administratorNeeded))
        }
    }
}
