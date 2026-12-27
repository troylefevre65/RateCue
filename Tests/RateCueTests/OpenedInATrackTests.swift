// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import CoreAudio
import Foundation
import RateCuePolicy
import Testing

/// RateCue opened in the middle of a track, as at an update: the track is not broken into for that. On Dec 27,
/// 2026, it was. The device stood at 24 bits for a 16-bit track that Music played at 52%, and a reading of
/// Music's panel had it set to 16 bits three seconds after RateCue was opened, a second before Music's log gave
/// the level.
struct OpenedInATrackTests {
    private static func dac(_ rate: Int, _ depth: Int, uid: String = "dac") -> OutputDevice {
        OutputDevice(
            objectID: 17, uid: uid, name: "DAC", transport: kAudioDeviceTransportTypeUSB, nominalRate: rate,
            availableRates: [44_100...44_100, 96_000...96_000], isRateSettable: true, outputStream: 18,
            physicalFormat: PhysicalFormat(rate: rate, bitDepth: depth, isMixable: true),
            physicalFormats: [44_100, 96_000].flatMap { rate in
                [16, 24].map { PhysicalFormatOption(rate: rate, bitDepth: $0, isMixable: true) }
            },
            isPhysicalFormatSettable: true
        )
    }

    private static func playback(_ track: String?, at position: Double?, _ state: Playback.State = .playing) -> Playback {
        Playback(state: state, trackID: track, position: position, file: nil, reportedRate: 44_100)
    }

    /// What becomes of a 44.1 kHz / 16-bit reading of the panel that is weighed at `now`.
    private static func reading(
        _ boundary: PanelBoundary, now: TimeInterval, on device: OutputDevice = dac(96_000, 24), room: DepthRoom = DepthRoom(),
        from source: MIDISetupEvidenceSource = .panel
    ) -> MIDISetupSwitchDecision {
        MIDISetupSwitcher.decide(
            candidate: MIDISetupSwitchCandidate(
                epoch: Epoch(playback: 1, route: 1), trackID: "A", rate: 44_100, depth: 16, source: source,
                playbackBoundary: boundary.at, observedAt: now, endpoint: device.endpoint
            ),
            enabled: true, matchBitDepth: true, playing: true, routeConfirmed: true, device: device, now: now, room: room
        )
    }

    // MARK: - From when a reading of the panel counts

    @Test func aTrackThatPlaysAlreadyIsNotBrokenInto() {
        var boundary = PanelBoundary()
        boundary.note(look: 1_000, playback: Self.playback("A", at: 90), trackBefore: nil, deviceChanged: false)
        #expect(boundary.at == 910)
        #expect(Self.reading(boundary, now: 1_003).reason == .tooLate)
        // What the next looks find of it is no beginning: its rate, a pause and the end of that.
        boundary.note(look: 1_000.5, playback: Self.playback("A", at: 90.5), trackBefore: "A", deviceChanged: false)
        #expect(Self.reading(boundary, now: 1_003).reason == .tooLate)
        boundary.note(look: 1_010, playback: Self.playback("A", at: 100, .paused), trackBefore: "A", deviceChanged: false)
        boundary.note(look: 1_020, playback: Self.playback("A", at: 100), trackBefore: "A", deviceChanged: false)
        #expect(Self.reading(boundary, now: 1_022).reason == .tooLate)
    }

    @Test func theTrackAfterItIsSetAsBefore() {
        var boundary = PanelBoundary()
        boundary.note(look: 1_000, playback: Self.playback("A", at: 90), trackBefore: nil, deviceChanged: false)
        boundary.note(look: 1_200, playback: Self.playback("B", at: 0.4), trackBefore: "A", deviceChanged: false)
        #expect(boundary.at == 1_200)
        #expect(Self.reading(boundary, now: 1_203).request?.depth == 16)
        #expect(Self.reading(boundary, now: 1_204.1).reason == .tooLate)
        // RateCue saw this one begin, so a pause of it is as it was before, and so is the first track met again.
        boundary.note(look: 1_260, playback: Self.playback("B", at: 55), trackBefore: "B", deviceChanged: false)
        #expect(boundary.at == 1_260)
        boundary.note(look: 1_300, playback: Self.playback("A", at: 30), trackBefore: "B", deviceChanged: false)
        #expect(boundary.at == 1_300)
    }

    @Test func aTrackThatBeginsAsRateCueOpensIsSet() {
        var boundary = PanelBoundary()
        boundary.note(look: 1_000, playback: Self.playback("A", at: 0.5), trackBefore: nil, deviceChanged: false)
        #expect(Self.reading(boundary, now: 1_003).reason == .ready)
        // So is one that is started over, or that RateCue was opened for while Music was paused.
        boundary.note(look: 1_100, playback: Self.playback("A", at: 0.25), trackBefore: "A", deviceChanged: false)
        #expect(Self.reading(boundary, now: 1_103).reason == .ready)
        var paused = PanelBoundary()
        paused.note(look: 1_000, playback: Self.playback("A", at: 90, .paused), trackBefore: nil, deviceChanged: false)
        paused.note(look: 1_050, playback: Self.playback("A", at: 90), trackBefore: "A", deviceChanged: false)
        #expect(Self.reading(paused, now: 1_053).reason == .ready)
    }

