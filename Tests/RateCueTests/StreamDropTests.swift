// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import CoreAudio
import Foundation
import RateCueMCPCore
import RateCuePolicy
import Testing

/// A track Music drops from a lossless stream to a lossy one, and takes back up. The device is left as
/// it is meanwhile, because it is silent for most of a second whenever it changes format.
struct StreamDropTests {
    /// A time of day on the night the records were captured, as `01:19:28.923`.
    private static func t(_ clock: String) -> Date {
        let parts = clock.split(separator: ":").map { Double($0)! }
        return Date(timeIntervalSince1970: 1_798_243_200 + parts[0] * 3_600 + parts[1] * 60 + parts[2])
    }

    // Captured 2026-12-26 from Music 1.7.3 on a Mac mini with macOS 27.3.1, in Music's words. They carry
    // no track metadata, and the names of the three streams are changed. A track began at 1:14:31 in
    // 192 kHz / 24-bit. At 1:19:21 its data came too slowly for that stream, and Music went down to AAC
    // with 9.6 seconds in its buffer. It went back up 15 seconds later by way of a 48 kHz lossless
    // stream, which its decoder never reported.
    private static let item = "<0x75da029000|I/MRR.01>"
    private static let hiRes = "[<FigAlternate( 3):[0x75c2608000] [Peak/Avg 5618155/5338500] [AudioOnly] "
        + "[AudioGroup audio-alac-stereo-192000-24] [alac] [StableID bce3e6b26...b748de7]>]"
    private static let aac = "[<FigAlternate( 1):[0x75c260a300] [Peak/Avg 269472/264704] [AudioOnly] "
        + "[AudioGroup audio-stereo-256] [mp4a.40.2] [StableID rtc3gprbu]>]"
    private static let lesserLossless = "[<FigAlternate( 6):[0x75c3294000] [Peak/Avg 1769712/1610126] [AudioOnly] "
        + "[AudioGroup audio-alac-stereo-48000-24] [alac] [StableID n01zzn8g8]>]"

    private static func switching(_ way: String, from old: String, to new: String) -> String {
        "<<<< FigStreamPlayer >>>> fpfs_ReportCriticalThroughFigLog: fpfs_ReportVariantSwitchStart: [0x75c782b400]: "
            + "<0x75da029000> I/MRR.01: (461): starting switch \(way) from \(old) to \(new)"
    }

    private static func starting(_ stream: String, _ place: String) -> String {
        "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: [QE Critical][0x75c782b400|P/BG]: \(item): (461): "
            + "playback switches; \(place) Variant \(stream)"
    }

    private static func ordering(_ place: String) -> String {
        "<<<< FigStreamPlayer >>>> fpfs_StartTrackPlaying: \(item) ordered rendering for \(place) should preroll 0"
    }

    private static func reporting(_ codec: String, _ rendition: String, _ rate: Int, _ depth: Int) -> String {
        "<<<< FigStreamPlayer >>>> fpfs_ReportAudioPlaybackThroughFigLog: [QE Critical][0x75c782b400|P/BG]: \(item): "
            + "[AudioFormat \(codec) is  decodable] [AudioChannels 2] [Spatialization Eligible yes] "
            + "[Client permits multi: no, stereo: no] [Spatialization no] [StereoSpatialization no] "
            + "[Rendition \(rendition)] [SampleRate \(rate)] [BitDepth \(depth)] [Immersive rendering no]"
    }

    private static let began: [(String, String)] = [
        ("01:14:10.053", starting(hiRes, "startTime nan desiredRate is 1.000000 rate 0.000000 at currentTime 0.000000 "
            + "track 1 first image 0")),
        ("01:14:10.053", ordering("track 1 from 0 to 14.848; first to display is 0")),
        ("01:14:31.629", reporting("qlac", "Lossless", 192_000, 24)),
        ("01:14:31.632", reporting("qlac", "Lossless", 192_000, 24))
    ]
    private static let wentDown: [(String, String)] = [
        ("01:19:22.021", switching("down", from: hiRes, to: aac)),
        ("01:19:22.337", starting(aac, "startTime 0.000000 desiredRate is 1.000000 rate 1.000000 at currentTime "
            + "290.702631 track 2 first image 297.16")),
        ("01:19:22.337", ordering("track 2 from 297.157 to 300.415; first to display is 297.157"))
    ]
    private static let heardDown = ("01:19:28.923", reporting("qaac", "Stereo", 48_000, 0))
    private static let wentUp: [(String, String)] = [
        ("01:19:36.713", switching("up", from: aac, to: lesserLossless)),
        ("01:19:37.040", starting(lesserLossless, "startTime 0.000000 desiredRate is 1.000000 rate 1.000000 at "
            + "currentTime 305.365918 track 3 first image 312.11")),
        ("01:19:37.040", ordering("track 3 from 312.111 to 318.208; first to display is 312.111")),
        ("01:19:37.042", switching("up", from: lesserLossless, to: hiRes)),
        ("01:19:37.500", starting(hiRes, "startTime 0.000000 desiredRate is 1.000000 rate 1.000000 at currentTime "
            + "305.826591 track 4 first image 312.11")),
        ("01:19:37.500", ordering("track 4 from 312.111 to 322.624; first to display is 312.111"))
    ]
    private static let heardUp = ("01:19:43.916", reporting("qlac", "Lossless", 192_000, 24))

