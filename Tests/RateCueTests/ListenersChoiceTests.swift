// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import CoreAudio
import Foundation
import RateCuePolicy
import Testing

/// The listener's own click on an option that says what the device is given: MIDI Setup Switcher, Match Bit
/// Depth, and At Least 24 Bits When Music Changes the Level. That it is carried out while the track plays,
/// that it is not lost, and that nothing else breaks into a track.
struct ListenersChoiceTests {
    private static let rates = [44_100, 48_000, 96_000]

    private static func dac(_ rate: Int, _ depth: Int) -> OutputDevice {
        OutputDevice(
            objectID: 17, uid: "dac", name: "DAC", transport: kAudioDeviceTransportTypeUSB, nominalRate: rate,
            availableRates: rates.map { Double($0)...Double($0) }, isRateSettable: true, outputStream: 18,
            physicalFormat: PhysicalFormat(rate: rate, bitDepth: depth, isMixable: true),
            physicalFormats: rates.flatMap { rate in
                [16, 24, 32].map { PhysicalFormatOption(rate: rate, bitDepth: $0, isMixable: true) }
            },
            isPhysicalFormatSettable: true
        )
    }

    private static func settings(
        switcher: Bool = true, matchBitDepth: Bool = true, option: Bool
    ) -> RateCueSettings {
        var settings = RateCueSettings()
        settings.preferredOutputUID = "dac"
        settings.midiSetupSwitcher = switcher
        settings.midiSetupMatchBitDepth = matchBitDepth
        settings.midiSetupDepthRoom = option
        return settings
    }

    /// The choice a listener has made who has just turned the option on, or off.
    private static func choice(on: Bool) -> ListenersChoice {
        var choice = ListenersChoice()
        choice.take(from: settings(option: !on), to: settings(option: on))
        return choice
    }

    /// What Music does to the level of the track that plays. A station's tracks are all turned down.
    private static func room(option: Bool, level: Double = 0.531) -> DepthRoom {
        var room = DepthRoom()
        room.weigh(item: "track", level: level, volume: 100, isOn: option)
        return room
    }

    /// A track that began at 100, weighed at `at`: a minute into it, but where a test says otherwise.
    private static func candidate(
        _ rate: Int, _ depth: Int?, askedFor: Bool, from source: MIDISetupEvidenceSource = .decoder,
        at: TimeInterval = 160, dropped: Bool = false
    ) -> MIDISetupSwitchCandidate {
        MIDISetupSwitchCandidate(
            epoch: Epoch(playback: 1, route: 1), trackID: "track", rate: rate, depth: depth, source: source,
            playbackBoundary: 100, observedAt: at, endpoint: dac(44_100, 16).endpoint, streamDropped: dropped,
            askedFor: askedFor
        )
    }