    /// To choose a device, or to connect one, is the listener's own act.
    @Test func aDeviceFoundInTheMiddleOfItIsSet() {
        var boundary = PanelBoundary()
        boundary.note(look: 1_000, playback: Self.playback("A", at: 90), trackBefore: nil, deviceChanged: false)
        boundary.note(look: 1_030, playback: Self.playback("A", at: 120), trackBefore: "A", deviceChanged: true)
        #expect(boundary.at == 1_030)
        #expect(Self.reading(boundary, now: 1_033).reason == .ready)
    }

    @Test func withNoPositionTheLookCounts() {
        var boundary = PanelBoundary()
        boundary.note(look: 1_000, playback: Self.playback("A", at: nil), trackBefore: nil, deviceChanged: false)
        #expect(boundary.at == 1_000)
        boundary.note(look: 1_010, playback: nil, trackBefore: "A", deviceChanged: false)
        #expect(boundary.at == 1_010)
        // Seen again after a look that found nothing, a track is one met in the middle.
        boundary.note(look: 1_012, playback: Self.playback("A", at: 60), trackBefore: nil, deviceChanged: false)
        #expect(boundary.at == 952)
    }

    // MARK: - The room for Music's changes of level, from one run to the next

    private static func suite() throws -> (name: String, defaults: UserDefaults) {
        let name = "org.ratecue.tests.\(UUID().uuidString)"
        return (name, try #require(UserDefaults(suiteName: name)))
    }

    @Test func theRoomOutlivesARestart() throws {
        let (name, defaults) = try Self.suite()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(DepthRoom.Given.kept(in: defaults) == nil)
        // The run before gave the device 24 bits for a 16-bit track that Music turns down.
        var before = DepthRoom()
        before.weigh(item: "A", level: 0.516, volume: 100, isOn: true)
        let old = Self.dac(96_000, 24), device = Self.dac(44_100, 24)
        var boundary = PanelBoundary()
        boundary.note(look: 900, playback: Self.playback("A", at: 0), trackBefore: nil, deviceChanged: false)
        let given = Self.reading(boundary, now: 900.2, on: old, room: before, from: .decoder)
        #expect(given.request?.depth == 24)
        before.note(given, on: old)
        DepthRoom.Given.keep(before.given, in: defaults)

        // The next one knows no level yet, and finds the device with the room. Paused in the meantime, the
        // track is reported anew as it goes on, so that the deadline alone would not spare it.
        var next = DepthRoom(given: DepthRoom.Given.kept(in: defaults))
        #expect(next.given == before.given)
        next.weigh(item: "A", level: nil, volume: 100, isOn: true)
        #expect(next.explains(device, for: Format(rate: 44_100, depth: 16)))
        boundary.note(look: 1_000, playback: Self.playback("A", at: 0), trackBefore: "A", deviceChanged: false)
        for source in [MIDISetupEvidenceSource.panel, .decoder] {
            #expect(Self.reading(boundary, now: 1_000.2, on: device, room: next, from: source).reason == .alreadyAligned)
            #expect(Self.reading(boundary, now: 1_000.2, on: device, from: source).request?.depth == 16)
        }
        // A track that Music leaves alone has its own depth, as in the run before.
        next.weigh(item: "B", level: 1, volume: 100, isOn: true)
        #expect(Self.reading(boundary, now: 1_000.2, on: device, room: next, from: .decoder).request?.depth == 16)
    }

    @Test func whatWasKeptCountsForThatDeviceAtThatFormatAlone() throws {
        let (name, defaults) = try Self.suite()
        defer { defaults.removePersistentDomain(forName: name) }
        var before = DepthRoom()
        before.weigh(item: "A", level: 0.516, volume: 100, isOn: true)
        before.note(MIDISetupSwitchDecision(reason: .alreadyAligned, request: nil), on: Self.dac(44_100, 24))
        DepthRoom.Given.keep(before.given, in: defaults)
        var next = DepthRoom(given: DepthRoom.Given.kept(in: defaults))
        #expect(next.isGiven(to: Self.dac(44_100, 24)))
        for other in [Self.dac(96_000, 24), Self.dac(44_100, 16), Self.dac(44_100, 24, uid: "other")] {
            #expect(!next.isGiven(to: other))
        }
        // With the option off it is let go, and nothing is kept for a run after.
        next.weigh(item: "A", level: nil, volume: 100, isOn: false)
        #expect(next.given == nil)
        DepthRoom.Given.keep(next.given, in: defaults)
        #expect(DepthRoom.Given.kept(in: defaults) == nil)
        // What cannot be read is nothing kept.
        defaults.set(Data("24 bits".utf8), forKey: "midiSetupDepthRoomGiven")
        #expect(DepthRoom.Given.kept(in: defaults) == nil)
    }
}
