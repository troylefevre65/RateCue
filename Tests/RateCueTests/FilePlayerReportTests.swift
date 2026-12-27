// SPDX-License-Identifier: GPL-3.0-only
import AppKit
@testable import RateCuePlatform
import RateCueMCPCore
import RateCuePolicy
import Foundation
import Testing

/// A track Music plays with its file player and gives no rate for through its scripting interface.
/// The file player's own records are then the one cue about the format, shown as an estimate.
struct FilePlayerReportTests {
    private static let base = Date(timeIntervalSince1970: 1_796_604_903)

    private static func at(_ offset: TimeInterval) -> Date { base.addingTimeInterval(offset) }

    private static func queue(_ label: String, _ offset: TimeInterval, _ codec: String, _ rate: Int) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .audioQueueBuilt, lifecycle: "", at: at(offset), rate: rate, codec: codec, pipeline: label)
    }

    private static func pipeline(_ tag: String, _ offset: TimeInterval, _ label: String) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .filePipelineCreated, lifecycle: tag, at: at(offset), pipeline: label)
    }

    private static func report(_ tag: String, _ offset: TimeInterval, _ codec: String) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .fileReported, lifecycle: tag, at: at(offset), codec: codec)
    }

    /// One item as Music logs it: the queue, the pipeline 10 ms later, and the report when it renders.
    private static func item(
        _ tag: String, _ label: String, start: TimeInterval, codec: String = "paac", rate: Int = 44_100
    ) -> [MusicDecoderEvent] {
        [queue(label, start - 0.56, codec, rate), pipeline(tag, start - 0.549, label), report(tag, start, codec)]
    }

    // Verbatim records from Music on macOS 27.2, captured 2026-12-06 for a catalog track that reached
    // the Mac as a protected AAC file. They carry no track metadata.
    private static let queueRecord = "<<<< FAQ >>>> subaq_buildCAAudioQueue: [0x7667012c00:0x767e488000] RP/NC.01 "
        + "Creating AudioQueue with format:'paac', framesPerPacket:1024, sampleRate:44100, "
        + "releasePlayResourceForFormatChange:0 notificationToken: 8b8c4e5f4"
    private static let pipelineRecord = "<<<< FigFilePlayer >>>> itemfig_createRenderTriplesForAudio: "
        + "<0x766c511400|I/IHY.01> created new audio render pipeline 0x767f8b7480 RP/NC.01"
    private static let reportRecord = "<<<< FigFilePlayer >>>> itemfig_ReportAudioPlaybackThroughFigLog: [QE Critical]"
        + "[0x7666808f00|P/NC]: <0x766c511400|I/IHY.01>: [AudioFormat paac] [AudioChannels 2] "
        + "[Spatialization Eligible yes] [Client permits multi: no, stereo: no] [Spatialization no] "
        + "[StereoSpatialization no] [item requires immersive rendering no]"
    // The streaming player's counterparts, from the same day.
    private static let streamReportRecord = "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: "
        + "[QE Critical][0x74c19d1000|P/VH]: <0x74c3d9dc00|I/OYI.01>: [AudioFormat qlac is  decodable] "
        + "[AudioChannels 2] [Spatialization Eligible yes] [Client permits multi: no, stereo: no] "
        + "[Spatialization no] [StereoSpatialization no] [Rendition Lossless] [SampleRate 44100] [BitDepth 24] "
        + "[Immersive rendering no]"
    private static let streamQueueRecord = "<<<< FAQ >>>> subaq_buildCAAudioQueue: [0x766c9aa000:0x767e489180] "
        + "RP/NC.07 Creating AudioQueue with format:'qlac', framesPerPacket:4096, sampleRate:88200, "
        + "releasePlayResourceForFormatChange:1 notificationToken: 8b8c4e5d6"
    // The second record Music logs for one queue. The predicate does not ask for it.
    private static let queueCreatedRecord = "<<<< FAQ >>>> subaq_buildCAAudioQueue: [0x7667012c00:0x767e488000] "
        + "RP/NC.01 Created new AudioQueue for format:'paac' (0x70616163), channelsPerFrame:2, framesPerPacket:1024, "
        + "sampleRate:44100 [LayoutTag: 0x00650002, Channels: 2, TimePitch (Algorithm 'tido'), "
        + "UnaccompaniedByVisuals, PauseAfterConfigChange]"

    // Verbatim records from Music on macOS 27.3.1, captured 2026-12-24: a track the file player played
    // before a streamed one, and two it played in a row. The reports differ only in the item, and the
    // scheduled ends in the item and the time. They carry no track metadata.
    private static func fileReport(_ item: String) -> String {
        "<<<< FigFilePlayer >>>> itemfig_ReportAudioPlaybackThroughFigLog: [QE Critical]"
            + "[0x78700c4500|P/AV]: \(item): [AudioFormat paac] [AudioChannels 2] "
            + "[Spatialization Eligible yes] [Client permits multi: no, stereo: no] [Spatialization no] "
            + "[StereoSpatialization no] [item requires immersive rendering no]"
    }

    private static func scheduledEnd(_ item: String, _ endTime: String) -> String {
        "<<<< Boss >>>> bossScheduleReachedEndCallbackForTime: \(item) called, endTime = \(endTime)"
    }

    private static let endRecord = scheduledEnd("<0x7862f59000|I/DQV.01>", "244.000")
    private static let endUnsetRecord = scheduledEnd("<0x7862f59000|I/DQV.01>", "nan")
    // The record Music logs beside it. The predicate does not ask for it.
    private static let endForRateRecord = "<<<< Boss >>>> bossScheduleReachedEndCallbackForRate: "
        + "<0x7862f59000|I/DQV.01> endTime is duration 244.000"
    // The streamed item Music queued behind that track, 0.9 s into it.
    private static let queuedBehindRecord = "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: "
        + "fpfs_ReportVariantSwitchStart: [0x785e5f7c00]: <0x785e453000> I/TAF.01: (43): starting switch up from "
        + "[<FigAlternate( 0):[0x0] [Pathway (null)] [Score 0.000]>] to [<FigAlternate( 1):[0x7860363480] "
        + "[Peak/Avg 5749848/5582062] [AudioOnly] [AudioGroup audio-alac-stereo-192000-24] [alac] "
        + "[StableID 2afa6f91d...8ce7218]>]"

    /// Records as `log show --style json` gives them, by their time of day on 2026-12-24.
    private static func logged(_ records: [(String, String)]) throws -> [MusicDecoderEvent] {
        try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: records.map {
            ["timestamp": "2026-12-24 \($0.0)000-0700", "eventMessage": $0.1]
        }))
    }

    private static func end(_ item: String, _ offset: TimeInterval, _ seconds: Double) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .fileEndScheduled, lifecycle: item, at: at(offset), mediaEnd: seconds)
    }

    @Test func parserReadsTheFilePlayersThreeRecords() throws {
        let queue = try #require(MusicDecoderEventParser.event(message: Self.queueRecord, at: Self.at(0)))
        #expect(queue.kind == .audioQueueBuilt)
        #expect(queue.lifecycle.isEmpty)
        #expect(queue.pipeline == "RP/NC.01")
        #expect(queue.codec == "paac")
        #expect(queue.rate == 44_100)
        #expect(queue.depth == nil)

        let pipeline = try #require(MusicDecoderEventParser.event(message: Self.pipelineRecord, at: Self.at(0)))
        #expect(pipeline.kind == .filePipelineCreated)
        #expect(pipeline.lifecycle == "<0x766c511400|I/IHY.01>")
        #expect(pipeline.pipeline == "RP/NC.01")
        #expect(pipeline.codec == nil)

        let report = try #require(MusicDecoderEventParser.event(message: Self.reportRecord, at: Self.at(0)))
        #expect(report.kind == .fileReported)
        #expect(report.lifecycle == "<0x766c511400|I/IHY.01>")
        #expect(report.codec == "paac")
        // The file player's report names no rate and no depth.
        #expect(report.rate == nil)
        #expect(report.depth == nil)
        let kinds = [queue.kind, pipeline.kind, report.kind]
        #expect(kinds.filter(\.isFilePlayerRecord).count == 3)
    }

    @Test func parserKeepsTheTwoPlayersApartAndRejectsWhatItDoesNotKnow() throws {
        // The streaming player's report is read as it was, and is not a file player record.
        let stream = try #require(MusicDecoderEventParser.event(message: Self.streamReportRecord, at: Self.at(0)))
        #expect(stream.kind == .reported)
        #expect(stream.rate == 44_100)
        #expect(stream.depth == 24)
        #expect(stream.codec == nil)
        #expect(!stream.kind.isFilePlayerRecord)
        // The streaming player builds an audio queue for its items too.
        let streamQueue = try #require(MusicDecoderEventParser.event(message: Self.streamQueueRecord, at: Self.at(0)))
        #expect(streamQueue.kind == .audioQueueBuilt)
        #expect(streamQueue.pipeline == "RP/NC.07")
        #expect(streamQueue.codec == "qlac")
        #expect(streamQueue.rate == 88_200)

        // A padded code loses its padding.
        let plain = Self.reportRecord.replacingOccurrences(of: "[AudioFormat paac]", with: "[AudioFormat aac ]")
        #expect(MusicDecoderEventParser.event(message: plain, at: Self.at(0))?.codec == "aac")
        let decodable = Self.reportRecord.replacingOccurrences(
            of: "[AudioFormat paac]", with: "[AudioFormat alac is  decodable]"
        )
        #expect(MusicDecoderEventParser.event(message: decodable, at: Self.at(0))?.codec == "alac")

        // No codec, no item, no pipeline, a rate out of bounds, the queue's second record: nothing.
        let noFormat = Self.reportRecord.replacingOccurrences(of: "[AudioFormat paac] ", with: "")
        #expect(MusicDecoderEventParser.event(message: noFormat, at: Self.at(0)) == nil)
        let noItem = Self.reportRecord.replacingOccurrences(of: "<0x766c511400|I/IHY.01>", with: "<private>")
        #expect(MusicDecoderEventParser.event(message: noItem, at: Self.at(0)) == nil)
        let noLabel = Self.pipelineRecord.replacingOccurrences(of: " RP/NC.01", with: " <private>")
        #expect(MusicDecoderEventParser.event(message: noLabel, at: Self.at(0)) == nil)
        for rate in ["sampleRate:4410,", "sampleRate:0,", "sampleRate:999999,", "sampleRate:44100000,"] {
            let record = Self.queueRecord.replacingOccurrences(of: "sampleRate:44100,", with: rate)
            #expect(MusicDecoderEventParser.event(message: record, at: Self.at(0)) == nil)
        }
        #expect(MusicDecoderEventParser.event(message: Self.queueCreatedRecord, at: Self.at(0)) == nil)
        let long = Self.reportRecord + String(repeating: "x", count: MusicDecoderEventParser.maximumMessageLength)
        #expect(MusicDecoderEventParser.event(message: long, at: Self.at(0)) == nil)
    }

    @Test func predicateAsksForTheThreeRecordsAndTheParserVersionMoved() {
        let predicate = MusicDecoderEventParser.predicate
        #expect(predicate.contains(#"eventMessage CONTAINS "itemfig_ReportAudioPlaybackThroughFigLog""#))
        #expect(predicate.contains(#"eventMessage CONTAINS "itemfig_createRenderTriplesForAudio""#))
        #expect(predicate.contains(#"eventMessage CONTAINS "Creating AudioQueue with format""#))
        // One record for each queue, not two.
        #expect(!predicate.contains("Created new AudioQueue"))
        // Version 7 brought these records. `TwoPlayerTests` holds the version now.
        #expect(MusicDecoderEventParser.version >= 7)
    }

    @Test func parserReadsTheEndTheFilePlayerScheduled() throws {
        let end = try #require(MusicDecoderEventParser.event(message: Self.endRecord, at: Self.at(0)))
        // The item is named by its tag alone: the address is not the one the report gives for it.
        #expect(end == MusicDecoderEvent(kind: .fileEndScheduled, lifecycle: "I/DQV.01", at: Self.at(0), mediaEnd: 244.0))
        #expect(end.kind.isFilePlayerRecord)
        // Music logs `nan` before it gives the end, and when the item ends: that is no end.
        #expect(MusicDecoderEventParser.event(message: Self.endUnsetRecord, at: Self.at(0)) == nil)
        // The record beside it gives the same time, and is not read.
        #expect(MusicDecoderEventParser.event(message: Self.endForRateRecord, at: Self.at(0)) == nil)
        // A whole number of seconds is an end too.
        let whole = Self.scheduledEnd("<0x1|I/AAA.01>", "90")
        #expect(MusicDecoderEventParser.event(message: whole, at: Self.at(0))?.mediaEnd == 90)
        // No item, no end, an end at nothing, an end out of bounds, text after the end: nothing.
        let item = "<0x7862f59000|I/DQV.01>"
        for record in [
            Self.scheduledEnd("<private>", "244.000"), Self.scheduledEnd(item, ""), Self.scheduledEnd(item, "0.000"),
            Self.scheduledEnd(item, "-244.000"), Self.scheduledEnd(item, "inf"), Self.scheduledEnd(item, "86400.001"),
            Self.scheduledEnd(item, "9999999.000"), Self.endRecord + " again",
        ] {
            #expect(MusicDecoderEventParser.event(message: record, at: Self.at(0)) == nil, "\(record)")
        }
    }

    @Test func predicateAsksForTheScheduledEndAndNotForTheRecordBesideIt() {
        let predicate = MusicDecoderEventParser.predicate
        #expect(predicate.contains(#"eventMessage CONTAINS "bossScheduleReachedEndCallbackForTime""#))
        #expect(!predicate.contains("bossScheduleReachedEndCallbackForRate"))
        // Version 13 brought this record.
        #expect(MusicDecoderEventParser.version >= 13)
    }

    @Test func lifecycleTrackerSetsTheFilePlayersRecordsAside() {
        var tracker = DecoderLifecycleTracker()
        for event in Self.item("<0x1|I/AAA.01>", "RP/NC.01", start: 0) + [Self.end("I/AAA.01", 0.02, 200)] {
            let taken = tracker.ingest(event)
            #expect(!taken)
        }
        // No item was made for them, so none of them gives the display's decoder path or the switcher a
        // format. What reaches the switcher is the end the file player scheduled, through `FilePlayerTracker`.
        #expect(tracker.lifecycles.isEmpty)
        #expect(tracker.evidence(trackID: "track", estimatedStart: Self.at(0)) == nil)
        #expect(tracker.upcoming(now: Self.at(1)) == nil)
        #expect(!tracker.hasUnclaimedStart(since: Self.at(-10)))
    }

    @Test func realRecordsGiveTheCodecAndTheRateThroughTheItemsPipeline() throws {
        // As `log show --style json` gives them, out of order.
        let records = [
            ["timestamp": "2026-12-06 17:55:03.285666-0700", "eventMessage": Self.reportRecord],
            ["timestamp": "2026-12-06 17:55:02.725749-0700", "eventMessage": Self.queueRecord],
            ["timestamp": "2026-12-06 17:55:02.736864-0700", "eventMessage": Self.pipelineRecord],
        ]
        let events = try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: records))
        #expect(events.map(\.kind) == [.audioQueueBuilt, .filePipelineCreated, .fileReported])
        var tracker = FilePlayerTracker()
        tracker.ingest(events)
        let began = try #require(events.last?.at)
        let evidence = try #require(tracker.evidence(trackID: "track", estimatedStart: began.addingTimeInterval(0.4)))
        #expect(evidence.lifecycle == "<0x766c511400|I/IHY.01>")
        #expect(evidence.codec == "paac")
        #expect(evidence.rate == 44_100)
        #expect(evidence.at == began)
        #expect(evidence.attributable)
        #expect(tracker.latest == FilePlayerTracker.Evidence(
            lifecycle: evidence.lifecycle, at: began, codec: "paac", rate: 44_100, attributable: false
        ))
    }

    @Test func rateIsWithheldUnlessTheQueueIsTheItemsOwn() {
        func rate(_ events: [MusicDecoderEvent]) -> Int?? {
            var tracker = FilePlayerTracker()
            tracker.ingest(events)
            return tracker.evidence(trackID: "track", estimatedStart: Self.at(0)).map(\.rate)
        }
        let tag = "<0x1|I/AAA.01>"
        #expect(rate(Self.item(tag, "RP/NC.01", start: 0)) == .some(44_100))
        // The order the records arrive in does not matter.
        #expect(rate(Self.item(tag, "RP/NC.01", start: 0).reversed()) == .some(44_100))
        // The report alone: the codec is known and the rate is not.
        #expect(rate([Self.report(tag, 0, "paac")]) == .some(nil))
        // No queue for the pipeline, or a queue for another pipeline.
        #expect(rate([Self.pipeline(tag, -0.5, "RP/NC.01"), Self.report(tag, 0, "paac")]) == .some(nil))
        #expect(rate([
            Self.queue("RP/NC.02", -0.51, "paac", 48_000), Self.pipeline(tag, -0.5, "RP/NC.01"),
            Self.report(tag, 0, "paac"),
        ]) == .some(nil))
        // Music uses a label again: the streaming player's RP/NC.01 of hours before is not this item's.
        #expect(rate([
            Self.queue("RP/NC.01", -9_000, "paac", 48_000), Self.pipeline(tag, -0.5, "RP/NC.01"),
            Self.report(tag, 0, "paac"),
        ]) == .some(nil))
        #expect(rate([
            Self.queue("RP/NC.01", -0.5 - FilePlayerTracker.queueWindow - 0.01, "paac", 48_000),
            Self.pipeline(tag, -0.5, "RP/NC.01"), Self.report(tag, 0, "paac"),
        ]) == .some(nil))
        // Of two queues inside the window, the one nearer the pipeline is its own.
        #expect(rate([
            Self.queue("RP/NC.01", -1.2, "paac", 48_000), Self.queue("RP/NC.01", -0.51, "paac", 44_100),
            Self.pipeline(tag, -0.5, "RP/NC.01"), Self.report(tag, 0, "paac"),
        ]) == .some(44_100))
        // A queue for another codec than the one the item reported is not trusted for its rate.
        #expect(rate([
            Self.queue("RP/NC.01", -0.51, "qlac", 96_000), Self.pipeline(tag, -0.5, "RP/NC.01"),
            Self.report(tag, 0, "paac"),
        ]) == .some(nil))
        // The pipeline Music made last for the item is the one that counts.
        #expect(rate([
            Self.queue("RP/NC.01", -0.51, "paac", 44_100), Self.pipeline(tag, -0.5, "RP/NC.01"),
            Self.report(tag, 0, "paac"),
            Self.queue("RP/NC.02", 5, "paac", 48_000), Self.pipeline(tag, 5.01, "RP/NC.02"),
        ]) == .some(48_000))
    }

    @Test func reportIsTiedToTheTrackByItsTimeAndThenStaysTheTracks() throws {
        var tracker = FilePlayerTracker()
        tracker.ingest(Self.item("<0x1|I/AAA.01>", "RP/NC.01", start: 0))
        let tolerance = DecoderLifecycleTracker.startTolerance
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(tolerance - 0.1)) != nil)
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(-tolerance + 0.1)) != nil)
        // A report logged later than the start by more than the tolerance is another item's.
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(-tolerance - 0.1)) == nil)
        // One logged earlier than that before the start can be the track's all the same: the file
        // player reports an item ahead when it follows another of its own. Not from further ahead
        // than `reportAheadWindow`.
        let ahead = FilePlayerTracker.reportAheadWindow
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(tolerance + 0.1)) != nil)
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(ahead - 0.1)) != nil)
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(ahead + 0.1)) == nil)

        // Once recorded as the track's it stands through a restart or a seek, which move the estimate.
        tracker.attribute("<0x1|I/AAA.01>", to: "a")
        let later = try #require(tracker.evidence(trackID: "a", estimatedStart: Self.at(72)))
        #expect(later.rate == 44_100)
        #expect(later.attributable)
        // Another track cannot claim it, however close its start.
        #expect(tracker.evidence(trackID: "b", estimatedStart: Self.at(0.2)) == nil)
        // An empty track identifier records nothing.
        tracker.attribute("<0x1|I/AAA.01>", to: "")
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(500)) != nil)

        // The track played again is a new item: its report, at the new start, is the one taken.
        tracker.ingest(Self.item("<0x2|I/BBB.01>", "RP/NC.02", start: 400, rate: 48_000))
        let replay = try #require(tracker.evidence(trackID: "a", estimatedStart: Self.at(400.3)))
        #expect(replay.lifecycle == "<0x2|I/BBB.01>")
        #expect(replay.rate == 48_000)
        // Away from that start, the report already recorded for the track still stands.
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(200))?.lifecycle == "<0x1|I/AAA.01>")
    }

    @Test func reportsTooCloseToTellApartAreWithheldUnlessTheyAgree() throws {
        // Two items within the margin, in different formats: neither is shown.
        var differing = FilePlayerTracker()
        differing.ingest(Self.item("<0x1|I/AAA.01>", "RP/NC.01", start: 0))
        differing.ingest(Self.item("<0x2|I/BBB.01>", "RP/NC.02", start: 0.5, rate: 48_000))
        #expect(differing.evidence(trackID: "a", estimatedStart: Self.at(0.25)) == nil)
        // Half a second apart, they cannot be told apart from either side.
        #expect(differing.evidence(trackID: "a", estimatedStart: Self.at(1.4)) == nil)
        // Two seconds apart, the nearer one is the track's.
        var apart = FilePlayerTracker()
        apart.ingest(Self.item("<0x1|I/AAA.01>", "RP/NC.01", start: 0))
        apart.ingest(Self.item("<0x2|I/BBB.01>", "RP/NC.02", start: 2, rate: 48_000))
        #expect(apart.evidence(trackID: "a", estimatedStart: Self.at(2.1))?.lifecycle == "<0x2|I/BBB.01>")
        #expect(apart.evidence(trackID: "a", estimatedStart: Self.at(0.1))?.lifecycle == "<0x1|I/AAA.01>")

        // The same format: it is shown, and not recorded as the track's.
        var agreeing = FilePlayerTracker()
        agreeing.ingest(Self.item("<0x1|I/AAA.01>", "RP/NC.01", start: 0))
        agreeing.ingest(Self.item("<0x2|I/BBB.01>", "RP/NC.02", start: 0.5))
        let evidence = try #require(agreeing.evidence(trackID: "a", estimatedStart: Self.at(0.25)))
        #expect(evidence.rate == 44_100)
        #expect(!evidence.attributable)
    }

    @Test func recordsDeliveredTwiceAreHeldOnceAndTheStoreIsBounded() {
        var tracker = FilePlayerTracker()
        let item = Self.item("<0x1|I/AAA.01>", "RP/NC.01", start: 0)
        // Only a new report says so: it is what makes the app look at Music.
        let first = item.map { tracker.ingest($0) }
        #expect(first == [false, false, true])
        // The live stream and a read of the log can both deliver one record.
        let second = item.map { tracker.ingest($0) }
        #expect(second == [false, false, false])
        #expect(tracker.reportCount == 1)
        // A record that lacks what it needs is not held, and nor is the streaming player's report.
        let lacking = [
            MusicDecoderEvent(kind: .fileReported, lifecycle: "<0x9|I/ZZZ.01>", at: Self.at(1)),
            MusicDecoderEvent(kind: .fileReported, lifecycle: "", at: Self.at(1), codec: "paac"),
            MusicDecoderEvent(kind: .reported, lifecycle: "<0x9|I/ZZZ.01>", at: Self.at(1), rate: 44_100),
        ].map { tracker.ingest($0) }
        #expect(lacking == [false, false, false])
        #expect(tracker.reportCount == 1)

        for index in 1...(FilePlayerTracker.capacity + 4) {
            tracker.ingest(Self.item("<0x\(index + 1)|I/CCC.01>", "RP/NC.\(index + 1)", start: Double(index) * 200))
        }
        #expect(tracker.reportCount == FilePlayerTracker.capacity)
        // The oldest are the ones dropped, and the newest still has its rate.
        #expect(tracker.evidence(trackID: "a", estimatedStart: Self.at(0)) == nil)
        #expect(tracker.latest?.rate == 44_100)
    }

    @Test func scheduledEndIsGivenWithTheItemsReport() throws {
        // The track of December 24, 2026: the report at 10:17:06.258, and the end 20 ms later.
        let item = "<0x7860123200|I/DQV.01>"
        let events = try Self.logged([
            ("10:17:06.256", Self.endUnsetRecord), ("10:17:06.258", Self.fileReport(item)),
            ("10:17:06.278", Self.endForRateRecord), ("10:17:06.278", Self.endRecord),
            ("10:21:10.326", Self.endUnsetRecord),
        ])
        #expect(events.map(\.kind) == [.fileReported, .fileEndScheduled])
        var tracker = FilePlayerTracker()
        tracker.ingest(events)
        let evidence = try #require(tracker.evidence(trackID: "track", estimatedStart: events[0].at))
        #expect(evidence.lifecycle == item)
        #expect(evidence.mediaEnd == 244.0)
        #expect(evidence.attributable)
        #expect(tracker.latest?.mediaEnd == 244.0)
        // The end makes no report: only a report makes the app look at Music.
        var fresh = FilePlayerTracker()
        #expect(events.map { fresh.ingest($0) } == [true, false])

        // Without the record there is no end, and the rest is as it was.
        var bare = FilePlayerTracker()
        bare.ingest(events[0])
        let without = try #require(bare.evidence(trackID: "track", estimatedStart: events[0].at))
        #expect(without.mediaEnd == nil)
        #expect(without.codec == "paac")
        #expect(without.attributable)
    }

    @Test func scheduledEndIsTheItemsOwnAndTheLatestForIt() throws {
        let tag = "<0x1|I/AAA.01>"
        let report = Self.report(tag, 0, "paac")
        func end(_ events: [MusicDecoderEvent]) -> Double? {
            var tracker = FilePlayerTracker()
            tracker.ingest(events)
            return tracker.evidence(trackID: "a", estimatedStart: Self.at(0))?.mediaEnd
        }
        #expect(end([report, Self.end("I/AAA.01", 0.02, 200)]) == 200)
        // The order the records arrive in does not matter.
        #expect(end([Self.end("I/AAA.01", 0.02, 200), report]) == 200)
        // An end scheduled for another item.
        #expect(end([report, Self.end("I/BBB.01", 0.02, 200)]) == nil)
        // Music uses a tag again: an end logged long before the report is an earlier item's.
        #expect(end([Self.end("I/AAA.01", -9_000, 200), report]) == nil)
        #expect(end([Self.end("I/AAA.01", -FilePlayerTracker.scheduledEndLead - 0.1, 200), report]) == nil)
        #expect(end([Self.end("I/AAA.01", -FilePlayerTracker.scheduledEndLead + 0.1, 200), report]) == 200)
        // The file player schedules the end again after a seek: the later one stands, whichever arrives first.
        #expect(end([report, Self.end("I/AAA.01", 0.02, 200), Self.end("I/AAA.01", 22, 180)]) == 180)
        #expect(end([report, Self.end("I/AAA.01", 22, 180), Self.end("I/AAA.01", 0.02, 200)]) == 180)
        // A record that lacks its end or its item is not held.
        #expect(end([report, MusicDecoderEvent(kind: .fileEndScheduled, lifecycle: "I/AAA.01", at: Self.at(0.02))]) == nil)
        #expect(end([
            report, MusicDecoderEvent(kind: .fileEndScheduled, lifecycle: "", at: Self.at(0.02), mediaEnd: 200),
        ]) == nil)

        // A later item with the same tag has its own end, and not the earlier item's.
        var reused = FilePlayerTracker()
        reused.ingest([report, Self.end("I/AAA.01", 0.02, 200)])
        reused.attribute(tag, to: "a")
        reused.ingest(Self.report("<0x2|I/AAA.01>", 5_000, "paac"))
        #expect(try #require(reused.evidence(trackID: "b", estimatedStart: Self.at(5_000))).mediaEnd == nil)
        reused.ingest(Self.end("I/AAA.01", 5_000.02, 300))
        #expect(reused.evidence(trackID: "b", estimatedStart: Self.at(5_000))?.mediaEnd == 300)
        // One end is held for a tag, and the later item's is not the earlier item's either.
        #expect(try #require(reused.evidence(trackID: "a", estimatedStart: Self.at(100))).mediaEnd == nil)

        // The store is bounded: the oldest ends are the ones dropped.
        var many = FilePlayerTracker()
        many.ingest([report, Self.end("I/AAA.01", 0.02, 200)])
        many.attribute(tag, to: "a")
        for index in 1..<FilePlayerTracker.capacity { many.ingest(Self.end("I/N\(index).01", Double(index), 100)) }
        #expect(many.evidence(trackID: "a", estimatedStart: Self.at(100))?.mediaEnd == 200)
        many.ingest(Self.end("I/N\(FilePlayerTracker.capacity).01", 99, 100))
        #expect(try #require(many.evidence(trackID: "a", estimatedStart: Self.at(100))).mediaEnd == nil)
    }

    @Test func secondOfTwoFilePlayerItemsIsReportedAheadAndIsStillItsTracks() throws {
        // Two tracks in a row on December 24, 2026. The file player reported the second and scheduled
        // its end at 11:19:27.903, while the first played on to 11:19:37.458.
        let first = "<0x7860095e00|I/LPS.01>"
        let second = "<0x7860123200|I/EVO.01>"
        let events = try Self.logged([
            ("11:13:08.580", Self.scheduledEnd("<0x787137b800|I/LPS.01>", "nan")),
            ("11:13:08.582", Self.fileReport(first)),
            ("11:13:08.602", Self.scheduledEnd("<0x787137b800|I/LPS.01>", "388.800")),
            ("11:19:27.903", Self.fileReport(second)),
            ("11:19:27.903", Self.scheduledEnd("<0x787139b800|I/EVO.01>", "299.493")),
            ("11:24:36.957", Self.scheduledEnd("<0x787139b800|I/EVO.01>", "nan")),
        ])
        #expect(events.filter { $0.kind == .fileReported }.count == 2)
        #expect(events.filter { $0.kind == .fileEndScheduled }.count == 2)
        var tracker = FilePlayerTracker()
        tracker.ingest(events)
        let firstReported = try #require(events.first { $0.lifecycle == first }?.at)
        let reportedAhead = try #require(events.first { $0.lifecycle == second }?.at)
        let secondBegan = reportedAhead.addingTimeInterval(9.557)

        // The track playing from 11:13:08.58.
        let one = try #require(tracker.evidence(trackID: "first", estimatedStart: firstReported.addingTimeInterval(-0.002)))
        #expect(one.lifecycle == first)
        #expect(one.mediaEnd == 388.8)
        tracker.attribute(one.lifecycle, to: "first")
        // The report made ahead is the next item's: it is not this track's while this track plays on,
        // nor when this track is started again in its last seconds.
        #expect(tracker.evidence(trackID: "first", estimatedStart: firstReported)?.lifecycle == first)
        #expect(tracker.evidence(trackID: "first", estimatedStart: reportedAhead.addingTimeInterval(5))?.mediaEnd == 388.8)

        // The track playing from 11:19:37.46: the report made 9.56 s before it began, and that item's end.
        let two = try #require(tracker.evidence(trackID: "second", estimatedStart: secondBegan))
        #expect(two.lifecycle == second)
        #expect(two.at == reportedAhead)
        #expect(two.mediaEnd == 299.493)
        #expect(two.attributable)
        // No report is taken from further ahead than the file player prepares an item.
        let window = FilePlayerTracker.reportAheadWindow
        #expect(tracker.evidence(trackID: "second", estimatedStart: reportedAhead.addingTimeInterval(window - 0.1)) != nil)
        #expect(tracker.evidence(trackID: "second", estimatedStart: reportedAhead.addingTimeInterval(window + 0.1)) == nil)
        // Recorded as the track's it stands, and the track after cannot claim it.
        tracker.attribute(two.lifecycle, to: "second")
        #expect(tracker.evidence(trackID: "second", estimatedStart: secondBegan.addingTimeInterval(120))?.mediaEnd == 299.493)
        #expect(tracker.evidence(trackID: "third", estimatedStart: secondBegan.addingTimeInterval(1)) == nil)
    }

    @Test func reportMadeAheadIsTheNewestBeforeTheStartAndAReportAtTheStartOutranksIt() {
        // A short first item that no track claimed, and the second reported while it played.
        var tracker = FilePlayerTracker()
        tracker.ingest(Self.item("<0x1|I/AAA.01>", "RP/NC.01", start: 0))
        tracker.ingest(Self.item("<0x2|I/BBB.01>", "RP/NC.02", start: 2.5, rate: 48_000))
        // The second begins at 12 s. Both reports lie in the window, and the newer is the one made for it.
        #expect(tracker.evidence(trackID: "b", estimatedStart: Self.at(12))?.lifecycle == "<0x2|I/BBB.01>")
        // Music went on to another item instead, which reported as it began: that report is the track's.
        tracker.ingest(Self.item("<0x3|I/CCC.01>", "RP/NC.03", start: 8))
        #expect(tracker.evidence(trackID: "c", estimatedStart: Self.at(8.2))?.lifecycle == "<0x3|I/CCC.01>")
    }

    @Test func writeAheadGoesByTheEndTheFilePlayerScheduledAndTakesTheItemMusicQueuedBehindIt() throws {
        func evidence(end: Double?, attributable: Bool = true) -> FilePlayerTracker.Evidence {
            FilePlayerTracker.Evidence(
                lifecycle: "<0x7860123200|I/DQV.01>", at: Self.at(0), codec: "paac", rate: 44_100,
                attributable: attributable, mediaEnd: end
            )
        }
        // The track of December 24, 2026: Music gave 242.200 s, and its file player scheduled 244.000 s.
        // Music queued the streamed item behind it 0.9 s in, and buffered nothing until the file ended.
        let file = PredictedTrackEnd(musicFinish: 242.2, filePlayer: evidence(end: 244.0))
        #expect(file.finish == 244.0)
        #expect(file.musicFinish == 242.2)
        #expect(file.fromFilePlayer)
        #expect(file.accepts(.queued, since: Self.at(0.9)))
        #expect(file.accepts(.prebuffered, since: Self.at(0.9)))
        // An item Music queued before the file player's report was queued behind some earlier track.
        #expect(!file.accepts(.queued, since: Self.at(-40)))
        #expect(!file.accepts(.queued, since: Self.at(0)))

        // A file player's track with no scheduled end, as before: Music's finish, and only an item
        // Music is buffering.
        let unscheduled = PredictedTrackEnd(musicFinish: 242.2, filePlayer: evidence(end: nil))
        #expect(unscheduled.finish == 242.2)
        #expect(!unscheduled.fromFilePlayer)
        #expect(!unscheduled.accepts(.queued, since: Self.at(0.9)))
        #expect(unscheduled.accepts(.prebuffered, since: Self.at(0.9)))
        #expect(unscheduled.movesToEnd)
        #expect(unscheduled.logNote.isEmpty)
        // A streamed track, as before.
        let streamed = PredictedTrackEnd(musicFinish: 242.2)
        #expect(streamed == unscheduled)
        #expect(!streamed.accepts(.queued, since: Self.at(0.9)))
        #expect(streamed.accepts(.prebuffered, since: Self.at(0.9)))

        // A report that cannot be recorded as the track's is not gone by.
        #expect(PredictedTrackEnd(musicFinish: 242.2, filePlayer: evidence(end: 244.0, attributable: false)) == streamed)
        // Nor is one from an earlier play of the track: the streaming player has reported an item since.
        #expect(PredictedTrackEnd(musicFinish: 242.2, filePlayer: evidence(end: 244.0), streamReportedAt: Self.at(30)) == streamed)
        #expect(PredictedTrackEnd(musicFinish: 242.2, filePlayer: evidence(end: 244.0), streamReportedAt: Self.at(-30)) == file)
        // Nor an end that is no position.
        for end in [0, -1, Double.nan, Double.infinity] {
            #expect(PredictedTrackEnd(musicFinish: 242.2, filePlayer: evidence(end: end)) == streamed)
        }

        // The records of that track, through both trackers: the item Music queued is what is next.
        let item = "<0x7860123200|I/DQV.01>"
        let events = try Self.logged([
            ("10:17:06.258", Self.fileReport(item)), ("10:17:06.278", Self.endRecord),
            ("10:17:07.151", Self.queuedBehindRecord),
        ])
        var files = FilePlayerTracker()
        files.ingest(events)
        var streams = DecoderLifecycleTracker()
        streams.ingest(events)
        let reported = try #require(events.first { $0.kind == .fileReported }?.at)
        let upcoming = try #require(streams.upcoming(now: reported.addingTimeInterval(243)))
        #expect(upcoming.stage == .queued)
        #expect(upcoming.rate == 192_000)
        #expect(upcoming.depth == 24)
        #expect(!upcoming.changesCurrentItem)
        #expect(!upcoming.reported)
        let end = PredictedTrackEnd(
            musicFinish: 242.2, filePlayer: files.evidence(trackID: "track", estimatedStart: reported),
            streamReportedAt: streams.latestReportAt
        )
        #expect(end.finish == 244.0)
        #expect(end.filePlayerReportedAt == reported)
        #expect(end.accepts(upcoming.stage, since: upcoming.since))
    }

    @Test func musicIsMovedToTheEndOnlyWhereItsOwnFinishAgreesWithTheFilePlayers() {
        func end(_ scheduled: Double, finish: Double) -> PredictedTrackEnd {
            PredictedTrackEnd(musicFinish: finish, filePlayer: FilePlayerTracker.Evidence(
                lifecycle: "<0x1|I/AAA.01>", at: Self.at(0), codec: "paac", rate: 44_100, attributable: true,
                mediaEnd: scheduled
            ))
        }
        // Music's finish was wrong both ways on December 24, 2026. It lay 1.80 s short of the end of one file.
        let short = end(244.0, finish: 242.2)
        #expect(short.finish == 244.0)
        #expect(!short.movesToEnd)
        #expect(short.logNote == " (by the end Music's file player scheduled, 1.80 s after Music's finish)")
        // And about 3 s past the end of another: a finish of 391.81 s leaves 3.01 s at 388.800 s.
        let past = end(388.8, finish: 391.81)
        #expect(past.finish == 388.8)
        #expect(!past.movesToEnd)
        #expect(past.logNote == " (by the end Music's file player scheduled, 3.01 s before Music's finish)")

        // Within the margin the two are one end: the earlier of them, so that Music is never given a
        // position past its own finish. Music is moved to it, as for any other track.
        let agreeing = end(244.0, finish: 244.0)
        #expect(agreeing.finish == 244.0)
        #expect(agreeing.movesToEnd)
        #expect(agreeing.fromFilePlayer)
        #expect(agreeing.logNote == " (by the end Music's file player scheduled)")
        #expect(end(244.04, finish: 244.0).finish == 244.0)
        #expect(end(244.04, finish: 244.0).movesToEnd)
        #expect(end(243.96, finish: 244.0).finish == 243.96)
        #expect(end(243.96, finish: 244.0).movesToEnd)
        // Beyond it, to either side, the end is the file player's and Music is not moved.
        #expect(end(244.06, finish: 244.0).finish == 244.06)
        #expect(!end(244.06, finish: 244.0).movesToEnd)
        #expect(end(243.94, finish: 244.0).finish == 243.94)
        #expect(!end(243.94, finish: 244.0).movesToEnd)
        // A track by Music's own finish is moved to it, as before.
        #expect(PredictedTrackEnd(musicFinish: 242.2).movesToEnd)
        // A Music paused a tenth of a second before either end stands short of both.
        #expect(PredictedTrackEnd.finishAgreement < TrackEndHold.pauseBeforeEnd)
    }

    @Test func boundaryFallsOnTheFilesEndByTheEndItsPlayerScheduled() throws {
        // Music's position runs with the audio: 0 at 1 000 s, so the file of December 24, 2026, which
        // its player played to 244.000 s, ends at 1 244 s.
        let fileEnds = 1_244.0
        func boundary(finish: Double, now: TimeInterval) -> TimeInterval? {
            let timing = PredictiveSwitchTiming.evaluate(
                sampleAt: now - 0.05, position: now - 0.05 - 1_000, finish: finish, prebufferAge: 240,
                lead: TrackEndHold.decisionLead, now: now
            )
            if case let .fire(boundary) = timing { return boundary }
            return nil
        }
        // By Music's finish of 242.200 s the boundary falls 1.8 s before the file ends.
        let byMusic = try #require(boundary(finish: 242.2, now: 1_242.2 - TrackEndHold.decisionLead))
        #expect(abs(fileEnds - byMusic - 1.8) < 0.001)
        // By the end the file player scheduled it falls on the file's end, and nothing is due before.
        #expect(boundary(finish: 244.0, now: 1_242.2 - TrackEndHold.decisionLead) == nil)
        let byFilePlayer = try #require(boundary(finish: 244.0, now: fileEnds - TrackEndHold.decisionLead))
        #expect(abs(byFilePlayer - fileEnds) < 0.001)
    }

    @Test func codecCodesSayLossyLosslessOrNothing() {
        // Seen on this Mac on 2026-12-06: the file player's protected AAC, and the streaming player's
        // two codes, which its own reports bear out (no depth for `qaac`, 16 or 24 bits for `qlac`).
        #expect(AudioCodecCode.isLossy("paac") == true)
        #expect(AudioCodecCode.isLossy("qaac") == true)
        #expect(AudioCodecCode.isLossy("qlac") == false)
        // Core Audio's codes for the same codecs.
        #expect(AudioCodecCode.isLossy("aac") == true)
        #expect(AudioCodecCode.isLossy("aach") == true)
        #expect(AudioCodecCode.isLossy("aacp") == true)
        #expect(AudioCodecCode.isLossy(".mp3") == true)
        #expect(AudioCodecCode.isLossy("alac") == false)
        #expect(AudioCodecCode.isLossy("lpcm") == false)
        #expect(AudioCodecCode.isLossy("flac") == false)
        // Anything else is not guessed at.
        #expect(AudioCodecCode.isLossy("ec-3") == nil)
        #expect(AudioCodecCode.isLossy("PAAC") == nil)
        #expect(AudioCodecCode.isLossy("") == nil)
    }

    private let rateless = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: nil)

    @MainActor
    @Test func trackMusicGivesNoRateForIsShownInAmberFromTheFilePlayersReport() {
        let cue = FilePlayerCue(trackID: "catalog", codec: "paac", rate: 44_100)
        let display = FormatDisplay(verified: Format(), playback: rateless, filePlayer: cue)
        let title = display.statusBarTitle(showRate: true, showDepth: true)
        #expect(display.certainty == .filePlayer)
        #expect(display.certainty.rawValue == "Music's file player report, unverified")
        #expect(display.certainty.level == "filePlayer")
        #expect(display.certainty.isEstimate)
        #expect(!display.certainty.isConfirmed)
        #expect(display.lossy)
        #expect(display.format == Format(rate: 44_100))
        #expect(title.string == "≈44.1 kHz / lossy")
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemOrange)
        #expect(display.statusBarTitle(showRate: false, showDepth: true).string == "≈lossy")
        #expect(display.statusBarTitle(showRate: true, showDepth: false).string == "≈44.1 kHz")
        #expect(display.spokenLabel(showRate: true, showDepth: true, warning: false, arrow: nil, status: "")
            == "RateCue: ≈44.1 kHz / lossy. Music's file player report, unverified.")

        // Without the cue such a track has no format, as before.
        let bare = FormatDisplay(verified: Format(), playback: rateless)
        #expect(bare.certainty == .unknown)
        #expect(bare.text() == "— / —")
    }

    @Test func cueShowsOnlyWhatItKnows() {
        // A lossless file: the rate, and no bit depth, which the report does not give.
        let lossless = FormatDisplay(
            verified: Format(), playback: rateless, filePlayer: FilePlayerCue(trackID: "catalog", codec: "alac", rate: 96_000)
        )
        #expect(lossless.certainty == .filePlayer)
        #expect(lossless.text() == "≈96 kHz / —")
        #expect(!lossless.lossy)
        // A code RateCue does not know: the rate alone.
        let unknown = FormatDisplay(
            verified: Format(), playback: rateless, filePlayer: FilePlayerCue(trackID: "catalog", codec: "ec-3", rate: 48_000)
        )
        #expect(unknown.certainty == .filePlayer)
        #expect(unknown.text() == "≈48 kHz / —")
        #expect(!unknown.lossy)
        // No rate: nothing is shown from it. A lossy rendition is shown with its rate or not at all.
        for rate in [nil, 0] as [Int?] {
            let rateless = FormatDisplay(
                verified: Format(), playback: rateless, filePlayer: FilePlayerCue(trackID: "catalog", codec: "paac", rate: rate)
            )
            #expect(rateless.certainty == .unknown)
            #expect(rateless.text() == "— / —")
            #expect(!rateless.lossy)
        }
        // A report for another track, and a track that is not playing.
        let other = FilePlayerCue(trackID: "previous", codec: "paac", rate: 44_100)
        #expect(FormatDisplay(verified: Format(), playback: rateless, filePlayer: other).certainty == .unknown)
        let paused = Playback(state: .paused, trackID: "catalog", position: nil, file: nil, reportedRate: nil)
        let cue = FilePlayerCue(trackID: "catalog", codec: "paac", rate: 44_100)
        #expect(FormatDisplay(verified: Format(), playback: paused, filePlayer: cue).certainty == .unknown)
    }

    @Test func everythingElseOutranksTheFilePlayersReport() {
        let epoch = Epoch(playback: 1, route: 1)
        let cue = FilePlayerCue(trackID: "catalog", codec: "paac", rate: 44_100)
        // A track Music gives a rate for is shown from that rate, with or without its kind, as before.
        let rated = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: 48_000)
        let estimated = FormatDisplay(verified: Format(), playback: rated, filePlayer: cue)
        #expect(estimated.certainty == .estimated)
        #expect(estimated.text() == "≈48 kHz / —")
        let kind = FormatDisplay(
            verified: Format(), playback: rated, trackKind: TrackKindCue(trackID: "catalog", kind: "AAC audio file"),
            filePlayer: cue
        )
        #expect(kind.certainty == .trackKind)
        #expect(kind.text() == "≈48 kHz / lossy")
        // A reading of Music's panel, which needs no rate from Music's scripting interface.
        let panel = PanelFormatSnapshot(format: Format(rate: 44_100, depth: 24), epoch: epoch, trackID: "catalog")
        let read = FormatDisplay(verified: Format(), playback: rateless, panel: panel, epoch: epoch, filePlayer: cue)
        #expect(read.certainty == .panelSnapshot)
        #expect(read.text() == "≈44.1 kHz / 24-bit")
        // An authorized local file.
        let local = FormatDisplay(verified: Format(rate: 44_100, depth: 16), playback: rateless, filePlayer: cue)
        #expect(local.certainty == .verified)
    }

    @Test func diagnosticsLineSaysWhatIsShownAndWhy() {
        #expect(FilePlayerCue(trackID: "t", codec: "paac", rate: 44_100).statusText
            == "paac at 44100 Hz; shown as lossy, an estimate from Music's file player report")
        #expect(FilePlayerCue(trackID: "t", codec: "alac", rate: 96_000).statusText
            == "alac at 96000 Hz; a lossless file, and its bit depth is not in the report")
        #expect(FilePlayerCue(trackID: "t", codec: "ec-3", rate: 48_000).statusText
            == "ec-3 at 48000 Hz; the code is not one RateCue knows, so only the rate is shown")
        #expect(FilePlayerCue(trackID: "t", codec: "paac", rate: nil).statusText
            == "paac; the audio queue that gives its rate was not seen, so nothing is shown from it")
        #expect(FilePlayerCue(trackID: "t", codec: "paac", rate: nil).isLossy == true)
    }

    @Test func lossyFileLeavesNoLosslessPanelToRead() {
        // The automatic panel read is not sent for a lossy file, whether or not its rate was seen.
        let lossy = FilePlayerCue(trackID: "track", codec: "paac", rate: 44_100)
        #expect(lossy.rulesOutLosslessPanel)
        #expect(FilePlayerCue(trackID: "track", codec: "paac", rate: nil).rulesOutLosslessPanel)
        #expect(FilePlayerCue(trackID: "track", codec: ".mp3", rate: 48_000).rulesOutLosslessPanel)
        #expect(
            lossy.panelNotReadText
                == "Not read: Music plays this track as a lossy file (paac), which has no Lossless panel."
        )

        // A lossless file has a bit depth the panel could give, and an unknown code rules nothing out.
        #expect(!FilePlayerCue(trackID: "track", codec: "alac", rate: 96_000).rulesOutLosslessPanel)
        #expect(!FilePlayerCue(trackID: "track", codec: "lpcm", rate: 44_100).rulesOutLosslessPanel)
        #expect(!FilePlayerCue(trackID: "track", codec: "zzzz", rate: 44_100).rulesOutLosslessPanel)
    }

    @Test func menuStatusAndTheFormatToolCarryTheNewLevel() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func snapshot(codec: String?) -> MenuDiagnosticsSnapshot {
            MenuDiagnosticsSnapshot(
                snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
                menuTitle: "≈44.1 kHz / lossy", certainty: "Music's file player report, unverified",
                correlationScore: 0, correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
                correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
                displayRateHz: 44_100, displayLossy: true, certaintyLevel: "filePlayer", filePlayerCodec: codec
            )
        }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(codec: "paac"))
        let read = try store.read()
        #expect(read.filePlayerCodec == "paac")
        #expect(read.certaintyLevel == "filePlayer")
        #expect(read.displayLossy == true)
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains("\"filePlayerCodec\" : \"paac\""))

        // The format tool gives the level and what it means, and not the code.
        let format = try FormatOutput.make(read)
        #expect(format["certainty"] as? String == "filePlayer")
        #expect(format["estimate"] as? Bool == true)
        #expect(format["confirmed"] as? Bool == false)
        #expect(format["lossy"] as? Bool == true)
        #expect(format["sourceRateHz"] as? Int == 44_100)
        #expect(format["sourceBitDepth"] is NSNull)
        #expect(!String(describing: format).contains("paac"))

        // A snapshot from a build without the field still reads, with it absent.
        try store.write(snapshot(codec: nil))
        #expect(try store.read().filePlayerCodec == nil)
        let olderJSON = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(!olderJSON.contains("filePlayerCodec"))
    }
}
