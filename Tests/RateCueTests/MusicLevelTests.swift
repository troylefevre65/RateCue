// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import RateCueMCPCore
import Testing

/// The level Music gives a track by Sound Check: how it is read from the log, which item it belongs to,
/// when RateCue warns of it and in what words, and where the value is carried.
struct MusicLevelTests {
    // MARK: - Records

    // Verbatim records from Music on macOS 27.3.1, captured 2026-12-26 while a station played with Sound
    // Check off in Music's settings. They carry no track metadata. The level's record begins with spaces.
    private static func level(_ channel: String, _ scalar: String, on: Bool = true) -> String {
        "       MEMixerChannel.cpp:4988  ionc@\(channel) offline false, Sound Check \(on ? "on" : "off"), "
            + "flags 0x0, err 0, scalar \(scalar)"
    }

    private static func ordered(_ item: String, _ rest: String) -> String {
        "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: \(item) ordered rendering for \(rest)"
    }

    private static func report(
        _ item: String, _ rate: Int, _ depth: Int, player: String = "0x7744f10c00|P/AU"
    ) -> String {
        "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical][\(player)]: \(item): "
            + "[AudioFormat qlac is  decodable] [AudioChannels 2] [Spatialization Eligible yes] "
            + "[Client permits multi: no, stereo: no] [Spatialization no] [StereoSpatialization no] "
            + "[Rendition Lossless] [SampleRate \(rate)] [BitDepth \(depth)] [Immersive rendering no]"
    }

    private static let startOfWDZ = "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical]"
        + "[0x7744f10c00|P/AU]: <0x77457f4000|I/WDZ.01>: (8): playback switches; startTime nan desiredRate is "
        + "1.000000 rate 0.000000 at currentTime 0.000000 track 1 first image 0 Variant [<FigAlternate( 1):"
        + "[0x77581f9680] [Peak/Avg 1084017/1000982] [AudioOnly] [AudioGroup audio-alac-stereo-44100-16] [alac] "
        + "[StableID ld7318nny]>]"

    private static let rfz = "<0x77456e8000|I/RFZ.01>"
    private static let wdz = "<0x77457f4000|I/WDZ.01>"
    private static let hoq = "<0x7746c82000|I/HOQ.01>"

    private struct Logged {
        let time: String
        let thread: Int
        let message: String

        init(_ time: String, _ thread: Int, _ message: String) {
            self.time = time
            self.thread = thread
            self.message = message
        }
    }

    /// The change from a 192 kHz item to one at 44.1 kHz, and a track put next 2 minutes into the second.
    /// Music makes the second item's queue 21 s ahead, and a last short one for the end of the first.
    private static let changeOfRate = [
        Logged("19:02:39.054116", 6_024_573, level("0x7744def200", "0.891")),
        Logged("19:02:39.054310", 6_024_573, ordered(rfz, "track 2 from 14.5 to 29.1; first to display is 14.5 should preroll 0")),
        Logged("19:02:39.421075", 6_026_204, report(rfz, 192_000, 24)),
        Logged("19:05:44.732209", 6_024_573, level("0x7745c50a00", "0.579")),
        Logged("19:05:44.732408", 6_024_573, startOfWDZ),
        Logged("19:05:44.732413", 6_024_573, ordered(wdz, "track 1 from 0 to 14.4893; first to display is 0 should preroll 0")),
        Logged("19:06:05.816140", 6_028_062, level("0x7744b43200", "0.891")),
        Logged("19:06:05.816428", 6_028_062, level("0x7745c50a00", "0.579")),
        Logged("19:06:05.827575", 6_029_677, level("0x7745c50a00", "0.579")),
        Logged("19:06:05.830819", 6_024_573, level("0x7744b43200", "0.891")),
        Logged("19:06:05.844381", 6_028_818, level("0x7745c53200", "0.891")),
        Logged("19:06:05.844551", 6_028_818, ordered(rfz, "track 2 from 205.61 to 205.61; first to display is 205.61 should preroll 0")),
        Logged("19:06:05.970282", 6_028_062, report(rfz, 192_000, 24)),
        Logged("19:06:06.155511", 6_029_684, report(wdz, 44_100, 16)),
        Logged("19:06:06.156457", 6_029_684, report(wdz, 44_100, 16)),
        Logged("19:06:06.866769", 6_028_817, level("0x7745c50a00", "0.579")),
        Logged("19:08:21.428302", 6_030_314, level("0x7745c50a00", "1.000", on: false))
    ]

