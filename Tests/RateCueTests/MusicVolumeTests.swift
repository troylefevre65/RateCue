// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import RateCueMCPCore
import Testing

/// Music's own volume: when RateCue warns that it is below full, in what words, when it asks Music,
/// and where the value is carried.
struct MusicVolumeTests {
    @Test func onlyAValueTheControlCanHoldIsAReading() {
        #expect(MusicVolume.reading(0) == 0)
        #expect(MusicVolume.reading(70) == 70)
        #expect(MusicVolume.reading(100) == 100)
        #expect(MusicVolume.reading(101) == nil)
        #expect(MusicVolume.reading(-1) == nil)
        #expect(MusicVolume.reading(nil) == nil)
    }

    @Test func aReplyThatIsNotANumberIsNotAVolumeOfZero() {
        #expect(MusicVolume.reading(from: NSAppleEventDescriptor(int32: 70)) == 70)
        #expect(MusicVolume.reading(from: NSAppleEventDescriptor(int32: 100)) == 100)
        #expect(MusicVolume.reading(from: NSAppleEventDescriptor(int32: 0)) == 0)
        #expect(MusicVolume.reading(from: NSAppleEventDescriptor(int32: 150)) == nil)
        #expect(MusicVolume.reading(from: NSAppleEventDescriptor.null()) == nil)
        #expect(MusicVolume.reading(from: NSAppleEventDescriptor(string: "loud")) == nil)
        #expect(MusicVolume.reading(from: NSAppleEventDescriptor.list()) == nil)
    }

    @Test func theWarningIsShownOnlyBelowFull() throws {
        for volume in [nil, 100, 101, -5] as [Int?] {
            #expect(!MusicVolume.isReduced(volume))
            #expect(!MusicVolume.warns(volume, rateCueSwitches: true))
            #expect(MusicVolume.menuTitle(for: volume, rateCueSwitches: true) == nil)
            #expect(MusicVolume.warning(for: volume, rateCueSwitches: true) == nil)
        }
        #expect(MusicVolume.isReduced(99))
        #expect(MusicVolume.isReduced(0))
        #expect(MusicVolume.warns(99, rateCueSwitches: true))
        #expect(MusicVolume.warns(0, rateCueSwitches: true))
        #expect(MusicVolume.menuTitle(for: 70, rateCueSwitches: true) == "⚠ Music's Digital Volume Is at 70%…")
        #expect(MusicVolume.menuTitle(for: 0, rateCueSwitches: true) == "⚠ Music's Digital Volume Is at 0%…")

        let warning = try #require(MusicVolume.warning(for: 70, rateCueSwitches: true))
        #expect(warning.title == "Music's digital volume is at 70%")
        // It says what a digital control does to the samples, and why full scale matters to the sound.
        #expect(warning.detail.contains("It is a digital control: Music turns the audio down by making every sample smaller, before the audio reaches your output device."))
        #expect(warning.detail.contains("the smaller samples may need more precision than the recording's bit depth. On a device set to that depth the quietest detail can be lost"))
        #expect(warning.detail.contains("closer to the DAC's own noise"))
        #expect(warning.detail.contains("Only at full scale does this control leave the samples alone."))
        // The format on display is not withdrawn: it is still the track's.
        #expect(warning.detail.contains("The rate and bit depth RateCue shows are still the track's"))
        #expect(warning.detail.contains("RateCue does not change Music's volume."))
        // Full scale is louder at once, so the amplifier comes before the slider.
        let amplifier = try #require(warning.detail.range(of: "turn your DAC or amplifier down")).lowerBound
        let slider = try #require(warning.detail.range(of: "set the slider in Music's window to full")).lowerBound
        #expect(amplifier < slider)
        #expect(warning.detail.contains("leave the slider where the music is comfortable"))
        // Full scale is not said to make playback bit-perfect: other things in Music can change the audio.
        #expect(!warning.detail.lowercased().contains("bit-perfect"))
    }

    /// While RateCue only shows the format, a reduced volume is no warning: no mark, no line in the menu
    /// and nothing for the line to explain. The value is still read, logged and reported.
    @Test func theWarningIsShownOnlyWhileRateCueSwitches() {
        for volume in [0, 58, 70, 99] {
            #expect(MusicVolume.isReduced(volume))
            #expect(!MusicVolume.warns(volume, rateCueSwitches: false))
            #expect(MusicVolume.menuTitle(for: volume, rateCueSwitches: false) == nil)
            #expect(MusicVolume.warning(for: volume, rateCueSwitches: false) == nil)
        }
        #expect(!MusicVolume.warns(100, rateCueSwitches: false))
        #expect(!MusicVolume.warns(nil, rateCueSwitches: false))
        #expect(MusicVolume.logLine(from: 100, to: 70) != nil)
        #expect(MusicVolume.diagnosticsText(70) == "70%, below full scale")
    }

