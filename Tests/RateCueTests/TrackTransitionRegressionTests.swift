// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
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
        /// One of Music's transport commands, as its window logs it: `skipNext` or `goBack`.
        case command(String, String)
        /// One of Music's transport commands, as its player logs it: `skipNext`, `skipPrevious` or
        /// `setPosition`.
        case player(String, String)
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
            case let .command(time, name):
                ["timestamp": "2026-11-25 \(time)-0700", "eventMessage": "play> cmd> \(name) command"]
            case let .player(time, name):
                ["timestamp": "2026-11-25 \(time)-0700", "eventMessage": "play> mpc> cmd> \(name)"]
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

    @Test func aTrackThatBeginsRightAfterAResumeKeepsItsReport() throws {
        // Made up: Music plays on in the last moments of a track, and the next one reports 0.22 s after the resumed one did.
        // RateCue notes the resume as its look comes back, and then the next one's report is the nearer of the two.
        var tracker = try Self.tracker([
            .start("13:20:00.000", "0x1|I/AAA.01"),
            .report("13:20:00.040", "0x1|I/AAA.01", rate: 44_100, depth: 24)
        ])
        let first = try #require(Self.evidence(tracker, track: "one", start: "13:20:00.000"))
        tracker.attribute(first.lifecycle, to: "one")
        tracker.ingest(try Self.events([
            .report("13:25:00.010", "0x1|I/AAA.01", rate: 44_100, depth: 24),
            .report("13:25:00.230", "0x2|I/AAB.01", rate: 96_000, depth: 24)
        ]))
        // Music still shows the track that was resumed, and that one has its own report.
        let still = try #require(Self.evidence(tracker, track: "one", start: "13:20:00.000", resumedAt: "13:25:00.150"))
        #expect(still.report.rate == 44_100)
        // So the other report is there for the next track, when Music shows it.
        let next = try #require(Self.evidence(tracker, track: "two", start: "13:25:00.200"))
        #expect(next.report.rate == 96_000)
        #expect(next.attributable)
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

    // MARK: - Captured 2026-12-04 on macOS 27.2, the session that led to 0.3.0

    // The first track after a restart of the Mac. Music began it as lossy AAC at 48 kHz, switched the item
    // to 48 kHz / 24-bit and then to 192 kHz / 24-bit, and rendered 192 kHz eight seconds in. Its
    // scripting track rate read 48 kHz for as long as the track played. The track was then started again.
    private static let coldStart: [Line] = [
        .queued("10:34:17.309", "0x7b10000000|I/FHX.01", variant: "audio-stereo-256"),
        .start("10:34:18.016", "0x7b10000000|I/FHX.01", variant: "audio-stereo-256"),
        .render("10:34:18.016", "0x7b10000000|I/FHX.01"),
        .report("10:34:18.152", "0x7b10000000|I/FHX.01", rate: 48_000, depth: 0),
        .queued("10:34:18.344", "0x7b10000000|I/FHX.01", variant: "audio-alac-stereo-48000-24"),
        .start("10:34:19.324", "0x7b10000000|I/FHX.01", variant: "audio-alac-stereo-48000-24"),
        .render("10:34:19.324", "0x7b10000000|I/FHX.01"),
        .queued("10:34:19.606", "0x7b10000000|I/FHX.01", variant: "audio-alac-stereo-192000-24"),
        .start("10:34:20.126", "0x7b10000000|I/FHX.01", variant: "audio-alac-stereo-192000-24"),
        .render("10:34:20.126", "0x7b10000000|I/FHX.01"),
        .report("10:34:26.120", "0x7b10000000|I/FHX.01", rate: 192_000, depth: 24),
        .render("10:34:47.671", "0x7b10000000|I/FHX.01"),
        .render("10:34:47.681", "0x7b10000000|I/FHX.01"),
        .report("10:34:47.713", "0x7b10000000|I/FHX.01", rate: 48_000, depth: 0),
        .report("10:34:54.888", "0x7b10000000|I/FHX.01", rate: 192_000, depth: 24)
    ]

    @Test func trackThatStepsUpAfterAColdStartIsFollowedThoughMusicsTrackRateStays() throws {
        var tracker = try Self.tracker(Array(Self.coldStart.prefix(4)))
        let opening = try #require(Self.evidence(tracker, track: "first", start: "10:34:18.100"))
        #expect(opening.report.rate == 48_000)
        #expect(opening.report.depth == nil)
        #expect(opening.corroborated)
        #expect(opening.agrees(withTrackRate: 48_000))
        tracker.attribute(opening.lifecycle, to: "first")

        // An item never confirmed for the track is not followed to a rate Music's track rate does not give.
        var unvouched = tracker
        unvouched.ingest(try Self.events(Array(Self.coldStart[4..<11])))
        let stranger = try #require(Self.evidence(unvouched, track: "first", start: "10:34:18.100"))
        #expect(stranger.report.rate == 192_000)
        #expect(!stranger.agrees(withTrackRate: 48_000))

        // Confirmed once with Music's track rate in agreement, it is.
        tracker.noteRateAgreement(opening.lifecycle, trackID: "first", trackRate: 48_000)
        tracker.ingest(try Self.events(Array(Self.coldStart[4..<10])))
        let switching = try #require(Self.evidence(tracker, track: "first", start: "10:34:18.100"))
        #expect(switching.report.depth == nil)
        #expect(switching.corroborated)
        tracker.ingest(try Self.events([Self.coldStart[10]]))
        let steppedUp = try #require(Self.evidence(tracker, track: "first", start: "10:34:18.100"))
        #expect(steppedUp.report.rate == 192_000)
        #expect(steppedUp.report.depth == 24)
        #expect(steppedUp.since == Self.date("10:34:26.120"))
        #expect(steppedUp.corroborated)
        #expect(steppedUp.agrees(withTrackRate: 48_000))

        // Started again, the lossy opening has no record of a switch back and is not confirmed; the
        // 192 kHz rendition that follows is.
        tracker.ingest(try Self.events(Array(Self.coldStart[11..<14])))
        let restarted = try #require(Self.evidence(tracker, track: "first", start: "10:34:18.100"))
        #expect(restarted.report.depth == nil)
        #expect(!restarted.corroborated)
        tracker.ingest(try Self.events([Self.coldStart[14]]))
        let again = try #require(Self.evidence(tracker, track: "first", start: "10:34:18.100"))
        #expect(again.corroborated)
        #expect(again.agrees(withTrackRate: 48_000))
    }

    // Back to a 44.1 kHz track, a seek to near its end, and the 96 kHz track after it. Music had queued
    // that track again after the step back, and logged its buffering 16 s ahead without naming a variant.
    private static let bufferedWithoutAVariant: [Line] = [
        .command("11:33:22.037", "goBack"),
        .queued("11:33:22.401", "0x7b382ddc00|I/JKQ.01", variant: "audio-alac-stereo-44100-16"),
        .start("11:33:22.683", "0x7b382ddc00|I/JKQ.01"),
        .render("11:33:22.683", "0x7b382ddc00|I/JKQ.01"),
        .report("11:33:22.721", "0x7b382ddc00|I/JKQ.01", rate: 44_100, depth: 16),
        .queued("11:33:22.744", "0x7b2aa0c000|I/ZFY.04", variant: "audio-alac-stereo-96000-24"),
        .queued("11:33:22.751", "0x7b39240e00|I/RWB.01", variant: "audio-alac-stereo-44100-16"),
        .render("11:33:33.512", "0x7b382ddc00|I/JKQ.01"),
        .report("11:33:33.556", "0x7b382ddc00|I/JKQ.01", rate: 44_100, depth: 16),
        .render("11:33:33.618", "0x7b2aa0c000|I/ZFY.04"),
        .report("11:33:49.950", "0x7b2aa0c000|I/ZFY.04", rate: 96_000, depth: 24),
        .report("11:33:49.951", "0x7b2aa0c000|I/ZFY.04", rate: 96_000, depth: 24)
    ]

    @Test func nextTrackBufferedWithoutANamedVariantArmsSwitchAhead() throws {
        var tracker = try Self.tracker(Array(Self.bufferedWithoutAVariant.prefix(9)))
        tracker.attribute("<0x7b382ddc00|I/JKQ.01>", to: "ending")
        // Queued only, the next track cannot be switched ahead of: that needs the start of its buffering.
        #expect(tracker.upcoming(now: Self.date("11:33:33.600"))?.stage == .queued)
        tracker.ingest(try Self.events([Self.bufferedWithoutAVariant[9]]))
        let upcoming = try #require(tracker.upcoming(now: Self.date("11:33:48.000")))
        #expect(upcoming.stage == .prebuffered)
        #expect(upcoming.lifecycle == "<0x7b2aa0c000|I/ZFY.04>")
        #expect(upcoming.rate == 96_000)
        #expect(upcoming.depth == 24)
        #expect(upcoming.since == Self.date("11:33:33.618"))
        #expect(!upcoming.changesCurrentItem)
        // The seek ordered the playing item's rendering again, which announces nothing.
        #expect(Self.evidence(tracker, track: "ending", start: "11:33:22.700")?.report.rate == 44_100)

        tracker.ingest(try Self.events(Array(Self.bufferedWithoutAVariant.suffix(2))))
        #expect(tracker.firstReport(of: upcoming.lifecycle)?.rate == upcoming.rate)
        #expect(tracker.firstReport(of: upcoming.lifecycle)?.depth == upcoming.depth)
        let next = try #require(Self.evidence(tracker, track: "next", start: "11:33:49.900"))
        #expect(next.report.rate == 96_000)
        #expect(next.corroborated)
        // Music queued the track after it at the same time and nothing since: once it has had two
        // seconds to queue something else, that track is next.
        #expect(tracker.upcoming(now: Self.date("11:33:51.000")) == nil)
        #expect(tracker.upcoming(now: Self.date("11:33:53.000"))?.lifecycle == "<0x7b39240e00|I/RWB.01>")
    }

    // A skip from a 44.1 kHz track to a 192 kHz one, a step back that restarted it, and a second step
    // back that went to the 44.1 kHz track before it.
    private static let skipThenBackTwice: [Line] = [
        .start("12:18:34.050", "0x7b30000100|I/UBP.01"),
        .report("12:18:34.087", "0x7b30000100|I/UBP.01", rate: 44_100, depth: 16),
        .queued("12:18:34.543", "0x7b30000200|I/CMP.01", variant: "audio-alac-stereo-192000-24"),
        .command("12:18:41.637", "skipNext"),
        .start("12:18:41.847", "0x7b30000200|I/CMP.01", variant: "audio-alac-stereo-192000-24"),
        .render("12:18:41.847", "0x7b30000200|I/CMP.01"),
        .report("12:18:42.807", "0x7b30000200|I/CMP.01", rate: 192_000, depth: 24),
        .queued("12:18:43.368", "0x7b30000300|I/MDN.01", variant: "audio-alac-stereo-44100-16"),
        .command("12:19:19.213", "goBack"),
        .start("12:19:19.452", "0x7b30000200|I/CMP.01", variant: "audio-alac-stereo-192000-24"),
        .render("12:19:19.452", "0x7b30000200|I/CMP.01"),
        .report("12:19:19.497", "0x7b30000200|I/CMP.01", rate: 192_000, depth: 24),
        .command("12:19:20.637", "goBack"),
        .queued("12:19:21.159", "0x7b30000400|I/CPN.01", variant: "audio-alac-stereo-44100-16"),
        .start("12:19:21.478", "0x7b30000400|I/CPN.01"),
        .render("12:19:21.478", "0x7b30000400|I/CPN.01"),
        .report("12:19:22.130", "0x7b30000400|I/CPN.01", rate: 44_100, depth: 16),
        .queued("12:19:22.160", "0x7b30000300|I/MDN.01", variant: "audio-alac-stereo-44100-16"),
        .queued("12:19:22.169", "0x7b30000500|I/CMP.02", variant: "audio-alac-stereo-192000-24")
    ]

    /// A moment at which the app considers a write on one of Music's commands: which command, what the
    /// tracker then expected next, and whether the record that prompted it was for an item just made.
    private struct CommandWrite {
        let at: Date
        let command: MusicDecoderEvent.Kind
        let upcoming: DecoderLifecycleTracker.Upcoming?
        let new: Bool
        var origin = TransportCommandWatch.Origin.window
    }

    /// Replays records in order, as the app takes them from the stream.
    private static func commandWrites(_ lines: [Line]) throws -> [CommandWrite] {
        var tracker = DecoderLifecycleTracker()
        var stepBack = StepBackWatch()
        var commands = TransportCommandWatch()
        var stepBackOrigin = TransportCommandWatch.Origin.window
        var writes: [CommandWrite] = []
        for event in try events(lines) {
            let taken = tracker.ingest(event)
            let now = event.at.timeIntervalSinceReferenceDate
            if event.kind == .skipRequested || event.kind == .backRequested {
                // The second of Music's two records of one command starts nothing.
                if let origin = commands.origin(of: event) {
                    if event.kind == .skipRequested {
                        writes.append(CommandWrite(
                            at: event.at, command: .skipRequested, upcoming: tracker.upcoming(now: event.at),
                            new: false, origin: origin
                        ))
                    } else {
                        stepBackOrigin = origin
                    }
                }
            }
            if stepBack.note(event, taken: taken, age: 0.002, now: now) != nil {
                writes.append(CommandWrite(
                    at: event.at, command: .backRequested, upcoming: tracker.upcoming(now: event.at),
                    new: tracker.isNewlyQueued(event.lifecycle), origin: stepBackOrigin
                ))
            }
        }
        return writes
    }

    @Test func skipIsWrittenFromTheFormatMusicQueuedBeforeTheTrackStarts() throws {
        let writes = try Self.commandWrites(Array(Self.skipThenBackTwice.prefix(8)))
        try #require(writes.count == 1)
        // Music logs the skip 210 ms before the item starts to buffer and 1.2 s before it first reports.
        #expect(writes[0].at == Self.date("12:18:41.637"))
        #expect(writes[0].command == .skipRequested)
        #expect(writes[0].upcoming?.stage == .queued)
        #expect(writes[0].upcoming?.lifecycle == "<0x7b30000200|I/CMP.01>")
        #expect(writes[0].upcoming?.rate == 192_000)
        #expect(writes[0].upcoming?.depth == 24)
        // The item then reports the format that was written.
        let tracker = try Self.tracker(Array(Self.skipThenBackTwice.prefix(8)))
        #expect(tracker.firstReport(of: "<0x7b30000200|I/CMP.01>")?.rate == 192_000)
        #expect(tracker.firstReport(of: "<0x7b30000200|I/CMP.01>")?.depth == 24)
    }

    @Test func stepBackIsWrittenWhenMusicQueuesTheTrackBeforeAndNotWhenItRestarts() throws {
        let writes = try Self.commandWrites(Self.skipThenBackTwice).filter { $0.command == .backRequested }
        // The first step back starts the same item again: no write. The second is written at the
        // variant selection of the new item, 319 ms before that item starts to buffer. The selections
        // Music logs once the item has started are for the tracks after it.
        try #require(writes.count == 1)
        #expect(writes[0].at == Self.date("12:19:21.159"))
        #expect(writes[0].new)
        #expect(writes[0].upcoming?.stage == .queued)
        #expect(writes[0].upcoming?.lifecycle == "<0x7b30000400|I/CPN.01>")
        #expect(writes[0].upcoming?.rate == 44_100)
        #expect(writes[0].upcoming?.depth == 16)
        let tracker = try Self.tracker(Self.skipThenBackTwice)
        #expect(tracker.firstReport(of: "<0x7b30000400|I/CPN.01>")?.rate == 44_100)
        #expect(tracker.upcoming(now: Self.date("12:19:23.000"))?.lifecycle == "<0x7b30000500|I/CMP.02>")

    }

    @Test func stepBackIsFollowedOnlyToTheSelectionThatComesStraightAfterIt() {
        var watch = StepBackWatch()
        func note(_ kind: MusicDecoderEvent.Kind, taken: Bool = true, age: TimeInterval = 0.002, at now: TimeInterval) -> TimeInterval? {
            watch.note(
                MusicDecoderEvent(kind: kind, lifecycle: kind == .backRequested || kind == .skipRequested ? "" : "<0x1|I/NEW.01>",
                                  at: Self.date("12:19:21.000"), rate: 44_100, depth: 16),
                taken: taken, age: age, now: now
            )
        }
        // In time, the selection is taken once, and with it the moment Music logged the command.
        let armed = note(.backRequested, taken: false, at: 300)
        let selection = note(.queued, at: 300.5)
        let repeated = note(.queued, at: 300.6)
        #expect(armed == nil)
        #expect(abs((selection ?? 0) - 299.998) < 0.000_001)
        #expect(repeated == nil)
        // A command record that arrived late, or a selection more than a second after the command, is
        // left to the decoder report.
        _ = note(.backRequested, taken: false, age: 0.4, at: 100)
        let afterLateRecord = note(.queued, at: 100.5)
        _ = note(.backRequested, taken: false, at: 200)
        let afterASecond = note(.queued, at: 201.5)
        #expect(afterLateRecord == nil)
        #expect(afterASecond == nil)
        // The item playing started again, a skip, or a lossy selection: the step back led nowhere new.
        for cancelling in [MusicDecoderEvent.Kind.reported, .prebuffered, .skipRequested, .queuedLossy] {
            _ = note(.backRequested, taken: false, at: 400)
            _ = note(cancelling, at: 400.2)
            let cancelled = note(.queued, at: 400.4)
            #expect(cancelled == nil)
        }
        // A video item's rendering order, which the tracker sets aside, cancels nothing.
        _ = note(.backRequested, taken: false, at: 500)
        _ = note(.orderedRendering, taken: false, at: 500.2)
        let throughVideo = note(.queued, at: 500.4)
        #expect(throughVideo != nil)
    }

    // After a step back Music queues the two tracks that follow, and when the nearer one starts it queues
    // nothing more. A skip from that one, two minutes later, goes to the track queued earlier.
    private static let skipAfterStepBack: [Line] = [
        .start("12:01:50.685", "0x7b40000100|I/YKU.01"),
        .report("12:01:50.727", "0x7b40000100|I/YKU.01", rate: 44_100, depth: 16),
        .queued("12:01:50.752", "0x7b40000200|I/GCH.01", variant: "audio-alac-stereo-44100-16"),
        .queued("12:01:50.760", "0x7b40000300|I/AAE.02", variant: "audio-alac-stereo-48000-24"),
        .command("12:01:56.920", "skipNext"),
        .render("12:01:57.122", "0x7b40000300|I/AAE.02"),
        .report("12:01:58.072", "0x7b40000300|I/AAE.02", rate: 48_000, depth: 24),
        .render("12:02:28.515", "0x7b40000300|I/AAE.02"),
        .report("12:02:28.555", "0x7b40000300|I/AAE.02", rate: 48_000, depth: 24),
        .command("12:02:51.953", "goBack"),
        .render("12:02:52.350", "0x7b40000300|I/AAE.02"),
        .report("12:02:52.385", "0x7b40000300|I/AAE.02", rate: 48_000, depth: 24),
        .command("12:03:46.226", "skipNext"),
        .render("12:03:46.499", "0x7b40000200|I/GCH.01"),
        .report("12:03:46.541", "0x7b40000200|I/GCH.01", rate: 44_100, depth: 16)
    ]

    @Test func skipAfterAStepBackGoesToTheTrackQueuedWhileTheOneBeforeWasPlaying() throws {
        let writes = try Self.commandWrites(Self.skipAfterStepBack)
        try #require(writes.count == 2)
        // The first skip goes to the nearer of the two tracks Music queued.
        #expect(writes[0].upcoming?.lifecycle == "<0x7b40000300|I/AAE.02>")
        #expect(writes[0].upcoming?.rate == 48_000)
        // The second goes to the other one. Music had queued nothing since the current track began, and
        // RateCue as it then was had nothing to write from: the device changed after the track started.
        #expect(writes[1].at == Self.date("12:03:46.226"))
        #expect(writes[1].command == .skipRequested)
        #expect(writes[1].upcoming?.stage == .queued)
        #expect(writes[1].upcoming?.lifecycle == "<0x7b40000200|I/GCH.01>")
        #expect(writes[1].upcoming?.rate == 44_100)
        #expect(writes[1].upcoming?.depth == 16)
        let tracker = try Self.tracker(Self.skipAfterStepBack)
        #expect(tracker.firstReport(of: "<0x7b40000200|I/GCH.01>")?.depth == 16)
        // Until Music has had a moment to queue what follows a new track, nothing earlier is assumed.
        let early = try Self.tracker(Array(Self.skipAfterStepBack.prefix(7)))
        #expect(early.upcoming(now: Self.date("12:01:58.500")) == nil)
        #expect(early.upcoming(now: Self.date("12:02:01.000"))?.lifecycle == "<0x7b40000200|I/GCH.01>")
    }

    // MARK: - Captured 2026-12-05 on macOS 27.2: commands from the iTunes Remote app on iOS

    // Skips and steps back made from the iTunes Remote app, between tracks at 44.1 kHz / 16-bit and
    // 96 kHz / 24-bit, and then one skip made in Music's window. Music's player logs every one of them.
    // Its window logs only the last. RateCue as it then was read the window's record alone, and the
    // device changed half a second or more into each of the six tracks of another format.
    private static let remoteCommands: [Line] = [
        .start("14:19:27.678", "0x74d6324e00|I/ETG.01"),
        .render("14:19:27.678", "0x74d6324e00|I/ETG.01"),
        .report("14:19:27.715", "0x74d6324e00|I/ETG.01", rate: 44_100, depth: 16),
        .queued("14:19:28.330", "0x74d0089c00|I/GUW.01", variant: "audio-alac-stereo-96000-24"),
        .player("14:19:39.791", "skipNext"),
        .start("14:19:39.983", "0x74d0089c00|I/GUW.01", variant: "audio-alac-stereo-96000-24"),
        .render("14:19:39.983", "0x74d0089c00|I/GUW.01"),
        .report("14:19:40.021", "0x74d0089c00|I/GUW.01", rate: 96_000, depth: 24),
        .queued("14:19:40.562", "0x74cefcdc00|I/TYO.01", variant: "audio-alac-stereo-44100-16"),
        // A step back that restarted the track playing. The player logs it as a change of position.
        .player("14:19:43.889", "setPosition 0.00"),
        .start("14:19:44.140", "0x74d0089c00|I/GUW.01", variant: "audio-alac-stereo-96000-24"),
        .render("14:19:44.140", "0x74d0089c00|I/GUW.01"),
        .report("14:19:44.178", "0x74d0089c00|I/GUW.01", rate: 96_000, depth: 24),
        .player("14:19:45.288", "skipPrevious"),
        .queued("14:19:45.648", "0x74d5fac000|I/VSY.01", variant: "audio-alac-stereo-44100-16"),
        .start("14:19:46.025", "0x74d5fac000|I/VSY.01"),
        .render("14:19:46.025", "0x74d5fac000|I/VSY.01"),
        .report("14:19:46.061", "0x74d5fac000|I/VSY.01", rate: 44_100, depth: 16),
        .queued("14:19:46.085", "0x74cefcdc00|I/TYO.01", variant: "audio-alac-stereo-44100-16"),
        .queued("14:19:46.096", "0x74ce6d8e00|I/GUW.02", variant: "audio-alac-stereo-96000-24"),
        .player("14:19:58.358", "skipNext"),
        .render("14:19:58.606", "0x74ce6d8e00|I/GUW.02"),
        .report("14:19:58.647", "0x74ce6d8e00|I/GUW.02", rate: 96_000, depth: 24),
        .player("14:20:05.657", "skipNext"),
        .render("14:20:05.867", "0x74cefcdc00|I/TYO.01"),
        .report("14:20:05.900", "0x74cefcdc00|I/TYO.01", rate: 44_100, depth: 16),
        .queued("14:20:06.349", "0x74d1bb5c00|I/HLZ.01", variant: "audio-alac-stereo-44100-16"),
        .player("14:20:10.628", "skipNext"),
        .render("14:20:10.835", "0x74d1bb5c00|I/HLZ.01"),
        .report("14:20:10.875", "0x74d1bb5c00|I/HLZ.01", rate: 44_100, depth: 16),
        .queued("14:20:11.779", "0x74cefcdc00|I/LVL.01", variant: "audio-alac-stereo-96000-24"),
        .player("14:20:17.440", "setPosition 0.00"),
        .render("14:20:17.812", "0x74d1bb5c00|I/HLZ.01"),
        .report("14:20:17.853", "0x74d1bb5c00|I/HLZ.01", rate: 44_100, depth: 16),
        .player("14:20:19.545", "skipPrevious"),
        .queued("14:20:19.898", "0x74d5faea00|I/FZJ.01", variant: "audio-alac-stereo-44100-16"),
        .start("14:20:20.310", "0x74d5faea00|I/FZJ.01"),
        .render("14:20:20.310", "0x74d5faea00|I/FZJ.01"),
        .report("14:20:20.350", "0x74d5faea00|I/FZJ.01", rate: 44_100, depth: 16),
        .queued("14:20:20.380", "0x74cefcdc00|I/LVL.01", variant: "audio-alac-stereo-96000-24"),
        .queued("14:20:20.387", "0x74d1bb4000|I/HLZ.02", variant: "audio-alac-stereo-44100-16"),
        .player("14:20:22.704", "skipPrevious"),
        .queued("14:20:23.117", "0x74d6324e00|I/NOB.01", variant: "audio-alac-stereo-96000-24"),
        .start("14:20:23.497", "0x74d6324e00|I/NOB.01", variant: "audio-alac-stereo-96000-24"),
        .render("14:20:23.497", "0x74d6324e00|I/NOB.01"),
        .report("14:20:23.542", "0x74d6324e00|I/NOB.01", rate: 96_000, depth: 24),
        .queued("14:20:23.570", "0x74d1bb4000|I/HLZ.02", variant: "audio-alac-stereo-44100-16"),
        .queued("14:20:23.581", "0x74d0089c00|I/FZJ.02", variant: "audio-alac-stereo-44100-16"),
        .player("14:20:26.151", "skipPrevious"),
        .queued("14:20:26.497", "0x74d4e6c000|I/ISD.01", variant: "audio-alac-stereo-44100-16"),
        .start("14:20:26.797", "0x74d4e6c000|I/ISD.01"),
        .render("14:20:26.797", "0x74d4e6c000|I/ISD.01"),
        .report("14:20:26.832", "0x74d4e6c000|I/ISD.01", rate: 44_100, depth: 16),
        .queued("14:20:26.852", "0x74d0089c00|I/FZJ.02", variant: "audio-alac-stereo-44100-16"),
        .queued("14:20:26.863", "0x74cefcdc00|I/NOB.02", variant: "audio-alac-stereo-96000-24"),
        // In Music's window: the window's record, and the player's in the same millisecond.
        .command("14:20:43.810", "skipNext"),
        .player("14:20:43.810", "skipNext"),
        .render("14:20:44.020", "0x74cefcdc00|I/NOB.02"),
        .report("14:20:44.932", "0x74cefcdc00|I/NOB.02", rate: 96_000, depth: 24)
    ]

    @Test func commandsFromOutsideMusicsWindowAreWrittenAheadLikeThoseMadeInIt() throws {
        let writes = try Self.commandWrites(Self.remoteCommands)
        // Ten commands came from the Remote app and one from the window. The two that restarted the
        // track playing are not read, and the window's skip, logged twice, is taken once.
        try #require(writes.count == 9)
        let expected: [(time: String, command: MusicDecoderEvent.Kind, item: String, rate: Int, depth: Int)] = [
            ("14:19:39.791", .skipRequested, "<0x74d0089c00|I/GUW.01>", 96_000, 24),
            ("14:19:45.648", .backRequested, "<0x74d5fac000|I/VSY.01>", 44_100, 16),
            ("14:19:58.358", .skipRequested, "<0x74ce6d8e00|I/GUW.02>", 96_000, 24),
            ("14:20:05.657", .skipRequested, "<0x74cefcdc00|I/TYO.01>", 44_100, 16),
            ("14:20:10.628", .skipRequested, "<0x74d1bb5c00|I/HLZ.01>", 44_100, 16),
            ("14:20:19.898", .backRequested, "<0x74d5faea00|I/FZJ.01>", 44_100, 16),
            ("14:20:23.117", .backRequested, "<0x74d6324e00|I/NOB.01>", 96_000, 24),
            ("14:20:26.497", .backRequested, "<0x74d4e6c000|I/ISD.01>", 44_100, 16),
            ("14:20:43.810", .skipRequested, "<0x74cefcdc00|I/NOB.02>", 96_000, 24)
        ]
        let tracker = try Self.tracker(Self.remoteCommands)
        for (index, (write, expected)) in zip(writes, expected).enumerated() {
            // A skip is written when Music logs it, a step back when Music selects the track before.
            #expect(write.at == Self.date(expected.time))
            #expect(write.command == expected.command)
            // Only the last command was made in Music's window.
            #expect(write.origin == (index == 8 ? .window : .elsewhere))
            #expect(write.upcoming?.lifecycle == expected.item)
            #expect(write.upcoming?.rate == expected.rate)
            #expect(write.upcoming?.depth == expected.depth)
            if expected.command == .backRequested {
                #expect(write.new)
                #expect(write.upcoming?.stage == .queued)
            }
            // The item then reports the format that was written, a fifth of a second or more later.
            let report = try #require(tracker.firstReport(of: expected.item))
            #expect(report.rate == expected.rate)
            #expect(report.depth == expected.depth)
            #expect(report.at.timeIntervalSince(write.at) > 0.2)
        }
    }

    @Test func skipMadeInMusicsWindowIsTakenOnceThoughMusicLogsItTwice() throws {
        // From the last step back on: the Remote app's step back, then the skip made in the window.
        let writes = try Self.commandWrites(Array(Self.remoteCommands.suffix(11)))
        try #require(writes.count == 2)
        #expect(writes[0].command == .backRequested)
        #expect(writes[0].origin == .elsewhere)
        // The window's skip goes to the nearer of the two tracks Music queued after the step back.
        #expect(writes[1].at == Self.date("14:20:43.810"))
        #expect(writes[1].command == .skipRequested)
        #expect(writes[1].origin == .window)
        #expect(writes[1].upcoming?.lifecycle == "<0x74cefcdc00|I/NOB.02>")
        #expect(writes[1].upcoming?.rate == 96_000)
        // Read without the pairing, the same records would be two skips.
        let skips = try Self.events(Array(Self.remoteCommands.suffix(11))).filter { $0.kind == .skipRequested }
        #expect(skips.map(\.fromPlayer) == [false, true])
    }

    // The first skips from the Remote app with a build that read the player's record, on the same day.
    // After a step back Music selects a variant for two items within some ten milliseconds: the item it
    // has just made for the track it left, and the item after that, which it had queued before. In the
    // session above it logged the new one second. Here it logged it first, RateCue as it then was took
    // the later one for the next track, and three skips forward changed the device late or wrongly.
    private static let stepBacksThenSkips: [Line] = [
        .render("15:08:05.778", "0x74ce73ea00|I/MFG.01"),
        .report("15:08:05.810", "0x74ce73ea00|I/MFG.01", rate: 44_100, depth: 16),
        .queued("15:08:06.317", "0x74cbbf5c00|I/YHH.01", variant: "audio-alac-stereo-44100-24"),
        .player("15:08:09.106", "skipPrevious"),
        .queued("15:08:09.558", "0x74d0062a00|I/BIE.01", variant: "audio-alac-stereo-96000-24"),
        .start("15:08:09.889", "0x74d0062a00|I/BIE.01", variant: "audio-alac-stereo-96000-24"),
        .render("15:08:09.889", "0x74d0062a00|I/BIE.01"),
        .report("15:08:10.537", "0x74d0062a00|I/BIE.01", rate: 96_000, depth: 24),
        .queued("15:08:10.565", "0x74d4f20e00|I/MFG.02", variant: "audio-alac-stereo-44100-16"),
        .queued("15:08:10.573", "0x74cbbf5c00|I/YHH.01", variant: "audio-alac-stereo-44100-24"),
        .player("15:08:12.176", "skipPrevious"),
        .queued("15:08:12.532", "0x74d5fac000|I/OWY.01", variant: "audio-alac-stereo-44100-16"),
        .start("15:08:12.883", "0x74d5fac000|I/OWY.01"),
        .render("15:08:12.883", "0x74d5fac000|I/OWY.01"),
        .report("15:08:13.512", "0x74d5fac000|I/OWY.01", rate: 44_100, depth: 16),
        // New, and logged first: the track just left, at 96 kHz. Then the one after it, selected again.
        .queued("15:08:13.537", "0x74d4e6ce00|I/BIE.02", variant: "audio-alac-stereo-96000-24"),
        .queued("15:08:13.546", "0x74d4f20e00|I/MFG.02", variant: "audio-alac-stereo-44100-16"),
        .player("15:08:16.103", "skipNext"),
        .start("15:08:16.302", "0x74d4e6ce00|I/BIE.02", variant: "audio-alac-stereo-96000-24"),
        .render("15:08:16.302", "0x74d4e6ce00|I/BIE.02"),
        .report("15:08:16.348", "0x74d4e6ce00|I/BIE.02", rate: 96_000, depth: 24),
        .player("15:08:19.629", "skipNext"),
        .render("15:08:19.863", "0x74d4f20e00|I/MFG.02"),
        .report("15:08:19.908", "0x74d4f20e00|I/MFG.02", rate: 44_100, depth: 16),
        .queued("15:08:20.373", "0x74d5fac000|I/PTE.01", variant: "audio-alac-stereo-44100-24"),
        .player("15:08:26.446", "setPosition 0.00"),
        .render("15:08:26.854", "0x74d4f20e00|I/MFG.02"),
        .report("15:08:26.896", "0x74d4f20e00|I/MFG.02", rate: 44_100, depth: 16),
        .player("15:08:27.146", "skipPrevious"),
        .queued("15:08:27.547", "0x74d5fadc00|I/PII.01", variant: "audio-alac-stereo-96000-24"),
        .start("15:08:27.902", "0x74d5fadc00|I/PII.01", variant: "audio-alac-stereo-96000-24"),
        .render("15:08:27.902", "0x74d5fadc00|I/PII.01"),
        .report("15:08:28.535", "0x74d5fadc00|I/PII.01", rate: 96_000, depth: 24),
        .queued("15:08:28.563", "0x74d4f20e00|I/MFG.03", variant: "audio-alac-stereo-44100-16"),
        .queued("15:08:28.572", "0x74d5fac000|I/PTE.01", variant: "audio-alac-stereo-44100-24"),
        // A pause and a resume from the Remote app.
        .start("15:08:45.956", "0x74d5fadc00|I/PII.01", variant: "audio-alac-stereo-96000-24"),
        .render("15:08:45.956", "0x74d5fadc00|I/PII.01"),
        .report("15:08:48.014", "0x74d5fadc00|I/PII.01", rate: 96_000, depth: 24),
        .player("15:08:57.793", "skipNext"),
        .start("15:08:58.000", "0x74d4f20e00|I/MFG.03"),
        .render("15:08:58.000", "0x74d4f20e00|I/MFG.03"),
        .report("15:08:58.968", "0x74d4f20e00|I/MFG.03", rate: 44_100, depth: 16)
    ]

    @Test func skipAfterAStepBackGoesToTheItemMusicMadeForTheTrackItLeftWhicheverItLogsFirst() throws {
        let writes = try Self.commandWrites(Self.stepBacksThenSkips)
        try #require(writes.count == 6)
        let expected: [(time: String, command: MusicDecoderEvent.Kind, item: String, rate: Int, depth: Int)] = [
            ("15:08:09.558", .backRequested, "<0x74d0062a00|I/BIE.01>", 96_000, 24),
            ("15:08:12.532", .backRequested, "<0x74d5fac000|I/OWY.01>", 44_100, 16),
            // Heard as a hiccup: RateCue took the 44.1 kHz item logged second, which the device already
            // had, wrote nothing, and changed the device half a second into the 96 kHz track.
            ("15:08:16.103", .skipRequested, "<0x74d4e6ce00|I/BIE.02>", 96_000, 24),
            // Nothing was queued after that track began, so the next is the other of the two.
            ("15:08:19.629", .skipRequested, "<0x74d4f20e00|I/MFG.02>", 44_100, 16),
            ("15:08:27.547", .backRequested, "<0x74d5fadc00|I/PII.01>", 96_000, 24),
            // Heard as a hiccup: RateCue wrote 44.1 kHz / 24-bit, the format of the item logged second,
            // and corrected it to 16-bit half a second into the track.
            ("15:08:57.793", .skipRequested, "<0x74d4f20e00|I/MFG.03>", 44_100, 16)
        ]
        let tracker = try Self.tracker(Self.stepBacksThenSkips)
        for (write, expected) in zip(writes, expected) {
            #expect(write.at == Self.date(expected.time))
            #expect(write.command == expected.command)
            #expect(write.origin == .elsewhere)
            #expect(write.upcoming?.stage == .queued)
            #expect(write.upcoming?.lifecycle == expected.item)
            #expect(write.upcoming?.rate == expected.rate)
            #expect(write.upcoming?.depth == expected.depth)
            let report = try #require(tracker.firstReport(of: expected.item))
            #expect(report.rate == expected.rate)
            #expect(report.depth == expected.depth)
        }
    }

    @Test func orderOfTheTwoItemsQueuedAfterAStepBackDoesNotDecideWhichIsNext() throws {
        // Up to the third step back, and the two selections that follow it, in the order Music logged
        // them and in the other order. Either way the item made since the track began is next, and the
        // one that was queued before and selected again is not.
        let lines = Array(Self.stepBacksThenSkips.prefix(35))
        let pair: [Line] = [
            .queued("15:08:28.563", "0x74d5fac000|I/PTE.01", variant: "audio-alac-stereo-44100-24"),
            .queued("15:08:28.572", "0x74d4f20e00|I/MFG.03", variant: "audio-alac-stereo-44100-16")
        ]
        for records in [lines, Array(lines.prefix(33)) + pair] {
            let tracker = try Self.tracker(records)
            let upcoming = try #require(tracker.upcoming(now: Self.date("15:08:57.793")))
            #expect(upcoming.stage == .queued)
            #expect(upcoming.lifecycle == "<0x74d4f20e00|I/MFG.03>")
            #expect(upcoming.rate == 44_100)
            #expect(upcoming.depth == 16)
        }
        // With no record of the earlier queueing, the two cannot be told apart, and the later one is
        // taken, as before: right when Music logs the new item second, wrong when it logs it first.
        let unknown = try Self.tracker(Array(lines.suffix(8)))
        #expect(unknown.upcoming(now: Self.date("15:08:57.793"))?.lifecycle == "<0x74d5fac000|I/PTE.01>")
    }

    // Two steps back from the Remote app 0.6 s apart, with the build that took the right queued item.
    // The item the first led to started after the second command. RateCue as it then was took that
    // start for the second command carried out, and changed the device 338 ms into the 24-bit track.
    private static let twoStepsBackInASecond: [Line] = [
        .start("15:23:41.705", "0x74d0030000|I/SQB.01"),
        .render("15:23:41.705", "0x74d0030000|I/SQB.01"),
        .report("15:23:41.744", "0x74d0030000|I/SQB.01", rate: 44_100, depth: 16),
        .queued("15:23:42.271", "0x74d4e6c000|I/YBT.01", variant: "audio-alac-stereo-44100-16"),
        .player("15:23:45.372", "setPosition 0.00"),
        .start("15:23:45.622", "0x74d0030000|I/SQB.01"),
        .render("15:23:45.622", "0x74d0030000|I/SQB.01"),
        .report("15:23:45.657", "0x74d0030000|I/SQB.01", rate: 44_100, depth: 16),
        .player("15:23:47.341", "skipPrevious"),
        .queued("15:23:47.684", "0x74d5fadc00|I/DNB.01", variant: "audio-alac-stereo-44100-16"),
        .player("15:23:47.965", "skipPrevious"),
        .start("15:23:48.073", "0x74d5fadc00|I/DNB.01"),
        .render("15:23:48.073", "0x74d5fadc00|I/DNB.01"),
        .report("15:23:48.118", "0x74d5fadc00|I/DNB.01", rate: 44_100, depth: 16),
        .queued("15:23:48.540", "0x74d4e6dc00|I/FVH.01", variant: "audio-alac-stereo-44100-24"),
        .start("15:23:48.838", "0x74d4e6dc00|I/FVH.01", variant: "audio-alac-stereo-44100-24"),
        .render("15:23:48.838", "0x74d4e6dc00|I/FVH.01"),
        .report("15:23:48.873", "0x74d4e6dc00|I/FVH.01", rate: 44_100, depth: 24),
        .queued("15:23:48.897", "0x74d0062a00|I/DNB.02", variant: "audio-alac-stereo-44100-16")
    ]

    @Test func secondOfTwoQuickStepsBackIsFollowedThroughTheStartOfTheFirstsItem() throws {
        let writes = try Self.commandWrites(Self.twoStepsBackInASecond)
        try #require(writes.count == 2)
        // The first step back leads to a track in the format the device has.
        #expect(writes[0].at == Self.date("15:23:47.684"))
        #expect(writes[0].upcoming?.lifecycle == "<0x74d5fadc00|I/DNB.01>")
        // The second leads one track further back, to a 24-bit one. Music selects it 575 ms after the
        // command and starts it 298 ms after that.
        #expect(writes[1].at == Self.date("15:23:48.540"))
        #expect(writes[1].command == .backRequested)
        #expect(writes[1].origin == .elsewhere)
        #expect(writes[1].new)
        #expect(writes[1].upcoming?.stage == .queued)
        #expect(writes[1].upcoming?.lifecycle == "<0x74d4e6dc00|I/FVH.01>")
        #expect(writes[1].upcoming?.rate == 44_100)
        #expect(writes[1].upcoming?.depth == 24)
        let tracker = try Self.tracker(Self.twoStepsBackInASecond)
        #expect(tracker.firstReport(of: "<0x74d4e6dc00|I/FVH.01>")?.depth == 24)
    }

    @Test func stepBackThePlayerLoggedIsNotEndedByAnItemStarting() {
        var watch = StepBackWatch()
        func note(
            _ kind: MusicDecoderEvent.Kind, player: Bool = false, taken: Bool = true, at now: TimeInterval
        ) -> TimeInterval? {
            let command = kind == .backRequested || kind == .skipRequested
            return watch.note(
                MusicDecoderEvent(
                    kind: kind, lifecycle: command ? "" : "<0x1|I/NEW.01>", at: Self.date("15:23:48.000"),
                    rate: 44_100, depth: 16, fromPlayer: player
                ),
                taken: taken, age: 0.002, now: now
            )
        }
        // The window's record alone may be a restart: the item playing starts again, and that ends it.
        _ = note(.backRequested, taken: false, at: 100)
        _ = note(.reported, at: 100.3)
        let afterRestart = note(.queued, at: 100.5)
        #expect(afterRestart == nil)
        // The player's record means Music goes to the item before. An item starting is the result of
        // an earlier command, and the selection that follows is still this command's.
        _ = note(.backRequested, player: true, taken: false, at: 200)
        _ = note(.prebuffered, at: 200.1)
        _ = note(.reported, at: 200.15)
        let afterStart = note(.queued, at: 200.575)
        #expect(abs((afterStart ?? 0) - 199.998) < 0.000_001)
        // In the window, both records come: the player's confirms the window's and keeps its time.
        _ = note(.backRequested, taken: false, at: 300)
        _ = note(.backRequested, player: true, taken: false, at: 300.000_8)
        _ = note(.reported, at: 300.1)
        let confirmed = note(.queued, at: 300.4)
        #expect(abs((confirmed ?? 0) - 299.998) < 0.000_001)
        // It still ends after a second, at a skip, and at a selection that is not lossless.
        _ = note(.backRequested, player: true, taken: false, at: 400)
        let late = note(.queued, at: 401.5)
        #expect(late == nil)
        for cancelling in [MusicDecoderEvent.Kind.skipRequested, .queuedLossy] {
            _ = note(.backRequested, player: true, taken: false, at: 500)
            _ = note(cancelling, at: 500.2)
            let cancelled = note(.queued, at: 500.4)
            #expect(cancelled == nil)
        }
        // And a later command from the window is again one that an item starting ends.
        _ = note(.backRequested, taken: false, at: 600)
        _ = note(.reported, at: 600.3)
        let windowAgain = note(.queued, at: 600.5)
        #expect(windowAgain == nil)
    }

    // Two steps back from the Remote app 0.6 s apart again, with the build that follows the second.
    // This time the first led to a 96 kHz track, and the item made for it never started. Music then
    // had the track left ready before the skip that followed, and started it 101 ms after that skip.
    private static let twoStepsBackAcrossAFormat: [Line] = [
        .queued("15:41:31.656", "0x74d6261c00|I/PUO.01", variant: "audio-alac-stereo-44100-16"),
        .render("15:41:44.616", "0x74d6261c00|I/PUO.01"),
        .report("15:41:45.547", "0x74d6261c00|I/PUO.01", rate: 44_100, depth: 16),
        .queued("15:41:46.156", "0x74cd628e00|I/LRD.01", variant: "audio-alac-stereo-44100-16"),
        .player("15:41:48.393", "skipPrevious"),
        .queued("15:41:48.779", "0x74cefcce00|I/ETI.01", variant: "audio-alac-stereo-96000-24"),
        .player("15:41:48.948", "skipPrevious"),
        .queued("15:41:49.732", "0x74ce42ce00|I/UCX.01", variant: "audio-alac-stereo-44100-16"),
        .start("15:41:50.010", "0x74ce42ce00|I/UCX.01"),
        .render("15:41:50.010", "0x74ce42ce00|I/UCX.01"),
        .report("15:41:50.049", "0x74ce42ce00|I/UCX.01", rate: 44_100, depth: 16),
        .queued("15:41:50.067", "0x74d0031c00|I/ETI.02", variant: "audio-alac-stereo-96000-24"),
        .render("15:41:52.442", "0x74d0031c00|I/ETI.02"),
        .player("15:41:52.678", "skipNext"),
        .report("15:41:52.779", "0x74d0031c00|I/ETI.02", rate: 96_000, depth: 24),
        .queued("15:41:52.879", "0x74ce42c000|I/PUO.02", variant: "audio-alac-stereo-44100-16")
    ]

    @Test func secondOfTwoQuickStepsBackIsFollowedWhenTheFirstsItemNeverStarts() throws {
        let writes = try Self.commandWrites(Self.twoStepsBackAcrossAFormat)
        try #require(writes.count == 3)
        // The first step back leads to a 96 kHz track, and the device is set for it.
        #expect(writes[0].at == Self.date("15:41:48.779"))
        #expect(writes[0].command == .backRequested)
        #expect(writes[0].new)
        #expect(writes[0].upcoming?.lifecycle == "<0x74cefcce00|I/ETI.01>")
        #expect(writes[0].upcoming?.rate == 96_000)
        // The second, 555 ms after the first, leads one track further back. Music selects it 784 ms
        // after the command and reports it playing 317 ms after that, which is less than the half
        // second the device takes. The app considers a write here; while the first one's is in
        // flight or standing it makes none, and the decoder report changes the device.
        #expect(writes[1].at == Self.date("15:41:49.732"))
        #expect(writes[1].command == .backRequested)
        #expect(writes[1].origin == .elsewhere)
        #expect(writes[1].new)
        #expect(writes[1].upcoming?.stage == .queued)
        #expect(writes[1].upcoming?.lifecycle == "<0x74ce42ce00|I/UCX.01>")
        #expect(writes[1].upcoming?.rate == 44_100)
        #expect(writes[1].upcoming?.depth == 16)
        // The skip forward goes to the item Music made for the track left, already ordered to render.
        #expect(writes[2].at == Self.date("15:41:52.678"))
        #expect(writes[2].command == .skipRequested)
        #expect(writes[2].upcoming?.lifecycle == "<0x74d0031c00|I/ETI.02>")
        #expect(writes[2].upcoming?.rate == 96_000)
        #expect(writes[2].upcoming?.depth == 24)
    }

    @Test func twoRecordsOfOneCommandAreToldFromTwoCommands() {
        func event(_ kind: MusicDecoderEvent.Kind, player: Bool, at seconds: TimeInterval) -> MusicDecoderEvent {
            MusicDecoderEvent(
                kind: kind, lifecycle: "", at: Self.date("14:20:43.000").addingTimeInterval(seconds), fromPlayer: player
            )
        }
        var watch = TransportCommandWatch()
        // In Music's window: the window's record, then the player's 0.8 ms later at most.
        #expect(watch.origin(of: event(.skipRequested, player: false, at: 0)) == .window)
        #expect(watch.origin(of: event(.skipRequested, player: true, at: 0.000_8)) == nil)
        // From outside it: the player's record alone, however soon the next command follows.
        #expect(watch.origin(of: event(.skipRequested, player: true, at: 0.01)) == .elsewhere)
        #expect(watch.origin(of: event(.skipRequested, player: true, at: 1)) == .elsewhere)
        #expect(watch.origin(of: event(.backRequested, player: true, at: 2)) == .elsewhere)
        // A step back in the window that restarts the track has no player record that is read, and the
        // next command is a new one.
        #expect(watch.origin(of: event(.backRequested, player: false, at: 3)) == .window)
        #expect(watch.origin(of: event(.backRequested, player: false, at: 4)) == .window)
        #expect(watch.origin(of: event(.backRequested, player: true, at: 4.000_5)) == nil)
        // The pair is of one kind and close together. A skip is not the second record of a step back.
        #expect(watch.origin(of: event(.backRequested, player: false, at: 5)) == .window)
        #expect(watch.origin(of: event(.skipRequested, player: true, at: 5.000_5)) == .elsewhere)
        #expect(watch.origin(of: event(.skipRequested, player: false, at: 6)) == .window)
        #expect(watch.origin(of: event(.skipRequested, player: true, at: 6.5)) == .elsewhere)
        // Should the player's record arrive first, the window's is still its pair.
        #expect(watch.origin(of: event(.skipRequested, player: true, at: 7)) == .elsewhere)
        #expect(watch.origin(of: event(.skipRequested, player: false, at: 7.000_3)) == nil)
        // Records that are not commands are none of its business.
        #expect(watch.origin(of: MusicDecoderEvent(kind: .reported, lifecycle: "<0x1|I/AAA.01>", at: Self.date("14:20:51.000"))) == nil)
        #expect(TransportCommandWatch.pairWindow < SkipSwitch.maximumCommandAge)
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
        // A track picked after a pause may really be that far in: it has begun since the one before was last seen.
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