    private static func events(_ records: [Logged]) throws -> [MusicDecoderEvent] {
        try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: records.map {
            ["timestamp": "2026-12-26 \($0.time)-0700", "eventMessage": $0.message, "threadID": $0.thread]
        }))
    }

    private static func followed(_ records: [Logged]) throws -> MusicLevelTracker {
        var tracker = MusicLevelTracker()
        tracker.ingest(try events(records))
        return tracker
    }

    private static let base = Date(timeIntervalSince1970: 1_798_337_144)

    private static func at(_ offset: TimeInterval) -> Date { base.addingTimeInterval(offset) }

    private static func set(_ channel: String, _ offset: TimeInterval, _ scale: Double, thread: UInt64 = 1) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .levelSet, lifecycle: "", at: at(offset), channel: channel, scale: scale, thread: thread)
    }

    private static func begun(_ item: String, _ offset: TimeInterval, thread: UInt64 = 1) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .prebuffered, lifecycle: item, at: at(offset), rate: 44_100, depth: 16, thread: thread)
    }

    private static func reported(_ item: String, _ offset: TimeInterval, player: String = "P/AA") -> MusicDecoderEvent {
        MusicDecoderEvent(
            kind: .reported, lifecycle: item, at: at(offset), rate: 44_100, depth: 16, player: player, thread: 9
        )
    }

    // MARK: - Reading a record

    @Test func theRecordGivesTheChannelAndWhatItsSamplesAreMultipliedBy() throws {
        let down = try #require(MusicDecoderEventParser.event(message: Self.level("0x7744ba5400", "0.613"), at: Self.base))
        #expect(down.kind == .levelSet)
        #expect(down.channel == "0x7744ba5400")
        #expect(down.scale == 0.613)
        // It names no item.
        #expect(down.lifecycle.isEmpty)
        let off = MusicDecoderEventParser.event(message: Self.level("0x7745c50a00", "1.000", on: false), at: Self.base)
        #expect(off?.scale == 1)
        let up = MusicDecoderEventParser.event(message: Self.level("0x7745c50a00", "1.288"), at: Self.base)
        #expect(up?.scale == 1.288)
    }

    @Test func aRecordThatSetNoLevelIsNotRead() {
        let record = Self.level("0x7744ba5400", "0.613")
        for (part, other) in [
            // A channel that renders offline is not heard.
            ("offline false", "offline true"),
            // With an error the level was not set.
            ("err 0,", "err -50,"),
            ("scalar 0.613", "scalar 0.000"),
            ("scalar 0.613", "scalar 99.000"),
            ("scalar 0.613", "scalar nan"),
            ("scalar 0.613", "scalar -0.613"),
            ("scalar 0.613", "scalar 0.613 of something else"),
            ("ionc@0x7744ba5400", "ionc@"),
            ("Sound Check on", "Sound Check unknown")
        ] {
            #expect(record.contains(part))
            #expect(MusicDecoderEventParser.event(message: record.replacingOccurrences(of: part, with: other), at: Self.base) == nil)
        }
        // Music's own record of the setting names an item, and its value is private.
        #expect(MusicDecoderEventParser.event(
            message: "<<<< FigPlayerOverlap >>>> itemoverlap_SetProperty: item <0x75db300a80|I/YHV.01> "
                + "SoundCheckVolumeNormalization set to <private>", at: Self.base
        ) == nil)
    }

    @Test func thePredicateAsksForTheRecordAndNotForThePrivateOne() {
        #expect(MusicDecoderEventParser.predicate.contains(#"eventMessage CONTAINS ", Sound Check o""#))
        #expect(!MusicDecoderEventParser.predicate.contains("SoundCheckVolumeNormalization"))
        #expect(MusicDecoderEventParser.version >= 14)
    }

    /// The thread ties a level to the item logged beside it, so it is read from both forms of the log.
    @Test func theThreadIsReadWithTheRecord() throws {
        let record: [String: Any] = [
            "timestamp": "2026-12-26 19:05:44.732209-0700", "eventMessage": Self.level("0x7745c50a00", "0.579"),
            "threadID": 6_024_573
        ]
        let shown = try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: [record]))
        #expect(shown.map(\.thread) == [6_024_573])
        let line = try JSONSerialization.data(withJSONObject: record)
        #expect(MusicDecoderEventParser.LineParser().event(line: line) == shown.first)
        // A record without a thread is still a record.
        let bare = try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: [
            ["timestamp": "2026-12-26 19:05:44.732209-0700", "eventMessage": Self.level("0x7745c50a00", "0.579")]
        ]))
        #expect(bare.map(\.scale) == [0.579])
        #expect(bare.first?.thread == nil)
    }

    /// The level is no evidence of a format: the trackers that work one out are the same without it.
    @Test func theLevelTellsTheFormatTrackersNothing() throws {
        let all = try Self.events(Self.changeOfRate)
        let formats = all.filter { $0.kind != .levelSet }
        #expect(formats.count < all.count)
        var with = DecoderLifecycleTracker(), without = DecoderLifecycleTracker()
        with.ingest(all)
        without.ingest(formats)
        #expect(with.lifecycles == without.lifecycles)
        #expect(with.lifecycles.count == 2)
        var files = FilePlayerTracker(), watch = StepBackWatch()
        for event in all where event.kind == .levelSet {
            let taken = files.ingest(event), back = watch.note(event, taken: false, age: 0, now: 1)
            #expect(!taken)
            #expect(back == nil)
        }
    }

    // MARK: - Which item a level belongs to

    @Test func anItemWithAQueueOfItsOwnHasTheLevelLoggedBesideItsStart() throws {
        let tracker = try Self.followed(Self.changeOfRate.filter { $0.time < "19:06:06.5" })
        #expect(tracker.level(of: Self.rfz) == 0.891)
        #expect(tracker.level(of: Self.wdz) == 0.579)
    }

    /// The next item's queue, and the last short one for the item playing, both have a level newer than
    /// the one that is heard.
    @Test func theNewestLevelIsNotAlwaysTheOneThatIsHeard() throws {
        var tracker = MusicLevelTracker()
        var heard: [Double?] = []
        for event in try Self.events(Self.changeOfRate.filter { $0.time < "19:06:05.95" }) {
            tracker.ingest(event)
            if event.at > Self.at(-120) { heard.append(tracker.level(of: Self.rfz)) }
        }
        #expect(heard.count == 9)
        #expect(heard.allSatisfy { $0 == 0.891 })
        // The item ahead has a level already, and is not said to play at one until Music reports it.
        #expect(tracker.level(of: Self.wdz) == nil)
    }

    @Test func theLevelOfAnItemWithAQueueOfItsOwnIsKnownBeforeItPlays() throws {
        // 21 seconds before the 44.1 kHz item is reported, while the 192 kHz one plays at its own level.
        let ahead = try Self.followed(Array(Self.changeOfRate[..<6]))
        #expect(ahead.level(prepared: Self.wdz) == 0.579)
        #expect(ahead.level(of: Self.wdz) == nil)
        #expect(ahead.level(of: Self.rfz) == 0.891)
        // One that will follow on the queue that is playing has none yet.
        #expect(ahead.level(prepared: Self.hoq) == nil)
        // The newest level of its channel counts.
        let since = try Self.followed(Self.changeOfRate)
        #expect(since.level(prepared: Self.wdz) == 1)
    }

    @Test func aChangeInTheMiddleOfATrackIsSeenAtOnce() throws {
        var tracker = try Self.followed(Self.changeOfRate.dropLast())
        #expect(tracker.level(of: Self.wdz) == 0.579)
        let last = try #require(try Self.events(Self.changeOfRate).last)
        let changed = tracker.ingest(last)
        #expect(changed)
        #expect(tracker.level(of: Self.wdz) == 1)
    }

    private static let djb = "<0x77458b7000|I/DJB.01>"

    /// A track of a station on Dec 27, 2026, paused by the listener after 2 min 45 s for 85 seconds. Music made
    /// it another queue at once, on another channel, and reported it there when it went on.
    private static let pause = [
        Logged("16:19:23.397577", 8_266_706, level("0x773f900a00", "0.447")),
        Logged("16:19:23.397790", 8_266_706, ordered(djb, "track 1 from 0 to 14.4893; first to display is 0 should preroll 0")),
        Logged("16:19:23.429971", 8_266_706, report(djb, 44_100, 16)),
        Logged("16:19:24.614575", 8_275_736, level("0x773f900a00", "0.447")),
        Logged("16:22:08.391550", 8_275_771, level("0x77406e1400", "0.447")),
        Logged("16:22:08.391801", 8_275_771, ordered(djb, "track 2 from 164.707 to nan; first to display is 164.707 should preroll 0")),
        Logged("16:23:33.266711", 8_280_598, report(djb, 44_100, 16))
    ]

    /// `menu-status` gives the level in a pause too, for a remote that is about to put a song next.
    @Test func aPauseKeepsTheLevelOnTheQueueTheTrackGoesOnWith() throws {
        #expect(try Self.followed(Array(Self.pause.prefix(4))).level(paused: Self.djb) == 0.447)
        #expect(try Self.followed(Self.pause.dropLast()).level(paused: Self.djb) == 0.447)
        #expect(try Self.followed(Self.pause).level(paused: Self.djb) == 0.447)
        #expect(MusicLevelTracker().level(paused: Self.djb) == nil)
    }

    /// A track that followed on the queue of the one before has none of its own, until Music makes it one.
    @Test func aTrackPausedOnTheQueueOfTheOneBeforeHasTheLevelOfThatQueue() {
        var tracker = MusicLevelTracker()
        tracker.ingest([
            Self.set("one", 0, 0.5), Self.begun("A", 0.0002), Self.reported("A", 0.1),
            Self.set("one", 199, 0.7), Self.reported("B", 200.5)
        ])
        #expect(tracker.level(paused: "B") == 0.7)
        tracker.ingest([Self.set("two", 230, 0.7), Self.begun("B", 230.0002), Self.set("two", 240, 1)])
        #expect(tracker.level(paused: "B") == 1)
    }

    /// A song put next ends the levelling of the current track. Nobody has seen yet when Music does that in a
    /// pause. If it is done there and then, it is on the new queue, and the level given follows it. The record
    /// for it is made up.
    @Test func aLevelThatChangesInAPauseIsSeenBeforeTheTrackGoesOn() throws {
        let ended = Logged("16:22:40.000000", 8_275_771, Self.level("0x77406e1400", "1.000", on: false))
        let tracker = try Self.followed(Self.pause.dropLast() + [ended])
        #expect(MusicLevel.percent(tracker.level(paused: Self.djb)) == 100)
        // By the queue that played before the pause nothing has changed.
        #expect(MusicLevel.percent(tracker.level(of: Self.djb)) == 45)
        let gone = try Self.followed(Self.pause.dropLast() + [ended, Self.pause[6]])
        #expect(MusicLevel.percent(gone.level(of: Self.djb)) == 100)
    }

    /// An item at the rate of the one before follows on the same queue. Its level is the queue's, set
    /// 1.5 s before the item is reported, and no start stands beside it.
    @Test func anItemThatFollowsOnTheSameQueuePlaysOnItsChannel() {
        var tracker = MusicLevelTracker()
        tracker.ingest([
            Self.set("0xa", 0, 0.562), Self.begun("<0x1|I/AAA.01>", 0.0002), Self.reported("<0x1|I/AAA.01>", 0.4),
            Self.begun("<0x2|I/BBB.01>", 340, thread: 2),
            Self.set("0xa", 355, 0.750, thread: 3), Self.reported("<0x2|I/BBB.01>", 356.46),
            Self.begun("<0x3|I/CCC.01>", 650, thread: 2), Self.reported("<0x3|I/CCC.01>", 666)
        ])
        #expect(tracker.level(of: "<0x2|I/BBB.01>") == 0.750)
        // The third has the level of the second, and no record of its own.
        #expect(tracker.level(of: "<0x3|I/CCC.01>") == 0.750)
        tracker.ingest(Self.set("0xa", 700, 1))
        #expect(tracker.level(of: "<0x3|I/CCC.01>") == 1)
    }

    /// As logged on Dec 27, 2026: Music sets the level of an item on the queue it follows on while the item
    /// before is still heard, some 1.3 to 1.5 s before that one ends.
    @Test func theLevelOfAnItemThatFollowsOnTheSameQueueIsKnownBeforeItPlays() {
        let (first, second, third) = ("<0x1|I/MIE.01>", "<0x2|I/OVU.01>", "<0x3|I/WLS.01>")
        var tracker = MusicLevelTracker()
        tracker.ingest([
            Self.set("0xa", 0, 0.668), Self.begun(first, 0.000_2), Self.reported(first, 16.965),
            Self.set("0xa", 17.436, 0.668), Self.begun(second, 186.592, thread: 2)
        ])
        // The first ends at 204.2 s by Music's position and finish. Nothing says how the second will play.
        #expect(tracker.level(prepared: second) == nil)
        #expect(tracker.level(following: first, endingAt: Self.at(204.2)) == nil)
        // A level set just then on another channel is that of another queue.
        tracker.ingest(Self.set("0xc", 202.6, 0.891, thread: 4))
        #expect(tracker.level(following: first, endingAt: Self.at(204.2)) == nil)
        tracker.ingest(Self.set("0xa", 202.843, 0.487, thread: 3))
        #expect(tracker.level(following: first, endingAt: Self.at(204.2)) == 0.487)
        tracker.ingest([Self.reported(second, 204.356), Self.begun(third, 403.869, thread: 2)])
        #expect(tracker.level(of: second) == 0.487)
        #expect(tracker.level(following: second, endingAt: Self.at(424.64)) == nil)
        tracker.ingest(Self.set("0xa", 423.307, 0.917, thread: 3))
        #expect(tracker.level(following: second, endingAt: Self.at(424.64)) == 0.917)
        // Of an item whose report was not seen, nothing is known.
        #expect(tracker.level(following: "<0x9|I/ZZZ.01>", endingAt: Self.at(424.64)) == nil)
    }

    /// The same with a level the queue has already, which Music logs all the same.
    @Test func anItemThatIsLeftAloneLikeTheOneBeforeIsKnownToBe() {
        var tracker = MusicLevelTracker()
        let playing = "<0x1|I/TVY.01>"
        tracker.ingest([
            Self.set("0xb", 0, 1), Self.begun(playing, 0.000_9), Self.reported(playing, 0.097), Self.set("0xb", 0.484, 1),
            Self.begun("<0x2|I/JIY.01>", 265.868, thread: 2)
        ])
        #expect(tracker.level(following: playing, endingAt: Self.at(444.57)) == nil)
        tracker.ingest(Self.set("0xb", 443.243, 1, thread: 3))
        #expect(tracker.level(following: playing, endingAt: Self.at(444.57)) == 1)
    }

    /// A seek gives the item a new queue on another channel. The item plays on it once it is reported
    /// again, and it is that channel the next change is for.
    @Test func afterASeekTheItemPlaysOnItsNewChannel() {
        let item = "<0x1|I/AAA.01>"
        var tracker = MusicLevelTracker()
        tracker.ingest([
            Self.set("0xa", 0, 0.5), Self.begun(item, 0), Self.reported(item, 0.4),
            Self.set("0xb", 60, 0.7), Self.begun(item, 60)
        ])
        #expect(tracker.level(of: item) == 0.5)
        tracker.ingest(Self.reported(item, 60.4))
        #expect(tracker.level(of: item) == 0.7)
        tracker.ingest(Self.set("0xa", 90, 0.9, thread: 2))
        #expect(tracker.level(of: item) == 0.7)
        tracker.ingest(Self.set("0xb", 100, 1, thread: 2))
        #expect(tracker.level(of: item) == 1)
    }

    /// The file player makes the queue first and sets its level a millisecond later.
    @Test func theFilePlayersLevelComesAfterItsQueue() throws {
        let item = "<0x75d908c000|I/YHV.01>"
        let records = [
            Logged("13:11:46.978120", 5_288_026, "<<<< FigFilePlayer >>>> itemfig_createRenderTriplesForAudio: \(item) "
                + "created new audio render pipeline 0x75c14b3340 RP/BG.08"),
            Logged("13:11:46.979034", 5_288_026, Self.level("0x75c9dd8000", "0.708")),
            Logged("13:11:47.662410", 5_288_959, "<<<< FigFilePlayer >>>> itemfig_ReportAudioPlaybackThroughFigLog: "
                + "[QE Critical][0x75d3cd3200|P/BG]: \(item): [AudioFormat paac] [AudioChannels 2] "
                + "[Spatialization Eligible yes] [Client permits multi: no, stereo: no] [Spatialization no] "
                + "[StereoSpatialization no] [item requires immersive rendering no]")
        ]
        #expect(try Self.followed(records).level(of: item) == 0.708)
        // The live stream and a read of the log can deliver the two in either order.
        var tracker = MusicLevelTracker()
        let events = try Self.events(records)
        for event in [events[1], events[0], events[2]] { tracker.ingest(event) }
        #expect(tracker.level(of: item) == 0.708)
        // With no level the item has none, and one set much later is not its own.
        #expect(try Self.followed([records[0], records[2]]).level(of: item) == nil)
        #expect(try Self.followed([
            records[0], records[2], Logged("13:11:49.000000", 5_288_026, Self.level("0x75c9dd8000", "0.708"))
        ]).level(of: item) == nil)
    }

    @Test func aLevelFromAnotherThreadIsNotTheItems() {
        var tracker = MusicLevelTracker()
        tracker.ingest([
            Self.set("0xa", 0, 0.5), Self.set("0xb", 0.0001, 0.7, thread: 2),
            Self.begun("<0x1|I/AAA.01>", 0.0003), Self.reported("<0x1|I/AAA.01>", 0.4)
        ])
        #expect(tracker.level(of: "<0x1|I/AAA.01>") == 0.5)
    }

    /// RateCue was opened a moment before the item began, so nothing is known of the queue it follows on.
    @Test func withoutTheItemBeforeTheOnlyChannelSetJustBeforeIsTaken() {
        let item = Self.hoq
        var tracker = MusicLevelTracker()
        tracker.ingest([Self.set("0xa", 0, 0.750), Self.reported(item, 1.46)])
        #expect(tracker.level(of: item) == 0.750)
        // Of two channels neither is taken. No warning is better than one about another track.
        var two = MusicLevelTracker()
        two.ingest([Self.set("0xa", 0, 0.750), Self.set("0xb", 0.2, 0.891, thread: 2), Self.reported(item, 1.46)])
        #expect(two.level(of: item) == nil)
        // Nor is one set long before.
        var old = MusicLevelTracker()
        old.ingest([Self.set("0xa", 0, 0.750), Self.reported(item, 5)])
        #expect(old.level(of: item) == nil)
        // What is known of the channel is not lost when later records arrive.
        tracker.ingest([Self.set("0xb", 1.5, 0.891, thread: 2), Self.reported(item, 30)])
        #expect(tracker.level(of: item) == 0.750)
    }

    /// The live stream can lose a record, and a read of the log then brings it after later ones, along
    /// with those already known.
    @Test func aRecordTheStreamLostIsMadeUpForByAReadOfTheLog() throws {
        let events = try Self.events(Self.changeOfRate.dropLast())
        for lost in events.indices {
            var tracker = MusicLevelTracker()
            for (index, event) in events.enumerated() where index != lost { tracker.ingest(event) }
            tracker.ingest(events)
            #expect(tracker.level(of: Self.rfz) == 0.891, "without record \(lost)")
            #expect(tracker.level(of: Self.wdz) == 0.579, "without record \(lost)")
        }
    }

    @Test func aRecordDeliveredTwiceChangesNothing() throws {
        let events = try Self.events(Self.changeOfRate)
        var tracker = MusicLevelTracker()
        tracker.ingest(events)
        for event in events where event.kind == .levelSet || event.kind == .reported {
            let changed = tracker.ingest(event)
            #expect(!changed)
        }
        #expect(tracker.level(of: Self.wdz) == 1)
    }

    /// Music crossfades with two players, each with a queue of its own.
    @Test func eachOfTwoPlayersKeepsItsOwnChannel() {
        var tracker = MusicLevelTracker()
        tracker.ingest([
            Self.set("0xa", 0, 0.5), Self.begun("<0x1|I/AAA.01>", 0), Self.reported("<0x1|I/AAA.01>", 0.4, player: "P/AA"),
            Self.set("0xb", 100, 0.7), Self.begun("<0x2|I/BBB.01>", 100), Self.reported("<0x2|I/BBB.01>", 100.4, player: "P/BB"),
            // Each follows on its own player's queue, with no level beside its start.
            Self.reported("<0x3|I/CCC.01>", 200, player: "P/AA"), Self.reported("<0x4|I/DDD.01>", 300, player: "P/BB")
        ])
        #expect(tracker.level(of: "<0x3|I/CCC.01>") == 0.5)
        #expect(tracker.level(of: "<0x4|I/DDD.01>") == 0.7)
    }

    /// Music logs starts for the animated covers in its window, many in a burst. They have no level and
    /// must not push out what is known of the track.
    @Test func animatedCoversDoNotPushOutTheTrack() {
        var tracker = MusicLevelTracker()
        tracker.ingest([
            Self.set("0xa", 0, 0.5), Self.begun("<0x1|I/AAA.01>", 0.0002), Self.reported("<0x1|I/AAA.01>", 0.4)
        ])
        for index in 0..<500 {
            let changed = tracker.ingest(Self.begun("<0x9|I/V\(index).01>", 10 + Double(index) / 10, thread: 5))
            #expect(!changed)
        }
        #expect(tracker.level(of: "<0x1|I/AAA.01>") == 0.5)
        tracker.ingest(Self.reported("<0x2|I/BBB.01>", 200))
        #expect(tracker.level(of: "<0x2|I/BBB.01>") == 0.5)
    }

    /// What is kept is bounded, and hours of listening leave the track that is playing known.
    @Test func hoursOfTracksKeepTheOneThatPlays() {
        var tracker = MusicLevelTracker()
        for index in 0..<400 {
            let start = Double(index) * 240, item = "<0x\(index)|I/AAA.\(index)>", scale = 0.4 + Double(index % 20) / 40
            // Every other item has a queue of its own; the rest follow on the one before.
            if index.isMultiple(of: 2) {
                tracker.ingest([Self.set("0x\(index % 7)a", start - 0.4, scale), Self.begun(item, start - 0.4)])
            } else {
                tracker.ingest(Self.set("0x\((index - 1) % 7)a", start - 1.5, scale))
            }
            tracker.ingest(Self.reported(item, start))
            #expect(tracker.level(of: item) == scale)
        }
    }

    /// A long run of tracks at one rate, all on the first one's queue. What tied that queue to its
    /// channel is long out of the records kept, and the channel is still known.
    @Test func aLongRunOnOneQueueStaysOnItsChannel() {
        var tracker = MusicLevelTracker()
        tracker.ingest([Self.set("0xa", 0, 0.5), Self.begun("<0x0|I/AAA.0>", 0)])
        for index in 0..<200 {
            let item = "<0x\(index)|I/AAA.\(index)>"
            tracker.ingest(Self.reported(item, 0.4 + Double(index) * 240))
            #expect(tracker.level(of: item) == 0.5)
        }
    }

    // MARK: - The warning

    @Test func onlyANumberALevelCanBeIsAReading() {
        #expect(MusicLevel.reading(0.579) == 0.579)
        #expect(MusicLevel.reading(1) == 1)
        #expect(MusicLevel.reading(16) == 16)
        for raw in [nil, 0, -0.5, 16.1, .nan, .infinity] as [Double?] { #expect(MusicLevel.reading(raw) == nil) }
        #expect(MusicLevel.percent(0.579) == 58)
        #expect(MusicLevel.percent(1.288) == 129)
        #expect(MusicLevel.percent(nil) == nil)
        #expect(MusicLevel.percentRange == 0...1_600)
    }

    @Test func theWarningIsShownOnlyForAChangedLevelAndOnlyWhileRateCueSwitches() {
        for level in [nil, 1, 0.996, 1.004, 0, 99] as [Double?] {
            #expect(!MusicLevel.isChanged(level))
            #expect(!MusicLevel.warns(level, rateCueSwitches: true))
            #expect(MusicLevel.menuTitle(for: level, rateCueSwitches: true) == nil)
            #expect(MusicLevel.warning(for: level, rateCueSwitches: true) == nil)
        }
        // The smallest step Music makes, a quarter of a decibel, is a change either way.
        for level in [0.972, 1.029, 0.398, 1.288] {
            #expect(MusicLevel.isChanged(level))
            #expect(MusicLevel.warns(level, rateCueSwitches: true))
            #expect(!MusicLevel.warns(level, rateCueSwitches: false))
            #expect(MusicLevel.menuTitle(for: level, rateCueSwitches: false) == nil)
            #expect(MusicLevel.warning(for: level, rateCueSwitches: false) == nil)
        }
        #expect(MusicLevel.menuTitle(for: 0.579, rateCueSwitches: true) == "↓ Music Turns This Track Down to 58%…")
        #expect(MusicLevel.menuTitle(for: 1.288, rateCueSwitches: true) == "↑ Music Turns This Track Up to 129%…")
    }

    /// The owner's wish of Dec 26, 2026: a slider that is not at full, and a station, are told apart.
    @Test func whatMusicDoesHasAnArrowAndTheVolumeSliderTheWarningMark() throws {
        #expect(MusicLevel.arrow(for: 0.579, rateCueSwitches: true) == .down)
        #expect(MusicLevel.arrow(for: 1.288, rateCueSwitches: true) == .up)
        // Where there is no line in the menu, there is no arrow either.
        for (level, switches) in [(0.579, false), (1.288, false), (1, true), (0.9999, true), (nil, true)] as [(Double?, Bool)] {
            #expect(MusicLevel.arrow(for: level, rateCueSwitches: switches) == nil)
            #expect(MusicLevel.menuTitle(for: level, rateCueSwitches: switches) == nil)
        }
        let level = try #require(MusicLevel.menuTitle(for: 0.579, rateCueSwitches: true))
        let slider = try #require(MusicVolume.menuTitle(for: 58, rateCueSwitches: true))
        #expect(level.hasPrefix(MenuBarBrand.LevelArrow.down.symbol + " "))
        #expect(slider.hasPrefix(MenuBarBrand.warning + " "))
        // The explanation says which mark stands for what.
        let detail = try #require(MusicLevel.warning(for: 0.579, rateCueSwitches: true)).detail
        #expect(detail.contains("So the menu bar shows an arrow for it. A ⚠ stands for something you can put right, such as Music's volume slider below 100%."))
    }

    @Test func theExplanationSaysWhatMusicDoesAndWhenItLeavesATrackAlone() throws {
        let down = try #require(MusicLevel.warning(for: 0.579, rateCueSwitches: true))
        #expect(down.title == "Music turns this track down to 58%")
        #expect(down.detail.contains("It multiplies every sample of this one by 0.579, which makes it 4.7 dB quieter, before the audio reaches your output device."))
        #expect(down.detail.contains("Music's volume slider does not show it."))
        // The format on display is not withdrawn: it is still the track's.
        #expect(down.detail.contains("The rate and bit depth RateCue shows are still the track's"))
        // What was read is told apart from what is worked out, and why it can matter is a reason, said as one.
        #expect(down.detail.contains("RateCue read the number in Music's log. The rest is worked out from it, and nothing was measured at the device.\n\n"))
        #expect(down.detail.contains("Why it can matter: the changed samples may need more precision than the recording's bit depth. On a device set to that depth the quietest detail can be lost, and the music sits closer to the DAC's own noise. At Least 24 Bits "))
        #expect(down.detail.contains("Music calls this Sound Check, and does it to every track while Sound Check is on in its settings, under Playback."))
        #expect(down.detail.contains("To the tracks of a station it does the same while Sound Check is off, and RateCue knows of no setting that stops that."))
        #expect(down.detail.contains("Played from its album or from a playlist, with Sound Check off, the track is left alone."))
        #expect(down.detail.contains("RateCue changes nothing in Music."))
        let up = try #require(MusicLevel.warning(for: 1.288, rateCueSwitches: true))
        #expect(up.title == "Music turns this track up to 129%")
        #expect(up.detail.contains("by 1.288, which makes it 2.2 dB louder"))
        #expect(up.detail.contains("the changed samples may need more precision than the recording's bit depth. At Least 24 Bits When Music Changes the Level, "))
        // What there is to do about it is said in both, and beside the volume slider.
        let slider = try #require(MusicVolume.warning(for: 58, rateCueSwitches: true))
        for text in [down.detail, up.detail, slider.detail] {
            #expect(text.contains(". At Least 24 Bits When Music Changes the Level, an option under MIDI Setup Switcher that is off by default, selects at least 24-bit output for such a track when available, to reduce the risk of losing precision. The device is then not at the track's own bit depth.\n"))
        }
        #expect(!up.detail.contains("quietest detail"))
        for text in [down.detail, up.detail, MusicLevel.toolTip] { #expect(!text.lowercased().contains("bit-perfect")) }
        #expect(MusicLevel.toolTip.count < 400)
        #expect(MusicLevel.toolTip.contains("its volume slider does not show it"))
    }

    @Test func theSessionLogNotesWhenMusicBeginsAndStops() {
        #expect(MusicLevel.logLine(from: nil, to: 0.579)
            == "Music turns the track down to 58%, 4.7 dB quieter, by Sound Check. Its volume slider does not show it.")
        #expect(MusicLevel.logLine(from: 1, to: 1.288)
            == "Music turns the track up to 129%, 2.2 dB louder, by Sound Check. Its volume slider does not show it.")
        #expect(MusicLevel.logLine(from: 0.579, to: 1) == "Music no longer changes the level of what it plays.")
        // The next track of a station has another level: no line for each.
        #expect(MusicLevel.logLine(from: 0.579, to: 0.891) == nil)
        #expect(MusicLevel.logLine(from: nil, to: 1) == nil)
        #expect(MusicLevel.logLine(from: 1, to: 1) == nil)
        #expect(MusicLevel.logLine(from: 0.579, to: nil) == nil)
    }

    @Test func copyDiagnosticsGivesTheValue() {
        #expect(MusicLevel.diagnosticsText(nil) == "not read")
        #expect(MusicLevel.diagnosticsText(99) == "not read")
        #expect(MusicLevel.diagnosticsText(1) == "100%, the samples are left alone")
        #expect(MusicLevel.diagnosticsText(0.579) == "58%, 4.7 dB quieter")
        #expect(MusicLevel.diagnosticsText(1.288) == "129%, 2.2 dB louder")
    }

    // MARK: - menu-status and the MCP helper

    /// In a pause there is a level and no format.
    private func snapshotInAPause(level: Int?) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "RateCue", certainty: "Unknown source format", correlationScore: 0,
            correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "paused", automaticPanelStatus: nil,
            displayLossy: false, certaintyLevel: "unknown", musicVolume: 100, soundCheckLevel: level
        )
    }

    @Test func theFormatToolGivesTheLevelInAPauseWithNoFormatBesideIt() throws {
        let given = try FormatOutput.make(snapshotInAPause(level: 32))
        #expect(given["soundCheckLevel"] as? Int == 32)
        #expect(given["sourceRateHz"] is NSNull)
        #expect(given["bitsKept"] is NSNull)
        #expect(try FormatOutput.make(snapshotInAPause(level: nil))["soundCheckLevel"] is NSNull)
    }

    private func snapshot(level: Int?) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "44.1 kHz / 16-bit ↓", certainty: "Decoder confirmed", correlationScore: 0,
            correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
            displayRateHz: 44_100, displayBitDepth: 16, displayLossy: false, certaintyLevel: "decoderConfirmed",
            musicVolume: 100, soundCheckLevel: level
        )
    }

    @Test func menuStatusCarriesTheLevelAndReadsSnapshotsWrittenBeforeIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(level: 58))
        #expect(try store.read().soundCheckLevel == 58)
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains("\"soundCheckLevel\" : 58"))

        // A snapshot from a build without the field still reads, with it absent.
        try store.write(snapshot(level: nil))
        #expect(try store.read().soundCheckLevel == nil)
        let older = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(!older.contains("soundCheckLevel"))
    }

    @Test func theFormatToolGivesTheLevelAndRefusesOneOutOfRange() throws {
        #expect(try FormatOutput.make(snapshot(level: 58))["soundCheckLevel"] as? Int == 58)
        #expect(try FormatOutput.make(snapshot(level: 129))["soundCheckLevel"] as? Int == 129)
        #expect(try FormatOutput.make(snapshot(level: nil))["soundCheckLevel"] is NSNull)
        for level in [-1, 1_601] {
            #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(snapshot(level: level)) }
        }
        let properties = try #require(FormatOutput.schema["properties"] as? [String: Any])
        let schema = try #require(properties["soundCheckLevel"] as? [String: Any])
        #expect(schema["minimum"] as? Int == 0)
        #expect(schema["maximum"] as? Int == 1_600)
        #expect((FormatOutput.schema["required"] as? [String])?.contains("soundCheckLevel") == true)
    }
}
