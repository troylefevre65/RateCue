// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import AppKit
import Foundation
import RateCueMCPCore
import RateCuePolicy
import Testing

/// A track Music plays as its Dolby Atmos mix: a stream that is not lossless, named in the stream's label
/// and by the codec in the decoder's report.
struct DolbyAtmosTests {
    private static let base = Date(timeIntervalSince1970: 1_797_000_000)

    private static func at(_ offset: TimeInterval) -> Date { base.addingTimeInterval(offset) }

    // Verbatim records from Music on macOS 27.2.1, captured 2026-12-10 on a MacBook Air playing through
    // its own speakers. They carry no track metadata. The first three are one item's: Music selected the
    // stream at 17:00:11.134, started buffering it at 17:00:11.554 and reported it at 17:00:11.602.
    private static let queuedRecord = "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
        + "fpfs_ReportVariantSwitchStart: [0x7c44444000]: <0x7c3b94aa00> I/IST.01: (244): starting switch up from "
        + "[<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 3):[0x7c43ba2a80] "
        + "[Peak/Avg 771234/770146] [AudioOnly] [AudioGroup audio-atmos-2768] [ec-3] [StableID 7eb4016ba...ad0db21]>]"
    private static let startRecord = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical][0x7c44444000|P/DN.2]: "
        + "<0x7c3b94aa00|I/IST.01>: (244): playback switches; startTime nan desiredRate is 1.000000 rate 0.000000 "
        + "at currentTime 0.000000 track 1 first image 0 Variant [<FigAlternate( 3):[0x7c43ba2a80] "
        + "[Peak/Avg 771234/770146] [AudioOnly] [AudioGroup audio-atmos-2768] [ec-3] [StableID 7eb4016ba...ad0db21]>]"
    private static let reportRecord = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7c44444000|P/DN.2]: <0x7c3b94aa00|I/IST.01>: [AudioFormat qc+3 is  decodable] [AudioChannels 16] "
        + "[Spatialization Eligible yes] [Client permits multi: yes, stereo: no] [Spatialization yes] "
        + "[StereoSpatialization no] [Rendition Multichannel] [SampleRate 48000] [BitDepth 0] [Immersive rendering no]"
    // An AAC item of the same session: Music fell back from the lossless stream to it.
    private static let aacQueuedRecord = "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
        + "fpfs_ReportVariantSwitchStart: [0x7c4308f800]: <0x7c39be2a00> I/KMV.01: (289): starting switch down from "
        + "[<FigAlternate( 1):[0x7c4587e300] [Peak/Avg 1020082/942631] [AudioOnly] "
        + "[AudioGroup audio-alac-stereo-44100-16] [alac] [StableID qbsiht1dc]>] to [<FigAlternate( 2):[0x7c43a28f00] "
        + "[Peak/Avg 136075/131234] [AudioOnly] [AudioGroup audio-stereo-128] [mp4a.40.2] [StableID 1kcic4x5m]>]"
    private static let aacReportRecord = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7c44444000|P/DN.2]: <0x7c3b542a00|I/VNX.01>: [AudioFormat qaac is  decodable] [AudioChannels 2] "
        + "[Spatialization Eligible yes] [Client permits multi: yes, stereo: no] [Spatialization no] "
        + "[StereoSpatialization no] [Rendition Stereo] [SampleRate 44100] [BitDepth 0] [Immersive rendering no]"

    private static let tag = "<0x7c3b94aa00|I/IST.01>"

    private static func atmosQueued(_ tag: String, _ offset: TimeInterval) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .queuedLossy, lifecycle: tag, at: at(offset), atmos: true)
    }

    private static func atmosBuffered(_ tag: String, _ offset: TimeInterval) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: tag, at: at(offset), atmos: true)
    }

    private static func atmosReported(_ tag: String, _ offset: TimeInterval) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .reported, lifecycle: tag, at: at(offset), rate: 48_000, atmos: true)
    }

    private static func lossyReported(_ tag: String, _ offset: TimeInterval) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .reported, lifecycle: tag, at: at(offset), rate: 48_000)
    }

    private static func reported(_ tag: String, _ offset: TimeInterval, _ rate: Int, _ depth: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .reported, lifecycle: tag, at: at(offset), rate: rate, depth: depth)
    }

    private static func queued(_ tag: String, _ offset: TimeInterval, _ rate: Int, _ depth: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .queued, lifecycle: tag, at: at(offset), rate: rate, depth: depth)
    }

    private static func prebuffered(_ tag: String, _ offset: TimeInterval, _ rate: Int, _ depth: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .prebuffered, lifecycle: tag, at: at(offset), rate: rate, depth: depth)
    }

    private static func evidence(_ events: [MusicDecoderEvent]) throws -> DecoderLifecycleTracker.Evidence {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(events)
        return try #require(tracker.evidence(trackID: "t", estimatedStart: at(20)))
    }

    @Test func parserReadsTheThreeRecordsOfADolbyAtmosItemAsMusicLoggedThem() {
        #expect(MusicDecoderEventParser.version >= 8)
        #expect(MusicDecoderEventParser.event(message: Self.queuedRecord, at: Self.base)
            == MusicDecoderEvent(kind: .queuedLossy, lifecycle: Self.tag, at: Self.base, atmos: true))
        #expect(MusicDecoderEventParser.event(message: Self.startRecord, at: Self.base)
            == MusicDecoderEvent(
                kind: .prebufferedLossy, lifecycle: Self.tag, at: Self.base, atmos: true, player: "P/DN.2", plays: true
            ))
        // The report gives the rate. Its zero bit depth is no depth, as for any stream that is not lossless.
        #expect(MusicDecoderEventParser.event(message: Self.reportRecord, at: Self.base)
            == MusicDecoderEvent(
                kind: .reported, lifecycle: Self.tag, at: Self.base, rate: 48_000, atmos: true, player: "P/DN.2"
            ))
    }

    @Test func anyOtherStreamThatIsNotLosslessStaysLossyWithNoName() {
        // The AAC item of the same session, as logged.
        #expect(MusicDecoderEventParser.event(message: Self.aacQueuedRecord, at: Self.base)
            == MusicDecoderEvent(kind: .queuedLossy, lifecycle: "<0x7c39be2a00|I/KMV.01>", at: Self.base))
        #expect(MusicDecoderEventParser.event(message: Self.aacReportRecord, at: Self.base)
            == MusicDecoderEvent(
                kind: .reported, lifecycle: "<0x7c3b542a00|I/VNX.01>", at: Self.base, rate: 44_100, player: "P/DN.2"
            ))

        // A label that is not the one seen: another codec beside the group, another group, no bit rate.
        for changed in [
            Self.queuedRecord.replacingOccurrences(of: "[ec-3]", with: "[mp4a.40.2]"),
            Self.queuedRecord.replacingOccurrences(of: "audio-atmos-2768", with: "audio-ec3-768"),
            Self.queuedRecord.replacingOccurrences(of: "audio-atmos-2768", with: "audio-atmos-"),
            Self.queuedRecord.replacingOccurrences(of: "audio-atmos-2768]", with: "audio-atmos-2768-x]")
        ] {
            #expect(MusicDecoderEventParser.event(message: changed, at: Self.base)
                == MusicDecoderEvent(kind: .queuedLossy, lifecycle: Self.tag, at: Self.base))
        }
        // The label counts where Music is switching to, not where it is switching from.
        let from = Self.aacQueuedRecord.replacingOccurrences(
            of: "[AudioGroup audio-alac-stereo-44100-16] [alac]", with: "[AudioGroup audio-atmos-2768] [ec-3]"
        )
        #expect(MusicDecoderEventParser.event(message: from, at: Self.base)?.atmos == false)

        // A report with another codec, or one that is not decodable, names nothing.
        for changed in [
            Self.reportRecord.replacingOccurrences(of: "qc+3", with: "qec3"),
            Self.reportRecord.replacingOccurrences(of: "qc+3", with: "ec+3"),
            Self.reportRecord.replacingOccurrences(of: "is  decodable", with: "is not decodable")
        ] {
            #expect(MusicDecoderEventParser.event(message: changed, at: Self.base)
                == MusicDecoderEvent(kind: .reported, lifecycle: Self.tag, at: Self.base, rate: 48_000, player: "P/DN.2"))
        }
        // A lossless depth beside the codec is a lossless report: only a stream with no depth can be one.
        let lossless = Self.reportRecord.replacingOccurrences(of: "[BitDepth 0]", with: "[BitDepth 24]")
        #expect(MusicDecoderEventParser.event(message: lossless, at: Self.base)
            == MusicDecoderEvent(
                kind: .reported, lifecycle: Self.tag, at: Self.base, rate: 48_000, depth: 24, player: "P/DN.2"
            ))
    }

    @Test func labelAndReportTogetherNameTheStream() throws {
        // The item as logged: selected, buffered, reported.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([
            try #require(MusicDecoderEventParser.event(message: Self.queuedRecord, at: Self.at(19.5))),
            try #require(MusicDecoderEventParser.event(message: Self.startRecord, at: Self.at(19.95))),
            try #require(MusicDecoderEventParser.event(message: Self.reportRecord, at: Self.at(20)))
        ])
        let logged = try #require(tracker.evidence(trackID: "t", estimatedStart: Self.at(20)))
        #expect(logged.corroborated)
        #expect(logged.selection == .dolbyAtmos)
        #expect(logged.dolbyAtmos)
        #expect(logged.dolbyAtmosDisagreement == nil)
        // What the switcher is given: the rate, and no depth to match.
        #expect(logged.report.rate == 48_000)
        #expect(logged.report.depth == nil)
        #expect(logged.statusText(time: "noon") == "decoder 48000 Hz, Dolby Atmos, at noon")
        #expect(tracker.lifecycles.first?.reportsDolbyAtmos == true)

        // Music names no stream at about one buffering start in six: the label it logged at queueing stands in.
        let queuedOnly = try Self.evidence([Self.atmosQueued("A", 19.5), Self.atmosReported("A", 20)])
        #expect(queuedOnly.corroborated)
        #expect(queuedOnly.dolbyAtmos)
    }

    @Test func recordsThatDisagreeAboutDolbyAtmosLeaveTheWordLossy() throws {
        // The label names another stream that is not lossless. Both say the rendition is lossy, so that
        // much is confirmed, and the name is not given.
        let plainLabel = MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: "A", at: Self.at(19))
        let codecOnly = try Self.evidence([plainLabel, Self.atmosReported("A", 20)])
        #expect(codecOnly.corroborated)
        #expect(codecOnly.selection == .lossy)
        #expect(!codecOnly.dolbyAtmos)
        #expect(codecOnly.statusText(time: "noon") == "decoder 48000 Hz, not lossless, at noon; shown as lossy: "
            + "the codec is Dolby Atmos's and the stream's label does not say Dolby Atmos")

        // The label says Dolby Atmos and the report's codec is not the one seen for it.
        let labelOnly = try Self.evidence([Self.atmosBuffered("A", 19), Self.lossyReported("A", 20)])
        #expect(labelOnly.corroborated)
        #expect(labelOnly.selection == .dolbyAtmos)
        #expect(!labelOnly.dolbyAtmos)
        #expect(labelOnly.statusText(time: "noon") == "decoder 48000 Hz, not lossless, at noon; shown as lossy: "
            + "the stream's label says Dolby Atmos and the report's codec is not the one RateCue knows for it")

        // A plain lossy item is as it was.
        let plain = try Self.evidence([plainLabel, Self.lossyReported("A", 20)])
        #expect(plain.corroborated)
        #expect(!plain.dolbyAtmos)
        #expect(plain.dolbyAtmosDisagreement == nil)
        #expect(plain.statusText(time: "noon") == "decoder 48000 Hz, not lossless, at noon")
    }

    @Test func aReportTheLabelDoesNotBackIsAnEstimateNamedByTheReport() throws {
        // The label was not seen: RateCue began to follow Music's log in the middle of the track.
        let unseen = try Self.evidence([Self.atmosReported("A", 20)])
        #expect(!unseen.corroborated)
        #expect(unseen.dolbyAtmos)
        #expect(unseen.statusText(time: "noon")
            == "decoder 48000 Hz, Dolby Atmos, at noon; shown as an estimate: the stream's label was not seen")
        #expect(UnconfirmedDecoderReport(trackID: "t", trackRate: 48_000, evidence: unseen)
            == UnconfirmedDecoderReport(trackID: "t", rate: 48_000, depth: nil, dolbyAtmos: true))

        // The label is of a lossless stream.
        let lossless = try Self.evidence([Self.prebuffered("A", 19, 48_000, 24), Self.atmosReported("A", 20)])
        #expect(!lossless.corroborated)
        #expect(lossless.dolbyAtmos)
        #expect(UnconfirmedDecoderReport(trackID: "t", trackRate: 48_000, evidence: lossless)?.dolbyAtmos == true)

        // A lossless report under a Dolby Atmos label is not a Dolby Atmos stream.
        let losslessReport = try Self.evidence([Self.atmosBuffered("A", 19), Self.reported("A", 20, 48_000, 24)])
        #expect(!losslessReport.corroborated)
        #expect(!losslessReport.dolbyAtmos)
        #expect(losslessReport.selectionText == "the stream's label says Dolby Atmos")
    }

    private static let playing = Playback(state: .playing, trackID: "t", position: nil, file: nil, reportedRate: 48_000)

    @MainActor
    @Test func theDisplayNamesDolbyAtmosWhereItWouldSayLossyAndShowsNoBitDepth() {
        let confirmed = FormatDisplay(
            verified: Format(), playback: Self.playing,
            decoder: DecoderConfirmation(trackID: "t", rate: 48_000, depth: nil, dolbyAtmos: true)
        )
        let title = confirmed.statusBarTitle(showRate: true, showDepth: true)
        #expect(confirmed.certainty == .decoderConfirmed)
        #expect(confirmed.lossy)
        #expect(confirmed.dolbyAtmos)
        #expect(confirmed.format == Format(rate: 48_000))
        #expect(title.string == "48 kHz / Dolby Atmos")
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemGreen)
        #expect(confirmed.statusBarTitle(showRate: false, showDepth: true).string == "Dolby Atmos")
        #expect(confirmed.statusBarTitle(showRate: true, showDepth: false).string == "48 kHz")
        #expect(confirmed.spokenLabel(showRate: true, showDepth: true, warning: false, arrow: nil, status: "")
            == "RateCue: 48 kHz / Dolby Atmos. Confirmed by Music's decoder.")

        // The report alone: an estimate, in amber.
        let estimate = FormatDisplay(
            verified: Format(), playback: Self.playing,
            decoderReport: UnconfirmedDecoderReport(trackID: "t", rate: 48_000, depth: nil, dolbyAtmos: true)
        )
        let amber = estimate.statusBarTitle(showRate: true, showDepth: true)
        #expect(estimate.certainty == .decoderReported)
        #expect(estimate.dolbyAtmos)
        #expect(amber.string == "≈48 kHz / Dolby Atmos")
        #expect(amber.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemOrange)

        // Any other lossy stream reads as before.
        let lossy = FormatDisplay(
            verified: Format(), playback: Self.playing, decoder: DecoderConfirmation(trackID: "t", rate: 48_000, depth: nil)
        )
        #expect(lossy.lossy)
        #expect(!lossy.dolbyAtmos)
        #expect(lossy.text() == "48 kHz / lossy")

        // A rendition with a bit depth is never one, whatever it is called.
        let lossless = FormatDisplay(
            verified: Format(), playback: Self.playing,
            decoder: DecoderConfirmation(trackID: "t", rate: 48_000, depth: 24, dolbyAtmos: true)
        )
        #expect(!lossless.dolbyAtmos)
        #expect(lossless.text() == "48 kHz / 24-bit")
        #expect(!UnconfirmedDecoderReport(trackID: "t", rate: 48_000, depth: 32, dolbyAtmos: true).dolbyAtmos)

        // Nothing but Music's decoder names it: a file Music describes as lossy is lossy.
        let kind = FormatDisplay(
            verified: Format(), playback: Self.playing, trackKind: TrackKindCue(trackID: "t", kind: "AAC audio file")
        )
        #expect(kind.lossy)
        #expect(!kind.dolbyAtmos)
    }

    @Test func upNextNamesADolbyAtmosItemAndGivesItNoRate() {
        // A lossless item is playing, and Music queues a Dolby Atmos item behind it.
        var tracker = DecoderLifecycleTracker()
        tracker.ingest([Self.prebuffered("A", 0, 44_100, 16), Self.reported("A", 1, 44_100, 16), Self.atmosQueued("B", 5)])
        let queued = tracker.upcomingDolbyAtmos(now: Self.at(10))
        #expect(queued == .init(stage: .queued, lifecycle: "B", since: Self.at(5), changesCurrentItem: false))
        #expect(queued?.text == "≈Dolby Atmos (queued)")
        // There is no rate to prepare a device for.
        #expect(tracker.upcoming(now: Self.at(10)) == nil)

        // Music starts buffering it, a few seconds before the track change.
        tracker.ingest(Self.atmosBuffered("B", 200))
        let buffered = tracker.upcomingDolbyAtmos(now: Self.at(201))
        #expect(buffered == .init(stage: .prebuffered, lifecycle: "B", since: Self.at(200), changesCurrentItem: false))
        #expect(buffered?.text == "Dolby Atmos (buffered)")
        #expect(tracker.upcoming(now: Self.at(201)) == nil)

        // It plays: nothing is next until Music queues another item.
        tracker.ingest(Self.atmosReported("B", 205))
        #expect(tracker.upcomingDolbyAtmos(now: Self.at(206)) == nil)
        #expect(tracker.upcoming(now: Self.at(206)) == nil)
        // Pausing it logs the same buffering start again, which announces nothing.
        tracker.ingest(Self.atmosBuffered("B", 230))
        #expect(tracker.upcomingDolbyAtmos(now: Self.at(231)) == nil)

        // A lossless item behind a Dolby Atmos one is given as before.
        tracker.ingest(Self.queued("C", 232, 96_000, 24))
        #expect(tracker.upcoming(now: Self.at(233))?.lifecycle == "C")
        #expect(tracker.upcomingDolbyAtmos(now: Self.at(233)) == nil)
    }

    @Test func theItemMusicSelectedLastIsNextWhicheverKindItIs() {
        func tracker(_ later: [MusicDecoderEvent]) -> DecoderLifecycleTracker {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest([Self.prebuffered("A", 0, 44_100, 16), Self.reported("A", 1, 44_100, 16)] + later)
            return tracker
        }
        // The queue changed while A played: Music made a lossless item, then a Dolby Atmos one.
        let atmosLast = tracker([Self.queued("B", 5, 96_000, 24), Self.atmosQueued("C", 8)])
        #expect(atmosLast.upcomingDolbyAtmos(now: Self.at(10))?.lifecycle == "C")
        #expect(atmosLast.upcoming(now: Self.at(10)) == nil)
        // And the other way round.
        let losslessLast = tracker([Self.atmosQueued("B", 5), Self.queued("C", 8, 96_000, 24)])
        #expect(losslessLast.upcoming(now: Self.at(10))?.lifecycle == "C")
        #expect(losslessLast.upcomingDolbyAtmos(now: Self.at(10)) == nil)

        // Buffering comes before queueing, for either kind.
        let buffered = tracker([Self.atmosQueued("B", 3), Self.queued("C", 4, 96_000, 24), Self.atmosBuffered("B", 5)])
        #expect(buffered.upcomingDolbyAtmos(now: Self.at(10))?.stage == .prebuffered)
        #expect(buffered.upcoming(now: Self.at(10)) == nil)
        // But for an item that Music makes after the buffering, from 0.11.6 on: the buffered one was then not the next to
        // play in any of 67 cases in a month's records.
        let madeSince = tracker([Self.atmosQueued("B", 3), Self.atmosBuffered("B", 5), Self.queued("C", 8, 96_000, 24)])
        #expect(madeSince.upcoming(now: Self.at(10))?.lifecycle == "C")
        #expect(madeSince.upcomingDolbyAtmos(now: Self.at(10)) == nil)

        // Music changes the item playing from lossless to its Dolby Atmos stream.
        let changing = tracker([Self.atmosBuffered("A", 30)])
        let change = changing.upcomingDolbyAtmos(now: Self.at(31))
        #expect(change == .init(stage: .prebuffered, lifecycle: "A", since: Self.at(30), changesCurrentItem: true))
        #expect(change?.text == "Dolby Atmos (this track, buffering)")

        // Another stream that is not lossless names nothing to show. It takes the place of the lossless item
        // queued before it all the same, from 0.11.6 on: in a month's records it was the one that played.
        let plain = tracker([
            Self.queued("B", 5, 96_000, 24), MusicDecoderEvent(kind: .queuedLossy, lifecycle: "C", at: Self.at(8))
        ])
        #expect(plain.upcoming(now: Self.at(10)) == nil)
        #expect(plain.upcomingDolbyAtmos(now: Self.at(10)) == nil)
        // Selected for an item in place of its Dolby Atmos stream, it cancels that.
        let fallback = tracker([Self.atmosQueued("B", 5), MusicDecoderEvent(kind: .queuedLossy, lifecycle: "B", at: Self.at(8))])
        #expect(fallback.upcomingDolbyAtmos(now: Self.at(10)) == nil)
    }

    @Test func aKeptLabelStillSaysDolbyAtmosAfterRateCueIsRestarted() throws {
        var earlier = DecoderLifecycleTracker()
        earlier.ingest([Self.atmosQueued("A", 0), Self.atmosBuffered("A", 1), Self.queued("B", 5, 96_000, 24)])
        let kept = earlier.labels
        let data = try JSONEncoder().encode(kept)
        let json = try #require(String(data: data, encoding: .utf8))
        // The mark is written for the Dolby Atmos selections alone.
        #expect(json.components(separatedBy: "\"atmos\":true").count == 3)
        #expect(!json.contains("\"atmos\":false"))

        var restarted = DecoderLifecycleTracker()
        restarted.restore(try JSONDecoder().decode(DecoderLabels.self, from: data))
        restarted.ingest(Self.atmosReported("A", 20))
        let evidence = try #require(restarted.evidence(trackID: "t", estimatedStart: Self.at(20)))
        #expect(evidence.corroborated)
        #expect(evidence.dolbyAtmos)
        #expect(evidence.labelFromEarlierRun)

        // A file an earlier build wrote has no mark: such a selection is one that is not lossless, and
        // the report it backs reads lossy.
        let old = #"{"items":[{"tag":"A","queued":[{"at":\#(Self.at(0).timeIntervalSinceReferenceDate)}],"#
            + #""buffered":[],"lastEventAt":\#(Self.at(0).timeIntervalSinceReferenceDate)}]}"#
        var fromOldFile = DecoderLifecycleTracker()
        fromOldFile.restore(try JSONDecoder().decode(DecoderLabels.self, from: Data(old.utf8)))
        fromOldFile.ingest(Self.atmosReported("A", 20))
        let unnamed = try #require(fromOldFile.evidence(trackID: "t", estimatedStart: Self.at(20)))
        #expect(unnamed.corroborated)
        #expect(unnamed.selection == .lossy)
        #expect(!unnamed.dolbyAtmos)
    }

    private static func snapshot(
        lossy: Bool = true, level: String = "decoderConfirmed", depth: Int? = nil, dolbyAtmos: Bool? = true,
        upcoming: MenuDiagnosticsSnapshot.Upcoming? = nil, upcomingDolbyAtmos: String? = nil
    ) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "48 kHz / Dolby Atmos", certainty: "Confirmed by Music's decoder",
            correlationScore: 0, correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil, upcoming: upcoming,
            displayRateHz: 48_000, displayBitDepth: depth, displayLossy: lossy, certaintyLevel: level,
            displayDolbyAtmos: dolbyAtmos, upcomingDolbyAtmos: upcomingDolbyAtmos
        )
    }

    @Test func menuStatusAndTheFormatToolSayDolbyAtmosAndReadSnapshotsWrittenBeforeIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(Self.snapshot(upcomingDolbyAtmos: "queued"))
        let read = try store.read()
        #expect(read.displayLossy == true)
        #expect(read.displayDolbyAtmos == true)
        #expect(read.upcomingDolbyAtmos == "queued")

        // The format tool: still lossy, with a rate and no depth, and now named.
        let format = try FormatOutput.make(read)
        #expect(format["lossy"] as? Bool == true)
        #expect(format["dolbyAtmos"] as? Bool == true)
        #expect(format["sourceRateHz"] as? Int == 48_000)
        #expect(format["sourceBitDepth"] is NSNull)
        #expect(format["confirmed"] as? Bool == true)
        #expect(format["upcoming"] is NSNull)
        #expect(format["upcomingDolbyAtmos"] as? String == "queued")
        let properties = try #require(FormatOutput.schema["properties"] as? [String: Any])
        #expect(properties["dolbyAtmos"] != nil)
        #expect(properties["upcomingDolbyAtmos"] != nil)
        #expect((FormatOutput.schema["required"] as? [String])?.contains("dolbyAtmos") == true)

        // A snapshot written before the fields existed names nothing.
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as? [String: Any])
        object["displayDolbyAtmos"] = nil
        object["upcomingDolbyAtmos"] = nil
        try JSONSerialization.data(withJSONObject: object).write(to: store.url)
        let earlier = try FormatOutput.make(store.read())
        #expect(earlier["lossy"] as? Bool == true)
        #expect(earlier["dolbyAtmos"] as? Bool == false)
        #expect(earlier["upcomingDolbyAtmos"] is NSNull)

        // An estimate from the report alone carries the name too.
        #expect(try FormatOutput.make(Self.snapshot(level: "decoderReported"))["dolbyAtmos"] as? Bool == true)
    }

    @Test func theFormatToolRefusesADolbyAtmosItCannotVouchFor() {
        // Named without being lossy, with a bit depth, or by something other than Music's decoder.
        #expect(throws: SnapshotError.self) { try FormatOutput.make(Self.snapshot(lossy: false, depth: 24)) }
        #expect(throws: SnapshotError.self) { try FormatOutput.make(Self.snapshot(depth: 24)) }
        #expect(throws: SnapshotError.self) { try FormatOutput.make(Self.snapshot(level: "trackKind")) }
        #expect(throws: SnapshotError.self) { try FormatOutput.make(Self.snapshot(level: "filePlayer")) }
        // A stage that is not one, and two different things said to be next.
        #expect(throws: SnapshotError.self) { try FormatOutput.make(Self.snapshot(upcomingDolbyAtmos: "soon")) }
        #expect(throws: SnapshotError.self) {
            try FormatOutput.make(Self.snapshot(
                upcoming: .init(stage: "queued", rateHz: 96_000, bitDepth: 24, changesCurrentItem: false),
                upcomingDolbyAtmos: "queued"
            ))
        }
    }

    @Test func theMenuLineSaysWhatIsPlayingAndTheNoteSaysWhereMusicDecides() {
        #expect(DolbyAtmosNote.menuTitle == "Music Is Playing the Dolby Atmos Mix, Not Lossless…")
        #expect(DolbyAtmosNote.detail.contains("Music > Settings > Playback"))
        #expect(DolbyAtmosNote.detail.contains("RateCue does not change Music's settings."))
        #expect(!DolbyAtmosNote.toolTip.isEmpty)
    }
}
