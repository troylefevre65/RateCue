// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation
import Testing
@testable import RateCuePlatform

/// What RateCue does, and what it says, when a made-up device does not do as it is told, is gone, or is not
/// RateCue's to set.
///
/// One case after another, and `Task.yield` between the runs of one: a run keeps the main actor until it ends, and every
/// other suite shares that.
@Suite(.serialized) @MainActor
struct VirtualDACFaultTests {
    private func track(_ id: String, _ rate: Int, _ depth: Int?, length: TimeInterval = 30) -> VirtualTrack {
        VirtualTrack(id: id, rate: rate, depth: depth, length: length)
    }

    private var twoTracks: [VirtualTrack] { [track("one", 44_100, 16), track("two", 96_000, 24)] }

    private func summary(_ writes: [VirtualHardware.Write]) -> [String] {
        writes.map { "\($0.uid) \($0.kind.rawValue) \($0.rate)/\($0.depth.map(String.init) ?? "–")" }
    }

    /// A case of two tracks on profile A, with something wrong from the middle of the first one on.
    private func bench(
        _ profile: DeviceProfile = .a, options: (inout RateCueSettings) -> Void = { _ in }, _ fault: (Bench) -> Void
    ) -> Bench {
        let bench = Bench(profile, at: .init(rate: 44_100, depth: 16), tracks: twoTracks, options: options)
        bench.start()
        bench.run(10)
        fault(bench)
        _ = bench.runTo("two", and: 8)
        return bench
    }

    // MARK: The write itself

