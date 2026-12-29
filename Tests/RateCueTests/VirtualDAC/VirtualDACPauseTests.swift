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
