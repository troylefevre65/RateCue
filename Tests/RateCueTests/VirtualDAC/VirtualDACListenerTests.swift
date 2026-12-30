// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation
import Testing
@testable import RateCuePlatform

/// What Music does inside a track, and what the listener does to it: another stream, another level, a skip, a step
/// back, a pause, a track put next, and an option changed.
///
/// One case after another, and `Task.yield` between the runs of one: a run keeps the main actor until it ends, and every
/// other suite shares that.
@Suite(.serialized) @MainActor
struct VirtualDACListenerTests {
    private func track(_ id: String, _ rate: Int, _ depth: Int?, length: TimeInterval = 30, level: Double = 1) -> VirtualTrack {
        VirtualTrack(id: id, rate: rate, depth: depth, length: length, level: level)
    }

    private func summary(_ writes: [VirtualHardware.Write]) -> [String] {
        writes.map { "\($0.uid) \($0.kind.rawValue) \($0.rate)/\($0.depth.map(String.init) ?? "–")" }
    }

    // MARK: A skip in a track's first moments

    /// A write for a track can be on its way when the listener skips on, and reaches the device once the next one plays. That
    /// one is held against the device as it is then, also where it had the right format before: the third track is in the
    /// format of the first here, or in one of its own. C gives its old format until it is done, some time after Music has it
    /// back: that Music is on the device again does not say that the write has arrived.
    @Test(arguments: [DeviceProfile.a, .c, .slowAnswer, .b], [44_100, 48_000])
    func aSkipInATracksFirstMomentsIsFollowed(_ profile: DeviceProfile, rate: Int) async {
        for milliseconds in stride(from: 0, through: 500, by: 20) {
            let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24, length: 20), track("two", 96_000, 24), track("three", rate, 24)
            ])
            // A Music that answers in the shortest time that was seen: the write goes out just before the third track is named.
            bench.music.timing.answerTakes = 0.01
            bench.start()
            #expect(bench.runTo("two", and: Double(milliseconds) / 1_000))
            bench.tell { $0.skip() }
            #expect(bench.runTo("three", and: 5))
            #expect(bench.isAligned, "\(milliseconds) ms into the track")
            bench.finish()
            #expect(bench.problems == [], "\(milliseconds) ms into the track")
            await Task.yield()
        }
    }

    /// The same where the device is there only after RateCue has stopped waiting for it. Music gives no answer while it goes to
    /// the third track, so the write for the second goes out with little of its half second left, and that is over before a
    /// device that takes 0.3 s or more has changed. The third track is held against the old format by then. The moment at which
    /// this happens depends on how quickly Music answers, so the skip is moved by the step.
    @Test(arguments: [0.3, 0.45, 0.7], [0.01, 0.02, 0.03])
    func aDeviceThatComesAfterTheWaitIsSeen(takes: TimeInterval, answerTakes: TimeInterval) async {
        let profile = DeviceProfile.a.named("A, \(takes) s") { $0.changeTime = takes }
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 180, through: 460, by: 20) {
            let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24, length: 20), track("two", 96_000, 24), track("three", 44_100, 24)
            ])
            bench.music.timing.answerTakes = answerTakes
            bench.start()
            #expect(bench.runTo("two", and: Double(milliseconds) / 1_000))
            bench.tell { $0.skip() }
            if !bench.runTo("three", and: 5) || !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds into the track")
        #expect(problems == [])
    }

    /// Nor is a device that takes more than half a second there yet when RateCue stops waiting for a write made ahead of a
    /// skip. When Music does not carry that skip out, the track plays on, and the device goes back to its format all the same.
    @Test(arguments: [
        DeviceProfile.b, .a.named("A, 0.6 s") { $0.changeTime = 0.6 }, .a.named("A, 0.9 s") { $0.changeTime = 0.9 }
    ], [true, false])
    func aSlowDeviceIsSetBackWhenTheSkipDoesNotCome(_ profile: DeviceProfile, holds: Bool) async {
        var wrong: [TimeInterval] = [], problems: [String] = []
        for seconds in [0.8, 1.5, 3, 12, 30] as [TimeInterval] {
            let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24, length: 20), track("two", 96_000, 24, length: 60), track("three", 48_000, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = 300; $0.midiSetupPauseDuringSwitch = holds }
            bench.start()
            #expect(bench.runTo("two", and: seconds))
            bench.tell { $0.skip(isCarriedOut: false) }
            bench.run(1.2)
            #expect(bench.format?.rate == 48_000, "the device is set for the track skipped to")
            bench.run(8)
            if !bench.isAligned { wrong.append(seconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the seconds into the track")
        #expect(problems == [])
    }

    /// The same where the listener moves back in a track's last moments, as the device is on its way to the next one's format.
    /// Music names no track in a pause, and that is no other track.
    @Test(arguments: [DeviceProfile.b, .a.named("A, 0.6 s") { $0.changeTime = 0.6 }], [true, false])
    func aSlowDeviceIsSetBackAfterAMoveBack(_ profile: DeviceProfile, pauses: Bool) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 40, through: 400, by: 60) {
            let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24, length: 20), track("two", 96_000, 24, length: 30), track("three", 48_000, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = 300 }
            bench.start()
            #expect(bench.runTo("two", and: 30 - Double(milliseconds) / 1_000))
            if pauses { bench.tell { $0.pause() }; bench.run(0.5) }
            bench.tell { $0.seek(to: 5) }
            if pauses { bench.run(0.5); bench.tell { $0.play() } }
            bench.run(9)
            if !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds before the end")
        #expect(problems == [])
    }

    // MARK: Another stream inside a track

    /// Music starts a track in one stream and goes to a better one: the second report sets the device once more, to
    /// the format of that depth in the channels and the mode it has.
    @Test func aSecondReportInsideATrackSetsTheDevice() {
        var one = track("one", 48_000, 24)
        one.changes = [.init(after: 8, rate: 192_000, depth: 24)]
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [one])
        bench.start()
        bench.run(6)
        #expect(summary(bench.writes) == ["dac format 48000/24"])
        bench.run(8)
        #expect(bench.format == .init(rate: 192_000, depth: 24))
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 48000/24", "dac format 192000/24"])
        #expect(bench.writes.allSatisfy { $0.channels == 2 && $0.isMixable == true && $0.isAdvertised })
        #expect(Set(bench.writes.map(\.objectID)) == [bench.device?.id])
        #expect(bench.problems == [])
    }

    /// Music naming the stream that it plays once more is no change, and nothing is written for it.
    @Test func theSameStreamNamedAgainWritesNothing() {
        var one = track("one", 96_000, 24)
        one.changes = [.init(after: 8, rate: 96_000, depth: 24)]
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [one])
        bench.start()
        bench.run(14)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.music.changesHeard.isEmpty)
        #expect(bench.problems == [])
    }

    /// A stream that drops to a lossy one and comes back does not change the device twice for it, and RateCue says meanwhile
    /// that it leaves the device on purpose.
    @Test func aDropAndItsReturnLeaveTheDevice() {
        var one = track("one", 96_000, 24, length: 40)
        one.changes = [.init(after: 8, rate: 44_100, depth: nil), .init(after: 14, rate: 96_000, depth: 24)]
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [one])
        bench.start()
        bench.run(12)
        #expect(bench.said("Music dropped the track to a lossy stream at 44.1 kHz"))
        #expect(bench.host.shown(at: bench.clock.now)?.match?.answer == .onPurpose)
        bench.run(12)
        #expect(bench.format == .init(rate: 96_000, depth: 24))
        #expect(bench.host.shown(at: bench.clock.now)?.match?.answer == .matches)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.problems == [])
    }

    /// A track that is not lossless has no depth to give the device: its rate is set, and the depth is left alone.
    @Test func aTrackWithNoDepthSetsTheRateAlone() {
        let bench = Bench(.a, at: .init(rate: 96_000, depth: 24), tracks: [track("one", 96_000, 24), track("two", 44_100, nil)])
        bench.start()
        #expect(bench.runTo("two", and: 6))
        bench.finish()
        #expect(summary(bench.writes) == ["dac rate 44100/–"])
        #expect(bench.format == .init(rate: 44_100, depth: 24))
        #expect(bench.problems == [])
    }

    // MARK: Music's level

    /// By default a track that Sound Check turns down has its own depth like any other. With the option it has 24
    /// bits, where the device has them at that rate.
    @Test(arguments: [
        (DeviceProfile.a, false, 16), (.a, true, 24), (.narrow, true, 16), (.b, false, 24), (.wide, true, 32)
    ])
    func theLevelGivesBitsOnlyWithTheOption(_ profile: DeviceProfile, option: Bool, depth: Int) {
        let bench = Bench(
            profile, at: .init(rate: 48_000, depth: profile.streams[0].depths[48_000]!.max()!),
            tracks: [track("one", 44_100, 16, level: 0.5)]
        ) { $0.midiSetupDepthRoom = option }
        bench.start()
        bench.run(8)
        bench.finish()
        #expect(bench.format == .init(rate: 44_100, depth: depth))
        #expect(bench.writes.count == 1)
        #expect(bench.problems == [])
    }

    /// A track is not broken into for the bits alone: the device that has its format is left there.
    @Test func noTrackIsBrokenIntoForTheBits() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16), track("two", 44_100, 16, level: 0.5)
        ]) { $0.midiSetupDepthRoom = true }
        bench.start()
        #expect(bench.runTo("two", and: 8))
        bench.finish()
        #expect(bench.writes == [])
        #expect(bench.problems == [])
    }

    /// A device with more bits for Music's changes of level is prepared for a track that does not come. Set back, it has them
    /// for the same reason as before, and RateCue says so. With the option off in the meantime there is no such reason.
    @Test(arguments: [true, false])
    func aDeviceThatIsSetBackHasItsBitsOnPurpose(staysOn: Bool) throws {
        let bench = Bench(.a, at: .init(rate: 48_000, depth: 24), tracks: [
            track("one", 44_100, 16, length: 60, level: 0.5), track("two", 96_000, 24)
        ]) {
            $0.midiSetupDepthRoom = true
            $0.midiSetupPredictiveLeadMilliseconds = 300
        }
        bench.start()
        bench.run(20)
        #expect(bench.host.shown.last?.shown.match?.answer == .onPurpose)
        bench.tell { $0.skip(isCarriedOut: false) }
        bench.run(10)
        #expect(bench.said("Restored 44.1 kHz / 24-bit"))
        #expect(bench.host.shown.last?.shown.match?.answer == .onPurpose)
        bench.change { $0.midiSetupDepthRoom = staysOn }
        bench.run(5)
        let match = try #require(bench.host.shown.last?.shown.match)
        #expect(match.answer == (staysOn ? .onPurpose : .matches))
        #expect(bench.format?.depth == (staysOn ? 24 : 16))
        bench.finish()
        #expect(bench.problems == [])
    }

    /// A click on the option takes effect there and then, in the track that plays, and so does the next.
    @Test func theOptionTakesEffectAtTheClick() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16, length: 90, level: 0.5)])
        bench.start()
        bench.run(20)
        #expect(bench.writes == [])
        bench.change { $0.midiSetupDepthRoom = true }
        bench.run(5)
        #expect(bench.format == .init(rate: 44_100, depth: 24))
        bench.change { $0.midiSetupDepthRoom = false }
        bench.run(5)
        #expect(bench.format == .init(rate: 44_100, depth: 16))
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 44100/24", "dac format 44100/16"])
        #expect(bench.problems == [])
    }

    /// With Match Bit Depth off the device is given the rate alone. Another depth at the same rate is no reason to write, and
    /// the 24-bit option gives no bits, whatever Music does to the level.
    @Test(arguments: [true, false])
    func withMatchBitDepthOffTheRateAloneIsSet(option: Bool) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 24, level: 0.5), track("two", 96_000, 24), track("three", 48_000, 16, level: 0.5)
        ]) {
            $0.midiSetupMatchBitDepth = false
            $0.midiSetupDepthRoom = option
        }
        bench.start()
        #expect(bench.runTo("three", and: 8))
        bench.finish()
        #expect(summary(bench.writes) == ["dac rate 96000/–", "dac rate 48000/–"])
        #expect(bench.problems == [])
    }

    /// Turned on in the middle of a track, it gives the device that track's depth there and then, or 24 bits where the other
    /// option is on and Music changes the level. To turn it off writes nothing.
    @Test(arguments: [(false, 24, 16), (true, 16, 24)])
    func matchBitDepthTakesEffectAtTheClick(option: Bool, before: Int, after: Int) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: before), tracks: [
            track("one", 44_100, 16, length: 90, level: 0.5)
        ]) {
            $0.midiSetupMatchBitDepth = false
            $0.midiSetupDepthRoom = option
        }
        bench.start()
        bench.run(20)
        #expect(bench.writes == [])
        bench.change { $0.midiSetupMatchBitDepth = true }
        bench.run(5)
        #expect(bench.format == .init(rate: 44_100, depth: after))
        bench.change { $0.midiSetupMatchBitDepth = false }
        bench.run(5)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 44100/\(after)"])
        #expect(bench.problems == [])
    }

    /// MIDI Setup Switcher turned on in the middle of a track sets the device for it.
    @Test func theSwitcherTurnedOnSetsTheDevice() {
        let bench = Bench(.a, at: .init(rate: 48_000, depth: 24), tracks: [track("one", 44_100, 16, length: 90)]) {
            $0.midiSetupSwitcher = false
        }
        bench.start()
        bench.run(20)
        #expect(bench.writes == [])
        bench.change { $0.midiSetupSwitcher = true }
        bench.run(5)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 44100/16"])
        #expect(bench.isAligned)
        #expect(bench.problems == [])
    }

    // MARK: A skip and a step back

    /// After a skip the device is set once, whether the skip was made in Music's window or came from a remote, and
    /// with Switch Ahead before the next track is heard.
    @Test(arguments: [true, false], [nil, 300])
    func aSkipSetsTheDeviceOnce(inWindow: Bool, lead: Int?) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16, length: 60), track("two", 96_000, 24)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
        bench.start()
        bench.run(10)
        bench.tell { $0.skip(inWindow: inWindow) }
        #expect(bench.runTo("two"))
        #expect((bench.format?.rate == 96_000) == (lead != nil))
        bench.run(6)
        #expect(bench.isAligned)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.problems == [])
    }

    /// Music's log has a new track before Music names it, by 0.2 s here, which is more than was seen. RateCue looks again at
    /// once then, and not a regular wait later: the write is on its way in the track's first 0.7 s.
    @Test func aNewTrackIsLookedForAgainAtOnce() throws {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16, length: 60), track("two", 96_000, 24)
        ])
        bench.music.timing.namesAfter = 0.2
        bench.start()
        bench.run(10)
        bench.tell { $0.skip() }
        #expect(bench.runTo("two", and: 5))
        let write = try #require(bench.writes.last), heard = try #require(bench.heard.last)
        #expect(write.at - heard.at < 0.7)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.problems == [])
    }

    /// Music gives a look no answer when it changes the track it shows meanwhile, and the next item's report can be there when
    /// that look comes back. It is not taken for the track seen before: one attempt, made for the track that is heard. Core
    /// Audio tells of the start here: where it does not, a look can still have the track before, and its attempt writes nothing.
    @Test func aReportThatComesWithNoAnswerIsNotTheTrackBefores() async {
        var odd: [String] = []
        for step in 0..<40 {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
                track("one", 44_100, 16, length: 60), track("two", 44_100, 16), track("three", 44_100, 24)
            ])
            bench.music.timing.namesAfter = 0.12
            bench.music.timing.isToldOfEachStart = true
            bench.start()
            bench.run(10)
            bench.tell { $0.skip() }
            bench.run(0.2 + Double(step) * 0.04)
            bench.tell { $0.skip() }
            let came = bench.runTo("three", and: 4)
            bench.finish()
            if !came || bench.host.attempts.count != 1 || summary(bench.writes) != ["dac format 44100/24"] || !bench.problems.isEmpty {
                odd.append("\(200 + step * 40) ms: \(bench.host.attempts.count) attempts, \(summary(bench.writes)) \(bench.problems)")
            }
            await Task.yield()
        }
        #expect(odd == [])
    }

    /// Dec 27, 2026: for a moment after the skip Music answered a look and named the track before, and the next one
    /// was heard at 2.1 s. The device is set once all the same.
    @Test func anAnswerFromTheTrackBeforeDoesNotSetTheDeviceBack() {
        let bench = Bench(.b, at: .init(rate: 44_100, depth: 24), tracks: [
            track("one", 44_100, 24, length: 60), track("two", 96_000, 24)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = 300 }
        bench.music.timing.startsAfterDevice = 1.2
        bench.music.timing.answersMeanwhile = 0.85...1.05
        bench.start()
        bench.run(10)
        bench.tell { $0.skip() }
        #expect(bench.runTo("two", and: 8))
        #expect(bench.isAligned)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.problems == [])
    }

    /// Skips one upon the other, each before the track it leads to is heard. The device ends at the last one's.
    @Test(arguments: [nil, 300])
    func aRunOfSkipsEndsAtTheLastTrack(lead: Int?) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16, length: 60), track("two", 96_000, 24), track("three", 48_000, 24),
            track("four", 192_000, 24, length: 60)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
        bench.start()
        bench.run(10)
        for _ in 0..<3 {
            bench.tell { $0.skip() }
            bench.run(0.18)
        }
        #expect(bench.runTo("four", and: 8))
        #expect(bench.isAligned)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// A step back in a track that has only begun goes to the one before, whose format the device is given. One
    /// further in starts the track over, and nothing is written.
    @Test(arguments: [nil, 300])
    func aStepBackGoesToTheTrackBeforeOrStartsOver(lead: Int?) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16), track("two", 96_000, 24, length: 60)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
        bench.start()
        #expect(bench.runTo("two", and: 12))
        let before = bench.writes.count
        bench.tell { $0.back() }
        bench.run(6)
        #expect(bench.writes.count == before)
        #expect(bench.format == .init(rate: 96_000, depth: 24))
        bench.tell { $0.seek(to: 1) }
        bench.run(0.5)
        bench.tell { $0.back() }
        #expect(bench.runTo("one", and: 6))
        #expect(bench.isAligned)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24", "dac format 44100/16"])
        #expect(bench.problems == [])
    }

    /// Music logs a skip and does not carry it out, and the track plays on. Another one in that track's last seconds goes
    /// to the track Music has made ready by then, and the device is set for it. Music makes it ready 45 seconds into the
    /// track, and may have ignored the first skip just before that. Or the second skip comes just after it.
    @Test(arguments: [nil, 300], [(20, 55), (43.5, 55), (20, 47)])
    func aSkipThatMusicIgnoredDoesNotHideALaterOne(lead: Int?, _ skips: (ignoredAt: TimeInterval, at: TimeInterval)) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16, length: 60), track("two", 96_000, 24, length: 60), track("three", 48_000, 24)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
        bench.start()
        #expect(bench.runTo("two", and: skips.ignoredAt))
        bench.tell { $0.skip(isCarriedOut: false) }
        bench.run(skips.at - skips.ignoredAt)
        #expect(bench.isAligned)
        bench.tell { $0.skip() }
        #expect(bench.runTo("three", and: 6))
        #expect(bench.isAligned)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Music ignores a skip near the end of a track, and the next one follows by itself. In between the track goes on in
    /// another stream, for which Music starts its item once more, or a second skip is ignored just after Music has made the
    /// next one ready. Neither says that Music has gone anywhere, and the device is set for the track that follows.
    @Test(arguments: [true, false])
    func aTrackThatFollowsSkipsMusicIgnoredIsSet(changesStream: Bool) {
        var two = track("two", 96_000, 24, length: 60)
        if changesStream { two.changes = [.init(after: 50, rate: 192_000, depth: 24)] }
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16), two, track("three", 48_000, 24)])
        bench.start()
        #expect(bench.runTo("two", and: changesStream ? 47 : 44))
        bench.tell { $0.skip(isCarriedOut: false) }
        if !changesStream {
            bench.run(2.5)
            bench.tell { $0.skip(isCarriedOut: false) }
        }
        #expect(bench.runTo("three", and: 6))
        #expect(bench.isAligned)
        #expect(bench.host.shown.last?.shown.certainty.isConfirmed == true)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Two skips one soon after the other, by the step. Through quick skips Music shows a track a moment after it has
    /// started its item, so that a look between the two has the track before. Whether the new position comes before the
    /// new name, with it or after it is not known, so each is tried. The device ends at the last track's format.
    ///
    /// In the last three the name comes more than half a second after the item began. The last look that showed the track
    /// before is then too late to say that the item is the new track's, and only the position that Music gives with the
    /// new name says it (`releaseItemGoneTo`, where the track changes). With that taken away these three fail and no
    /// other test does, as a planted fault showed on Dec 30, 2026. A seed of the sweep has a name come 0.12 s late at most.
    @Test(arguments: [
        (0.05, 0), (0.11, 0), (0.2, 0), (0.11, 0.11), (0.2, 0.2), (0.05, 0.2), (0.11, 0.3), (0.8, 0), (0.8, 0.8), (1.2, 0)
    ])
    func twoQuickSkipsEndAtTheLastTrack(namesAfter: TimeInterval, positionAfter: TimeInterval) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in Array(stride(from: 200, to: 1_000, by: 20)) + Array(stride(from: 1_000, through: 3_400, by: 200)) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
                track("one", 44_100, 16, length: 60), track("two", 48_000, 16, length: 60), track("three", 88_200, 24, length: 60)
            ])
            bench.music.timing.namesAfter = namesAfter
            bench.music.timing.positionAfter = positionAfter
            bench.music.timing.answerTakes = 0.01
            bench.start()
            bench.run(10)
            bench.tell { $0.skip() }
            bench.run(Double(milliseconds) / 1_000)
            bench.tell { $0.skip() }
            if !bench.runTo("three", and: 6) || !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the first skip to the second")
        #expect(problems == [])
    }

    // MARK: A pause

    /// A pause and its end change nothing, and neither does a move inside the track.
    @Test func aPauseAndAMoveChangeNothing() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 96_000, 24, length: 90)])
        bench.start()
        bench.run(10)
        bench.tell { $0.pause() }
        bench.run(30)
        bench.tell { $0.play() }
        bench.run(5)
        bench.tell { $0.seek(to: 50) }
        bench.run(5)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.isAligned)
        #expect(bench.problems == [])
    }

    /// With Pause Music While the Device Switches, Music stands still for the change at a track's end, plays on by
    /// itself, and the next track is heard from its start at its own format.
    @Test(arguments: [DeviceProfile.a, .b, .slowAnswer])
    func aHeldWritePlaysOnByItself(_ profile: DeviceProfile) {
        let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), track("two", 96_000, 24)]) {
            $0.midiSetupPredictiveLeadMilliseconds = 300
            $0.midiSetupPauseDuringSwitch = true
        }
        bench.start()
        #expect(bench.runTo("two"))
        #expect(bench.format == .init(rate: 96_000, depth: 24))
        #expect(bench.music.position < 0.05)
        bench.run(8)
        #expect(bench.music.isPlaying)
        let held = bench.host.attempts.compactMap(\.outcome).filter { $0.pausedAt != nil }
        #expect(held.count == 1)
        #expect(held.allSatisfy { $0.resumedAt != nil })
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.problems == [])
    }

    // MARK: What was prepared is not what comes

    /// A track put next takes the place of the one Music had made ready: the device is set for the one that is heard.
    @Test(arguments: [nil, 300])
    func aTrackPutNextTakesThePlaceOfTheOnePrepared(lead: Int?) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16), track("two", 96_000, 24)]) {
            $0.midiSetupPredictiveLeadMilliseconds = lead
        }
        bench.start()
        bench.runToLast(6)
        bench.tell { $0.putNext(track("three", 48_000, 24)) }
        #expect(bench.runTo("three", and: 6))
        #expect(bench.format == .init(rate: 48_000, depth: 24))
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 48000/24"])
        #expect(bench.problems == [])
    }

    /// One that is not lossless, put next before Music has begun to buffer the track that was next and after that. Music's
    /// log gives no rate for it, so the device is set as it is heard, and never for the track that is not next any more.
    @Test(arguments: [nil, 500], [8.0, 20])
    func aLossyTrackPutNextTakesThePlaceToo(lead: Int?, after seconds: TimeInterval) {
        let bench = Bench(.a, at: .init(rate: 96_000, depth: 24), tracks: [track("one", 96_000, 24), track("two", 44_100, 16)]) {
            $0.midiSetupPredictiveLeadMilliseconds = lead
        }
        bench.start()
        bench.run(seconds)
        bench.tell { $0.putNext(track("three", 48_000, nil)) }
        #expect(bench.runTo("three", and: 6))
        bench.finish()
        #expect(summary(bench.writes) == ["dac rate 48000/–"])
        #expect(bench.problems == [])
    }

    /// Music's log names one stream for a track, and the track plays in another. What was written ahead is put right
    /// by the report of the track itself.
    @Test func aWrongLabelIsPutRightByTheReport() {
        var two = track("two", 48_000, 24)
        two.labelled = .init(after: 0, rate: 96_000, depth: 24)
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16), two]) {
            $0.midiSetupPredictiveLeadMilliseconds = 300
        }
        bench.start()
        #expect(bench.runTo("two", and: 8))
        #expect(bench.format == .init(rate: 48_000, depth: 24))
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24", "dac format 48000/24"])
    }

    /// RateCue still waits for a device that did not take its write when the listener skips on. That wait is given up, and
    /// what came of it does not count for the track that is heard then, which has a write of its own.
    @Test func aWriteThatWasGivenUpDoesNotCountForTheNewerOne() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 96_000, 24, length: 60), track("two", 48_000, 24, length: 60)
        ])
        bench.device?.faults.ignoresWrites = true
        // A Music that answers and names its tracks as soon as was seen: a write waits for half a second at most.
        bench.music.timing.answerTakes = 0.01
        bench.music.timing.namesAfter = 0
        bench.start()
        #expect(bench.run(until: { !bench.writes.isEmpty }, within: 3))
        bench.device?.faults.ignoresWrites = false
        bench.tell { $0.skip() }
        #expect(bench.runTo("two", and: 8))
        #expect(bench.host.attempts.map(\.wasCancelled) == [true, false])
        #expect(bench.isAligned)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24", "dac format 48000/24"])
        #expect(!bench.said("Device format was not confirmed"))
        #expect(bench.problems == [])
    }

    /// Music logs a skip in the first moments of a track and does not carry it out. RateCue takes the start it finds for
    /// the one the skip led to, and cannot tell which track plays. It says nothing that is not so and leaves the device,
    /// and the track after that is followed as ever.
    @Test func aSkipThatMusicIgnoresAtTheStartOfATrackCostsThatTrackAlone() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [
            track("one", 44_100, 16), track("two", 96_000, 24), track("three", 48_000, 24)
        ])
        bench.start()
        #expect(bench.runTo("two"))
        bench.tell { $0.skip(isCarriedOut: false) }
        bench.run(8)
        #expect(!bench.said("Device set to 96 kHz") || bench.isAligned)
        #expect(bench.runTo("three", and: 6))
        #expect(bench.isAligned)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// While a write holds Music, a look that was under way comes back with a Music that stands still. That is RateCue's own
    /// pause, and no change of playback. Once nothing holds Music, the same answer is a pause.
    @Test func aPauseOfRateCuesOwnIsNoChangeOfPlayback() throws {
        let bench = Bench(.b, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), track("two", 96_000, 24)]) {
            $0.midiSetupPredictiveLeadMilliseconds = 300
            $0.midiSetupPauseDuringSwitch = true
        }
        bench.start()
        #expect(bench.run(until: { bench.host.isHoldingMusic && !bench.music.isPlaying }))
        let before = try #require(bench.host.previous)
        #expect(before.playback?.state == .playing)
        func reading() -> LookReading {
            let paused = Playback(
                state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil, pausedIn: before.playback?.trackID
            )
            let look = PlaybackSample(
                outputs: before.outputs, playback: paused, format: nil, route: before.route, message: "", at: bench.clock.now
            )
            return bench.host.reading(of: look, pid: bench.host.previousMusicPID, at: bench.clock.now)
        }
        #expect(reading().keepsTheOneBefore)
        #expect(reading().sample.playback?.trackID == before.playback?.trackID)
        #expect(bench.runTo("two", and: 5))
        #expect(!reading().keepsTheOneBefore)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// While RateCue writes, a look that finds Music playing to no device goes on with the one it had. Not a look that shows
    /// something new, nor one that finds another device, and none once the write is over.
    @Test func onlyAWriteUnderWayExplainsThatMusicHasNoDevice() throws {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 16)]) { $0.midiSetupMatchBitDepth = false }
        bench.start()
        bench.run(10)
        bench.change { $0.midiSetupMatchBitDepth = true }
        #expect(bench.run(until: { bench.host.isSwitching }, within: 2))
        let before = try #require(bench.host.previous)
        #expect(before.route?.count == 1)
        func route(
            _ state: Playback.State = .playing, of id: String = "one", at position: Double = 10.5, on devices: [UInt32]? = nil
        ) -> [UInt32]? {
            let playback = Playback(state: state, trackID: id, position: position, file: nil, reportedRate: 44_100, finish: 30)
            let look = PlaybackSample(
                outputs: before.outputs, playback: playback, format: nil, route: devices, message: "", at: bench.clock.now
            )
            return bench.host.reading(of: look, pid: bench.host.previousMusicPID, at: bench.clock.now).sample.route
        }
        #expect(route() == before.route)
        #expect(route(on: [99]) == [99])
        #expect(route(of: "two", at: 0.2) == nil)
        #expect(route(at: 0.2) == nil, "the same track from its start")
        #expect(route(.paused) == nil)
        bench.run(3)
        #expect(bench.isAligned)
        #expect(route(at: 13.5) == nil)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// A device that takes longer than a write waits is not said to have the format when RateCue gives up, and is
    /// not written to a second time for the same track.
    @Test func aDeviceThatTakesTooLongIsNotConfirmed() {
        let slow = DeviceProfile.a.named("3 s") { $0.changeTime = 3 }
        let bench = Bench(slow, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 96_000, 24, length: 60)])
        bench.start()
        bench.run(2.8)
        #expect(bench.said("Device format was not confirmed within the MIDI switch deadline."))
        #expect(!bench.said("Device set to"))
        bench.run(10)
        bench.finish()
        #expect(summary(bench.writes) == ["dac format 96000/24"])
        #expect(bench.problems == [])
    }

    /// The same device under another identity is not the one that was chosen.
    @Test func aDeviceThatComesBackAsAnotherIsLeft() {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 16), tracks: [track("one", 44_100, 16), track("two", 96_000, 24)])
        bench.start()
        bench.run(10)
        bench.hardware.disconnect(Bench.dac)
        bench.run(2)
        bench.hardware.add(.a, uid: "dac-again", format: .init(rate: 44_100, depth: 16))
        bench.hardware.route(to: "dac-again")
        #expect(bench.runTo("two", and: 8))
        bench.finish()
        #expect(bench.writes == [])
        #expect(bench.hardware.device("dac-again")?.format == .init(rate: 44_100, depth: 16))
        #expect(bench.problems == [])
    }
}
