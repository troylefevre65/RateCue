// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import RateCuePlatform

/// Several deeds of the listener's in quick succession: skips, steps back, moves along a track, a pause, a track put next.
/// RateCue then has a look between two of them, or none, and weighs what Music logged against what the last look had.
///
/// Each runs over a row of moments, since a fault of this kind stands in some of them only. One case after another, and
/// `Task.yield` between the runs of one, as in the suites beside this.
@Suite(.serialized) @MainActor
struct VirtualDACQuickDeedTests {
    private func track(_ id: String, _ rate: Int, _ depth: Int?, length: TimeInterval = 60) -> VirtualTrack {
        VirtualTrack(id: id, rate: rate, depth: depth, length: length)
    }

    /// The moments, in milliseconds, at which `deeds` leave the device or what RateCue shows other than the stream that
    /// plays calls for, some seconds after the last of them. And all else that must not be.
    private func wrong(
        over moments: StrideThrough<Int>, on profile: DeviceProfile = .a, tracks: [VirtualTrack], lead: Int?,
        timing: (inout VirtualMusic.Timing) -> Void = { _ in }, deeds: (Bench, TimeInterval) -> Void
    ) async -> [String] {
        var wrong: [String] = []
        for milliseconds in moments {
            let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: tracks) {
                $0.midiSetupPredictiveLeadMilliseconds = lead
            }
            timing(&bench.music.timing)
            bench.start()
            deeds(bench, Double(milliseconds) / 1_000)
            bench.run(6)
            let stream = bench.music.stream, shown = bench.host.decoderConfirmation()
            if !bench.isAligned { wrong.append("\(milliseconds): the device is at \(bench.format?.rate ?? 0)") }
            if shown?.rate != stream?.rate || shown?.depth != stream?.depth { wrong.append("\(milliseconds): not confirmed") }
            bench.finish()
            wrong += bench.problems.map { "\(milliseconds): \($0)" }
            await Task.yield()
        }
        return wrong
    }

    /// Two skips, and a move along the track they lead to as it begins. A look that was under way then has the track before,
    /// and the new one's item was recorded for that. The new track's position says nothing of when it began.
    @Test(arguments: [nil, 300])
    func aTrackMovedAlongAsItBeginsIsFollowed(lead: Int?) async {
        let tracks = [track("one", 44_100, 24), track("two", 96_000, 24), track("three", 44_100, 16), track("four", 48_000, 24)]
        let found = await wrong(over: stride(from: 260, through: 700, by: 20), tracks: tracks, lead: lead) {
            $0.namesAfter = 0.2
            $0.answerTakes = 0.01
        } deeds: { bench, moment in
            bench.run(8)
            bench.tell { $0.skip() }
            #expect(bench.runTo("two", and: 0.3))
            bench.tell { $0.skip() }
            bench.run(moment)
            bench.tell { $0.seek(to: 12) }
        }
        #expect(found == [])
    }

    /// A step back as the queue's first track begins, which starts it over, and one after a move along a track that has only
    /// begun. Music reports the same item again, and RateCue had not recorded it before.
    @Test(arguments: [nil, 300], [false, true])
    func aTrackStartedOverInItsFirstMomentsIsFollowed(lead: Int?, isFirst: Bool) async {
        let tracks = [track("one", 96_000, 24), track("two", 44_100, 16), track("three", 48_000, 24)]
        let found = await wrong(over: stride(from: 0, through: 400, by: 20), tracks: tracks, lead: lead) { bench, moment in
            if !isFirst {
                bench.run(8)
                bench.tell { $0.skip() }
                #expect(bench.runTo("two"))
                bench.tell { $0.seek(to: 9) }
            }
            bench.run(moment)
            bench.tell { $0.back() }
        }
        #expect(found == [])
    }

    /// Music goes on to a better stream before a look has come back since the track began, and leaves its track rate at that of
    /// the first. The first vouches for the item, though it plays no more.
    @Test(arguments: [nil, 300], [false, true])
    func aBetterStreamWithinATracksFirstMomentsIsFollowed(lead: Int?, bySkip: Bool) async {
        let found = await wrong(over: stride(from: 0, through: 500, by: 20), tracks: [track("one", 44_100, 24)], lead: lead) { _ in
        } deeds: { bench, moment in
            var two = track("two", 48_000, nil)
            two.changes = [.init(after: moment, rate: 192_000, depth: 24)]
            bench.run(8)
            bench.tell { $0.putNext(two) }
            bench.run(3)
            if bySkip { bench.tell { $0.skip() } }
            #expect(bench.runTo("two"))
            // The look that finds both streams sets the device for the better one there and then. The look after it comes
            // nearly half a second later, that much further into the track.
            if moment <= 0.1 {
                bench.run(moment + 0.5)
                #expect(bench.writes.last?.rate == 192_000)
            }
        }
        #expect(found == [])
    }

    /// A skip as Music plays on after a pause. The first look after the pause names the next track, and still has the position
    /// of the one before. That one was last seen paused, and the next cannot have begun before that.
    @Test(arguments: [nil, 300], [false, true])
    func aSkipSoonAfterAResumeIsFollowed(lead: Int?, movesAlong: Bool) async {
        let tracks = [track("one", 44_100, 24), track("two", 96_000, 24), track("three", 48_000, 24)]
        let found = await wrong(over: stride(from: 0, through: 600, by: 20), tracks: tracks, lead: lead) {
            $0.positionAfter = 0.25
        } deeds: { bench, moment in
            bench.run(20)
            bench.tell { $0.pause() }
            bench.run(4)
            bench.tell { $0.play() }
            bench.run(moment)
            bench.tell { $0.skip() }
            #expect(bench.runTo("two"))
            if movesAlong {
                bench.run(0.2)
                bench.tell { $0.seek(to: 8) }
            }
        }
        #expect(found == [])
    }

    /// A skip that is taken back at once, and a move along the track as it starts over. No look has shown the track between, and the
    /// position says nothing of when this one began again. Its new item is of the same entry of Music's queue. On a slow connection
    /// the next track does not begin at all, and what the device was given for it is taken back as this one starts over.
    @Test(arguments: [nil, 300], [0.22, 1.1])
    func aTrackGoneBackToAtOnceIsFollowedWhereverItIsMoved(lead: Int?, connection: TimeInterval) async {
        let tracks = [track("one", 88_200, 24), track("two", 48_000, 16)]
        let found = await wrong(over: stride(from: 400, through: 1_300, by: 20), tracks: tracks, lead: lead) {
            $0.skipToBuffering = connection
        } deeds: { bench, moment in
            bench.run(20)
            bench.tell { $0.skip() }
            bench.run(0.285)
            bench.tell { $0.back() }
            bench.run(moment)
            bench.tell { $0.seek(to: 15) }
            bench.run(1.2)
            #expect(bench.isAligned)
        }
        #expect(found == [])
    }

    /// The device was set ahead of a track that does not come, and Music is paused as it is to be given back what it had. The
    /// track plays on later, and the device is given it then.
    @Test(arguments: [300, 500], [0.6, 3])
    func whatWasPreparedIsGivenBackAfterAPause(lead: Int, pause: TimeInterval) async {
        let tracks = [track("one", 44_100, 16, length: 20), track("two", 48_000, 16)]
        let found = await wrong(over: stride(from: 0, through: 1_000, by: 40), tracks: tracks, lead: lead) { bench, moment in
            bench.runToLast(0.2)
            bench.tell { $0.back() }
            bench.run(moment)
            bench.tell { $0.pause() }
            bench.run(pause)
            bench.tell { $0.play() }
        }
        #expect(found == [])
    }

    /// The first look at a track names it and has the position of the one before, and the listener moves along it soon after. The
    /// track has not gone back to its start as the next look shows it there, and no other is waited for.
    @Test(arguments: [nil, 300])
    func aTrackThatShowsItsPositionLateIsNotWaitedFor(lead: Int?) async {
        let tracks = [track("one", 44_100, 24), track("two", 44_100, 24), track("three", 48_000, 24)]
        let found = await wrong(over: stride(from: 0, through: 1_500, by: 50), tracks: tracks, lead: lead) {
            $0.namesAfter = 0.05
            $0.answersAfter = 0.1
            $0.positionAfter = 0.28
        } deeds: { bench, moment in
            bench.run(20)
            bench.tell { $0.skip() }
            #expect(bench.runTo("two", and: moment))
            bench.tell { $0.seek(to: 15) }
        }
        #expect(found == [])
    }

    /// Two skips in a track's first seconds, with Switch Ahead on and a slow connection. The device was set for the first, and the
    /// second leads to a track in the format it had before. A look that still has the track before both says nothing new of
    /// Music, and what the device has now.
    @Test(arguments: [300, 500], [DeviceProfile.a, .c])
    func aDeviceIsTakenAsItIsWhileTheNextTrackIsWaitedFor(lead: Int, profile: DeviceProfile) async {
        let tracks = [
            track("one", 96_000, 24), track("two", 44_100, 16), track("three", 48_000, 16), track("four", 44_100, 16),
            track("five", 96_000, 24)
        ]
        let found = await wrong(over: stride(from: 50, through: 1_100, by: 50), on: profile, tracks: tracks, lead: lead) {
            $0.skipToBuffering = 1.1
            $0.namesAfter = 0.12
            $0.answerTakes = 0.01
        } deeds: { bench, moment in
            bench.run(8)
            bench.tell { $0.skip() }
            #expect(bench.runTo("two", and: 0.9))
            bench.tell { $0.skip() }
            bench.run(moment)
            bench.tell { $0.skip() }
        }
        #expect(found == [])
    }

    /// A look is taken as the one before where Music gave no answer, and where RateCue holds it for a write. That goes for what
    /// Music said. The devices are as this look found them, and where it could not read them as they were.
    @Test func aKeptLookHasTheDevicesOfTheLookThatCameBack() throws {
        let bench = Bench(.b, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), track("two", 96_000, 24)]) {
            $0.midiSetupPredictiveLeadMilliseconds = 300
            $0.midiSetupPauseDuringSwitch = true
        }
        bench.start()
        #expect(bench.run(until: { bench.host.isHoldingMusic && !bench.music.isPlaying }))
        let before = try #require(bench.host.previous)
        #expect(before.outputs?.isEmpty == false)
        let paused = Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil, pausedIn: before.playback?.trackID)
        for playback in [nil, paused] {
            for outputs in [[], nil] as [[OutputDevice]?] {
                let look = PlaybackSample(
                    outputs: outputs, playback: playback, format: nil, route: before.route, message: "", at: bench.clock.now
                )
                let reading = bench.host.reading(of: look, pid: bench.host.previousMusicPID, at: bench.clock.now)
                #expect(reading.keepsTheOneBefore)
                #expect(reading.sample.playback?.trackID == before.playback?.trackID)
                #expect(reading.sample.at == before.at)
                #expect(reading.sample.outputs == outputs ?? before.outputs)
            }
        }
        #expect(bench.runTo("two", and: 5))
        #expect(bench.isAligned)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Music has begun to buffer the next track when the listener moves back, and puts another one next. That one is what comes,
    /// also before Music has buffered it.
    @Test(arguments: [nil, 300])
    func aTrackPutNextTakesThePlaceOfOneThatWasBuffered(lead: Int?) async {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), track("two", 192_000, 24)]) {
            $0.midiSetupPredictiveLeadMilliseconds = lead
        }
        func next() -> Int? { bench.host.decoderTracker.upcoming(now: bench.host.wallClock)?.rate }
        bench.start()
        bench.runToLast(8)
        #expect(next() == 192_000)
        bench.tell { $0.seek(to: 5) }
        bench.run(2)
        #expect(next() == 192_000)
        bench.tell { $0.putNext(track("three", 96_000, 24)) }
        bench.run(1)
        #expect(next() == 96_000)
        bench.tell { $0.skip() }
        #expect(bench.runTo("three", and: 4))
        #expect(bench.isAligned)
        #expect(!bench.writes.contains { $0.rate == 192_000 })
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Two steps back in the last seconds of a track lead to the one before it. Music has begun to buffer the next one by then, and
    /// makes an item for the track it goes to. With Switch Ahead on the device is set for that one before it is heard.
    @Test(arguments: [2.0, 3.0], [0.15, 0.8])
    func twoStepsBackNearATracksEndArePreparedFor(left: TimeInterval, apart: TimeInterval) throws {
        let tracks = [track("one", 48_000, 24, length: 40), track("two", 96_000, 24, length: 40), track("three", 192_000, 24)]
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: tracks) { $0.midiSetupPredictiveLeadMilliseconds = 300 }
        bench.start()
        #expect(bench.runTo("two", and: 5))
        bench.runToLast(left)
        #expect(bench.host.decoderTracker.upcoming(now: bench.host.wallClock)?.stage == .prebuffered)
        bench.tell { $0.back() }
        bench.run(apart)
        bench.tell { $0.back() }
        #expect(bench.runTo("one", and: 5))
        let heard = try #require(bench.heard.last), write = try #require(bench.writes.last)
        #expect(write.rate == 48_000)
        #expect(write.at < heard.at)
        #expect(bench.isAligned)
        bench.finish()
        #expect(bench.problems == [])
    }
}
