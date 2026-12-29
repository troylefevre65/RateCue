// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation
import Testing
@testable import RateCuePlatform

/// RateCue's own switcher against made-up devices and a made-up Music. Nothing here reaches Core Audio, Music or
/// a device, and nothing waits for real: see `VirtualClock`.
///
/// One case after another, and `Task.yield` between the runs of one: a run keeps the main actor until it ends, and every
/// other suite shares that.
@Suite(.serialized) @MainActor
struct VirtualDACTests {
    private func track(_ id: String, _ rate: Int, _ depth: Int?, length: TimeInterval = 30) -> VirtualTrack {
        VirtualTrack(id: id, rate: rate, depth: depth, length: length)
    }

    private func summary(_ writes: [VirtualHardware.Write]) -> [String] {
        writes.map { "\($0.uid) \($0.kind.rawValue) \($0.rate)/\($0.depth.map(String.init) ?? "–")" }
    }

    // MARK: One track after another

    /// 44.1 kHz at 16 bits, 96 kHz at 24, and back, each track played to its end, on USB and on Thunderbolt.
    @Test(arguments: [DeviceProfile.a, .thunderbolt])
    func theDeviceFollowsThreeTracks(_ profile: DeviceProfile) {
        let bench = Bench(profile, at: .init(rate: 48_000, depth: 24), tracks: [
            track("one", 44_100, 16), track("two", 96_000, 24), track("three", 44_100, 16)
        ])
        bench.start()
        bench.run(3)
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        #expect(bench.runTo("two", and: 3))
        #expect(bench.format == .init(rate: 96_000, depth: 24))
        #expect(bench.runTo("three", and: 3))
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        #expect(bench.isAligned)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 44100/16", "dac format 96000/24", "dac format 44100/16"])
        #expect(bench.writes.allSatisfy { $0.channels == 2 && $0.isMixable == true && $0.isAdvertised && $0.status == noErr })
        #expect(bench.problems == [])
    }