    @Test func restingOnTheMenuLineSaysWhyFullScaleMatters() {
        let hover = MusicVolume.toolTip
        #expect(hover.hasPrefix("A digital volume control turns music down by making every sample smaller."))
        #expect(hover.contains("The smaller samples may need more precision than the recording's bit depth, so the quietest detail can be lost"))
        #expect(hover.contains("closer to the DAC's own noise"))
        #expect(hover.contains("At full scale, 100%, Music's control leaves the samples alone"))
        #expect(hover.contains("turn your DAC or amplifier down first"))
        // It is the reason and the remedy, at a length a tooltip can carry, and it promises nothing more.
        #expect(hover.count < 400)
        #expect(!hover.lowercased().contains("bit-perfect"))
    }

    @Test func theSessionLogNotesGoingBelowFullAndComingBack() {
        #expect(MusicVolume.logLine(from: nil, to: 70)
            == "Music's digital volume is at 70%, below full scale. Music turns the audio down before it reaches the output device.")
        #expect(MusicVolume.logLine(from: 100, to: 99)?.hasPrefix("Music's digital volume is at 99%, below full scale.") == true)
        #expect(MusicVolume.logLine(from: 70, to: 100) == "Music's digital volume is back at full scale.")
        // A slider being dragged: one reduced value to another has no line.
        #expect(MusicVolume.logLine(from: 70, to: 40) == nil)
        // A first reading at full, Music quitting, and no change.
        #expect(MusicVolume.logLine(from: nil, to: 100) == nil)
        #expect(MusicVolume.logLine(from: 70, to: nil) == nil)
        #expect(MusicVolume.logLine(from: 100, to: nil) == nil)
        #expect(MusicVolume.logLine(from: 100, to: 100) == nil)
        #expect(MusicVolume.logLine(from: nil, to: nil) == nil)
    }

    @Test func copyDiagnosticsGivesTheValue() {
        #expect(MusicVolume.diagnosticsText(nil) == "not read")
        #expect(MusicVolume.diagnosticsText(100) == "100%, full scale")
        #expect(MusicVolume.diagnosticsText(70) == "70%, below full scale")
        #expect(MusicVolume.diagnosticsText(300) == "not read")
    }

    @Test func musicIsAskedEveryTwoSecondsAndNotDuringATrackChange() {
        #expect(!MusicVolume.shouldRead(now: 101.9, lastAsked: 100, trackChangeNear: false))
        #expect(MusicVolume.shouldRead(now: 102, lastAsked: 100, trackChangeNear: false))
        #expect(MusicVolume.shouldRead(now: 10, lastAsked: -.infinity, trackChangeNear: false))
        // Around a track change Music's answers are wanted for the format.
        #expect(!MusicVolume.shouldRead(now: 102, lastAsked: 100, trackChangeNear: true))
        #expect(!MusicVolume.shouldRead(now: 107.9, lastAsked: 100, trackChangeNear: true))
        // The read is not put off without end, and a reading outlives the longest wait.
        #expect(MusicVolume.shouldRead(now: 108, lastAsked: 100, trackChangeNear: true))
        #expect(MusicVolume.staleAfter > MusicVolume.longestDeferral + MusicVolume.readInterval)
    }

    // MARK: - menu-status and the MCP helper

    private func snapshot(volume: Int?) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "⚠ 44.1 kHz / 16-bit", certainty: "Decoder confirmed", correlationScore: 0,
            correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
            displayRateHz: 44_100, displayBitDepth: 16, displayLossy: false, certaintyLevel: "decoderConfirmed",
            musicVolume: volume
        )
    }

    @Test func menuStatusCarriesTheVolumeAndReadsSnapshotsWrittenBeforeIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(volume: 70))
        #expect(try store.read().musicVolume == 70)
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains("\"musicVolume\" : 70"))

        // A snapshot from a build without the field still reads, with it absent.
        try store.write(snapshot(volume: nil))
        #expect(try store.read().musicVolume == nil)
        let older = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(!older.contains("musicVolume"))
    }

    @Test func theFormatToolGivesTheVolumeAndRefusesOneOutOfRange() throws {
        #expect(try FormatOutput.make(snapshot(volume: 70))["musicVolume"] as? Int == 70)
        #expect(try FormatOutput.make(snapshot(volume: 100))["musicVolume"] as? Int == 100)
        #expect(try FormatOutput.make(snapshot(volume: nil))["musicVolume"] is NSNull)
        for volume in [-1, 101] {
            #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(snapshot(volume: volume)) }
        }
        let properties = try #require(FormatOutput.schema["properties"] as? [String: Any])
        let schema = try #require(properties["musicVolume"] as? [String: Any])
        #expect(schema["minimum"] as? Int == 0)
        #expect(schema["maximum"] as? Int == 100)
        #expect((FormatOutput.schema["required"] as? [String])?.contains("musicVolume") == true)
    }
}
