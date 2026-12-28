// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import RateCueMCPCore
import Testing

/// How a track was mastered, by what Music's log holds of it: how the record is read, which item it belongs
/// to, what RateCue calls loud and dynamic, in what words, and where the numbers are carried.
struct TrackMasterTests {
    // MARK: - Records

    /// One part of the record, as Core Audio writes it.
    private static func part(
        _ name: String, _ loudness: String, _ truePeak: String, passage: String, range: String, momentary: String
    ) -> String {
        """
            "\(name) loudness parameters" =     {
                "aa ebu loudness range" = \(range);
                "aa ebu max momentary loudness" = \(momentary);
                "aa ebu max short-term loudness" = \(passage);
                "aa ebu top of loudness range" = "-2.75";
                "aa itu loudness" = \(loudness);
                "aa itu sample peak" = 0;
                "aa itu true peak" = \(truePeak);
            };
        """
    }

    /// Verbatim from Music on macOS 27.3.1, captured 2026-12-27 while a station played: the loudest track of
    /// that afternoon, whose album is another number. The record names nothing.
    private static let loudest = """
            AudioFormatCommon.cpp:308   Loudness Info Dictionary {
            "ISO loudness box" = {length = 75, bytes = 0x00000027 746c6f75 01000000 01000000 ... df1305dd 13065000 };
        \(part("album", "\"-5.75\"", "\"0.84375\"", passage: "\"-2.5\"", range: "20", momentary: "\"-2\""))
            "dialogue anchor parameters" =     {
                "aa itu loudness" = "-15.75";
            };
        \(part("main", "\"-6\"", "\"0.84375\"", passage: "\"-2.5\"", range: "16", momentary: "\"-2\""))
            "media kind" = Music;
        }
        """

    /// A record like it, with other numbers for the track.
    private static func record(_ loudness: String, _ truePeak: String, passage: String = "\"-7.25\"") -> String {
        """
            AudioFormatCommon.cpp:308   Loudness Info Dictionary {
        \(part("main", loudness, truePeak, passage: passage, range: "9", momentary: "\"-6\""))
            "media kind" = Music;
        }
        """
    }

    private static let base = Date(timeIntervalSince1970: 1_798_411_395)
    private static func at(_ offset: TimeInterval) -> Date { base.addingTimeInterval(offset) }

    private static func read(_ message: String) -> MusicDecoderEvent? {
        MusicDecoderEventParser.event(message: message, at: base)
    }

    private static func master(_ loudness: Double, _ truePeak: Double? = nil, _ passage: Double? = nil) throws -> TrackMaster {
        try #require(TrackMaster(loudness: loudness, truePeak: truePeak, loudestPassage: passage))
    }

    // MARK: - Reading a record

    @Test func theRecordGivesTheTracksOwnNumbersAndNotItsAlbums() throws {
        let event = try #require(Self.read(Self.loudest))
        #expect(event.kind == .loudnessInfo)
        #expect(event.master?.loudness == -6)
        #expect(event.master?.truePeak == 0.84375)
        #expect(event.master?.loudestPassage == -2.5)
        // It names no item and no channel.
        #expect(event.lifecycle.isEmpty)
        #expect(event.channel == nil)
        #expect(event.scale == nil)
    }

    @Test func aNumberIsReadWithQuotesAndWithout() throws {
        #expect(try #require(Self.read(Self.record("\"-10.25\"", "0"))).master == Self.master(-10.25, 0, -7.25))
        #expect(try #require(Self.read(Self.record("-9", "\"-0.375\"", passage: "-5"))).master == Self.master(-9, -0.375, -5))
    }

