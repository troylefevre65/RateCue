// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import Testing

struct MusicLogEvidenceTests {
    @Test func logProbeTimingPreservesFastPathAndLateCoverage() {
        #expect(MusicLogProbeTiming.maximumAttempts == 8)
        #expect(MusicLogProbeTiming.nextProbe(after: 10, attempts: 1) == 10)
        #expect(MusicLogProbeTiming.nextProbe(after: 10, attempts: 2) == 10.25)
        #expect(MusicLogProbeTiming.nextProbe(after: 10, attempts: 6) == 16)
        #expect(MusicLogProbeTiming.nextProbe(after: 10, attempts: 7) == 22)
        #expect(MusicLogProbeTiming.nextProbe(after: 10, attempts: 8) == nil)
    }

    @Test func transientObservationHoldKeepsAPlayingEpochTwice() {
        var hold = TransientPlaybackObservationHold()
        let first = hold.retainPrevious(observedPlaybackAvailable: false, sameProcess: true, previousWasPlaying: true, lookedAt: 1)
        let second = hold.retainPrevious(observedPlaybackAvailable: false, sameProcess: true, previousWasPlaying: true, lookedAt: 2)
        let third = hold.retainPrevious(observedPlaybackAvailable: false, sameProcess: true, previousWasPlaying: true, lookedAt: 3)
        let changedProcess = hold.retainPrevious(
            observedPlaybackAvailable: false, sameProcess: false, previousWasPlaying: true, lookedAt: 4
        )
        let recovered = hold.retainPrevious(
            observedPlaybackAvailable: true, sameProcess: true, previousWasPlaying: true, lookedAt: 5
        )
        let afterRecovery = hold.retainPrevious(
            observedPlaybackAvailable: false, sameProcess: true, previousWasPlaying: true, lookedAt: 6
        )
        #expect(first)
        #expect(second)
        #expect(!third)
        #expect(!changedProcess)
        #expect(!recovered)
        #expect(afterRecovery)
    }

    @Test func theHoldKnowsSinceWhenMusicHasAnsweredEveryLook() {
        var hold = TransientPlaybackObservationHold()
        func since(_ isAnswered: Bool, _ lookedAt: TimeInterval) -> TimeInterval? {
            _ = hold.retainPrevious(
                observedPlaybackAvailable: isAnswered, sameProcess: true, previousWasPlaying: true, lookedAt: lookedAt
            )
            return hold.answersSince
        }
        #expect(hold.answersSince == nil)
        #expect([since(true, 1), since(true, 2)] == [1, 1])
        #expect([since(false, 3), since(false, 4), since(false, 5), since(false, 6)] == [nil, nil, nil, nil])
        #expect([since(true, 7), since(true, 8)] == [7, 7])
    }