    private static func decide(
        _ candidate: MIDISetupSwitchCandidate, on device: OutputDevice, _ room: DepthRoom,
        matchBitDepth: Bool = true
    ) -> MIDISetupSwitchDecision {
        MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, matchBitDepth: matchBitDepth, playing: true, routeConfirmed: true,
            device: device, now: candidate.observedAt, room: room
        )
    }

    // MARK: - What it does to the track that plays

    @Test func turnedOffTheDeviceTakesThePlayingTracksOwnDepth() {
        // The device was given 24 bits for a track of 16 that plays since a minute.
        let room = Self.room(option: false)
        let decision = Self.decide(Self.candidate(44_100, 16, askedFor: true), on: Self.dac(44_100, 24), room)
        #expect(decision.reason == .ready)
        #expect(decision.request?.summary == "44.1 kHz / 16-bit")
        // RateCue by itself does not break into it.
        #expect(Self.decide(Self.candidate(44_100, 16, askedFor: false), on: Self.dac(44_100, 24), room).reason == .tooLate)
        // A track that has the 24 bits itself needs nothing, and neither does a stream with no depth.
        for depth in [24, nil] {
            let same = Self.decide(Self.candidate(44_100, depth, askedFor: true), on: Self.dac(44_100, 24), room)
            #expect(same.reason == .alreadyAligned)
        }
    }

    @Test func turnedOnTheDeviceIsGivenTheBitsForThePlayingTrack() {
        let room = Self.room(option: true)
        let decision = Self.decide(Self.candidate(44_100, 16, askedFor: true), on: Self.dac(44_100, 16), room)
        #expect(decision.reason == .ready)
        #expect(decision.request?.summary == "44.1 kHz / 24-bit")
        // RateCue by itself waits for the next change.
        #expect(Self.decide(Self.candidate(44_100, 16, askedFor: false), on: Self.dac(44_100, 16), room).reason == .roomLater)
        // A track whose level Music leaves alone keeps its own depth, asked for or not.
        let level = Self.room(option: true, level: 1)
        #expect(Self.decide(Self.candidate(44_100, 16, askedFor: true), on: Self.dac(44_100, 16), level).reason == .alreadyAligned)
    }

    @Test func theSwitcherTurnedOnMatchesTheDeviceToThePlayingTrack() {
        // The device stands where something else has left it.
        let device = Self.dac(96_000, 24)
        for (option, summary) in [(false, "44.1 kHz / 16-bit"), (true, "44.1 kHz / 24-bit")] {
            let decision = Self.decide(Self.candidate(44_100, 16, askedFor: true), on: device, Self.room(option: option))
            #expect(decision.request?.summary == summary)
        }
        // With Match Bit Depth off it is the rate alone, as ever.
        let rate = Self.decide(
            Self.candidate(44_100, 16, askedFor: true), on: device, Self.room(option: false), matchBitDepth: false
        )
        #expect(rate.reason == .ready)
        #expect(rate.request?.summary == "44.1 kHz")
        #expect(rate.request?.format == nil)
        // One that has the track's format is left as it is.
        let same = Self.decide(Self.candidate(44_100, 16, askedFor: true), on: Self.dac(44_100, 16), Self.room(option: false))
        #expect(same.reason == .alreadyAligned)
    }

    @Test func matchBitDepthTurnedOnGivesTheDeviceThePlayingTracksDepth() {
        for (track, device) in [(16, 24), (24, 16)] {
            let candidate = Self.candidate(44_100, track, askedFor: true)
            let decision = Self.decide(candidate, on: Self.dac(44_100, device), Self.room(option: false))
            #expect(decision.request?.summary == "44.1 kHz / \(track)-bit")
            // Without it the rate is all that counts, and that is right.
            #expect(Self.decide(
                candidate, on: Self.dac(44_100, device), Self.room(option: false), matchBitDepth: false
            ).reason == .alreadyAligned)
        }
    }

    // MARK: - How long it stands

    private static func isChoice(_ old: RateCueSettings?, _ new: RateCueSettings) -> Bool {
        var choice = ListenersChoice()
        choice.take(from: old, to: new)
        return choice.isPending
    }

    @Test func theThreeOptionsThatSayWhatTheDeviceIsGivenAreAChoice() {
        #expect(!ListenersChoice().isPending)
        #expect(Self.choice(on: true).isPending)
        #expect(Self.choice(on: false).isPending)
        for option in [true, false] {
            let settings = Self.settings(option: option)
            #expect(Self.isChoice(Self.settings(switcher: false, option: option), settings))
            #expect(Self.isChoice(Self.settings(matchBitDepth: false, option: option), settings))
            // The switcher alone, which then sets the rate, and both in one go, as a command can.
            let rateOnly = Self.settings(matchBitDepth: false, option: option)
            #expect(Self.isChoice(Self.settings(switcher: false, matchBitDepth: false, option: option), rateOnly))
            #expect(Self.isChoice(Self.settings(switcher: false, matchBitDepth: false, option: option), settings))
        }
    }

    @Test func nothingElseIsAChoice() {
        for option in [true, false] {
            let settings = Self.settings(option: option)
            #expect(!Self.isChoice(settings, settings))
            // Turned off, they ask for nothing: RateCue then leaves the rate or the depth as it is.
            #expect(!Self.isChoice(settings, Self.settings(switcher: false, option: option)))
            #expect(!Self.isChoice(settings, Self.settings(matchBitDepth: false, option: option)))
            // Without the switcher nothing is set, and without Match Bit Depth no depth.
            #expect(!Self.isChoice(
                Self.settings(switcher: false, matchBitDepth: false, option: option), Self.settings(switcher: false, option: option)
            ))
            #expect(!Self.isChoice(Self.settings(switcher: false, option: !option), Self.settings(switcher: false, option: option)))
            #expect(!Self.isChoice(
                Self.settings(matchBitDepth: false, option: !option), Self.settings(matchBitDepth: false, option: option)
            ))
            for change in [
                { $0.midiSetupPredictiveLeadMilliseconds = 150 }, { $0.midiSetupPauseDuringSwitch = true },
                { $0.midiSetupSwitchForStepUp = true }, { $0.showMark = false }
            ] as [(inout RateCueSettings) -> Void] {
                var other = settings
                change(&other)
                #expect(!Self.isChoice(settings, other))
            }
        }
    }

    @Test func aRateCueThatIsOpenedInTheMiddleOfATrackLeavesItAlone() {
        // The options as they are read first are how they stand. Nobody has clicked.
        for option in [true, false] {
            #expect(!Self.isChoice(nil, Self.settings(option: option)))
            #expect(!Self.isChoice(nil, Self.settings(switcher: false, option: option)))
        }
        // From then on a change is one.
        var choice = ListenersChoice()
        choice.take(from: nil, to: Self.settings(switcher: false, option: false))
        choice.take(from: Self.settings(switcher: false, option: false), to: Self.settings(option: false))
        #expect(choice.isPending)
    }

    @Test func itStandsUntilATrackHasBeenWeighedByIt() {
        // With Music paused nothing is weighed, for however long. Nor does another option take it back.
        var choice = Self.choice(on: false)
        var other = Self.settings(option: false)
        other.midiSetupPredictiveLeadMilliseconds = 150
        choice.take(from: Self.settings(option: false), to: other)
        choice.take(from: other, to: other)
        #expect(choice.isPending)
        #expect(choice.counts(for: .decoder, remaining: 120))
        // The music goes on, an hour later, and the device is set.
        let device = Self.dac(44_100, 24)
        let decision = Self.decide(
            Self.candidate(44_100, 16, askedFor: choice.counts(for: .decoder, remaining: 120), at: 3_700), on: device,
            Self.room(option: false)
        )
        #expect(decision.request?.summary == "44.1 kHz / 16-bit")
        choice.settle(by: decision.reason)
        // That was it. What comes after is weighed as ever.
        #expect(!choice.isPending)
        #expect(!choice.counts(for: .decoder, remaining: 120))
    }

    @Test func itEndsWithWhatRateCueCanDoForIt() {
        for (reason, ends) in [
            (.ready, true), (.alreadyAligned, true), (.unsupportedRate, true), (.unsupportedDevice, true),
            (.streamDropped, false), (.routeUnconfirmed, false), (.unavailable, false), (.tooLate, false),
            (.roomLater, false), (.disabled, false), (.wrongTrack, false), (.wrongRate, false)
        ] as [(MIDISetupSwitchReason, Bool)] {
            var choice = Self.choice(on: true)
            choice.settle(by: reason)
            #expect(choice.isPending == !ends, "\(reason)")
        }
    }

    @Test func itIsDroppedWithTheSwitcher() {
        var choice = Self.choice(on: true)
        choice.take(from: Self.settings(option: true), to: Self.settings(switcher: false, option: true))
        #expect(!choice.isPending)
        // With Match Bit Depth turned off meanwhile the track is weighed by its rate alone.
        choice = Self.choice(on: true)
        choice.take(from: Self.settings(option: true), to: Self.settings(matchBitDepth: false, option: true))
        #expect(choice.isPending)
        let same = Self.decide(
            Self.candidate(44_100, 16, askedFor: true), on: Self.dac(44_100, 24), DepthRoom(), matchBitDepth: false
        )
        #expect(same.reason == .alreadyAligned)
    }

    @Test func itTakesTheDecodersReport() {
        // Music's panel is read minutes apart, so what it shows would break into the track long after the
        // click. The choice stands for the next track then.
        let choice = Self.choice(on: false)
        #expect(choice.counts(for: .decoder, remaining: 100))
        #expect(!choice.counts(for: .panel, remaining: 100))
        // A write ahead of a track needs no such leave.
        #expect(!choice.counts(for: .prebuffer, remaining: 100))
    }

    @Test func whatBecomesOfAWriteThatIsUnderWay() {
        let settings = Self.settings(option: false)
        func change(_ change: (inout RateCueSettings) -> Void) -> RateCueSettings {
            var other = settings
            change(&other)
            return other
        }
        // It is stopped when RateCue is to set the device no more, its depth no more, or at another moment.
        for other in [
            change { $0.midiSetupSwitcher = false }, change { $0.midiSetupMatchBitDepth = false },
            change { $0.midiSetupPredictiveLeadMilliseconds = 0 }
        ] {
            #expect(other.stopsSwitch(comparedTo: settings))
            #expect(other.weighsTrackAgain(comparedTo: settings))
        }
        // How many bits the device is given is a matter for the look after it.
        let depthOff = change { $0.midiSetupMatchBitDepth = false }
        for (old, new) in [(settings, change { $0.midiSetupDepthRoom = true }), (depthOff, settings)] {
            #expect(!new.stopsSwitch(comparedTo: old))
            #expect(new.weighsTrackAgain(comparedTo: old))
        }
        // What does not concern the device changes neither.
        for other in [settings, change { $0.showMark = false }, change { $0.midiSetupPauseDuringSwitch = true }] {
            #expect(!other.stopsSwitch(comparedTo: settings))
            #expect(!other.weighsTrackAgain(comparedTo: settings))
        }
    }

    @Test func aStreamThatWasDroppedLeavesTheDeviceAndTheChoice() {
        // Music plays the track in a lossy stream for a while. The device stays, and so does the choice.
        var choice = Self.choice(on: true)
        let device = Self.dac(44_100, 16)
        let room = Self.room(option: true)
        let dropped = Self.decide(
            Self.candidate(48_000, nil, askedFor: choice.counts(for: .decoder, remaining: 100), dropped: true), on: device, room
        )
        #expect(dropped.reason == .streamDropped)
        choice.settle(by: dropped.reason)
        // It is carried out as the lossless stream comes back.
        let back = Self.decide(Self.candidate(44_100, 16, askedFor: choice.counts(for: .decoder, remaining: 90)), on: device, room)
        #expect(back.request?.summary == "44.1 kHz / 24-bit")
        choice.settle(by: back.reason)
        #expect(!choice.isPending)
    }

    // MARK: - The end of a track

    @Test func aTrackInItsLastMomentsIsLeftToTheNextOne() {
        // A write ahead of the next track is decided within this time, and the device may be set already.
        #expect(ListenersChoice.leftToTheNextTrack >= PredictiveSwitchTiming.maximumLead)
        #expect(ListenersChoice.leftToTheNextTrack >= TrackEndHold.decisionLead)
        var choice = Self.choice(on: false)
        for (remaining, counts) in [
            (200, true), (2, true), (1.99, false), (0.3, false), (0, false), (-1.2, false),
            // Music gives no end for a broadcast.
            (nil, true)
        ] as [(TimeInterval?, Bool)] {
            #expect(choice.counts(for: .decoder, remaining: remaining) == counts)
        }
        // The option is turned off as a track of 16 bits ends, and the device is at the next one's format.
        // It is not set back for the moment that is left.
        let device = Self.dac(96_000, 24)
        let room = Self.room(option: false)
        let ending = Self.decide(Self.candidate(44_100, 16, askedFor: choice.counts(for: .decoder, remaining: 0.3)), on: device, room)
        #expect(ending.reason == .tooLate)
        // The next track is weighed by the choice, and finds the device as it needs it.
        #expect(choice.counts(for: .decoder, remaining: 250))
        let next = Self.decide(Self.candidate(96_000, 24, askedFor: choice.counts(for: .decoder, remaining: 250)), on: device, room)
        #expect(next.reason == .alreadyAligned)
        choice.settle(by: next.reason)
        #expect(!choice.isPending)
    }

    // MARK: - The write

    @Test func itHasTheTimeThatATrackHasAtItsStart() {
        #expect(Self.candidate(44_100, 16, askedFor: true, at: 160).deadline == 162)
        #expect(Self.candidate(44_100, 16, askedFor: true, from: .panel, at: 160).deadline == 164)
        // By itself RateCue is long too late, a minute into the track.
        #expect(Self.candidate(44_100, 16, askedFor: false, at: 160).deadline == 102)
        #expect(Self.candidate(44_100, 16, askedFor: false, at: 100.2).deadline == 100.7)
        #expect(!MIDISetupSwitchCandidate(
            epoch: Epoch(playback: 1, route: 1), trackID: "track", rate: 44_100, source: .decoder,
            playbackBoundary: 100, observedAt: 160, endpoint: Self.dac(44_100, 16).endpoint
        ).askedFor)
    }

    /// Weighs a click made a minute into a track of 16 bits, with the device at `rate` and 24 bits, and
    /// makes the write. Music answers the look before the write after `lookTakes`, with `state` and
    /// `trackID`. The device answers `startsIn` after it was written to, as one does that starts again.
    private func write(
        from rate: Int = 44_100, lookTakes: TimeInterval = 0.15, startsIn: TimeInterval = 0,
        state: Playback.State = .playing, trackID: String = "track"
    ) throws -> (writes: [String], outcome: MIDISetupSwitcher.Outcome) {
        var device = Self.dac(rate, 24)
        let candidate = Self.candidate(44_100, 16, askedFor: true)
        let request = try #require(Self.decide(candidate, on: device, Self.room(option: false)).request)
        var clock = candidate.observedAt
        var writes: [String] = []
        var answersAt: TimeInterval = 0
        let outcome = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate, device: device, musicPID: 1_234, settings: Self.settings(option: false),
            observe: {
                clock += lookTakes
                return PlaybackSample(
                    outputs: [device],
                    playback: Playback(state: state, trackID: trackID, position: 60, file: nil, reportedRate: 44_100),
                    format: nil, route: [17], message: "catalog playback", at: clock
                )
            },
            write: { request, _, _ in
                writes.append(request.summary)
                device = Self.dac(request.rate, request.depth ?? 0)
                answersAt = clock + startsIn
                return noErr
            },
            read: { _ in
                clock = max(clock, answersAt)
                return RateReadback(rate: device.nominalRate, at: clock, depth: device.physicalFormat?.bitDepth)
            },
            now: { clock }, sleep: { clock += $0 }, stillEnabled: { true }
        )
        return (writes, outcome)
    }

    @Test func theWriteIsMadeAndConfirmedInTheMiddleOfTheTrack() throws {
        let made = try write()
        #expect(made.writes == ["44.1 kHz / 16-bit"])
        #expect(made.outcome.warning == nil)
        #expect(made.outcome.readback?.depth == 16)
        #expect(made.outcome.verifiedSample != nil)
        // Music is slow to answer while the Mac is busy. The click still counts.
        #expect(try write(lookTakes: 1.2).writes == ["44.1 kHz / 16-bit"])
        #expect(try write(lookTakes: 2.1).writes.isEmpty)
    }

    @Test func aChangeOfRateIsConfirmedToo() throws {
        // The switcher is turned on. After a change of rate a DAC took 0.57 s to start again.
        let made = try write(from: 96_000, startsIn: 0.7)
        #expect(made.writes == ["44.1 kHz / 16-bit"])
        #expect(made.outcome.warning == nil)
        #expect(made.outcome.readback?.rate == 44_100)
        #expect(made.outcome.verifiedSample != nil)
    }

    @Test func itIsHeldToTheGuardsOfEveryWrite() throws {
        for (state, trackID) in [(.paused, "track"), (.stopped, "track"), (.playing, "another")] as [(Playback.State, String)] {
            let stopped = try write(state: state, trackID: trackID)
            #expect(stopped.writes.isEmpty)
            #expect(stopped.outcome.disposition == .failed)
        }
    }
}
