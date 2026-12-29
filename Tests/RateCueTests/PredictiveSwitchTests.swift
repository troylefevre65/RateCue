// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation
import RateCuePolicy
@testable import RateCuePlatform
import Testing

/// What becomes of a format that was written ahead of a change of tracks, and of the device that has it. All
/// times are in seconds from the decision to write.
@Suite struct PredictiveSwitchTests {
    private static func dac(_ uid: String = "dac", id: AudioObjectID = 17, rate: Int? = 96_000, depth: Int? = 24) -> OutputDevice {
        let rates = [44_100, 48_000, 88_200, 96_000]
        return OutputDevice(
            objectID: id, uid: uid, name: "DAC", transport: kAudioDeviceTransportTypeUSB,
            nominalRate: rate, availableRates: rates.map { Double($0)...Double($0) }, isRateSettable: true, outputStream: id + 1,
            physicalFormat: rate.flatMap { rate in depth.map { PhysicalFormat(rate: rate, bitDepth: $0) } },
            physicalFormats: rates.flatMap { rate in [16, 24].map { PhysicalFormatOption(rate: rate, bitDepth: $0) } },
            isPhysicalFormatSettable: true
        )
    }

    /// The device was at 44.1 kHz / 16-bit, and was found at 96 kHz / 24-bit 0.8 s after the decision.
    private static func prepared(depthRead: Int? = 24) throws -> PreparedDevice {
        try #require(PreparedDevice(before: dac(rate: 44_100, depth: 16), readback: RateReadback(rate: 96_000, at: 0.8, depth: depthRead)))
    }

    private static func pending(onCommand: Bool = false, depthRead: Int? = 24) throws -> PredictiveSwitch {
        PredictiveSwitch(
            lifecycle: "<0x7b30000200|I/LGU.01>", endingTrackID: "ending", boundary: 0.35, firedAt: 0,
            device: try prepared(depthRead: depthRead), summary: "96 kHz / 24-bit", onCommand: onCommand
        )
    }

    /// A look at a track that plays with 90 of its seconds to go, unless told otherwise.
    private static func look(
        at time: Double, _ devices: [OutputDevice], trackID: String = "ending", state: Playback.State = .playing
    ) -> PlaybackSample {
        PlaybackSample(
            outputs: devices,
            playback: Playback(state: state, trackID: trackID, position: 110, file: nil, reportedRate: 44_100, finish: 200),
            format: nil, route: devices.first.map { [$0.objectID] }, message: "catalog", at: time
        )
    }

    private static func resolution(
        _ pending: PredictiveSwitch, _ sample: PlaybackSample?, chosen: String? = "dac", now: Double, switching: Bool = true,
        report: DecoderLifecycleTracker.Stamp? = nil, answersSince: Double? = 0
    ) -> PredictiveSwitch.Resolution {
        pending.resolution(
            switching: switching, report: report, sample: sample, answersSince: answersSince, chosenUID: chosen, now: now
        )
    }

    @Test func aDeviceThatHasWhatWasWrittenIsGivenBackWhatItHad() throws {
        let pending = try Self.pending()
        #expect(pending.device.rateBefore == 44_100)
        #expect(pending.device.depthBefore == 16)
        #expect(Self.resolution(pending, Self.look(at: 1.1, [Self.dac()]), now: 1.2) == .giveBack)
        // The listener moved the track back. Within the first second that is not known yet.
        #expect(Self.resolution(pending, Self.look(at: 0.9, [Self.dac()]), now: 0.95) == .standing)
        // After a skip Music is asked anew once four seconds are over.
        let onSkip = try Self.pending(onCommand: true)
        #expect(Self.resolution(onSkip, Self.look(at: 1.1, [Self.dac()]), now: 1.2) == .standing)
        #expect(Self.resolution(onSkip, Self.look(at: 4.4, [Self.dac()]), now: 4.5) == .giveBack)
        // The first look that it answers again says nothing yet.
        #expect(Self.resolution(onSkip, Self.look(at: 6.4, [Self.dac()]), now: 6.5, answersSince: 6.4) == .standing)
        #expect(Self.resolution(onSkip, Self.look(at: 7.4, [Self.dac()]), now: 7.5, answersSince: 6.4) == .giveBack)
    }