    /// A write that was taken is no confirmation: the device has to be found at the format.
    @Test func aWriteThatDoesNothingIsNotConfirmed() {
        let bench = bench { $0.device?.faults.ignoresWrites = true }
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.writes.last?.status == noErr)
        #expect(bench.lastWords == "MIDI Setup Switcher: Device format was not confirmed within the MIDI switch deadline.")
        #expect(!bench.said("Device set to 96 kHz"))
        bench.finish()
        #expect(bench.problems == [])
    }

    @Test func aRefusedWriteIsSaidToBeRefused() {
        let bench = bench { $0.device?.faults.refuses = kAudioHardwareIllegalOperationError }
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.lastWords == "MIDI Setup Switcher: Core Audio rejected the format write.")
        bench.finish()
        #expect(bench.problems == [])
    }

    /// The device goes to a format of its own choosing.
    @Test func aDeviceThatGoesElsewhereIsNotConfirmed() {
        let bench = bench { $0.device?.faults.goesTo = .init(rate: 48_000, depth: 24) }
        #expect(bench.format == .init(rate: 48_000, depth: 24))
        #expect(!bench.said("Device set to 96 kHz"))
        bench.finish()
        #expect(bench.problems == [])
    }

    /// A device whose format cannot be read is not written to: RateCue would not know what it changes.
    @Test func aDeviceThatGivesNoFormatIsLeft() {
        let bench = bench { $0.device?.faults.givesNoFormat = true }
        #expect(bench.writes == [])
        bench.finish()
        #expect(bench.problems == [])
    }

    /// The device is gone in the middle of its own change.
    @Test func aDeviceThatGoesDuringTheWriteIsNotConfirmed() {
        let bench = bench { $0.device?.faults.goesAfterWrite = 0.05 }
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(!bench.said("Device set to 96 kHz"))
        #expect(bench.hardware.device(Bench.dac) == nil)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// 0.57 s without an answer from Core Audio, as was measured of a device after a change of rate.
    @Test(arguments: [DeviceProfile.slowAnswer, .b, .silent, .c, .perRate])
    func aSlowOrSilentDeviceIsFollowedAllTheSame(_ profile: DeviceProfile) {
        let bench = bench(profile) { _ in }
        #expect(bench.isAligned)
        #expect(bench.format?.rate == 96_000)
        bench.finish()
        #expect(bench.writes.filter { $0.rate == 96_000 }.count == 1)
        #expect(bench.problems == [])
    }

    /// A device that gives no format while it changes, and a track that begins in that time. Music's log says once what the
    /// track is, so that is weighed again when the device has an answer.
    @Test func aTrackThatBeginsWhileTheDeviceGivesNoFormatIsFollowed() {
        let bench = Bench(.b, at: .init(rate: 44_100, depth: 24), tracks: [
            track("one", 96_000, 24, length: 60), track("two", 48_000, 24, length: 60)
        ])
        bench.start()
        #expect(bench.run(until: { bench.host.isSwitching }, within: 3))
        bench.run(0.1)
        bench.tell { $0.skip() }
        #expect(bench.runTo("two", and: 8))
        #expect(bench.format == .init(rate: 48_000, depth: 24))
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24", "dac format 48000/24"])
        #expect(bench.problems == [])
    }

    /// One that has its answer back only when the time for a write is over: the track is not broken into, and RateCue says
    /// why the device is not at its format.
    @Test func aDeviceThatAnswersTooLateIsLeftForTheTrack() {
        let bench = bench { $0.device?.faults.givesNoFormat = true }
        #expect(!bench.said("Switch deadline passed"))
        bench.device?.faults.givesNoFormat = false
        bench.run(3)
        #expect(bench.writes == [])
        #expect(bench.lastWords == "MIDI Setup Switcher: Switch deadline passed for 96 kHz / 24-bit; late evidence was not applied.")
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Just before a write RateCue asks once more what Music plays, and to which device. Where Music gives no answer then, or
    /// plays to no device, nothing is written. It is no reason to leave the device for the whole track. By the step, for the
    /// moment at which that begins.
    @Test(arguments: [true, false], [0.05, 0.2, 0.6])
    func aWriteThatWasNotMadeIsMadeALittleLater(isWithoutADevice: Bool, for seconds: TimeInterval) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 400, by: 20) {
            let bench = Bench(.a, at: .init(rate: 96_000, depth: 24), tracks: [track("one", 44_100, 24)])
            bench.start()
            bench.run(Double(milliseconds) / 1_000)
            if isWithoutADevice {
                bench.hardware.givesNoRoute = true
            } else {
                bench.music.answersNothingUntil = bench.clock.now + seconds
            }
            bench.run(seconds)
            bench.hardware.givesNoRoute = false
            bench.run(5)
            bench.finish()
            if summary(bench.writes) != ["dac format 44100/24"] || !bench.isAligned { wrong.append(milliseconds) }
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds into the track, where the device was not set once")
        #expect(problems == [])
    }

    /// On the Mac with the DAC the real Music took 0.83 s for one answer, twice in ten minutes of Dec 29, 2026, five and six
    /// seconds into a track. Nothing comes of it there. Just as a track begins it can: the look in which the track changes comes
    /// to nothing, and so do the next two. RateCue asked again only a second later, and then it was too late to set the device
    /// for the track. By the step, for the moment at which the silence begins.
    @Test(arguments: [0.83, 1.2])
    func aMusicThatIsSilentAsATrackBeginsIsAskedAgainSoon(for seconds: TimeInterval) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: -400, through: 400, by: 50) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16, length: 12), track("two", 96_000, 24)])
            bench.music.timing.answerTakes = 0.015
            bench.start()
            bench.runToLast(1)
            bench.run(1 + bench.music.timing.nextAfterEnd + Double(milliseconds) / 1_000)
            bench.music.answersNothingUntil = bench.clock.now + seconds
            bench.run(6)
            bench.finish()
            if summary(bench.writes) != ["dac format 96000/24"] || !bench.isAligned { wrong.append(milliseconds) }
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the track's beginning, where the device was not set once")
        #expect(problems == [])
    }

    /// The same where a skip brings the track. Music gives no answer from the skip until the item begins, so a silence that begins
    /// before the track does costs the looks all the same. Through 0.11.5 one of 1.2 s was enough, from 0.4 s before the track
    /// to 0.15 s after it. By the step, for the moment at which the silence begins.
    @Test func aMusicThatIsSilentAsATrackComesBySkipIsAskedAgainSoon() async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: -400, through: 400, by: 50) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16), track("two", 96_000, 24)])
            bench.music.timing.answerTakes = 0.015
            bench.start()
            bench.run(6)
            let untilHeard = bench.music.timing.skipToBuffering + bench.music.timing.bufferingToReport
            bench.clock.after(max(0, untilHeard + Double(milliseconds) / 1_000)) { [weak bench] in
                guard let bench else { return }
                bench.music.answersNothingUntil = bench.clock.now + 1.2
            }
            bench.tell { $0.skip() }
            bench.run(8)
            bench.finish()
            if summary(bench.writes) != ["dac format 96000/24"] || !bench.isAligned { wrong.append(milliseconds) }
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the track's beginning, where the device was not set once")
        #expect(problems == [])
    }

    // MARK: What is not RateCue's to set

    /// A screen with sound, a device with one rate, and one whose rate cannot be set are left alone.
    @Test(arguments: [DeviceProfile.monitor, .fixedRate])
    func aDeviceThatIsNotToBeSetIsNot(_ profile: DeviceProfile) {
        let bench = Bench(profile, at: .init(rate: 48_000, depth: 24), tracks: twoTracks)
        bench.start()
        #expect(bench.runTo("two", and: 8))
        #expect(bench.writes == [])
        #expect(bench.format == .init(rate: 48_000, depth: 24))
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Another program plays to the same device: its music would be broken into.
    @Test func aDeviceAnotherProgramPlaysToIsLeft() {
        let bench = bench { $0.hardware.otherProgramPlaysTo = Bench.dac }
        #expect(bench.writes == [])
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Music plays to the Mac's speakers while the DAC is the device chosen.
    @Test func aDeviceMusicDoesNotPlayToIsLeft() {
        let bench = bench { $0.hardware.route(to: "speakers") }
        #expect(bench.writes == [])
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Music is sent to another output while RateCue sets the device, at once or with a moment in between in which it plays to
    /// none. The device that it has left is not written to from then on, and the other one, which was not chosen, never.
    @Test(arguments: [0, 0.03, 0.1])
    func aDeviceThatMusicLeavesIsNotWrittenTo(after seconds: TimeInterval) async {
        var late: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 700, by: 20) {
            let bench = Bench(.a, at: .init(rate: 96_000, depth: 24), tracks: [track("one", 44_100, 24)])
            bench.hardware.add(.perRate, uid: "second", format: .init(rate: 96_000, depth: 24))
            bench.start()
            bench.run(Double(milliseconds) / 1_000)
            let leftAt = bench.clock.now
            bench.hardware.givesNoRoute = true
            bench.hardware.musicOutputChanged()
            bench.run(seconds)
            bench.hardware.givesNoRoute = false
            bench.hardware.route(to: "second")
            bench.run(5)
            bench.finish()
            if bench.writes.contains(where: { $0.at > leftAt || $0.uid != Bench.dac }) { late.append(milliseconds) }
            problems += bench.problems
            await Task.yield()
        }
        #expect(late == [], "the milliseconds into the track at which Music left, where a device was written to after that")
        #expect(problems == [])
    }

    /// Core Audio does not say where Music plays to: nothing is written on a guess, and RateCue knows at its next look that it
    /// does not know. Only while it writes does it hold on to the device for a moment.
    @Test func aRouteThatIsNotKnownWritesNothing() {
        let bench = bench {
            $0.hardware.givesNoRoute = true
            $0.run(1)
            #expect($0.host.previous?.playback?.trackID == "one")
            #expect($0.host.previous?.route == nil)
        }
        #expect(bench.writes == [])
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        bench.finish()
        #expect(bench.problems == [])
    }

    /// 24 bits are there only in eight channels, without mixing, or as numbers with a point: the device stays at
    /// 16 bits, in its two channels, and is given the rate.
    @Test func neitherChannelsNorTheMixingModeAreChangedForADepth() {
        let bench = bench(.otherModes) { _ in }
        #expect(summary(bench.writes) == ["dac format 96000/16"])
        #expect(bench.writes.allSatisfy { $0.channels == 2 && $0.isMixable == true })
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Where the depth cannot be set, or the device has several streams, only the rate is.
    @Test(arguments: [DeviceProfile.rateOnly, .c])
    func theRateAloneIsSetWhereTheDepthCannotBe(_ profile: DeviceProfile) {
        let bench = bench(profile) { _ in }
        #expect(summary(bench.writes) == ["dac rate 96000/–"])
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Another device is chosen while a write holds Music at a track's end. The one that was chosen before is not written to
    /// any more, and Music is let go again.
    @Test(arguments: [0.02, 0.1, 0.2])
    func anotherDeviceChosenWhileAWriteHoldsMusic(after seconds: TimeInterval) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: twoTracks) {
            $0.midiSetupPredictiveLeadMilliseconds = 300
            $0.midiSetupPauseDuringSwitch = true
        }
        bench.hardware.add(.perRate, uid: "second", format: .init(rate: 44_100, depth: 16))
        bench.start()
        #expect(bench.run(until: { bench.host.isHoldingMusic }))
        bench.run(seconds)
        #expect(bench.writes.isEmpty)
        // Music still plays to the first one. Were it to play to the second at once, another look would stop the write.
        bench.change { $0.preferredOutputUID = "second" }
        bench.run(6)
        #expect(bench.writes.allSatisfy { $0.uid == "second" })
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        #expect(bench.music.isPlaying)
        bench.finish()
        #expect(bench.problems == [])
    }

    // MARK: Music without a device, as that changes

    /// Core Audio takes Music off a device that changes its format, and it then goes to another one. The write under way is not
    /// said to have set anything, and neither device is written to again.
    @Test(arguments: [0.0, 0.05, 0.12, 0.2])
    func aDeviceThatMusicLeavesAsItChangesIsNotWrittenAgain(after seconds: TimeInterval) {
        let bench = Bench(.perRate, at: .init(rate: 44_100, depth: 16), tracks: twoTracks)
        bench.start()
        #expect(bench.run(until: { !bench.writes.isEmpty }))
        bench.run(seconds)
        bench.hardware.route(to: "speakers")
        bench.run(8)
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(!bench.said("Device set to 96 kHz"))
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Another device is chosen, and Music goes to it, while the first one changes. Each of the two is written to once.
    @Test(arguments: [0.0, 0.05, 0.12, 0.2])
    func anotherDeviceChosenAsTheFirstOneChanges(after seconds: TimeInterval) {
        let bench = Bench(.perRate, at: .init(rate: 44_100, depth: 16), tracks: twoTracks)
        bench.hardware.add(.a, uid: "second", format: .init(rate: 44_100, depth: 16))
        bench.start()
        #expect(bench.run(until: { !bench.writes.isEmpty }))
        bench.run(seconds)
        bench.change { $0.preferredOutputUID = "second" }
        bench.hardware.route(to: "second")
        bench.run(8)
        #expect(summary(bench.writes) == ["dac format 96000/24", "second format 96000/24"])
        #expect(bench.hardware.device("second")?.format == .init(rate: 96_000, depth: 24))
        bench.finish()
        #expect(bench.problems == [])
    }

    // MARK: A device that goes and comes back

    /// Taken away and connected again, with the number it had or with another. It is the same device by its
    /// identity, and the next track sets it.
    @Test(arguments: [true, false])
    func aDeviceThatComesBackIsFollowedAgain(withItsNumber: Bool) {
        let bench = bench { bench in
            let id = bench.device?.id
            bench.hardware.disconnect(Bench.dac)
            bench.run(3)
            bench.hardware.add(.a, uid: Bench.dac, format: .init(rate: 44_100, depth: 16), objectID: withItsNumber ? id : nil)
            bench.hardware.route(to: Bench.dac)
        }
        #expect(bench.format == .init(rate: 96_000, depth: 24))
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Another device with the number that the one chosen had: it is not the one chosen, and is left alone.
    @Test func anotherDeviceWithTheSameNumberIsLeft() {
        let bench = bench { bench in
            let id = bench.device?.id
            bench.hardware.disconnect(Bench.dac)
            bench.hardware.add(.a, uid: "stranger", format: .init(rate: 44_100, depth: 16), objectID: id)
            bench.hardware.route(to: "stranger")
        }
        #expect(bench.writes == [])
        #expect(bench.hardware.device("stranger")?.format == .init(rate: 44_100, depth: 16))
        bench.finish()
        #expect(bench.problems == [])
    }
}
