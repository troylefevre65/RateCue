// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import RateCuePlatform

/// What follows a pause: a track that begins within moments of the resume, and one that is skipped to and moved along in the
/// pause. And a better stream in a track for which nothing had to be written as it began.
///
/// One case after another, and `Task.yield` between the runs of one, as in the suites beside this.
@Suite(.serialized) @MainActor
struct VirtualDACPauseTests {
    private func track(_ id: String, _ rate: Int, _ depth: Int?) -> VirtualTrack {
        VirtualTrack(id: id, rate: rate, depth: depth, length: 60)
    }

    /// Music names the next track late, and RateCue still has the one that was resumed as the next one reports. Both reports
    /// are near the resume then. The next one's can be the nearer of the two, since the resume is noted as a look comes back.
    @Test(arguments: [nil, 300], [false, true])
    func aTrackThatBeginsSoonAfterAResumeIsFollowed(lead: Int?, bySkip: Bool) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in Array(stride(from: 80, through: 300, by: 20)) + Array(stride(from: 400, through: 3_000, by: 200)) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24), track("two", 96_000, 24), track("three", 48_000, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
            bench.music.timing.namesAfter = 0.2
            bench.music.timing.positionAfter = 0.3
            bench.start()
            if bySkip { bench.run(20) } else { bench.runToLast(Double(milliseconds) / 1_000) }
            bench.tell { $0.pause() }
            bench.run(6)
            bench.tell { $0.play() }
            if bySkip {
                bench.run(Double(milliseconds) / 1_000)
                bench.tell { $0.skip() }
            }
            if !bench.runTo("two", and: 8) || !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the resume to the next track, or to the skip")
        #expect(problems == [])
    }

    /// The track reports as Music plays on, and its position has it begin long before. It is not the track that played last,
    /// so nothing but the looks in the pause says that it was resumed.
    @Test(arguments: [nil, 300], [1.0, 3.3, 25])
    func aTrackMovedAlongInAPauseIsFollowed(lead: Int?, to place: TimeInterval) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [
            track("one", 44_100, 24), track("two", 96_000, 24), track("three", 48_000, 24)
        ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
        bench.start()
        bench.run(12)
        bench.tell { $0.pause() }
        bench.run(5)
        bench.tell { $0.skip() }
        bench.run(4)
        bench.tell { $0.seek(to: place) }
        bench.run(4)
        bench.tell { $0.play() }
        bench.run(6)
        #expect(bench.music.track?.id == "two")
        #expect(bench.isAligned)
        #expect(bench.host.decoderConfirmation()?.rate == 96_000)
        bench.finish()
        #expect(bench.problems == [])
    }

    /// Music is paused in a track's first moments, before RateCue has set the device for it. The seconds of that pause do not
    /// count against the two within which a device is set, also where the listener moves along the track in it.
    @Test(arguments: [nil, 300], [false, true])
    func aPauseInATracksFirstMomentsDoesNotUseUpItsTime(lead: Int?, movesAlong: Bool) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 400, by: 20) {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), track("two", 96_000, 24)]) {
                $0.midiSetupPredictiveLeadMilliseconds = lead
            }
            bench.music.timing.answerTakes = 0.02
            bench.start()
            #expect(bench.runTo("two", and: Double(milliseconds) / 1_000))
            bench.tell { $0.pause() }
            bench.run(4)
            if movesAlong { bench.tell { $0.seek(to: 12) } }
            bench.run(1)
            bench.tell { $0.play() }
            bench.run(3)
            if !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds into the track")
        #expect(problems == [])
    }

    /// Two quick skips, and a pause as the track after them begins. The second skip comes before Music has named that track,
    /// so nothing can be set ahead of it, with Switch Ahead on either.
    @Test(arguments: [DeviceProfile.a, .slowAnswer], [nil, 300])
    func aPauseSoonAfterTwoQuickSkipsDoesNotUseUpTheTime(profile: DeviceProfile, lead: Int?) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 250, through: 610, by: 30) {
            let bench = Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: [
                track("one", 44_100, 24), track("two", 96_000, 24), track("three", 44_100, 24)
            ]) { $0.midiSetupPredictiveLeadMilliseconds = lead }
            bench.start()
            bench.run(8)
            bench.tell { $0.skip() }
            #expect(bench.runTo("two", and: 0.4))
            bench.tell { $0.skip() }
            bench.run(Double(milliseconds) / 1_000)
            bench.tell { $0.pause() }
            bench.run(4)
            bench.tell { $0.play() }
            bench.run(6)
            if !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the second skip to the pause")
        #expect(problems == [])
    }

    /// Music goes on to a better stream inside a track, and is paused before RateCue has set the device for that one. Its two
    /// seconds are its own as well, though RateCue has dealt with the track before.
    @Test(arguments: [nil, 300])
    func aPauseAsABetterStreamBeginsDoesNotUseUpItsTime(lead: Int?) async {
        var wrong: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 400, by: 20) {
            var two = track("two", 44_100, nil)
            two.changes = [.init(after: 8, rate: 96_000, depth: 24)]
            let bench = Bench(.slowAnswer, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), two]) {
                $0.midiSetupPredictiveLeadMilliseconds = lead
            }
            bench.start()
            #expect(bench.runTo("two", and: 8 + Double(milliseconds) / 1_000))
            bench.tell { $0.pause() }
            bench.run(4)
            bench.tell { $0.play() }
            bench.run(6)
            if !bench.isAligned { wrong.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds from the stream's start to the pause")
        #expect(problems == [])
    }

    /// A skip in a track's first moments, and a pause before the device has followed the write for that track. It comes to the
    /// format in the pause. The track skipped to was held against the format before that, and is weighed again as it plays on.
    ///
    /// After some of the skips RateCue has found before the pause that the device is in order for the track skipped to. That is so
    /// no longer once the write has arrived.
    @Test(arguments: [0.45, 0.7])
    func aDeviceThatChangesInAPauseIsSeen(takes: TimeInterval) async {
        var wrong: [String] = [], problems: [String] = []
        for skip in stride(from: 250, through: 450, by: 40) {
            for pause in stride(from: 520, through: 820, by: 100) {
                let bench = Bench(.a.named("A, \(takes) s") { $0.changeTime = takes }, at: .init(rate: 44_100, depth: 24), tracks: [
                    track("one", 44_100, 24), track("two", 96_000, 24), track("three", 44_100, 24)
                ])
                bench.start()
                #expect(bench.runTo("two", and: Double(skip) / 1_000))
                bench.tell { $0.skip() }
                bench.run(Double(pause) / 1_000)
                bench.tell { $0.pause() }
                bench.run(4)
                bench.tell { $0.play() }
                bench.run(6)
                if !bench.isAligned { wrong.append("\(skip) and \(pause)") }
                bench.finish()
                problems += bench.problems
                await Task.yield()
            }
        }
        #expect(wrong == [], "the milliseconds from the track's start to the skip, and from there to the pause")
        #expect(problems == [])
    }

    /// A device that somebody sets by hand while Music is paused stays so as the track plays on: RateCue has dealt with that
    /// track before the pause.
    @Test(arguments: [nil, 300])
    func aDeviceSetByHandInAPauseIsLeft(lead: Int?) {
        let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 44_100, 24), track("two", 96_000, 24)]) {
            $0.midiSetupPredictiveLeadMilliseconds = lead
        }
        bench.start()
        #expect(bench.runTo("two", and: 1.2))
        #expect(bench.isAligned)
        bench.tell { $0.pause() }
        bench.run(3)
        bench.hardware.setByHand(Bench.dac, .init(rate: 48_000, depth: 24))
        bench.run(1)
        bench.tell { $0.play() }
        bench.run(6)
        #expect(bench.format == .init(rate: 48_000, depth: 24))
        bench.finish()
        #expect(bench.problems == [])
    }

    /// RateCue is opened ten seconds into a track, while it plays or in a pause, and reads in Music's log what was written before
    /// that. It saw no pause begin, and the time from before counts: the device is not changed for that track any more.
    @Test(arguments: [nil, 300], [false, true])
    func aTrackFromBeforeRateCueWasOpenedIsLeft(lead: Int?, inAPause: Bool) {
        for readTakes in [0.3, 1.5] {
            let bench = Bench(.a, at: .init(rate: 44_100, depth: 24), tracks: [track("one", 96_000, 24), track("two", 48_000, 24)]) {
                $0.midiSetupPredictiveLeadMilliseconds = lead
            }
            var logged: [MusicDecoderEvent] = []
            let deliver = bench.music.deliver
            bench.music.deliver = { event in
                logged.append(event)
                deliver(event)
            }
            bench.tell { $0.choose(0) }
            #expect(bench.runTo("one", and: 10))
            if inAPause {
                bench.tell { $0.pause() }
                bench.run(5)
            }
            CoreAudioCalls.$current.withValue(bench.hardware.calls()) { bench.host.start() }
            bench.run(readTakes)
            CoreAudioCalls.$current.withValue(bench.hardware.calls()) {
                bench.host.decoderTracker.ingest(logged)
                bench.host.applyDecoderEvidence()
            }
            if inAPause { bench.tell { $0.play() } }
            bench.run(3)
            #expect(bench.said("late evidence was not applied"))
            #expect(bench.writes.isEmpty)
            #expect(bench.runTo("two", and: 3))
            #expect(bench.isAligned)
            bench.finish()
            #expect(bench.problems == [])
        }
    }

    /// Two pauses in a track, and streams that begin before them, in the first, between them, in the second and after it. Another
    /// track that begins at the end of a pause has that one alone.
    @Test func aStreamsSecondsAreCountedWithoutThePausesThatWereSeen() {
        var pauses = SeenPauses()
        func look(at seconds: TimeInterval, _ state: Playback.State, isAnotherTrack: Bool = false) {
            pauses.note(state, isAnotherTrack: isAnotherTrack, at: Date(timeIntervalSinceReferenceDate: seconds))
        }
        func seconds(since start: TimeInterval) -> TimeInterval { pauses.seconds(since: Date(timeIntervalSinceReferenceDate: start)) }
        look(at: 1, .playing, isAnotherTrack: true)
        #expect(seconds(since: 0) == 0)
        look(at: 10, .paused)
        look(at: 11, .paused)
        look(at: 15, .playing)
        look(at: 16, .playing)
        look(at: 20, .paused)
        look(at: 22, .playing)
        #expect([0, 12, 18, 21, 30].map(seconds) == [7, 5, 2, 1, 0])
        look(at: 40, .paused)
        look(at: 43, .playing, isAnotherTrack: true)
        #expect([0, 12, 41].map(seconds) == [3, 3, 2])
    }

    /// The device has the track's format before it begins, and nothing is written. A look can be on its way as Music logs the
    /// track's start: it shows the format, and the item is recorded as the track's by the next look alone. Music's track rate
    /// goes on naming the first stream, so the second one is followed only where that rate had vouched for the item.
    @Test(arguments: [nil, 300], [false, true])
    func aBetterStreamIsFollowedWhereNothingWasWrittenBefore(lead: Int?, inAPause: Bool) async {
        var wrong: [Int] = [], unconfirmed: [Int] = [], problems: [String] = []
        for milliseconds in stride(from: 0, through: 600, by: 20) {
            var two = track("two", 48_000, 24)
            two.changes = [.init(after: 8, rate: 96_000, depth: 24)]
            let bench = Bench(.a, at: .init(rate: 48_000, depth: 24), tracks: [track("one", 48_000, 24), two, track("three", 44_100, 16)]) {
                $0.midiSetupPredictiveLeadMilliseconds = lead
            }
            bench.start()
            bench.run(12)
            if inAPause {
                bench.tell { $0.pause() }
                bench.run(5)
                bench.tell { $0.skip() }
                bench.run(3 + Double(milliseconds) / 1_000)
                bench.tell { $0.play() }
            } else {
                bench.run(Double(milliseconds) / 1_000)
                bench.tell { $0.skip() }
            }
            let came = bench.runTo("two", and: 14)
            #expect(came || bench.music.track?.id == "two")
            if !bench.isAligned { wrong.append(milliseconds) }
            if bench.host.decoderConfirmation()?.rate != 96_000 { unconfirmed.append(milliseconds) }
            bench.finish()
            problems += bench.problems
            await Task.yield()
        }
        #expect(wrong == [], "the milliseconds by which RateCue's looks were moved")
        #expect(unconfirmed == [], "the milliseconds by which RateCue's looks were moved")
        #expect(problems == [])
    }
}