    /// Somebody has set the device in Audio MIDI Setup since, or another program has. RateCue did not write that,
    /// and does not write over it.
    @Test func aDeviceThatWasSetBySomebodyElseSinceIsLeftAsItIs() throws {
        let pending = try Self.pending()
        for set in [Self.dac(rate: 48_000, depth: 24), Self.dac(rate: 96_000, depth: 16), Self.dac(rate: 44_100, depth: 24)] {
            #expect(Self.resolution(pending, Self.look(at: 1.1, [set]), now: 1.2) == .leave)
        }
    }

    /// The format was the former device's, and says nothing of the one chosen now.
    @Test func anotherDeviceEndsItAndIsNotGivenWhatTheFormerOneHad() throws {
        let pending = try Self.pending()
        let former = Self.dac(), other = Self.dac("other", id: 40)
        #expect(Self.resolution(pending, Self.look(at: 1.1, [other, former]), chosen: "other", now: 1.2) == .otherDevice)
        // At once, and not only when the change of tracks does not come.
        #expect(Self.resolution(pending, Self.look(at: 0.1, [other, former]), chosen: "other", now: 0.2) == .otherDevice)
        // The item may have begun meanwhile. It did not begin on a device that was prepared for it.
        let report = DecoderLifecycleTracker.Stamp(at: Date(), rate: 96_000, depth: 24)
        #expect(Self.resolution(pending, Self.look(at: 1.1, [other, former]), chosen: "other", now: 1.2, report: report) == .otherDevice)
        // The same DAC plugged in again has another number, and nobody knows what it went through.
        #expect(Self.resolution(pending, Self.look(at: 1.1, [Self.dac(id: 41)]), now: 1.2) == .otherDevice)
        // And a number can be given to another device.
        #expect(Self.resolution(pending, Self.look(at: 1.1, [Self.dac("other")]), chosen: "other", now: 1.2) == .otherDevice)
    }

    /// Music can leave every question unanswered for seconds. The last look then still has the device as it was
    /// before the write, which is not somebody else's doing.
    @Test func aLookFromBeforeTheWriteSaysNothingOfTheDevice() throws {
        let pending = try Self.pending()
        let old = Self.look(at: 0.2, [Self.dac(rate: 44_100, depth: 16)])
        #expect(Self.resolution(pending, old, now: 4.5) == .standing)
        #expect(Self.resolution(pending, old, now: 60) == .standing)
        #expect(Self.resolution(pending, Self.look(at: 60.1, [Self.dac()]), now: 60.2) == .giveBack)
        // Nor does one in which the device gave no rate.
        #expect(Self.resolution(pending, Self.look(at: 1.1, [Self.dac(rate: nil)]), now: 1.2) == .standing)
    }

    @Test func aDeviceThatIsGoneOrIsChosenNoMoreIsGivenNothing() throws {
        let pending = try Self.pending()
        #expect(Self.resolution(pending, Self.look(at: 1.1, []), now: 1.2) == .leave)
        #expect(Self.resolution(pending, Self.look(at: 1.1, [Self.dac()]), chosen: nil, now: 1.2) == .leave)
    }

    /// Not every device tells its bit depth. It is then known by its rate alone.
    @Test func aDepthThatNobodyReadIsNotHeldAgainstTheDevice() throws {
        let pending = try Self.pending(depthRead: nil)
        #expect(Self.resolution(pending, Self.look(at: 1.1, [Self.dac(depth: 16)]), now: 1.2) == .giveBack)
        #expect(Self.resolution(try Self.pending(), Self.look(at: 1.1, [Self.dac(depth: nil)]), now: 1.2) == .giveBack)
        #expect(PreparedDevice(before: Self.dac(rate: nil), readback: RateReadback(rate: 96_000, at: 0.8)) == nil)
        #expect(PreparedDevice(before: Self.dac(), readback: RateReadback(rate: nil, at: 0.8)) == nil)
    }

