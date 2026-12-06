// SPDX-License-Identifier: GPL-3.0-only
import AppKit
@testable import RateCuePlatform
import RateCuePolicy
import Foundation
import Testing

/// A track Music plays outside its streaming player has no decoder report. Music's description of its
/// file is then the one cue about the format, and it is shown as an estimate.
struct TrackKindTests {
    private let epoch = Epoch(playback: 1, route: 1)
    private let playback = Playback(state: .playing, trackID: "uploaded", position: nil, file: nil, reportedRate: 44_100)

    @Test func kindSaysLossyLosslessOrNothing() {
        // As Music gave them on 2026-12-05 for an uploaded file, a file of unknown cloud status and a
        // purchased one.
        #expect(TrackKind.isLossy("AAC audio file") == true)
        #expect(TrackKind.isLossy("Purchased AAC audio file") == true)
        #expect(TrackKind.isLossy("Matched AAC audio file") == true)
        #expect(TrackKind.isLossy("Protected AAC audio file") == true)
        #expect(TrackKind.isLossy("MPEG audio file") == true)
        #expect(TrackKind.isLossy("MP3 audio file") == true)
        // A catalog item reads the same whichever stream Music chooses for it, so it says nothing.
        #expect(TrackKind.isLossy("Apple Music AAC audio file") == nil)
        // A lossless file: the kind gives no bit depth.
        #expect(TrackKind.isLossy("Apple Lossless audio file") == false)
        #expect(TrackKind.isLossy("AIFF audio file") == false)
        #expect(TrackKind.isLossy("WAV audio file") == false)
        // An MPEG-4 file can hold either, and anything else is not a codec this knows.
        #expect(TrackKind.isLossy("MPEG-4 audio file") == nil)
        #expect(TrackKind.isLossy("Internet audio stream") == nil)
        #expect(TrackKind.isLossy("") == nil)
        // Letter case does not matter, and the codec name is found inside another language's wording.
        #expect(TrackKind.isLossy("aac AUDIO FILE") == true)
        #expect(TrackKind.isLossy("AAC-Audiodatei") == true)
        #expect(TrackKind.isLossy("Apple Music AAC-Audiodatei") == nil)
    }

    @MainActor
    @Test func fileMusicDescribesAsLossyIsShownInAmberAsLossy() {
        let cue = TrackKindCue(trackID: "uploaded", kind: "AAC audio file")
        let display = FormatDisplay(verified: Format(), playback: playback, trackKind: cue)
        let title = display.statusBarTitle(showRate: true, showDepth: true, warning: false)
        #expect(display.certainty == .trackKind)
        #expect(display.certainty.rawValue == "Music's track rate and file kind, unverified")
        #expect(display.certainty.level == "trackKind")
        #expect(display.certainty.isEstimate)
        #expect(!display.certainty.isConfirmed)
        #expect(display.lossy)
        #expect(display.format == Format(rate: 44_100))
        #expect(title.string == "≈44.1 kHz / lossy")
        #expect(display.text() == "≈44.1 kHz / lossy")
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemOrange)
        #expect(display.statusBarTitle(showRate: false, showDepth: true, warning: false).string == "≈lossy")
        #expect(display.statusBarTitle(showRate: true, showDepth: false, warning: false).string == "≈44.1 kHz")

