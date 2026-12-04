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
        /// One of Music's transport commands: `skipNext` or `goBack`.
        case command(String, String)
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
        tracker.noteRateAgreement(opening.lifecycle, trackID: "first")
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
    }

    /// Replays records in order, as the app takes them from the stream.
    private static func commandWrites(_ lines: [Line]) throws -> [CommandWrite] {
        var tracker = DecoderLifecycleTracker()
        var stepBack = StepBackWatch()
        var writes: [CommandWrite] = []
        for event in try events(lines) {
            let taken = tracker.ingest(event)
            let now = event.at.timeIntervalSinceReferenceDate
            if event.kind == .skipRequested {
                writes.append(CommandWrite(
                    at: event.at, command: .skipRequested, upcoming: tracker.upcoming(now: event.at), new: false
                ))
            }
            if stepBack.note(event, taken: taken, age: 0.002, now: now) != nil {
                writes.append(CommandWrite(
                    at: event.at, command: .backRequested, upcoming: tracker.upcoming(now: event.at),
                    new: tracker.isNewlyQueued(event.lifecycle)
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
