// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation
@testable import RateCueMCPCore
@testable import RateCuePlatform
import RateCuePolicy
import Testing

/// Whether the device has the format of the track: the answer RateCue gives in its menu, in `menu-status`
/// and to the MCP helper. RateCue Remote passes it on, so it must be right where the two formats differ on
/// purpose, and absent where RateCue does not know.
struct DeviceMatchTests {
    private static func dac(_ rate: Int?, _ depth: Int?, offers: [Int] = [16, 24, 32]) -> OutputDevice {
        let rates = [44_100, 48_000, 96_000, 192_000]
        return OutputDevice(
            objectID: 17, uid: "dac", name: "DAC", transport: kAudioDeviceTransportTypeUSB, nominalRate: rate,
            availableRates: rates.map { Double($0)...Double($0) }, isRateSettable: true, outputStream: 18,
            physicalFormat: depth.map { PhysicalFormat(rate: rate ?? 0, bitDepth: $0, isMixable: true) },
            physicalFormats: rates.flatMap { rate in
                offers.map { PhysicalFormatOption(rate: rate, bitDepth: $0, isMixable: true) }
            },
            isPhysicalFormatSettable: true
        )
    }

    /// A streamed track that Music's decoder confirmed.
    private static func track(_ rate: Int, _ depth: Int?, state: Playback.State = .playing) -> FormatDisplay {
        FormatDisplay(
            verified: Format(),
            playback: Playback(state: state, trackID: "track", position: nil, file: nil, reportedRate: rate),
            decoder: DecoderConfirmation(trackID: "track", rate: rate, depth: depth)
        )
    }

    private static func match(
        _ track: FormatDisplay, on device: OutputDevice?, route: [AudioObjectID]? = [17], matchBitDepth: Bool = true,
        because reason: DeviceMatch.Reason? = nil
    ) -> DeviceMatch? {
        DeviceMatch(display: track, device: device, route: route, matchBitDepth: matchBitDepth, reason: reason)
    }

    @Test func aDeviceAtTheTracksOwnFormatMatches() throws {
        for (rate, depth) in [(44_100, 16), (44_100, 24), (96_000, 24), (192_000, 24)] {
            let match = try #require(Self.match(Self.track(rate, depth), on: Self.dac(rate, depth)))
            #expect(match.answer == .matches)
            #expect(match.text == "Device matches the track format")
        }
        // A lossy stream has no bit depth to match.
        #expect(Self.match(Self.track(48_000, nil), on: Self.dac(48_000, 24))?.answer == .matches)
        // Nothing is on purpose where nothing differs.
        for reason in DeviceMatch.Reason.allCases {
            #expect(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 16), because: reason)?.answer == .matches)
        }
    }