        // Without the cue the depth is blank, as before.
        let bare = FormatDisplay(verified: Format(), playback: playback)
        #expect(bare.certainty == .estimated)
        #expect(bare.text() == "≈44.1 kHz / —")
        #expect(!bare.lossy)
    }

    @MainActor
    @Test func everyOtherKindOfEvidenceOutranksTheKind() {
        let cue = TrackKindCue(trackID: "uploaded", kind: "AAC audio file")

        // The model's estimate and a reading of Music's panel.
        let estimate = DepthResolution(candidate: .bit16, score: 95, conflict: false, usedHighRatePrior: false, provenance: [])
        let correlated = FormatDisplay(verified: Format(), playback: playback, depthEstimate: estimate, trackKind: cue)
        #expect(correlated.certainty == .correlated)
        #expect(correlated.text() == "≈44.1 kHz / 16-bit")
        #expect(!correlated.lossy)
        let panel = PanelFormatSnapshot(format: Format(rate: 44_100, depth: 24), epoch: epoch, trackID: "uploaded")
        let read = FormatDisplay(verified: Format(), playback: playback, panel: panel, epoch: epoch, trackKind: cue)
        #expect(read.certainty == .panelSnapshot)
        #expect(read.text() == "≈44.1 kHz / 24-bit")

        // Music's decoder, confirmed or not. If Music streams such a track after all and logs a report,
        // the report is what counts.
        let reported = FormatDisplay(
            verified: Format(), playback: playback,
            decoderReport: UnconfirmedDecoderReport(trackID: "uploaded", rate: 44_100, depth: 32), trackKind: cue
        )
        #expect(reported.certainty == .decoderReported)
        #expect(reported.text() == "≈44.1 kHz / 32-bit")
        let confirmed = FormatDisplay(
            verified: Format(), playback: playback,
            decoder: DecoderConfirmation(trackID: "uploaded", rate: 44_100, depth: 24), trackKind: cue
        )
        #expect(confirmed.certainty == .decoderConfirmed)
        #expect(confirmed.text() == "44.1 kHz / 24-bit")
        #expect(!confirmed.lossy)

        // An authorized local file's header.
        let local = FormatDisplay(verified: Format(rate: 44_100, depth: 16), playback: playback, trackKind: cue)
        #expect(local.certainty == .verified)
        #expect(!local.lossy)
    }

    @MainActor
    @Test func kindIsNotShownWhenItSaysNothingOrBelongsElsewhere() {
        // A catalog item, a lossless file and a kind that names no codec: the depth stays blank.
        for kind in ["Apple Music AAC audio file", "Apple Lossless audio file", "Internet audio stream"] {
            let display = FormatDisplay(
                verified: Format(), playback: playback, trackKind: TrackKindCue(trackID: "uploaded", kind: kind)
            )
            #expect(display.certainty == .estimated, "\(kind)")
            #expect(display.text() == "≈44.1 kHz / —", "\(kind)")
            #expect(!display.lossy, "\(kind)")
        }
        // The kind of the track before.
        let stale = FormatDisplay(
            verified: Format(), playback: playback, trackKind: TrackKindCue(trackID: "previous", kind: "AAC audio file")
        )
        #expect(stale.certainty == .estimated)
        #expect(stale.text() == "≈44.1 kHz / —")
        // No rate from Music: the kind alone shows nothing.
        let rateless = Playback(state: .playing, trackID: "uploaded", position: nil, file: nil, reportedRate: nil)
        let cue = TrackKindCue(trackID: "uploaded", kind: "AAC audio file")
        #expect(FormatDisplay(verified: Format(), playback: rateless, trackKind: cue).certainty == .unknown)
        // Not playing.
        let paused = Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil)
        #expect(FormatDisplay(verified: Format(), playback: paused, trackKind: cue).certainty == .unknown)
    }

    @Test func diagnosticsLineSaysWhatTheKindWasTakenToMean() {
        #expect(TrackKindCue(trackID: "a", kind: "AAC audio file").statusText
            == "AAC audio file; shown as lossy, an estimate from Music's description of the file")
        #expect(TrackKindCue(trackID: "a", kind: "Apple Lossless audio file").statusText
            == "Apple Lossless audio file; a lossless file, and its bit depth is not known from the kind")
        #expect(TrackKindCue(trackID: "a", kind: "Apple Music AAC audio file").statusText
            == "Apple Music AAC audio file; says nothing about the format being played")
    }

    @Test func probeFormatCarriesTheKindBesideTheRate() throws {
        let uploaded = try MusicObserver.probePlayingFormat(
            trackID: { "same-track" }, trackRate: { 44_100 }, trackKind: { "AAC audio file" },
            panel: nil, stillPlaying: { true }
        )
        #expect(uploaded.trackProperty?.rateHz == 44_100)
        #expect(uploaded.trackProperty?.kind == "AAC audio file")
        #expect(uploaded.trackProperty?.kindSaysLossy == true)
        let json = try #require(String(data: JSONEncoder().encode(uploaded), encoding: .utf8))
        #expect(json.contains("\"kind\":\"AAC audio file\""))
        #expect(json.contains("\"kindSaysLossy\":true"))

        let catalog = try MusicObserver.probePlayingFormat(
            trackID: { "same-track" }, trackRate: { 96_000 }, trackKind: { "Apple Music AAC audio file" },
            panel: nil, stillPlaying: { true }
        )
        #expect(catalog.trackProperty?.kind == "Apple Music AAC audio file")
        #expect(catalog.trackProperty?.kindSaysLossy == nil)

        // A kind that cannot be read leaves the rate standing, and a probe without one has neither field.
        let unread = try MusicObserver.probePlayingFormat(
            trackID: { "same-track" }, trackRate: { 44_100 },
            trackKind: { throw MusicObservationError.rejected(-1728) }, panel: nil, stillPlaying: { true }
        )
        #expect(unread.trackProperty?.status == "reported")
        #expect(unread.trackProperty?.kind == nil)
        let older = try MusicObserver.probePlayingFormat(
            trackID: { "same-track" }, trackRate: { 44_100 }, panel: nil, stillPlaying: { true }
        )
        let olderJSON = try #require(String(data: JSONEncoder().encode(older), encoding: .utf8))
        #expect(!olderJSON.contains("kind"))
    }

    @Test func menuStatusCarriesTheKindAndReadsSnapshotsWrittenBeforeIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func snapshot(kind: String?) -> MenuDiagnosticsSnapshot {
            MenuDiagnosticsSnapshot(
                snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
                menuTitle: "≈44.1 kHz / lossy", certainty: "Music's track rate and file kind, unverified",
                correlationScore: 0, correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
                correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
                displayRateHz: 44_100, displayLossy: true, certaintyLevel: "trackKind", trackKind: kind
            )
        }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(kind: "AAC audio file"))
        let read = try store.read()
        #expect(read.trackKind == "AAC audio file")
        #expect(read.certaintyLevel == "trackKind")
        #expect(read.displayLossy == true)
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains("\"trackKind\" : \"AAC audio file\""))

        // A snapshot from a build without the field still reads, with it absent.
        try store.write(snapshot(kind: nil))
        #expect(try store.read().trackKind == nil)
        let olderJSON = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        // The certainty level has the same word as its value, so look for the key.
        #expect(!olderJSON.contains("\"trackKind\" :"))
    }
}
