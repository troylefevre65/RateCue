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

    /// The looks of one run, handed on as RateCue hands them on. Where Music plays to is known only while it plays,
    /// as `PlaybackSample.collect` has it.
    private struct Run {
        private(set) var boundary = PanelBoundary()
        private var before: PlaybackSample?

        mutating func look(
            _ at: TimeInterval, _ track: String?, at position: Double? = nil, _ state: Playback.State = .playing,
            to route: [UInt32]? = [17], deviceChosen: Bool = false
        ) {
            let playback = track.map {
                Playback(state: state, trackID: $0, position: position, file: nil, reportedRate: 44_100)
            }
            let look = PlaybackSample(
                outputs: nil, playback: playback, format: nil, route: playback != nil && state == .playing ? route : nil,
                message: "", at: at
            )
            boundary.note(look, before: before, deviceChosen: deviceChosen)
            before = look
        }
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
        var run = Run()
        run.look(1_000, "A", at: 90)
        #expect(run.boundary.at == 910)
        #expect(Self.reading(run.boundary, now: 1_003).reason == .tooLate)
        // What the next look finds of it, as its rate, is no beginning.
        run.look(1_000.5, "A", at: 90.5)
        #expect(run.boundary.at == 910)
        #expect(Self.reading(run.boundary, now: 1_003).reason == .tooLate)
    }

    /// The look that finds Music playing again has a route, and the one before had none. That is no other device.
    @Test func aPauseOfItIsNoBeginning() {
        var run = Run()
        run.look(1_000, "A", at: 90)
        run.look(1_010, "A", at: 100, .paused)
        run.look(1_020, "A", at: 100)
        #expect(run.boundary.at == 920)
        #expect(Self.reading(run.boundary, now: 1_022).reason == .tooLate)
        // Nor is it one where Core Audio had no answer for the first look.
        var late = Run()
        late.look(1_000, "A", at: 90, to: nil)
        late.look(1_000.5, "A", at: 90.5)
        #expect(Self.reading(late.boundary, now: 1_002).reason == .tooLate)
    }

    @Test func theTrackAfterItIsSetAsBefore() {
        var run = Run()
        run.look(1_000, "A", at: 90)
        run.look(1_200, "B", at: 0.4)
        #expect(run.boundary.at == 1_200)
        #expect(Self.reading(run.boundary, now: 1_203).request?.depth == 16)
        #expect(Self.reading(run.boundary, now: 1_204.1).reason == .tooLate)
        // RateCue saw this one begin, so a pause of it is as it was before, and so is the first track met again.
        run.look(1_250, "B", at: 50, .paused)
        run.look(1_260, "B", at: 50)
        #expect(run.boundary.at == 1_260)
        run.look(1_300, "A", at: 30)
        #expect(run.boundary.at == 1_300)
    }

    @Test func aTrackThatBeginsAsRateCueOpensIsSet() {
        var run = Run()
        run.look(1_000, "A", at: 0.5)
        #expect(Self.reading(run.boundary, now: 1_003).reason == .ready)
        // So is one that is started over, or that RateCue was opened for while Music was paused.
        run.look(1_100, "A", at: 0.25)
        #expect(Self.reading(run.boundary, now: 1_103).reason == .ready)
        var paused = Run()
        paused.look(1_000, "A", at: 90, .paused)
        paused.look(1_050, "A", at: 90)
        #expect(Self.reading(paused.boundary, now: 1_053).reason == .ready)
    }

    /// To choose a device, to connect one or to send Music to another is the listener's own act.
    @Test func aDeviceFoundInTheMiddleOfItIsSet() {
        var chosen = Run()
        chosen.look(1_000, "A", at: 90)
        chosen.look(1_030, "A", at: 120, deviceChosen: true)
        #expect(chosen.boundary.at == 1_030)
        #expect(Self.reading(chosen.boundary, now: 1_033).reason == .ready)
        // It stays so when the next look finds the track's rate, a second later.
        chosen.look(1_031, "A", at: 121)
        #expect(Self.reading(chosen.boundary, now: 1_033).reason == .ready)
        var sent = Run()
        sent.look(1_000, "A", at: 90)
        sent.look(1_030, "A", at: 120, to: [23])
        #expect(Self.reading(sent.boundary, now: 1_033).reason == .ready)
        // During a pause as well: Music plays to another device than it did before it.
        var inAPause = Run()
        inAPause.look(1_000, "A", at: 90)
        inAPause.look(1_010, "A", at: 100, .paused)
        inAPause.look(1_020, "A", at: 100, to: [23])
        #expect(Self.reading(inAPause.boundary, now: 1_022).reason == .ready)
        // At the very first look every device is a new one, and that is nobody's act.
        var first = Run()
        first.look(1_000, "A", at: 90, deviceChosen: true)
        #expect(Self.reading(first.boundary, now: 1_003).reason == .tooLate)
    }

    @Test func withNoPositionTheLookCounts() {
        var run = Run()
        run.look(1_000, "A")
        #expect(run.boundary.at == 1_000)
        run.look(1_010, nil)
        #expect(run.boundary.at == 1_010)
        // Seen again after a look that found nothing, a track is one met in the middle.
        run.look(1_012, "A", at: 60)
        #expect(run.boundary.at == 952)
        // A position below zero, which Music has not been seen to give, puts no beginning after the look.
        run.look(1_020, nil)
        run.look(1_022, "B", at: -3)
        #expect(run.boundary.at == 1_022)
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
        var run = Run()
        run.look(900, "A", at: 0)
        let given = Self.reading(run.boundary, now: 900.2, on: old, room: before, from: .decoder)
        #expect(given.request?.depth == 24)
        before.note(given, on: old)
        DepthRoom.Given.keep(before.given, in: defaults)

        // The next one knows no level yet, and finds the device with the room. Paused in the meantime, the
        // track is reported anew as it goes on, so that the deadline alone would not spare it.
        var next = DepthRoom(given: DepthRoom.Given.kept(in: defaults))
        #expect(next.given == before.given)
        next.weigh(item: "A", level: nil, volume: 100, isOn: true)
        #expect(next.explains(device, for: Format(rate: 44_100, depth: 16)))
        run.look(1_000, "A", at: 0)
        for source in [MIDISetupEvidenceSource.panel, .decoder] {
            #expect(Self.reading(run.boundary, now: 1_000.2, on: device, room: next, from: source).reason == .alreadyAligned)
            #expect(Self.reading(run.boundary, now: 1_000.2, on: device, from: source).request?.depth == 16)
        }
        // A track that Music leaves alone has its own depth, as in the run before.
        next.weigh(item: "B", level: 1, volume: 100, isOn: true)
        #expect(Self.reading(run.boundary, now: 1_000.2, on: device, room: next, from: .decoder).request?.depth == 16)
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