    @Test func aDeviceAtAnotherRateOrDepthDiffers() throws {
        let depth = try #require(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 24)))
        #expect(depth.answer == .differs)
        #expect(depth.text == "Device is at 44.1 kHz / 24-bit; track is 44.1 kHz / 16-bit")
        let rate = try #require(Self.match(Self.track(96_000, 24), on: Self.dac(44_100, 24)))
        #expect(rate.answer == .differs)
        #expect(rate.text == "Device is at 44.1 kHz / 24-bit; track is 96 kHz / 24-bit")
        #expect(Self.match(Self.track(48_000, nil), on: Self.dac(44_100, 16))?.text
            == "Device is at 44.1 kHz / 16-bit; track is 48 kHz / lossy")
    }

    /// The three times that nothing is wrong, each with its reason in words.
    @Test func aDeviceThatRateCueHoldsAtAnotherFormatIsThereOnPurpose() throws {
        let cases: [(DeviceMatch.Reason, FormatDisplay, OutputDevice, String)] = [
            (.setAside, Self.track(44_100, 16), Self.dac(96_000, 24),
             "Device is at 96 kHz / 24-bit for the stream Music set aside; track is 44.1 kHz / 16-bit"),
            (.dropped, Self.track(44_100, nil), Self.dac(96_000, 24),
             "Device was left at 96 kHz / 24-bit; Music dropped the track to 44.1 kHz / lossy"),
            (.room, Self.track(44_100, 16), Self.dac(44_100, 24),
             "Device is at 44.1 kHz / 24-bit, with room for Music's changes of level; track is 44.1 kHz / 16-bit")
        ]
        #expect(cases.map(\.0) == DeviceMatch.Reason.allCases)
        for (reason, track, device, text) in cases {
            let match = try #require(Self.match(track, on: device, because: reason))
            #expect(match.answer == .onPurpose)
            #expect(match.text == text)
            // The same two formats with no reason are a mismatch.
            #expect(Self.match(track, on: device)?.answer == .differs)
        }
    }

    @Test func theDepthCountsWhereRateCueSetsItAndByWhatTheDeviceOffers() {
        // With Match Bit Depth off the listener has the depth in hand, and the rate is compared.
        #expect(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 24), matchBitDepth: false)?.answer == .matches)
        #expect(Self.match(Self.track(48_000, 16), on: Self.dac(44_100, 16), matchBitDepth: false)?.answer == .differs)
        // A device that has no 16 bits to offer cannot be nearer to such a track than its 24.
        #expect(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 24, offers: [24, 32]))?.answer == .matches)
        #expect(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 32, offers: [24, 32]))?.answer == .differs)
        // One that does not say which depth it has is judged by its rate.
        #expect(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, nil))?.answer == .matches)
        #expect(Self.match(Self.track(96_000, 24), on: Self.dac(44_100, nil))?.text
            == "Device is at 44.1 kHz; track is 96 kHz / 24-bit")
    }

    /// QA found it on Dec 28, 2026: a device with 16 bits was said to match the format of a 24-bit track.
    /// There is nothing for RateCue to change, so the answer stands, and the words say what the device has.
    @Test func onlyADeviceWithTheTracksOwnDepthIsSaidToHaveItsFormat() throws {
        func words(_ track: FormatDisplay, on device: OutputDevice, matchBitDepth: Bool = true) throws -> String {
            let match = try #require(Self.match(track, on: device, matchBitDepth: matchBitDepth))
            #expect(match.answer == .matches)
            return match.text
        }
        // It has no more to offer.
        #expect(try words(Self.track(96_000, 24), on: Self.dac(96_000, 16, offers: [16]))
            == "Device has the track's sample rate, with 16 bits for the track's 24")
        // It has no fewer to offer.
        #expect(try words(Self.track(44_100, 16), on: Self.dac(44_100, 24, offers: [24, 32]))
            == "Device has the track's sample rate, with 24 bits for the track's 16")
        // The listener has the depth in hand.
        for (track, device) in [(24, 16), (16, 24), (24, 32)] {
            #expect(try words(Self.track(44_100, track), on: Self.dac(44_100, device), matchBitDepth: false)
                == "Device has the track's sample rate, with \(device) bits for the track's \(track)")
        }
        #expect(try words(Self.track(44_100, 24), on: Self.dac(44_100, 24), matchBitDepth: false) == "Device matches the track format")
        // The device does not say which depth it has, and a lossy track has none.
        #expect(try words(Self.track(44_100, 16), on: Self.dac(44_100, nil)) == "Device has the track's sample rate; its bit depth is not known")
        #expect(try words(Self.track(48_000, nil), on: Self.dac(48_000, 24)) == "Device matches the track format")
        #expect(try words(Self.track(48_000, nil), on: Self.dac(48_000, nil)) == "Device matches the track format")
    }

    @Test func whereRateCueDoesNotKnowItSaysNothing() {
        let device = Self.dac(44_100, 16)
        // Nothing plays.
        #expect(Self.match(Self.track(44_100, 16, state: .paused), on: device) == nil)
        #expect(Self.match(FormatDisplay(verified: Format(), playback: nil), on: device) == nil)
        // The format is an estimate.
        let playing = Playback(state: .playing, trackID: "track", position: nil, file: nil, reportedRate: 44_100)
        let estimate = FormatDisplay(verified: Format(), playback: playing)
        #expect(estimate.certainty.isEstimate)
        #expect(Self.match(estimate, on: device) == nil)
        // Music plays to another device, to more than one, or it is not known to which. No device is chosen,
        // or it gives no rate.
        for route in [nil, [], [18], [17, 18]] as [[AudioObjectID]?] {
            #expect(Self.match(Self.track(44_100, 16), on: device, route: route) == nil)
        }
        #expect(Self.match(Self.track(44_100, 16), on: nil) == nil)
        #expect(Self.match(Self.track(44_100, 16), on: Self.dac(nil, 16)) == nil)
    }

    /// A file of the listener's own, read from its header, is as good as the decoder's word.
    @Test func aVerifiedFileIsComparedToo() {
        let playing = Playback(state: .playing, trackID: "file", position: nil, file: nil, reportedRate: 96_000)
        let verified = FormatDisplay(verified: Format(rate: 96_000, depth: 24), playback: playing)
        #expect(verified.certainty == .verified)
        #expect(Self.match(verified, on: Self.dac(96_000, 24))?.answer == .matches)
        #expect(Self.match(verified, on: Self.dac(48_000, 24))?.answer == .differs)
    }

    // MARK: - menu-status and the MCP helper

    private func snapshot(
        _ match: DeviceMatch?, device: (Int?, Int?) = (44_100, 24), track: (Int?, Int?) = (44_100, 16),
        room: Bool? = nil, level: String = "decoderConfirmed"
    ) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "44.1 kHz / 16-bit", certainty: "Decoder confirmed", correlationScore: 0,
            correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
            deviceRateHz: device.0, deviceBitDepth: device.1,
            displayRateHz: track.0, displayBitDepth: track.1, displayLossy: false, certaintyLevel: level,
            depthRoom: room, deviceMatch: match
        )
    }

    @Test func menuStatusGivesTheAnswerAndTheWords() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        let differs = try #require(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 24)))
        try store.write(snapshot(differs))
        #expect(try store.read().deviceMatch == "differs")
        #expect(try store.read().deviceMatchText == "Device is at 44.1 kHz / 24-bit; track is 44.1 kHz / 16-bit")
        // Both are absent where RateCue does not say, and from a build before them.
        try store.write(snapshot(nil))
        #expect(try store.read().deviceMatch == nil)
        #expect(try store.read().deviceMatchText == nil)
        #expect(try !String(contentsOf: store.url, encoding: .utf8).contains("deviceMatch"))
        // The names a reader goes by.
        #expect(DeviceMatch.Answer.allCases.map(\.rawValue) == ["matches", "onPurpose", "differs"])
    }

    @Test func theFormatToolPassesTheAnswerOnAndRefusesOneThatCannotBe() throws {
        let differs = try #require(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 24)))
        let room = try #require(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 24), because: .room))
        let matches = try #require(Self.match(Self.track(44_100, 16), on: Self.dac(44_100, 16)))
        #expect(try FormatOutput.make(snapshot(differs))["deviceMatch"] as? String == "differs")
        #expect(try FormatOutput.make(snapshot(room, room: true))["deviceMatch"] as? String == "onPurpose")
        #expect(try FormatOutput.make(snapshot(matches, device: (44_100, 16)))["deviceMatch"] as? String == "matches")
        #expect(try FormatOutput.make(snapshot(nil))["deviceMatch"] is NSNull)
        // The words are RateCue's menu's, and a tool gives values.
        #expect(try !String(describing: FormatOutput.make(snapshot(differs))).contains("Device is at"))
        #expect((FormatOutput.schema["required"] as? [String])?.contains("deviceMatch") == true)

        let refused = [
            // At another rate, or at none, and said to match.
            snapshot(matches, device: (48_000, 16)), snapshot(matches, device: (nil, nil)),
            // Of a format that is not confirmed.
            snapshot(matches, device: (44_100, 16), level: "estimated"),
            // More bits by the option, and yet with no reason, or at the track's own format.
            snapshot(differs, room: true), snapshot(matches, room: true)
        ]
        for value in refused {
            #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(value) }
        }
    }
}