    /// As a device begins to go to another format Core Audio takes Music off it, and Music can have it back long before the
    /// format is there. The write that brought this about goes on, and is the only one for the track. By the step, for the
    /// looks that fall into that time. Nil: Music is off until the change is over.
    @Test(arguments: [(DeviceProfile.a, 0.3), (.perRate, 0.3), (.slowAnswer, 0.7)], [0.05, 0.1, 0.2, nil])
    func aDeviceThatMusicIsTakenOffIsSetOnce(_ device: (profile: DeviceProfile, takes: TimeInterval), offFor: TimeInterval?) async {
        let profile = device.profile.named("\(device.profile.name), \(device.takes) s") { $0.changeTime = device.takes }
        var again: [Int] = [], unsaid: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 300, by: 20) {
            let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), track("two", 96_000, 24)])
            bench.hardware.musicIsOffFor = offFor
            bench.start()
            bench.run(12 + Double(milliseconds) / 1_000)
            bench.tell { $0.skip() }
            #expect(bench.runTo("two", and: 5))
            #expect(bench.isAligned)
            bench.finish()
            if summary(bench.writes).map({ $0.split(separator: " ").last }) != ["96000/24"] { again.append(milliseconds) }
            if bench.lastWords != "MIDI Setup Switcher: Device set to 96 kHz / 24-bit." { unsaid.append(milliseconds) }
            problems += bench.problems
            await Task.yield()
        }
        #expect(again == [], "the milliseconds by which the skip was moved, where the device was written to more than once")
        #expect(unsaid == [], "the same, where RateCue does not say that it has set the device")
        #expect(problems == [])
    }

    /// The same with one track alone, which is started by hand: no other one comes after it to put the device right. Music
    /// answers at once here, so that a look or two fall into the change.
    @Test(arguments: [(DeviceProfile.a, 0.3), (.perRate, 0.3), (.slowAnswer, 0.7)], [0.05, 0.1, 0.2, nil])
    func oneTrackAloneSetsItsDeviceOnce(_ device: (profile: DeviceProfile, takes: TimeInterval), offFor: TimeInterval?) async {
        let profile = device.profile.named("\(device.profile.name), \(device.takes) s") { $0.changeTime = device.takes }
        var again: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 300, by: 20) {
            let bench = Bench(profile, at: .init(rate: 96_000, depth: 24), tracks: [track("one", 44_100, 24)])
            bench.hardware.musicIsOffFor = offFor
            bench.music.timing.answerTakes = 0.01
            bench.start(after: 1 + Double(milliseconds) / 1_000)
            bench.run(5)
            #expect(bench.isAligned)
            bench.finish()
            if summary(bench.writes).map({ $0.split(separator: " ").last }) != ["44100/24"] { again.append(milliseconds) }
            problems += bench.problems
            await Task.yield()
        }
        #expect(again == [], "the milliseconds by which the start was moved, where the device was not written to once")
        #expect(problems == [])
    }

    /// The same rate and another depth is one write as well, and an album in one format is none.
    @Test func theDepthAloneIsFollowed() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16), track("two", 44_100, 24), track("three", 44_100, 24)
        ])
        bench.start()
        #expect(bench.runTo("two", and: 3))
        #expect(bench.format == .init(rate: 44_100, depth: 24))
        #expect(bench.runTo("three", and: 3))
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 44100/24"])
        #expect(bench.problems == [])
    }

    /// A rate that the device does not have is not replaced by another one: the device stays as it is, and
    /// RateCue says so.
    @Test(arguments: [(DeviceProfile.b, 24), (.perRate, 16)])
    func aRateTheDeviceDoesNotHaveIsLeft(_ profile: DeviceProfile, depth: Int) {
        let bench = Bench(profile, at: .init(rate: 44_100, depth: depth), tracks: [
            track("one", 44_100, 16), track("two", 176_400, 24)
        ])
        bench.start()
        #expect(bench.runTo("two", and: 6))
        bench.finish()
        #expect(bench.writes == [])
        #expect(bench.format == .init(rate: 44_100, depth: depth))
        #expect(bench.lastWords == "MIDI Setup Switcher: The selected device cannot be set to 176.4 kHz.")
        #expect(bench.problems == [])
    }

    /// With the switcher off nothing is written, whatever plays.
    @Test func nothingIsWrittenWithTheSwitcherOff() {
        let bench = Bench(.a, at: .init(rate: 48_000, depth: 24), tracks: [track("one", 44_100, 16), track("two", 96_000, 24)]) {
            $0.midiSetupSwitcher = false
        }
        bench.start()
        #expect(bench.runTo("two", and: 5))
        bench.finish()
        #expect(bench.writes == [])
        #expect(bench.format == .init(rate: 48_000, depth: 24))
        #expect(bench.problems == [])
    }

    // MARK: Ahead of the change

    /// With Switch Ahead on, the device is at the next track's format when that one is heard.
    @Test func theDeviceIsReadyAsTheNextTrackBegins() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16), track("two", 96_000, 24)]) {
            $0.midiSetupPredictiveLeadMilliseconds = 300
        }
        bench.start()
        #expect(bench.runTo("two"))
        #expect(bench.format == .init(rate: 96_000, depth: 24))
        bench.run(3)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.said("predicted track began"))
        #expect(bench.problems == [])
    }

    // MARK: The two regressions of Dec 28, 2026

    /// The switcher is turned off while a write holds Music at a track's end: nothing is written after that, and
    /// Music is let go again.
    @Test(arguments: [0.02, 0.1, 0.2])
    func turnedOffWhileAWriteHoldsMusic(after seconds: TimeInterval) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16), track("two", 96_000, 24)]) {
            $0.midiSetupPredictiveLeadMilliseconds = 300
            $0.midiSetupPauseDuringSwitch = true
        }
        bench.start()
        #expect(bench.run(until: { bench.host.isSwitching && bench.host.midiSetupSwitchHoldsPlayback }))
        bench.run(seconds)
        let before = bench.writes.count
        #expect(before == 0)
        bench.change { $0.midiSetupSwitcher = false }
        bench.run(6)
        #expect(bench.writes.count == before)
        #expect(bench.host.attempts.map(\.wasCancelled) == [true])
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        #expect(bench.music.isPlaying)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// The device was set ahead of a track that does not come, and meanwhile another one was chosen. The first
    /// one's old format is not written to the second.
    @Test func aPreparationThatFailsIsNotGivenBackToAnotherDevice() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16, length: 60), track("two", 96_000, 24)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = 300 }
        bench.hardware.add(.perRate, uid: "second", format: .init(rate: 44_100, depth: 16))
        bench.start()
        bench.run(10)
        // Music logs a skip that it does not carry out.
        bench.tell { $0.skip(isCarriedOut: false) }
        #expect(bench.run(until: { bench.host.predictiveSwitch != nil }, within: 2))
        #expect(bench.format == .init(rate: 96_000, depth: 24))
        bench.change { $0.preferredOutputUID = "second" }
        bench.hardware.route(to: "second")
        bench.run(10)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.hardware.device("second")?.format == .init(rate: 44_100, depth: 16))
        #expect(bench.said("another output device was chosen"))
        #expect(bench.problems == [])
    }

    /// And a format that somebody set by hand meanwhile is not written over.
    @Test func aPreparationThatFailsLeavesWhatWasSetByHand() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16, length: 60), track("two", 96_000, 24)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = 300 }
        bench.start()
        bench.run(10)
        bench.tell { $0.skip(isCarriedOut: false) }
        #expect(bench.run(until: { bench.host.predictiveSwitch != nil }, within: 2))
        bench.run(1)
        bench.hardware.setByHand(Bench.dac, .init(rate: 48_000, depth: 24))
        bench.run(10)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.format == .init(rate: 48_000, depth: 24))
        #expect(bench.said("which was not set by RateCue, and is left so"))
        #expect(bench.problems == [])
    }

    /// Without either, the device goes back to the track that plays on.
    @Test func aPreparationThatFailsIsGivenBack() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16, length: 60), track("two", 96_000, 24)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = 300 }
        bench.start()
        bench.run(10)
        bench.tell { $0.skip(isCarriedOut: false) }
        bench.run(10)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24", "dac format 44100/16"])
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        #expect(bench.problems == [])
    }

    /// It is given back what it had, also where somebody had set that by hand and the track that plays has another format.
    @Test func aPreparationThatFailsGivesBackWhatWasSetByHandBefore() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16, length: 60), track("two", 96_000, 24)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = 300 }
        bench.start()
        bench.run(10)
        bench.hardware.setByHand(Bench.dac, .init(rate: 192_000, depth: 24))
        bench.run(5)
        bench.tell { $0.skip(isCarriedOut: false) }
        bench.run(10)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24", "dac format 192000/24"])
        #expect(bench.format == .init(rate: 192_000, depth: 24))
        #expect(bench.problems == [])
    }
}