    private static func events(_ records: [(String, String)]) throws -> [MusicDecoderEvent] {
        try records.map { try #require(MusicDecoderEventParser.event(message: $0.1, at: t($0.0)), "\($0.1)") }
    }

    /// The track's evidence after `records`, with the item confirmed for the track as it began.
    private static func evidence(_ records: [(String, String)]) throws -> DecoderLifecycleTracker.Evidence {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(try events(began))
        tracker.attribute(item, to: "track")
        tracker.noteRateAgreement(item, trackID: "track", trackRate: 192_000)
        tracker.ingest(try events(records))
        return try #require(tracker.evidence(trackID: "track", estimatedStart: t("01:14:31.600")))
    }

    private static func reported(
        _ clock: String, _ rate: Int, _ depth: Int?, on player: String? = nil, atmos: Bool = false,
        item: String = item
    ) -> MusicDecoderEvent {
        MusicDecoderEvent(
            kind: .reported, lifecycle: item, at: t(clock), rate: rate, depth: depth, atmos: atmos, player: player
        )
    }

    /// The stream a track was dropped from after these reports of its item, which began it at 1:14:31.
    private static func droppedFrom(_ reports: MusicDecoderEvent...) throws -> DecoderLifecycleTracker.Stamp? {
        var tracker = DecoderLifecycleTracker()
        tracker.ingest(reports)
        let evidence = try #require(tracker.evidence(trackID: "track", estimatedStart: t("01:14:31.600")))
        #expect(evidence.report.at == reports.last?.at)
        return evidence.droppedFrom
    }

    private static func dac(at rate: Int, _ depth: Int = 24) -> OutputDevice {
        let rates = [44_100, 48_000, 96_000, 192_000]
        return OutputDevice(
            objectID: 17, uid: "dac", name: "DAC", transport: kAudioDeviceTransportTypeUSB,
            nominalRate: rate, availableRates: rates.map { Double($0)...Double($0) }, isRateSettable: true,
            outputStream: 18, physicalFormat: PhysicalFormat(rate: rate, bitDepth: depth, isMixable: true),
            physicalFormats: rates.flatMap { rate in
                [16, 24].map { PhysicalFormatOption(rate: rate, bitDepth: $0, isMixable: true) }
            },
            isPhysicalFormatSettable: true
        )
    }

    /// What the switcher makes of a report seen a tenth of a second after it, on `device`.
    private static func decision(
        rate: Int, depth: Int?, dropped: Bool, device: OutputDevice, enabled: Bool = true, now: TimeInterval = 100.2
    ) -> MIDISetupSwitchDecision {
        MIDISetupSwitcher.decide(
            candidate: MIDISetupSwitchCandidate(
                epoch: Epoch(playback: 1, route: 1), trackID: "track", rate: rate, depth: depth, source: .decoder,
                playbackBoundary: 100, observedAt: 100.1, endpoint: device.endpoint, streamDropped: dropped
            ),
            enabled: enabled, playing: true, routeConfirmed: true, device: device, now: now
        )
    }

    @Test func theEvidenceSaysWhichStreamMusicDroppedTheTrackFrom() throws {
        let playing = try Self.evidence([])
        #expect(playing.report.rate == 192_000 && playing.report.depth == 24)
        #expect(playing.droppedFrom == nil)

        // Music has chosen the lossy stream, and plays what it holds of the lossless one for 6.6 seconds more.
        let chosen = try Self.evidence(Self.wentDown)
        #expect(chosen.report.rate == 192_000)
        #expect(chosen.droppedFrom == nil)

        // The report is confirmed for the track, as any change of rendition inside it is. That is why the
        // device was set for it, at 1:19:29 and again at 1:19:44.
        let down = try Self.evidence(Self.wentDown + [Self.heardDown])
        #expect(down.report.rate == 48_000 && down.report.depth == nil)
        #expect(down.corroborated)
        #expect(down.agrees(withTrackRate: 192_000))
        #expect(down.droppedFrom == playing.report)

        // Chosen on the way back up, the lesser lossless stream was never heard.
        let onTheWay = try Self.evidence(Self.wentDown + [Self.heardDown] + Self.wentUp)
        #expect(onTheWay.report.rate == 48_000 && onTheWay.report.depth == nil)
        #expect(onTheWay.droppedFrom == playing.report)

        let back = try Self.evidence(Self.wentDown + [Self.heardDown] + Self.wentUp + [Self.heardUp])
        #expect(back.report.rate == 192_000 && back.report.depth == 24)
        #expect(back.corroborated)
        #expect(back.droppedFrom == nil)
    }

    @Test func aTrackDroppedAndTakenBackUpWritesNothingToTheDevice() throws {
        // The device follows each report the switcher does not leave alone, as it did that night.
        func writes(leavingADroppedTrackAlone rule: Bool) throws -> [Int] {
            var device = Self.dac(at: 192_000)
            var written: [Int] = []
            let down = Self.wentDown + [Self.heardDown]
            for records in [[], down, down + Self.wentUp + [Self.heardUp]] {
                let evidence = try Self.evidence(records)
                let decision = Self.decision(
                    rate: evidence.report.rate, depth: evidence.report.depth,
                    dropped: rule && evidence.droppedFrom != nil, device: device
                )
                guard let request = decision.request else { continue }
                written.append(request.rate)
                device = Self.dac(at: request.rate)
            }
            return written
        }
        #expect(try writes(leavingADroppedTrackAlone: true) == [])
        // Without the rule: the two breaks that were heard.
        #expect(try writes(leavingADroppedTrackAlone: false) == [48_000, 192_000])
    }

    @Test func aDroppedStreamLeavesTheDeviceAtWhateverItHas() {
        for device in [Self.dac(at: 192_000), Self.dac(at: 96_000), Self.dac(at: 44_100, 16)] {
            let dropped = Self.decision(rate: 48_000, depth: nil, dropped: true, device: device)
            #expect(dropped.reason == .streamDropped)
            #expect(!dropped.shouldWrite)
            // The same report from a track that began in that stream is followed.
            #expect(Self.decision(rate: 48_000, depth: nil, dropped: false, device: device).request?.rate == 48_000)
        }
        // Seen late, it is still a drop and not a missed deadline.
        let hiRes = Self.dac(at: 192_000)
        #expect(Self.decision(rate: 48_000, depth: nil, dropped: true, device: hiRes, now: 200).reason == .streamDropped)
        // Nothing to leave alone: the device already has the rate, or the switcher is off.
        let at48 = Self.dac(at: 48_000)
        #expect(Self.decision(rate: 48_000, depth: nil, dropped: true, device: at48).reason == .alreadyAligned)
        #expect(Self.decision(rate: 48_000, depth: nil, dropped: true, device: hiRes, enabled: false).reason == .disabled)
    }

    @Test func onlyALossyStreamThatFollowsALosslessOneInTheTrackIsADrop() throws {
        // A track that begins in a lossy stream has not been dropped, before it steps up or after.
        #expect(try Self.droppedFrom(Self.reported("01:14:31.629", 48_000, nil)) == nil)
        #expect(try Self.droppedFrom(
            Self.reported("01:14:31.629", 48_000, nil), Self.reported("01:14:39.600", 192_000, 24)
        ) == nil)
        // It has when Music goes back to that stream, as when the track is started over, and it is the last
        // lossless stream that counts.
        let steppedUp = Self.reported("01:14:39.600", 96_000, 24)
        #expect(try Self.droppedFrom(
            Self.reported("01:14:31.629", 48_000, nil), Self.reported("01:14:35.000", 48_000, 24), steppedUp,
            Self.reported("01:15:01.193", 48_000, nil)
        )?.at == steppedUp.at)
        // One lossy stream after another is one drop.
        #expect(try Self.droppedFrom(
            Self.reported("01:14:31.629", 44_100, 24), Self.reported("01:18:00.000", 48_000, nil),
            Self.reported("01:18:07.100", 44_100, nil)
        )?.rate == 44_100)
        // A lesser lossless stream is followed, and so is Dolby Atmos.
        #expect(try Self.droppedFrom(
            Self.reported("01:14:31.629", 192_000, 24), Self.reported("01:18:00.000", 48_000, 24)
        ) == nil)
        #expect(try Self.droppedFrom(
            Self.reported("01:14:31.629", 96_000, 24), Self.reported("01:18:00.000", 48_000, nil, atmos: true)
        ) == nil)
    }

    @Test func aStreamReportedBeforeTheTrackBeganWasNotHeard() throws {
        // Music prepares the next track's item on its other player while the track before is playing.
        let next = "<0x75da02b600|I/MRS.01>"
        let start = Self.t("01:19:50.000")
        func evidence(_ reports: [MusicDecoderEvent]) throws -> DecoderLifecycleTracker.Evidence {
            var tracker = DecoderLifecycleTracker()
            tracker.ingest([Self.reported("01:14:31.629", 192_000, 24, on: "P/BG")])
            tracker.attribute(Self.item, to: "track")
            for report in reports {
                tracker.ingest(report)
                let context = DecoderLifecycleTracker.PreparedItemContext(previousStart: Self.t("01:14:31.629"))
                let found = tracker.evidence(trackID: "next", estimatedStart: start, prepared: context)
                guard let found else { continue }
                tracker.attribute(found.lifecycle, to: "next", heardSince: found.preparedAhead ? found.since : nil)
            }
            let found = try #require(tracker.evidence(trackID: "next", estimatedStart: start))
            #expect(found.lifecycle == next)
            return found
        }
        let lossless = Self.reported("01:14:40.000", 96_000, 24, on: "P/BG.2", item: next)
        let lossy = Self.reported("01:15:00.000", 48_000, nil, on: "P/BG.2", item: next)
        // Dropped while it waited, the item begins the track in the lossy stream: the device is set for it.
        let begins = try evidence([lossless, lossy])
        #expect(begins.preparedAhead)
        #expect(begins.report.depth == nil)
        #expect(begins.droppedFrom == nil)
        // And a lossy stream after that is no drop from the one nobody heard.
        let another = Self.reported("01:21:00.000", 44_100, nil, on: "P/BG.2", item: next)
        #expect(try evidence([lossless, lossy, another]).droppedFrom == nil)
        // The stream the item was in when the track began was heard, though it was reported before.
        let dropped = try evidence([lossless, another])
        #expect(!dropped.preparedAhead)
        #expect(dropped.droppedFrom?.rate == 96_000)
    }

    private func snapshot(
        droppedFrom: MenuDiagnosticsSnapshot.DroppedFrom?, depth: Int? = nil, lossy: Bool = true, atmos: Bool = false
    ) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "48 kHz / lossy", certainty: "Confirmed by Music's decoder", correlationScore: 0,
            correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
            deviceRateHz: 192_000, deviceBitDepth: 24, displayRateHz: 48_000, displayBitDepth: depth,
            displayLossy: lossy, certaintyLevel: "decoderConfirmed", switchesDevice: true,
            displayDolbyAtmos: atmos, droppedFrom: droppedFrom
        )
    }

    @Test func menuStatusAndTheFormatToolSayWhichStreamTheTrackWasDroppedFrom() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        let dropped = snapshot(droppedFrom: .init(rateHz: 192_000, bitDepth: 24))
        try store.write(dropped)
        #expect(try store.read().droppedFrom == .init(rateHz: 192_000, bitDepth: 24))

        // The track plays at 48 kHz into a device at 192 kHz, and this is what says that is meant.
        let value = try FormatOutput.make(dropped)
        #expect(value["sourceRateHz"] as? Int == 48_000)
        #expect(value["lossy"] as? Bool == true)
        #expect(value["deviceRateHz"] as? Int == 192_000)
        let from = try #require(value["droppedFrom"] as? [String: Int])
        #expect(from == ["rateHz": 192_000, "bitDepth": 24])
        let properties = try #require(FormatOutput.schema["properties"] as? [String: Any])
        let schema = try #require(properties["droppedFrom"] as? [String: Any])
        #expect(Set(try #require(schema["required"] as? [String])) == Set(from.keys))
        #expect(Set(try #require(FormatOutput.schema["required"] as? [String])) == Set(value.keys))

        // At any other time it is not written, as in a snapshot from an earlier build, and the tool gives null.
        try store.write(snapshot(droppedFrom: nil))
        #expect(try store.read().droppedFrom == nil)
        #expect(!String(decoding: try Data(contentsOf: store.url), as: UTF8.self).contains("droppedFrom"))
        #expect(try FormatOutput.make(snapshot(droppedFrom: nil))["droppedFrom"] is NSNull)

        // A track is dropped to a stream that is lossy and not Dolby Atmos, from one a stream can be.
        let from192 = MenuDiagnosticsSnapshot.DroppedFrom(rateHz: 192_000, bitDepth: 24)
        for refused in [
            snapshot(droppedFrom: from192, depth: 24, lossy: false), snapshot(droppedFrom: from192, atmos: true),
            snapshot(droppedFrom: .init(rateHz: 0, bitDepth: 24)),
            snapshot(droppedFrom: .init(rateHz: 192_000, bitDepth: 64))
        ] {
            #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(refused) }
        }
    }
}