    @Test func aRecordWithNoLoudnessOfTheTrackIsNotRead() throws {
        // The album's alone is not the track's.
        let album = Self.loudest.replacingOccurrences(of: "main loudness", with: "other loudness")
        #expect(Self.read(album) == nil)
        for loudness in ["0", "\"-70.5\"", "3", "<private>", "\"\"", "nan"] {
            #expect(Self.read(Self.record(loudness, "\"-0.5\"")) == nil, "\(loudness)")
        }
        #expect(Self.read("AudioFormatCommon.cpp:308   Loudness Info Dictionary {\n}") == nil)
        #expect(Self.read("AudioFormatCommon.cpp:308   Loudness Info Dictionary (null)") == nil)
        // Without a peak, or with one that none can be, the loudness still counts.
        for peak in ["<private>", "\"-70.5\"", "13"] {
            let read = try #require(Self.read(Self.record("\"-6\"", peak))?.master)
            #expect(read.loudness == -6)
            #expect(read.truePeak == nil)
            #expect(read.peaksAbove == nil)
        }
        #expect(try #require(Self.read(Self.record("\"-6\"", "0", passage: "7"))).master == Self.master(-6, 0))
    }

    @Test func thePredicateAsksForTheRecordInItsOwnWords() {
        #expect(MusicDecoderEventParser.predicate.contains(#"eventMessage CONTAINS "Loudness Info Dictionary""#))
        #expect(MusicDecoderEventParser.version == 16)
    }

    /// The record is no evidence of a format: the trackers that work one out are the same with it.
    @Test func itTellsTheFormatTrackersNothing() {
        let event = MusicDecoderEvent(
            kind: .loudnessInfo, lifecycle: "", at: Self.base, master: TrackMaster(loudness: -6, truePeak: 0)
        )
        var tracker = DecoderLifecycleTracker()
        let taken = tracker.ingest(event)
        #expect(!taken)
        #expect(tracker.lifecycles.isEmpty)
        var files = FilePlayerTracker()
        let changed = files.ingest(event)
        #expect(!changed)
        #expect(!event.kind.isFilePlayerRecord)
        var pause = MusicErrorPause()
        let paused = pause.take(event)
        #expect(!paused)
    }

    // MARK: - Which item it belongs to

    private static func loudness(_ loudness: Double, _ offset: TimeInterval, thread: UInt64 = 1) -> MusicDecoderEvent {
        MusicDecoderEvent(
            kind: .loudnessInfo, lifecycle: "", at: at(offset), master: TrackMaster(loudness: loudness, truePeak: 0),
            thread: thread
        )
    }

