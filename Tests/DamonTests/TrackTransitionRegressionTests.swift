// SPDX-License-Identifier: GPL-3.0-only
@testable import DamonPlatform
import Foundation
import Testing

/// Replays Music unified-log lifecycles and playback samples for track transitions.
/// Fixtures mirror Music's real `fpfs_StartTrackPlaying` / `fpfs_ReportAudioPlaybackThroughFigLog` lines.
struct TrackTransitionRegressionTests {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSxx"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    private enum Line {
        case start(String, String, variant: String? = "audio-alac-stereo-44100-16")
        case report(String, String, rate: Int, depth: Int)
        case render(String, String)
        case queued(String, String, variant: String)
    }

    private static func date(_ time: String) -> Date {
        formatter.date(from: "2026-11-25 \(time)-0700")!
    }

    private static func events(_ lines: [Line]) throws -> [MusicDecoderEvent] {
        let records: [[String: String]] = lines.map { line in
            switch line {
            case let .start(time, token, variant):
                [
                    "timestamp": "2026-11-25 \(time)-0700",
                    "eventMessage": "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical][0x7b63acb800|P/GR]: "
                        + "<\(token)>: (58): playback switches; startTime nan desiredRate is 1.000000 rate 0.000000 "
                        + "at currentTime 0.000000 track 1 first image 0"
                        + (variant.map {
                            " Variant [<FigAlternate( 1):[0x7bb649d680] [Peak/Avg 1140470/1001241] [AudioOnly] "
                                + "[AudioGroup \($0)] [alac] [StableID n01zzn8g8]>]"
                        } ?? "")
                ]
            case let .render(time, token):
                [
                    "timestamp": "2026-11-25 \(time)-0700",
                    "eventMessage": "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: <\(token)> ordered rendering "
                        + "for track 4 from 0 to 0; first to display is 0 should preroll 0"
                ]
            case let .report(time, token, rate, depth):
                [
                    "timestamp": "2026-11-25 \(time)-0700",
                    "eventMessage": "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: "
                        + "[QE Critical][0x7b63acb800|P/GR]: <\(token)>: [AudioFormat qlac is  decodable] "
                        + "[AudioChannels 2] [Rendition Lossless] [SampleRate \(rate)] [BitDepth \(depth)] "
                        + "[Immersive rendering no]"
                ]
            case let .queued(time, token, variant):
                [
                    "timestamp": "2026-11-25 \(time)-0700",
                    "eventMessage": "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
                        + "fpfs_ReportVariantSwitchStart: [0x7b63acb800]: "
                        + "<\(token.replacingOccurrences(of: "|", with: "> ")): (58): starting switch up from "
                        + "[<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 1):"
                        + "[0x7bb66e2f80] [Peak/Avg 1014500/915939] [AudioOnly] [AudioGroup \(variant)] [alac] "
                        + "[StableID 1qog90n7l]>]"
                ]
            }
        }
        return try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: records))
    }

    private static func tracker(_ lines: [Line]) throws -> DecoderLifecycleTracker {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(try events(lines))
        return tracker
    }

    private static func evidence(
        _ tracker: DecoderLifecycleTracker, track: String, start: String, resumedAt: String? = nil
    ) -> DecoderLifecycleTracker.Evidence? {
        tracker.evidence(trackID: track, estimatedStart: date(start), resumedAt: resumedAt.map(date))
    }

    // Captured 2026-11-25: restart of a 24-bit track at 13:34:20, skip to a 16-bit track at 13:34:28.
    private static let restartThenSkip: [Line] = [
        .start("13:33:40.488", "0x7b648d8000|I/NJB.01", variant: "audio-alac-stereo-44100-24"),
        .report("13:33:40.527", "0x7b648d8000|I/NJB.01", rate: 44_100, depth: 24),
        .render("13:34:20.596", "0x7b648d8000|I/NJB.01"),
        .report("13:34:20.628", "0x7b648d8000|I/NJB.01", rate: 44_100, depth: 24),
        .start("13:34:28.661", "0x7b66338000|I/SFC.01"),
        .report("13:34:28.697", "0x7b66338000|I/SFC.01", rate: 44_100, depth: 16),
        .report("13:34:28.698", "0x7b66338000|I/SFC.01", rate: 44_100, depth: 16)
    ]

    @Test func skipToNextTrackAfterRestartPublishesTheNewTrack() throws {
        var tracker = try Self.tracker(Self.restartThenSkip)
        let first = try #require(Self.evidence(tracker, track: "old", start: "13:33:40.500"))
        #expect(first.report.depth == 24)
        tracker.attribute(first.lifecycle, to: "old")
        let skip = try #require(Self.evidence(tracker, track: "new", start: "13:34:28.700"))
        #expect(skip.report.depth == 16)
        #expect(skip.attributable)
        #expect(skip.since == Self.date("13:34:28.697"))
    }

    @Test func skipWithLateReportDoesNotBorrowThePreviousTracksLifecycle() throws {
        var tracker = try Self.tracker(Array(Self.restartThenSkip.prefix(5)))
        tracker.attribute("<0x7b648d8000|I/NJB.01>", to: "old")
        #expect(Self.evidence(tracker, track: "new", start: "13:34:28.700") == nil)
        // Even unclaimed, a lifecycle that first reported 48 s before this track began is not its own.
        let unclaimed = try Self.tracker(Array(Self.restartThenSkip.prefix(5)))
        #expect(Self.evidence(unclaimed, track: "new", start: "13:34:28.700") == nil)
    }

    @Test func restartFromZeroKeepsTheTracksLifecycle() throws {
        var tracker = try Self.tracker(Array(Self.restartThenSkip.prefix(2)))
        let first = try #require(Self.evidence(tracker, track: "old", start: "13:33:40.500"))
        tracker.attribute(first.lifecycle, to: "old")
        tracker.ingest(try Self.events(Array(Self.restartThenSkip[2..<4])))
        // The restart moves the estimated start; the lifecycle recorded for the track is still its evidence.
        let restart = try #require(Self.evidence(tracker, track: "old", start: "13:34:20.600"))
        #expect(restart.report.depth == 24)
        #expect(restart.report.at == Self.date("13:34:20.628"))
        // The format did not change, so the switch boundary is still the first report.
        #expect(restart.since == Self.date("13:33:40.527"))
    }

    @Test func naturalAdvancePublishesWhenTheBoundaryReportArrives() throws {
        // The next item starts buffering 20 s early and reports as it begins to render.
        let lines: [Line] = [
            .start("13:40:45.488", "0x7b52d2dc00|I/TYJ.01"),
            .report("13:41:00.191", "0x7b52d2dc00|I/TYJ.01", rate: 44_100, depth: 16),
            .start("13:44:34.647", "0x7b656c0000|I/UYW.01", variant: "audio-alac-stereo-44100-24"),
            .report("13:44:55.306", "0x7b656c0000|I/UYW.01", rate: 44_100, depth: 24)
        ]
        var tracker = try Self.tracker(Array(lines.prefix(3)))
        tracker.attribute("<0x7b52d2dc00|I/TYJ.01>", to: "old")
        // Before the report, the new track has no evidence and the old one's is not borrowed.
        #expect(Self.evidence(tracker, track: "new", start: "13:44:55.300") == nil)
        #expect(Self.evidence(tracker, track: "old", start: "13:41:00.200")?.report.depth == 16)
        tracker.ingest(try Self.events([lines[3]]))
        #expect(Self.evidence(tracker, track: "new", start: "13:44:55.300")?.report.depth == 24)
    }

    @Test func lifecycleThatBufferedLongBeforeTheBoundaryIsStillTheTracks() throws {
        // Observed: buffering can begin minutes early. Only the report marks the audible boundary.
        let tracker = try Self.tracker([
            .start("13:00:00.000", "0x1|I/AAA.01", variant: "audio-alac-stereo-96000-24"),
            .report("13:05:09.360", "0x1|I/AAA.01", rate: 96_000, depth: 24)
        ])
        let evidence = try #require(Self.evidence(tracker, track: "t", start: "13:05:09.400"))
        #expect(evidence.report.rate == 96_000)
        #expect(evidence.report.depth == 24)
    }

    @Test func reportWithoutARecordedStartIsStillEvidence() throws {
        // A read that begins after the item started buffering sees only its report.
        for depth in [16, 24] {
            let tracker = try Self.tracker([.report("13:00:19.450", "0x1|I/LIVE.01", rate: 44_100, depth: depth)])
            #expect(Self.evidence(tracker, track: "t", start: "13:00:19.500")?.report.depth == depth)
        }
    }

    @Test func staleReportFarFromTheTrackStartIsRejected() throws {
        let tracker = try Self.tracker([
            .start("13:00:00.000", "0x1|I/AAA.01", variant: "audio-alac-stereo-96000-24"),
            .report("13:00:09.000", "0x1|I/AAA.01", rate: 96_000, depth: 24)
        ])
        #expect(Self.evidence(tracker, track: "t", start: "13:00:16.000") == nil)
    }

    @Test func conflictingLifecyclesAtOneBoundaryAreWithheld() throws {
        let tracker = try Self.tracker([
            .report("13:00:19.950", "0x1|I/AAA.01", rate: 44_100, depth: 24),
            .report("13:00:20.050", "0x2|I/BBB.01", rate: 44_100, depth: 16)
        ])
        #expect(Self.evidence(tracker, track: "t", start: "13:00:20.000") == nil)
    }

    @Test func rapidDoubleSkipIsAmbiguousUntilOneLifecycleClearlyWins() throws {
        // Two unclaimed items 0.5 s apart with different depths cannot be told apart by timing.
        let close = try Self.tracker([
            .report("13:10:01.050", "0x1|I/AAA.01", rate: 44_100, depth: 24),
            .report("13:10:01.550", "0x2|I/BBB.01", rate: 44_100, depth: 16)
        ])
        #expect(Self.evidence(close, track: "t", start: "13:10:01.600") == nil)
        // 1.5 s apart, the nearer one wins.
        let apart = try Self.tracker([
            .report("13:10:00.050", "0x1|I/AAA.01", rate: 44_100, depth: 24),
            .report("13:10:01.550", "0x2|I/BBB.01", rate: 44_100, depth: 16)
        ])
        #expect(Self.evidence(apart, track: "t", start: "13:10:01.600")?.report.depth == 16)
        // Once the first is recorded for its own track, the second is unambiguous however close it is.
        var claimed = close
        claimed.attribute("<0x1|I/AAA.01>", to: "previous")
        #expect(Self.evidence(claimed, track: "t", start: "13:10:01.600")?.report.depth == 16)
    }

    @Test func pauseAndResumeKeepsTheOriginalLifecycle() throws {
        var tracker = try Self.tracker([
            .start("13:20:00.000", "0x1|I/AAA.01", variant: "audio-alac-stereo-88200-24"),
            .report("13:20:18.000", "0x1|I/AAA.01", rate: 88_200, depth: 24)
        ])
        let first = try #require(Self.evidence(tracker, track: "t", start: "13:20:18.000"))
        tracker.attribute(first.lifecycle, to: "t")
        // Music logs the format again when playback resumes; the anchor no longer matters.
        tracker.ingest(try Self.events([.report("13:25:00.000", "0x1|I/AAA.01", rate: 88_200, depth: 24)]))
        let resumed = try #require(Self.evidence(tracker, track: "t", start: "13:24:30.000"))
        #expect(resumed.report.depth == 24)
        #expect(resumed.since == Self.date("13:20:18.000"))
    }

    @Test func resumeAfterLaunchMatchesTheReportLoggedAtTheResume() throws {
        // The app started while the track was paused: its first report is long gone, the resume report is not.
        let tracker = try Self.tracker([.report("13:25:00.000", "0x1|I/AAA.01", rate: 88_200, depth: 24)])
        #expect(Self.evidence(tracker, track: "t", start: "13:23:20.000") == nil)
        #expect(Self.evidence(tracker, track: "t", start: "13:23:20.000", resumedAt: "13:25:01.200")?.report.depth == 24)
    }

    // Captured 2026-11-26: Back pressed twice. The first press restarts the 24-bit track (12:24:17.6),
    // the second goes to the previous, 16-bit track (12:24:19.3). Music showed the new track from 12:24:18.6.
    private static let backTwice: [Line] = [
        .start("12:24:11.269", "0x7b0000a000|I/AAA.01", variant: "audio-alac-stereo-44100-24"),
        .report("12:24:11.309", "0x7b0000a000|I/AAA.01", rate: 44_100, depth: 24),
        .start("12:24:17.647", "0x7b0000a000|I/AAA.01", variant: "audio-alac-stereo-44100-24"),
        .report("12:24:17.683", "0x7b0000a000|I/AAA.01", rate: 44_100, depth: 24),
        .start("12:24:19.263", "0x7b0000b000|I/BBB.01"),
        .report("12:24:19.297", "0x7b0000b000|I/BBB.01", rate: 44_100, depth: 16)
    ]

    @Test func backTwiceUsesWhatIsKnownAboutThePreviousTracksLifecycle() throws {
        var tracker = try Self.tracker(Array(Self.backTwice.prefix(4)))
        let first = try #require(Self.evidence(tracker, track: "old", start: "12:24:11.300"))
        #expect(first.report.depth == 24)
        #expect(first.attributable)
        tracker.attribute(first.lifecycle, to: "old")
        // Music shows the new track 0.7 s before its item reports: nothing is borrowed from the old one.
        #expect(Self.evidence(tracker, track: "new", start: "12:24:18.600") == nil)
        tracker.ingest(try Self.events(Array(Self.backTwice.suffix(2))))
        // If Music's scripting interface still shows the restarted old track when the new item reports,
        // the old track's own report, logged at the restart, is nearer its start than the new item's.
        #expect(Self.evidence(tracker, track: "old", start: "12:24:17.600")?.report.depth == 24)
        #expect(Self.evidence(tracker, track: "old", start: "12:24:17.600")?.lifecycle.contains("AAA.01") == true)
        let back = try #require(Self.evidence(tracker, track: "new", start: "12:24:18.600"))
        #expect(back.report.depth == 16)
        #expect(back.lifecycle.contains("BBB.01"))
        tracker.attribute(back.lifecycle, to: "new")
        #expect(Self.evidence(tracker, track: "old", start: "12:24:17.600")?.report.depth == 24)
    }

    @Test func replayOfTheSameTrackMovesToItsNewLifecycle() throws {
        // Repeat-one: the track plays again as a new queue item with its own lifecycle.
        var tracker = try Self.tracker([
            .start("13:00:00.000", "0x1|I/AAA.01"),
            .report("13:00:00.040", "0x1|I/AAA.01", rate: 44_100, depth: 16),
            .start("13:03:40.000", "0x2|I/AAA.02"),
            .report("13:04:00.020", "0x2|I/AAA.02", rate: 44_100, depth: 16)
        ])
        tracker.attribute("<0x1|I/AAA.01>", to: "t")
        let replay = try #require(Self.evidence(tracker, track: "t", start: "13:04:00.050"))
        #expect(replay.lifecycle == "<0x2|I/AAA.02>")
        #expect(replay.since == Self.date("13:04:00.020"))
        // Before the position restarts, the first lifecycle is still the track's evidence.
        #expect(Self.evidence(tracker, track: "t", start: "13:00:00.050")?.lifecycle == "<0x1|I/AAA.01>")
    }

    @Test func competingLifecyclesThatAgreeOnDepthPublishWithoutBeingAttributed() throws {
        // Captured 2026-11-26 12:26: a restart and the previous track 0.4 s apart in estimate, both 16-bit.
        let tracker = try Self.tracker([
            .report("12:26:01.515", "0x7b0000c000|I/CCC.01", rate: 44_100, depth: 16),
            .report("12:26:02.072", "0x7b0000d000|I/DDD.01", rate: 44_100, depth: 16)
        ])
        let back = try #require(Self.evidence(tracker, track: "t", start: "12:26:01.700"))
        #expect(back.report.depth == 16)
        #expect(!back.attributable)
    }

    @Test func itemStartedEarlyIsAcceptedOnceItsReportArrivesAtTheBoundary() throws {
        // Captured 2026-11-26: the next item's lifecycle started at 12:24:22 but it reported, and Music
        // showed it as current, only at 12:24:36.
        let lines: [Line] = [
            .start("12:24:19.263", "0x7b0000b000|I/BBB.01"),
            .report("12:24:19.297", "0x7b0000b000|I/BBB.01", rate: 44_100, depth: 16),
            .start("12:24:22.076", "0x7b0000e000|I/AAA.02", variant: "audio-alac-stereo-44100-24"),
            .report("12:24:36.271", "0x7b0000e000|I/AAA.02", rate: 44_100, depth: 24)
        ]
        var tracker = try Self.tracker(Array(lines.dropLast()))
        tracker.attribute("<0x7b0000b000|I/BBB.01>", to: "previous")
        #expect(Self.evidence(tracker, track: "next", start: "12:24:36.000") == nil)
        // The buffered variant was already known 14 s before the boundary.
        let upcoming = try #require(tracker.upcoming(now: Self.date("12:24:30.000")))
        #expect(upcoming.stage == .prebuffered)
        #expect(upcoming.rate == 44_100)
        #expect(upcoming.depth == 24)
        #expect(!upcoming.changesCurrentItem)
        tracker.ingest(try Self.events([lines[3]]))
        #expect(Self.evidence(tracker, track: "next", start: "12:24:36.000")?.report.depth == 24)
        #expect(tracker.upcoming(now: Self.date("12:24:40.000")) == nil)
    }

    // Captured 2026-11-29: a hi-res track began at 48 kHz, then Music buffered and switched to 192 kHz.
    private static let renditionChange: [Line] = [
        .queued("10:21:40.000", "0x7bb5132300|I/ZCX.01", variant: "audio-alac-stereo-192000-24"),
        .start("10:24:20.000", "0x7bb5132300|I/ZCX.01", variant: "audio-alac-stereo-48000-24"),
        .report("10:24:44.840", "0x7bb5132300|I/ZCX.01", rate: 48_000, depth: 24),
        .start("10:24:52.030", "0x7bb5132300|I/ZCX.01", variant: "audio-alac-stereo-192000-24"),
        .report("10:24:58.750", "0x7bb5132300|I/ZCX.01", rate: 192_000, depth: 24)
    ]

    @Test func changeOfRenditionInsideATrackMovesTheFormatBoundary() throws {
        var tracker = try Self.tracker(Array(Self.renditionChange.prefix(3)))
        let first = try #require(Self.evidence(tracker, track: "t", start: "10:24:44.900"))
        #expect(first.report.rate == 48_000)
        #expect(first.since == Self.date("10:24:44.840"))
        tracker.attribute(first.lifecycle, to: "t")
        // Music buffers the better rendition; the track is still rendering the first one.
        tracker.ingest(try Self.events([Self.renditionChange[3]]))
        let buffering = try #require(tracker.upcoming(now: Self.date("10:24:55.000")))
        #expect(buffering.stage == .prebuffered)
        #expect(buffering.rate == 192_000)
        #expect(buffering.changesCurrentItem)
        #expect(Self.evidence(tracker, track: "t", start: "10:24:44.900")?.report.rate == 48_000)
        // Its report is a new format boundary for the same track.
        tracker.ingest(try Self.events([Self.renditionChange[4]]))
        let changed = try #require(Self.evidence(tracker, track: "t", start: "10:24:44.900"))
        #expect(changed.report.rate == 192_000)
        #expect(changed.since == Self.date("10:24:58.750"))
        #expect(tracker.upcoming(now: Self.date("10:25:00.000")) == nil)
    }

    @Test func skipAnchorIgnoresStalePreviousTrackPosition() {
        let previousSampleAt = Self.date("13:34:28.500")
        let skipObservedAt = Self.date("13:34:28.700")
        var anchor = MusicPlaybackLogAnchor()
        anchor.observe(
            Playback(state: .playing, trackID: "old", position: 47, file: nil, reportedRate: 44_100),
            at: previousSampleAt
        )
        // Music shows the new track before it resets the position.
        anchor.observe(
            Playback(state: .playing, trackID: "new", position: 47.2, file: nil, reportedRate: 44_100),
            at: skipObservedAt
        )
        let estimate = anchor.startedAt(for: "new") ?? .distantPast
        #expect(estimate == previousSampleAt)
        #expect(abs(estimate.timeIntervalSince(Self.date("13:34:28.661"))) < 2)
        // A track picked after a pause may really be that far in: the cap applies to uninterrupted playback only.
        var resumed = MusicPlaybackLogAnchor()
        resumed.observe(
            Playback(state: .playing, trackID: "old", position: 47, file: nil, reportedRate: 44_100),
            at: previousSampleAt
        )
        resumed.observe(Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil), at: skipObservedAt)
        resumed.observe(
            Playback(state: .playing, trackID: "new", position: 47.2, file: nil, reportedRate: 44_100),
            at: skipObservedAt.addingTimeInterval(60)
        )
        #expect(resumed.startedAt(for: "new") == skipObservedAt.addingTimeInterval(60 - 47.2))
    }
}