    /// A skip as Music plays on after a pause: the first look names the next track, and has the position of the one before.
    /// The times are made up.
    @Test func aTrackHasNotBegunBeforeAnotherWasLastSeenPaused() {
        let paused = Date(timeIntervalSince1970: 1_795_985_000)
        func playing(_ id: String, _ position: Double) -> Playback {
            Playback(state: .playing, trackID: id, position: position, file: nil, reportedRate: 44_100)
        }
        func pause(in id: String?) -> Playback {
            Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil, pausedIn: id)
        }
        func start(_ looks: [(at: TimeInterval, look: Playback)]) -> Date? {
            var anchor = MusicPlaybackLogAnchor()
            for (at, look) in looks { anchor.observe(look, at: paused.addingTimeInterval(at)) }
            return anchor.startedAt(for: "two")
        }
        #expect(start([(-3, playing("one", 44)), (0, pause(in: "one")), (0.5, playing("two", 47.4))]) == paused)
        // One that was skipped to in the pause, and moved along there, began longer ago than it has been playing.
        #expect(start([
            (-3, playing("one", 44)), (0, pause(in: "one")), (20, pause(in: "two")), (30, playing("two", 25))
        ]) == paused.addingTimeInterval(5))
        // Where Music gave no name in the pause, the last look that did counts.
        #expect(start([(-3, playing("one", 44)), (0, pause(in: nil)), (0.5, playing("two", 47.4))]) == paused.addingTimeInterval(-3))
        // The same track plays on from where it was.
        #expect(start([(-3, playing("two", 44)), (0, pause(in: "two")), (9, playing("two", 47))]) == paused.addingTimeInterval(-47))
    }

    /// 2:24:44 PM on Dec 11, 2026: 5.4 seconds into a Dolby Atmos track, with Music preparing the item it
    /// played next, one look took 528 ms and came back playing, the same track, with no sample rate.
    @Test func aLookMusicLeftTheRateOutOfKeepsTheRateOfTheSameTrack() {
        let before = Playback(state: .playing, trackID: "atmos", position: 4.9, file: nil, reportedRate: 48_000, finish: 228)
        let unanswered = Playback(state: .playing, trackID: "atmos", position: 5.4, file: nil, reportedRate: nil, finish: 228)
        let kept = unanswered.keepingRate(of: before)
        #expect(kept.reportedRate == 48_000)
        // Everything else is the look's own.
        #expect(kept.state == .playing)
        #expect(kept.trackID == "atmos")
        #expect(kept.position == 5.4)
        #expect(kept.finish == 228)
    }

    @Test func aRateIsKeptOnlyForTheSameTrackSeenPlayingWithOne() {
        let before = Playback(state: .playing, trackID: "one", position: 200, file: nil, reportedRate: 48_000)
        func look(_ trackID: String?, rate: Int?, state: Playback.State = .playing) -> Playback {
            Playback(state: state, trackID: trackID, position: 0.1, file: nil, reportedRate: rate)
        }
        // Another track: a skip can show one before Music has a rate for it, and it is not the old one's.
        #expect(look("two", rate: nil).keepingRate(of: before).reportedRate == nil)
        // A rate Music gave in this look stands, the same or not.
        #expect(look("one", rate: 44_100).keepingRate(of: before).reportedRate == 44_100)
        // Nothing to keep: no look before, one that had no rate either, or one that was not playing.
        #expect(look("one", rate: nil).keepingRate(of: nil).reportedRate == nil)
        #expect(look("one", rate: nil).keepingRate(of: look("one", rate: nil)).reportedRate == nil)
        #expect(look("one", rate: nil).keepingRate(of: look(nil, rate: nil, state: .paused)).reportedRate == nil)
        // A look that is not playing has no track and takes no rate.
        #expect(look(nil, rate: nil, state: .paused).keepingRate(of: before).reportedRate == nil)
    }

    /// A skip that is taken back at once: between two looks at a track, one has the next track and no position with it.
    @Test func theStartOfATrackIsOverOnceAnotherIsShown() {
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        var anchor = MusicPlaybackLogAnchor()
        func look(_ trackID: String, _ position: Double?, after seconds: TimeInterval) {
            anchor.observe(
                Playback(state: .playing, trackID: trackID, position: position, file: nil, reportedRate: 44_100),
                at: startedAt.addingTimeInterval(seconds)
            )
        }
        look("one", 12, after: 12)
        // The track that plays, without a position in one look, is the same play of it.
        look("one", nil, after: 13)
        #expect(anchor.startedAt(for: "one") == startedAt)
        look("two", nil, after: 14)
        #expect(anchor.startedAt(for: "one") == nil)
        #expect(anchor.startedAt(for: "two") == nil)
        look("one", 0.125, after: 14.625)
        #expect(anchor.startedAt(for: "one") == startedAt.addingTimeInterval(14.5))
    }

    @Test func playbackLogAnchorSurvivesPauseAndResetsOnTrackOrRestart() {
        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        var anchor = MusicPlaybackLogAnchor()
        anchor.observe(
            Playback(state: .playing, trackID: "track", position: 12, file: nil, reportedRate: 44_100),
            at: startedAt.addingTimeInterval(12)
        )
        #expect(anchor.startedAt(for: "track") == startedAt)

        anchor.observe(
            Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil),
            at: startedAt.addingTimeInterval(312)
        )
        anchor.observe(
            Playback(state: .playing, trackID: "track", position: 12, file: nil, reportedRate: 44_100),
            at: startedAt.addingTimeInterval(312)
        )
        #expect(anchor.startedAt(for: "track") == startedAt)

        anchor.observe(
            Playback(state: .stopped, trackID: nil, position: nil, file: nil, reportedRate: nil),
            at: startedAt.addingTimeInterval(612)
        )
        anchor.observe(
            Playback(state: .playing, trackID: "track", position: 12, file: nil, reportedRate: 44_100),
            at: startedAt.addingTimeInterval(612)
        )
        #expect(anchor.startedAt(for: "track") == startedAt)

        let replayedAt = startedAt.addingTimeInterval(700)
        anchor.observe(
            Playback(state: .stopped, trackID: nil, position: nil, file: nil, reportedRate: nil),
            at: replayedAt
        )
        anchor.observe(
            Playback(state: .playing, trackID: "track", position: 0, file: nil, reportedRate: 44_100),
            at: replayedAt.addingTimeInterval(20)
        )
        #expect(anchor.startedAt(for: "track") == replayedAt.addingTimeInterval(20))

        let restartedAt = replayedAt.addingTimeInterval(100)
        anchor.observe(
            Playback(state: .playing, trackID: "track", position: 4, file: nil, reportedRate: 44_100),
            at: restartedAt, restarted: true
        )
        #expect(anchor.startedAt(for: "track") == restartedAt.addingTimeInterval(-4))

        anchor.observe(
            Playback(state: .playing, trackID: "other", position: 8, file: nil, reportedRate: 96_000),
            at: restartedAt.addingTimeInterval(10)
        )
        #expect(anchor.startedAt(for: "track") == nil)
        #expect(anchor.startedAt(for: "other") == restartedAt.addingTimeInterval(2))
    }

    private func json(_ message: String, timestamp: String = "2026-11-23 22:37:53.626941-0700") -> Data {
        let event: [String: String] = ["timestamp": timestamp, "eventMessage": message]
        return try! JSONSerialization.data(withJSONObject: [event])
    }

    @Test func parsesDecoderReportAndAlternateSelection() throws {
        let report = "fpfs_ReportAudioPlaybackThroughFigLog: [Rendition Lossless] [SampleRate 44100] [BitDepth 16]"
        let start = "fpfs_StartTrackPlaying: <0x751e05aa00|I/NDR.01>"
        let alternate = "AudioGroup audio-alac-stereo-192000-24"
        let startEvent: [String: String] = [
            "timestamp": "2026-11-23 22:37:36.431078-0700", "eventMessage": start
        ]
        let reportEvent: [String: String] = [
            "timestamp": "2026-11-23 22:37:53.626941-0700",
            "eventMessage": "<0x751e05aa00|I/NDR.01>: \(report)"
        ]
        let parsed = try MusicLogEvidenceReader.parse(
            JSONSerialization.data(withJSONObject: [startEvent, reportEvent])
        )
        #expect(parsed.count == 1)
        #expect(parsed[0].source == .decoder)
        #expect(parsed[0].rate == 44_100)
        #expect(parsed[0].depth == 16)
        #expect(parsed[0].playbackStartAt != nil)
        let selected = try MusicLogEvidenceReader.parse(json(alternate))
        #expect(selected[0].source == .alternate)
        #expect(selected[0].rate == 192_000)
        #expect(selected[0].depth == 24)
    }

    @Test func rejectsMalformedUnknownOrLossyCandidates() throws {
        let messages = [
            "[SampleRate 44100] [BitDepth 0]",
            "AudioGroup audio-alac-stereo-192000-12",
            "AudioGroup audio-stereo-256",
            "[SampleRate nope] [BitDepth 24]"
        ]
        for message in messages {
            #expect(try MusicLogEvidenceReader.parse(json(message)).isEmpty)
        }
    }

    @Test func decoderReportWithoutMatchingLifecycleStartIsRejected() throws {
        let report = "<0x1|I/NDR.01>: fpfs_ReportAudioPlaybackThroughFigLog: [SampleRate 44100] [BitDepth 16]"
        #expect(try MusicLogEvidenceReader.parse(json(report)).isEmpty)
    }

    @Test func pairsCompleteLifecycleIdentityOutOfInputOrder() throws {
        let payload = Data(#"""
        [
          {"timestamp":"2026-11-23 10:00:01.000000-0800","eventMessage":"<0xB|I/NDR.01>: fpfs_ReportAudioPlaybackThroughFigLog: [SampleRate 44100] [BitDepth 24]"},
          {"timestamp":"2026-11-23 10:00:00.000000-0800","eventMessage":"<0xA|I/NDR.01>: fpfs_StartTrackPlaying"}
        ]
        """#.utf8)
        #expect(try MusicLogEvidenceReader.parse(payload).isEmpty)

        let sortedPayload = Data(#"""
        [
          {"timestamp":"2026-11-23 10:00:01.000000-0800","eventMessage":"<0xA|I/NDR.01>: fpfs_ReportAudioPlaybackThroughFigLog: [SampleRate 44100] [BitDepth 24]"},
          {"timestamp":"2026-11-23 10:00:00.000000-0800","eventMessage":"<0xA|I/NDR.01>: fpfs_StartTrackPlaying"}
        ]
        """#.utf8)
        let result = try MusicLogEvidenceReader.parse(sortedPayload)
        #expect(result.map(\.depth) == [24])
    }

    @Test func parsesEventsInTimestampOrder() throws {
        let old: [String: String] = [
            "timestamp": "2026-11-23 22:37:53.000000-0700",
            "eventMessage": "AudioGroup audio-alac-stereo-44100-24"
        ]
        let new: [String: String] = [
            "timestamp": "2026-11-23 22:37:54.000000-0700",
            "eventMessage": "AudioGroup audio-alac-stereo-44100-16"
        ]
        let data = try JSONSerialization.data(withJSONObject: [new, old])
        let parsed = try MusicLogEvidenceReader.parse(data)
        #expect(parsed.map(\.depth) == [24, 16])
    }


    @Test func logRefusalNamesTheAdministratorRule() {
        // What `log stream` and `log show` wrote for a standard account on macOS 27.2.1.
        let stream = "log: Must be admin to run 'stream' command\n"
        let show = "log: Could not open local log store: Operation not permitted\n"
        #expect(MusicLogAccess.reason(errorOutput: stream, accountIsAdministrator: false)
            == MusicLogAccess.administratorNeeded)
        #expect(MusicLogAccess.reason(errorOutput: show, accountIsAdministrator: false)
            == MusicLogAccess.administratorNeeded)
        // An administrator who is refused the store was refused for some other reason: say what the tool said.
        #expect(MusicLogAccess.reason(errorOutput: show, accountIsAdministrator: true)
            == "The log tool said: Could not open local log store: Operation not permitted")
        #expect(MusicLogAccess.reason(errorOutput: "", accountIsAdministrator: false) == nil)
        #expect(MusicLogAccess.reason(errorOutput: " \n", accountIsAdministrator: false) == nil)
    }

    @Test func logReadFailureCarriesWhatTheToolSaid() throws {
        let shell = URL(fileURLWithPath: "/bin/sh")
        #expect(try MusicLogEvidenceReader.run(executable: shell, arguments: ["-c", "printf '[]'"]) == Data("[]".utf8))
        #expect {
            try MusicLogEvidenceReader.run(
                executable: shell, arguments: ["-c", "echo \"log: Must be admin to run 'stream' command\" >&2; exit 77"]
            )
        } throws: { ($0 as NSError).localizedDescription == MusicLogAccess.administratorNeeded }
        // A query stopped at its deadline said nothing.
        #expect {
            try MusicLogEvidenceReader.run(executable: shell, arguments: ["-c", "exec sleep 30"], deadline: 0.2)
        } throws: { ($0 as NSError).localizedDescription == "The system log query failed or timed out." }
    }
}