    private static func level(_ channel: String, _ offset: TimeInterval, _ scale: Double, thread: UInt64 = 1) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .levelSet, lifecycle: "", at: at(offset), channel: channel, scale: scale, thread: thread)
    }

    private static func begun(_ item: String, _ offset: TimeInterval, thread: UInt64 = 1) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: .prebuffered, lifecycle: item, at: at(offset), rate: 44_100, depth: 16, thread: thread)
    }

    private static func reported(_ item: String, _ offset: TimeInterval) -> MusicDecoderEvent {
        MusicDecoderEvent(
            kind: .reported, lifecycle: item, at: at(offset), rate: 44_100, depth: 16, player: "P/AA", thread: 9
        )
    }

    private static let first = "<0x1|I/AAA.01>"
    private static let second = "<0x2|I/BBB.01>"

    private static func followed(_ events: [MusicDecoderEvent]) -> MusicLevelTracker {
        var tracker = MusicLevelTracker()
        tracker.ingest(events)
        return tracker
    }

    /// A track with a queue of its own, and one that follows on it.
    private static let twoTracks = [
        loudness(-6, 0), level("0xa", 0.0017, 0.316), begun(first, 0.002), reported(first, 0.4),
        loudness(-17.25, 198.6, thread: 2), level("0xa", 198.601, 1, thread: 2), reported(second, 200)
    ]

    @Test func anItemHasTheOneItsFirstLevelCameWith() {
        let tracker = Self.followed(Self.twoTracks)
        #expect(tracker.master(of: Self.first)?.loudness == -6)
        #expect(tracker.master(of: Self.second)?.loudness == -17.25)
        #expect(tracker.level(of: Self.second) == 1)
        #expect(tracker.master(of: "<0x3|I/CCC.01>") == nil)
    }

    /// 1.4 seconds before a track that follows begins, the queue has that one's level already. The track
    /// that still plays was not mastered anew for it.
    @Test func theTrackThatPlaysKeepsItsOwnWhenTheNextOneIsPrepared() {
        let tracker = Self.followed(Array(Self.twoTracks.dropLast()))
        #expect(tracker.master(of: Self.first)?.loudness == -6)
        #expect(tracker.level(of: Self.first) == 1)
        // Nor when another track is put next, which changes the level of the one that plays.
        let changed = Self.followed(Self.twoTracks.prefix(4) + [
            Self.loudness(-12, 60, thread: 3), Self.level("0xa", 60.001, 1, thread: 3)
        ])
        #expect(changed.level(of: Self.first) == 1)
        #expect(changed.master(of: Self.first)?.loudness == -6)
        // Also when Music reports the track once more after that, as at a change of rendition.
        let again = Self.followed(Self.twoTracks.prefix(4) + [
            Self.loudness(-12, 60, thread: 3), Self.level("0xa", 60.001, 1, thread: 3), Self.reported(Self.first, 61)
        ])
        #expect(again.master(of: Self.first)?.loudness == -6)
    }

    @Test func oneFromAnotherThreadOrAnotherMomentIsNotTheItems() {
        let start = [Self.level("0xa", 0.001, 0.5), Self.begun(Self.first, 0.002), Self.reported(Self.first, 0.4)]
        #expect(Self.followed([Self.loudness(-6, 0, thread: 2)] + start).master(of: Self.first) == nil)
        // It comes before its level, and within a few hundredths of a second.
        #expect(Self.followed(start + [Self.loudness(-6, 0.0015)]).master(of: Self.first) == nil)
        #expect(Self.followed([Self.loudness(-6, -0.06)] + start).master(of: Self.first) == nil)
        #expect(Self.followed([Self.loudness(-6, -0.04)] + start).master(of: Self.first)?.loudness == -6)
        // Of two on one thread the nearer one counts.
        #expect(Self.followed([Self.loudness(-6, -0.02), Self.loudness(-9, 0)] + start).master(of: Self.first)?.loudness == -9)
        #expect(Self.followed(start).master(of: Self.first) == nil)
        #expect(Self.followed(start).level(of: Self.first) == 0.5)
    }

    /// The live stream and a read of the log can deliver a record twice, and in any order.
    @Test func theOrderOfDeliveryDoesNotMatter() {
        for events in [Self.twoTracks.reversed(), Self.twoTracks + Self.twoTracks, Self.twoTracks.shuffled()] {
            let tracker = Self.followed(Array(events))
            #expect(tracker.master(of: Self.first)?.loudness == -6)
            #expect(tracker.master(of: Self.second)?.loudness == -17.25)
        }
        // One that comes late says that there is something new, and one delivered again does not.
        var tracker = Self.followed(Array(Self.twoTracks.dropFirst()))
        #expect(tracker.master(of: Self.first) == nil)
        let late = tracker.ingest(Self.twoTracks[0])
        #expect(late)
        #expect(tracker.master(of: Self.first)?.loudness == -6)
        let again = tracker.ingest(Self.twoTracks[0])
        #expect(!again)
    }

    @Test func hoursOfTracksKeepTheOneThatPlays() {
        var tracker = MusicLevelTracker()
        for index in 0..<300 {
            let start = Double(index) * 200, item = "<0x\(index)|I/AAA.01>"
            tracker.ingest([
                Self.loudness(-6 - Double(index % 40) / 4, start), Self.level("0xa", start + 0.001, 0.5),
                Self.reported(item, start + 1.45)
            ])
            #expect(tracker.master(of: item)?.loudness == -6 - Double(index % 40) / 4)
        }
    }

    // MARK: - What it is called

    @Test func fromNineOnItIsTheLoudnessWar() throws {
        #expect(try Self.master(-9, 0).kind == .loud)
        #expect(try Self.master(-6, 0.84375).kind == .loud)
        #expect(try Self.master(-9).kind == .loud)
        #expect(try Self.master(-9.25, 0).kind == .other)
        #expect(try Self.master(-12.75, -0.90625).kind == .other)
        #expect(try Self.master(-17.25).kind == .other)
    }

    @Test func withItsPeaksFarAboveItsAverageAMasterIsDynamic() throws {
        #expect(try Self.master(-14, 0).kind == .dynamic)
        #expect(try Self.master(-17.25, -0.375).kind == .dynamic)
        // It goes by what is shown: 13.97 dB is written 14.0, and 13.94 dB is written 13.9.
        #expect(try Self.master(-14, -0.03125).kind == .dynamic)
        #expect(try Self.master(-14, -0.03125).menuTitle == "Dynamic Master: −14.0 LUFS, Peaks 14.0 dB Above Its Average…")
        #expect(try Self.master(-14, -0.0625).kind == .other)
        #expect(try Self.master(-14, -0.0625).menuTitle == "Mastered at −14.0 LUFS, Peaks 13.9 dB Above Its Average…")
        // Loud is loud, however far its peaks go over full scale.
        #expect(try Self.master(-9, 6).kind == .loud)
        #expect(try Self.master(-6, 0.84375).peaksAbove == 6.84375)
    }

    /// Quiet passages bring the average down. Where the track is loud it can be pressed flat all the same.
    @Test func aMasterPressedFlatWhereItIsLoudIsNotCalledDynamic() throws {
        #expect(try Self.master(-14, 0, -7.75).kind == .other)
        #expect(try Self.master(-14, 0, -8).kind == .dynamic)
        #expect(try Self.master(-14, 0.21875, -7.75).kind == .dynamic)
        #expect(try Self.master(-14, 0.1875, -7.75).kind == .other)
        // A passage as loud as the peaks are high leaves nothing at all, and is not a distance nobody knows.
        #expect(try Self.master(-16.25, -1.125, -1.125).kind == .other)
        #expect(try Self.master(-14, 0.5, -7.5).kind == .dynamic)
        // It is no other way to be dynamic: the average has to be as far below.
        #expect(try Self.master(-13.75, 0, -13).kind == .other)
        #expect(try Self.master(-14, 0, -7.75).peaksAbovePassage == 7.75)
        #expect(try Self.master(-14, nil, -7.75).peaksAbovePassage == nil)
        #expect(try Self.master(-14, 0).peaksAbovePassage == nil)
    }

    @Test func aHalfIsRoundedAwayFromZeroAndTheMinusIsOne() {
        #expect(TrackMaster.decimal(-6) == "−6.0")
        #expect(TrackMaster.decimal(-17.25) == "−17.3")
        #expect(TrackMaster.decimal(-7.75) == "−7.8")
        #expect(TrackMaster.decimal(16.875) == "16.9")
        #expect(TrackMaster.decimal(0.03125) == "0.0")
        #expect(TrackMaster.decimal(-0.03125) == "0.0")
    }

    // MARK: - In words

    @Test func theMenuSaysLoudDynamicOrNeither() throws {
        #expect(try Self.master(-6, 0.84375).menuTitle == "Loudness War: −6.0 LUFS, Peaks Only 6.8 dB Above Its Average…")
        #expect(try Self.master(-17.25, -0.375).menuTitle == "Dynamic Master: −17.3 LUFS, Peaks 16.9 dB Above Its Average…")
        #expect(try Self.master(-12.75, -0.90625).menuTitle == "Mastered at −12.8 LUFS, Peaks 11.8 dB Above Its Average…")
        #expect(try Self.master(-6).menuTitle == "Loudness War: −6.0 LUFS…")
        #expect(try Self.master(-12.75).menuTitle == "Mastered at −12.8 LUFS…")
    }

    @Test func theExplanationSaysWhatALoudMasterCosts() throws {
        let loud = try Self.master(-6, 0.84375, -2.5).explanation
        #expect(loud.title == "Loudness war: mastered at −6.0 LUFS")
        #expect(loud.detail.hasPrefix(
            "The loudness of this track is −6.0 LUFS, as an average over the whole of it. That is 10.0 dB louder than the "
                + "−16 LUFS to which Music brings the tracks of a station. Its highest peak stands only 6.8 dB above that "
                + "average, and goes 0.8 dB over full scale between two samples. In its loudest three seconds it is at "
                + "−2.5 LUFS, with only 3.3 dB from there to the highest peak.\n\nWhat that costs, as a rule: no sample can be "
                + "larger than full scale, so a track is made this loud by pressing its peaks down"
        ))
        #expect(loud.detail.contains("What is pressed out is not in the file. No sample rate and no bit depth gives it back, and nor does turning the track down."))
        let dynamic = try Self.master(-17.25, -0.375, -13).explanation
        #expect(dynamic.title == "Dynamic master: −17.3 LUFS")
        #expect(dynamic.detail.hasPrefix(
            "The loudness of this track is −17.3 LUFS, as an average over the whole of it. Its highest peak stands 16.9 dB "
                + "above that average, 0.4 dB under full scale. In its loudest three seconds it is at −13.0 LUFS, with 12.6 dB "
                + "from there to the highest peak.\n\nWhat that says, as a rule: "
        ))
        let other = try Self.master(-12.75, 0).explanation
        #expect(other.title == "Mastered at −12.8 LUFS")
        #expect(other.detail.contains("12.8 dB above that average, at full scale.\n\nWhat that says, as a rule: "))
        // With nothing known of the peaks nothing is said of them.
        let bare = try Self.master(-6).explanation
        #expect(bare.detail.contains("the tracks of a station.\n\nWhat that costs, as a rule: "))
        let quiet = try Self.master(-6, nil, -2.5).explanation
        #expect(quiet.detail.contains("In its loudest three seconds it is at −2.5 LUFS.\n\n"))
        for text in [loud.detail, dynamic.detail, other.detail] {
            // The limits, whose numbers it is, and what they do not say.
            #expect(text.contains("RateCue speaks of the loudness war from −9 LUFS on. It calls a master dynamic when its peaks stand 14 dB or more above the average and 8 dB or more above the loudest three seconds."))
            #expect(text.contains("The numbers are Music's own, from its log, and RateCue measures nothing."))
            #expect(text.contains("nothing about how good the master is otherwise"))
            // What is true of loud masters as a rule is not told as if it had been seen of this one.
            #expect(text.contains("They say how much room the peaks have, not how that came about, since a steady sound has small peaks by nature,"))
            #expect(text.contains("The format on display is the track's, whatever they say."))
            #expect(!text.lowercased().contains("bit-perfect"))
        }
        #expect(TrackMaster.loud == -9)
        #expect(TrackMaster.dynamic == 14)
        #expect(TrackMaster.dynamicPassage == 8)
        #expect(TrackMaster.toolTip.count < 420)
    }

    @Test func copyDiagnosticsGivesTheNumbers() throws {
        #expect(TrackMaster.diagnosticsText(nil) == "not read")
        #expect(try TrackMaster.diagnosticsText(Self.master(-6, 0.84375))
            == "−6.0 LUFS, highest peak 0.8 dB over full scale, 6.8 dB above the average")
        #expect(try TrackMaster.diagnosticsText(Self.master(-12.75)) == "−12.8 LUFS")
    }

    // MARK: - The bits that get through

    private static func bits(
        _ level: Double?, _ track: Int?, on device: Int?, volume: Int? = 100, match: DeviceMatch.Answer? = .matches
    ) -> LevelBits? {
        LevelBits(level: level, volume: volume, track: track, device: device, match: match)
    }

    /// The numbers of RateCue Remote's rule, `Protocol/rules/loudness.json`, which has the level in whole percent.
    @Test func everySixDecibelsDownCostOneBitOfTheDevices() {
        for (level, track, device, text) in [
            (0.316, 16, 16, "14.3 of 16"), (0.32, 16, 16, "14.3 of 16"), (0.447, 16, 16, "14.8 of 16"),
            (0.45, 16, 16, "14.8 of 16"), (0.46, 16, 16, "14.9 of 16"), (0.579, 16, 16, "15.2 of 16"),
            (0.58, 16, 16, "15.2 of 16"), (0.94, 16, 16, "15.9 of 16"), (0.2, 16, 16, "13.7 of 16"),
            (0.316, 24, 24, "22.3 of 24"), (0.58, 24, 24, "23.2 of 24"), (0.58, 24, 16, "15.2 of 24")
        ] {
            let bits = Self.bits(level, track, on: device)
            #expect(bits?.text == text)
            #expect(bits?.isLess == true)
        }
        // Less than a tenth of a bit is nothing, and a device with more bits has room for it.
        for (level, track, device) in [(0.97, 16, 16), (0.316, 16, 24), (0.58, 24, 32), (0.316, 16, 20)] {
            #expect(Self.bits(level, track, on: device)?.isLess == false)
            #expect(Self.bits(level, track, on: device)?.kept == Double(track))
        }
        #expect(Self.bits(0.0001, 16, on: 8)?.kept == 0)
    }

    /// `bitsKept` is a number whenever it is known, so that nothing in its place can only mean "not known".
    @Test func aTrackThatIsNotTurnedDownLosesNoneTheDeviceHas() {
        for level in [1, 0.996, 1.003, 1.286] {
            let whole = Self.bits(level, 16, on: 16)
            #expect(whole?.kept == 16)
            #expect(whole?.isLess == false)
            #expect(Self.bits(level, 16, on: 24, match: .onPurpose)?.kept == 16)
            // A device with fewer bits than the track gets no more than its own, whatever the level.
            #expect(Self.bits(level, 24, on: 16)?.kept == 16)
        }
    }

    @Test func nothingIsSaidOfTheBitsWhereItIsNotKnown() {
        #expect(Self.bits(0.5, 16, on: 16) != nil)
        #expect(Self.bits(0.5, 16, on: 24, match: .onPurpose) != nil)
        // No level, or none that can be one.
        for level in [nil, 0, -0.5, 17, .nan] as [Double?] { #expect(Self.bits(level, 16, on: 16) == nil) }
        // A lossy track has no bits of its own, and the device's can be unknown.
        #expect(Self.bits(0.5, nil, on: 16) == nil)
        #expect(Self.bits(0.5, 16, on: nil) == nil)
        // Music's own volume takes more off, and by how much is not known.
        for level in [0.5, 1] {
            #expect(Self.bits(level, 16, on: 16, volume: 80) == nil)
            #expect(Self.bits(level, 16, on: 16, volume: nil) == nil)
        }
        // At a change of track the device can be at the format of the one before for a moment.
        #expect(Self.bits(0.5, 24, on: 16, match: .differs) == nil)
        #expect(Self.bits(0.5, 24, on: 16, match: nil) == nil)
    }

    @Test func theLineForTheLevelSaysWhatItCosts() throws {
        let lost = Self.bits(0.316, 16, on: 16), room = Self.bits(0.316, 16, on: 24)
        #expect(MusicLevel.menuTitle(for: 0.316, rateCueSwitches: true, bits: lost)
            == "↓ Music Turns This Track Down to 32%: 14.3 of 16 Bits Get Through…")
        #expect(MusicLevel.menuTitle(for: 0.316, rateCueSwitches: true, bits: room) == "↓ Music Turns This Track Down to 32%…")
        #expect(MusicLevel.menuTitle(for: 0.316, rateCueSwitches: true) == "↓ Music Turns This Track Down to 32%…")
        #expect(MusicLevel.menuTitle(for: 0.316, rateCueSwitches: false, bits: lost) == nil)
        let less = try #require(MusicLevel.warning(for: 0.316, rateCueSwitches: true, bits: lost)).detail
        #expect(less.contains("closer to the DAC's own noise. By arithmetic, not by a measurement, 14.3 of this track's 16 bits get through to the device. At Least 24 Bits "))
        let all = try #require(MusicLevel.warning(for: 0.316, rateCueSwitches: true, bits: room)).detail
        #expect(all.contains("closer to the DAC's own noise. The device has 24 bits now, which by arithmetic is room for all 16 of this track's. At Least 24 Bits "))
        // Turned up, a track loses nothing by it. What a device with fewer bits than the track leaves off is no cost of the level's.
        let up = Self.bits(1.286, 24, on: 16)
        #expect(up?.isLess == true)
        #expect(MusicLevel.menuTitle(for: 1.286, rateCueSwitches: true, bits: up) == "↑ Music Turns This Track Up to 129%…")
        let louder = try #require(MusicLevel.warning(for: 1.286, rateCueSwitches: true, bits: up)).detail
        #expect(louder.contains("than the recording's bit depth. At Least 24 Bits "))
    }

    // MARK: - menu-status and the MCP helper

    private func snapshot(_ master: TrackMaster?, bitsKept: Double? = nil, depth: Int? = 16) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "44.1 kHz / 16-bit ↓", certainty: "Decoder confirmed", correlationScore: 0,
            correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
            displayRateHz: 44_100, displayBitDepth: depth, displayLossy: depth == nil, certaintyLevel: "decoderConfirmed",
            musicVolume: 100, soundCheckLevel: 32, bitsKept: bitsKept, master: master
        )
    }

    @Test func menuStatusCarriesTheNumbersAndReadsSnapshotsWrittenBeforeThem() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(Self.master(-6, 0.84375, -2.5), bitsKept: 14.3))
        let read = try store.read()
        #expect(read.masterLoudness == -6)
        #expect(read.masterTruePeak == 0.84375)
        #expect(read.masterLoudestPassage == -2.5)
        #expect(read.bitsKept == 14.3)

        // A snapshot from a build without the fields still reads, with them absent.
        try store.write(snapshot(nil))
        let older = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(!older.contains("master"))
        #expect(!older.contains("bitsKept"))
        #expect(try store.read().masterLoudness == nil)
    }

    @Test func theFormatToolGivesTheNumbersAndRefusesOnesOutOfRange() throws {
        let output = try FormatOutput.make(snapshot(Self.master(-6, 0.84375, -2.5), bitsKept: 14.3))
        #expect(output["masterLoudness"] as? Double == -6)
        #expect(output["masterTruePeak"] as? Double == 0.84375)
        #expect(output["masterLoudestPassage"] as? Double == -2.5)
        #expect(output["bitsKept"] as? Double == 14.3)
        let none = try FormatOutput.make(snapshot(nil))
        for key in ["masterLoudness", "masterTruePeak", "masterLoudestPassage", "bitsKept"] { #expect(none[key] is NSNull) }
        // All of the track's bits are a number like any other. More than all, or any of a lossy track, is none.
        #expect(try FormatOutput.make(snapshot(nil, bitsKept: 16))["bitsKept"] as? Double == 16)
        #expect(try FormatOutput.make(snapshot(nil, bitsKept: 0))["bitsKept"] as? Double == 0)
        for (kept, depth) in [(-0.1, 16), (16.1, 16), (.nan, 16), (14.3, nil)] as [(Double, Int?)] {
            #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(snapshot(nil, bitsKept: kept, depth: depth)) }
        }
        let required = try #require(FormatOutput.schema["required"] as? [String])
        #expect(Set(required).isSuperset(of: ["masterLoudness", "masterTruePeak", "masterLoudestPassage", "bitsKept"]))
    }

    /// The snapshot is a file. What the tool reads there need not have come from `TrackMaster`, which takes no such numbers.
    @Test func theFormatToolRefusesAMasterThatNoTrackCanHave() throws {
        func output(_ change: [String: Double?]) throws -> [String: Any] {
            let data = try JSONEncoder().encode(snapshot(Self.master(-6, 0.84375, -2.5)))
            var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            for (name, value) in change { fields[name] = value }
            let edited = try JSONSerialization.data(withJSONObject: fields)
            return try FormatOutput.make(JSONDecoder().decode(MenuDiagnosticsSnapshot.self, from: edited))
        }
        // A loudness is enough by itself.
        let alone = try output(["masterTruePeak": nil, "masterLoudestPassage": nil])
        #expect(alone["masterLoudness"] as? Double == -6)
        #expect(alone["masterTruePeak"] is NSNull)
        let changes: [[String: Double?]] = [
            ["masterLoudness": nil, "masterLoudestPassage": nil], ["masterLoudness": nil, "masterTruePeak": nil],
            ["masterLoudness": 0], ["masterLoudness": -70.5], ["masterTruePeak": 12.5], ["masterLoudestPassage": 6.5]
        ]
        for change in changes { #expect(throws: SnapshotError.self, "\(change)") { _ = try output(change) } }
    }
}