    @Test func theOtherWaysItEnds() throws {
        let pending = try Self.pending()
        let look = Self.look(at: 1.1, [Self.dac()])
        #expect(Self.resolution(pending, look, now: 1.2, switching: false) == .cancelled)
        let report = DecoderLifecycleTracker.Stamp(at: Date(), rate: 96_000, depth: 24)
        #expect(Self.resolution(pending, look, now: 1.2, report: report) == .began(report))
        #expect(Self.resolution(pending, Self.look(at: 1.1, [Self.dac()], trackID: "next"), now: 1.2) == .superseded)
        // In a pause nothing is known of what comes.
        #expect(Self.resolution(pending, Self.look(at: 9, [Self.dac()], state: .paused), now: 9.1) == .standing)
        #expect(Self.resolution(pending, nil, now: 9.1) == .standing)
        // By the end the file player scheduled, the track has a second to go and was not moved back.
        let byFile = PredictiveSwitch(
            lifecycle: pending.lifecycle, endingTrackID: "ending", boundary: 0.35, firedAt: 0, device: pending.device,
            summary: pending.summary, onCommand: false, filePlayerEnd: 111
        )
        #expect(Self.resolution(byFile, look, now: 1.2) == .standing)
    }

    // MARK: - A pause that waits for the end of the track

    private static func write(
        pauses: Bool, during pause: @escaping () -> Void, stillEnabled: @escaping () -> Bool
    ) throws -> (outcome: MIDISetupSwitcher.Outcome, events: [String]) {
        let device = dac(rate: 44_100, depth: 16)
        let candidate = MIDISetupSwitchCandidate(
            epoch: Epoch(playback: 1, route: 1), trackID: "ending", rate: 96_000, depth: 24, source: .prebuffer,
            playbackBoundary: 0, observedAt: 0, endpoint: device.endpoint, writeDelay: TrackEndHold.maximumApproach
        )
        let request = try #require(MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, playing: true, routeConfirmed: true, device: device, now: 0
        ).request)
        var settings = RateCueSettings()
        settings.preferredOutputUID = "dac"
        var clock = 0.0, events: [String] = []
        let outcome = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate, device: device, musicPID: 1, settings: settings,
            observe: { look(at: clock, [device]) },
            write: { _, _, _ in events.append("write"); clock += 0.1; return noErr },
            read: { _ in RateReadback(rate: 96_000, at: clock, depth: 24) },
            now: { clock }, sleep: { clock += $0 }, stillEnabled: stillEnabled,
            hold: .init(
                pause: { events.append("pause"); clock += TrackEndHold.maximumApproach; pause(); return pauses },
                resume: { events.append("resume"); return true }
            )
        )
        return (outcome, events)
    }

    /// The listener turns the switcher off, or chooses another device, while the pause waits. Nothing is written
    /// then, and Music, which was paused for the write alone, plays on.
    @Test(arguments: [true, false]) func whatIsTurnedOffWhileThePauseWaitsIsNotWritten(pauses: Bool) throws {
        var isOn = true
        let (outcome, events) = try Self.write(pauses: pauses, during: { isOn = false }, stillEnabled: { isOn })
        #expect(events == (pauses ? ["pause", "resume"] : ["pause"]))
        #expect(outcome.disposition == .failed)
        #expect(outcome.warning == "MIDI Setup Switcher settings changed before the write.")
        #expect(outcome.writeStartedAt == nil)
        #expect((outcome.pausedAt != nil) == pauses)
        #expect((outcome.resumedAt != nil) == pauses)
        // With the switcher left on, the same write is made.
        let made = try Self.write(pauses: pauses, during: {}, stillEnabled: { true })
        #expect(made.events == (pauses ? ["pause", "write", "resume"] : ["pause", "write"]))
    }

    /// Match Bit Depth turned off, or another time for Switch Ahead, cancels the task that writes.
    @Test func aWriteThatIsCancelledWhileThePauseWaitsIsNotMade() async throws {
        let events = try await Task {
            try Self.write(pauses: true, during: { withUnsafeCurrentTask { $0?.cancel() } }, stillEnabled: { true }).events
        }.value
        #expect(events == ["pause", "resume"])
    }
}
