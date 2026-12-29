// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import RateCuePlatform

/// A skip whose track is long in coming, and one that is taken back at once: Music starts the track over that was playing,
/// with another item, before RateCue has seen the next one.
///
/// One case after another, and `Task.yield` between the runs of one, as in the suites beside this.
@Suite(.serialized) @MainActor
struct VirtualDACSkipTests {
    private func track(_ id: String, _ rate: Int, _ depth: Int?) -> VirtualTrack {
        VirtualTrack(id: id, rate: rate, depth: depth, length: 60)
    }

    /// On a slow connection the next track can be heard many seconds after the skip. A look that falls between its start
    /// and its name has the track before, however late that is. The device is set for the next track once, and is not given
    /// back in between.
    @Test(arguments: [nil, 300], [(0.05, 0), (0.2, 0), (0.2, 0.2), (0.05, 0.2)])
    func aTrackThatComesLongAfterTheSkipIsFollowed(lead: Int?, after: (name: TimeInterval, position: TimeInterval)) async {
        var wrong: [Int] = [], setMoreThanOnce: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 200, through: 8_000, by: 200) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), track("two", 96_000, 24)]) {
                $0.midiSetupPredictiveLeadMilliseconds = lead
            }
            bench.music.timing.skipToBuffering = Double(milliseconds) / 1_000
            bench.music.timing.namesAfter = after.name
            bench.music.timing.positionAfter = after.position
            bench.music.timing.answerTakes = 0.01
            bench.start()
            bench.run(12)
            bench.tell { $0.skip() }
            if !bench.runTo("two", and: 8) || !bench.isAligned { wrong.append(milliseconds) }
            if bench.writes.map(\.rate) != [96_000] { setMoreThanOnce.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the skip to the next track")
        #expect(setMoreThanOnce == [], "the milliseconds from the skip to the next track")
        #expect(problems == [])
    }

    /// Two skips on a slow connection. The device was prepared for the track the first one led to, and that is never heard.
    /// Music answers nothing until the track after it begins, and the first look it answers then can still name the one before.
    /// That does not say that nothing came of the skips, and the device is not given back what it had.
    @Test(arguments: [96_000, 48_000], [0.05, 0.4])
    func aDeviceIsNotGivenBackAsTheTrackAfterTwoSkipsBegins(rate: Int, apart: TimeInterval) async {
        var wrong: [Int] = [], givenBack: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 3_600, through: 6_000, by: 50) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24), track("two", 96_000, 24), track("three", rate, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = 300 }
            bench.music.timing.skipToBuffering = Double(milliseconds) / 1_000
            bench.music.timing.namesAfter = 0.2
            bench.music.timing.answerTakes = 0.01
            bench.start()
            bench.run(12)
            bench.tell { $0.skip() }
            bench.run(apart)
            bench.tell { $0.skip() }
            if !bench.runTo("three", and: 8) || !bench.isAligned { wrong.append(milliseconds) }
            if bench.writes.contains(where: { $0.rate == 44_100 }) { givenBack.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the skip to the track")
        #expect(givenBack == [], "the milliseconds from the skip to the track")
        #expect(problems == [])
    }

    /// The skip is made well into the track. With Switch Ahead the device is at the next track's format by the time it is
    /// taken back. The second of the two Musics is that of Dec 27, 2026: it held the next track back until 2.1 s after the
    /// skip, while the device changed.
    @Test(arguments: [nil, 300], [false, true])
    func aSkipTakenBackAtOnceLeavesTheTrackItsFormat(lead: Int?, waitsForTheDevice: Bool) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 50, through: 2_500, by: 50) {
            let bench = Bench(waitsForTheDevice ? .b : .a, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24), track("two", 96_000, 24), track("three", 48_000, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
            if waitsForTheDevice { bench.music.timing.startsAfterDevice = 1.2 }
            bench.start()
            #expect(bench.runTo("two", and: 12))
            bench.tell { $0.skip() }
            bench.run(Double(milliseconds) / 1_000)
            bench.tell { $0.back() }
            bench.run(10)
            #expect(bench.music.track?.id == "two")
            if !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the skip to the step back")
        #expect(problems == [])
    }

    /// The same in a track's first half second, where its position has hardly moved when it starts over: the epoch is the
    /// same, and the item is another.
    @Test(arguments: [nil, 300], [0.1, 0.3, 0.45])
    func aSkipTakenBackInATracksFirstMomentsLeavesItItsFormat(lead: Int?, into: TimeInterval) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 50, through: 1_000, by: 50) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24), track("two", 96_000, 24), track("three", 48_000, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
            bench.start()
            bench.run(12)
            bench.tell { $0.skip() }
            #expect(bench.runTo("two", and: into))
            bench.tell { $0.skip() }
            bench.run(Double(milliseconds) / 1_000)
            bench.tell { $0.back() }
            bench.run(10)
            #expect(bench.music.track?.id == "two")
            if !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the skip to the step back")
        #expect(problems == [])
    }

    /// Music logs a skip now and then and plays on. In a track's first moments nothing in its log says so, but that it orders no
    /// other item within the time it needs for that.
    @Test(arguments: [nil, 300], [DeviceProfile.a, .c])
    func aTrackIsFollowedWhereMusicIgnoresASkipInItsFirstMoments(lead: Int?, profile: DeviceProfile) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 1_000, by: 20) {
            let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24), track("two", 96_000, 24), track("three", 48_000, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
            bench.start()
            #expect(bench.runTo("two", and: Double(milliseconds) / 1_000))
            bench.tell { $0.skip(isCarriedOut: false) }
            bench.run(8)
            #expect(bench.music.track?.id == "two")
            if !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the track's start to the skip")
        #expect(problems == [])
    }

    /// Music ignores a skip, begins to buffer the next track, and acts on a second skip: that track is heard at once.
    @Test(arguments: [nil, 300], [0.3, 1, 2, 2.8])
    func aTrackIsFollowedWhereMusicIgnoredASkipBeforeTheOneThatLedToIt(lead: Int?, before: TimeInterval) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 100, through: 3_000, by: 100) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24), track("two", 96_000, 24), track("three", 48_000, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
            bench.music.timing.buffersBeforeEnd = 10
            bench.start()
            bench.run(50 - before)
            bench.tell { $0.skip(isCarriedOut: false) }
            bench.run(before + Double(milliseconds) / 1_000)
            bench.tell { $0.skip() }
            if !bench.runTo("two", and: 8) || !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the buffering to the second skip")
        #expect(problems == [])
    }

    /// A skip as Music begins to play after a pause: it goes to the next track and plays that.
    @Test(arguments: [nil, 300])
    func aSkipAsMusicBeginsToPlayIsFollowed(lead: Int?) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 600, by: 20) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24), track("two", 96_000, 24), track("three", 48_000, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
            bench.start()
            bench.run(12)
            bench.tell { $0.pause() }
            bench.run(5)
            bench.tell { $0.play() }
            bench.run(Double(milliseconds) / 1_000)
            bench.tell { $0.skip() }
            if !bench.runTo("two", and: 8) || !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the play to the skip")
        #expect(problems == [])
    }
}
