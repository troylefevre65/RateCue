// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Foundation
import Testing

/// A pause that Music makes by itself, for an error of its own: how it is read from the log and told from
/// one somebody asked for, how long it stands, and where it is said.
struct MusicErrorPauseTests {
    // MARK: - Records

    // From Music 1.7.3 on macOS 27.3.1, captured on Dec 27, 2026 at 12:32 PM: Apple's server had answered
    // Music's question for a station's next item with an error, and the track before it had ended. The
    // player's name and the identifiers are made up, the rest is as logged. No track metadata in them.
    private static let order = "UserEvent.pause - fadeOut:0.0s - reason: error - "
        + "identifier:PlaybackStopForError_00000000-0000-4000-8000-000000000001"
    private static let received = "[PL:AAAAAAAAA] STATE MACHINE: Received user event: \(order) in state: NaturalTransitionState"
    private static let theOtherFour = [
        "[PL:AAAAAAAAA] EVENT MONITORING BEGIN: event=\(order)",
        "[PL:AAAAAAAAA] STATE MACHINE: Processed user event: \(order) in state: NaturalTransitionState",
        "[PL:AAAAAAAAA] EVENT MONITORING END: event=\(order) trigger=playerEvent(timeControlStatusDidChange: "
            + "Stopped - reason:  - timeStamp: time:0.0 - hostTime:333592.33557125s) error=(null)",
        "|2027-12-27 12:32:12.209-0700 mus:AAAAAAAAA 46 🟩 ┃┃┃    ╰ reason: pause  "
            + "[commandID: PlaybackStopForError_00000000-0000-4000-8000-000000000001]"
    ]
    /// A pause by a program that asked Music for it, captured the same afternoon.
    private static let askedFor = "[PL:AAAAAAAAA] STATE MACHINE: Received user event: UserEvent.pause - fadeOut:0.0s - "
        + "reason: user - identifier:00000000-0000-4000-8000-000000000002 in state: PlayingState"

    private static let base = Date(timeIntervalSince1970: 1_798_399_932)

    private static func event(_ message: String, _ seconds: TimeInterval = 0) -> MusicDecoderEvent? {
        MusicDecoderEventParser.event(message: message, at: base.addingTimeInterval(seconds))
    }

    private static func command(_ kind: MusicDecoderEvent.Kind, _ seconds: TimeInterval) -> MusicDecoderEvent {
        MusicDecoderEvent(kind: kind, lifecycle: "", at: base.addingTimeInterval(seconds))
    }

    @Test func thePauseIsReadFromOneOfItsFiveRecords() {
        #expect(Self.event(Self.received) == MusicDecoderEvent(kind: .pausedForError, lifecycle: "", at: Self.base))
        for record in Self.theOtherFour { #expect(Self.event(record) == nil) }
    }

    /// What a program goes by that starts Music again. A pause of the listener's is never taken for one.
    @Test func aPauseSomebodyAskedForIsNoSuchPause() {
        #expect(Self.event(Self.askedFor) == nil)
        for (part, other) in [
            ("reason: error", "reason: user"), ("PlaybackStopForError_", ""), ("UserEvent.pause ", "UserEvent.play ")
        ] {
            #expect(Self.received.contains(part))
            #expect(Self.event(Self.received.replacingOccurrences(of: part, with: other)) == nil)
        }
    }

    @Test func thePredicateAsksForTheErrorAndNotForEveryPause() {
        let part = #"eventMessage CONTAINS "reason: error - identifier:PlaybackStopForError_""#
        #expect(MusicDecoderEventParser.predicate.contains(part))
        #expect(!MusicDecoderEventParser.predicate.contains("UserEvent"))
        #expect(MusicDecoderEventParser.version == 15)
    }

    @Test func itIsReadFromBothFormsOfTheLog() throws {
        let record: [String: Any] = ["timestamp": "2026-12-27 12:32:12.206349-0700", "eventMessage": Self.received]
        let shown = try MusicDecoderEventParser.events(jsonArray: JSONSerialization.data(withJSONObject: [record]))
        #expect(shown.map(\.kind) == [.pausedForError])
        let line = try JSONSerialization.data(withJSONObject: record)
        #expect(MusicDecoderEventParser.LineParser().event(line: line) == shown.first)
    }

    /// It names no item, so it is no evidence of a format, and starts and ends nothing that is followed.
    @Test func theOtherTrackersTakeNothingFromIt() throws {
        let event = try #require(Self.event(Self.received))
        var decoder = DecoderLifecycleTracker(), files = FilePlayerTracker(), levels = MusicLevelTracker()
        var watch = StepBackWatch(), commands = TransportCommandWatch()
        let byDecoder = decoder.ingest(event), byFiles = files.ingest(event), byLevels = levels.ingest(event)
        let back = watch.note(event, taken: false, age: 0, now: 1), origin = commands.origin(of: event)
        #expect(!byDecoder)
        #expect(!byFiles)
        #expect(!byLevels)
        #expect(back == nil)
        #expect(origin == nil)
        #expect(decoder.lifecycles.isEmpty)
    }

    // MARK: - How long it stands

    private func standing() throws -> MusicErrorPause {
        var pause = MusicErrorPause()
        let taken = pause.take(try #require(Self.event(Self.received)))
        #expect(taken)
        #expect(pause.at == Self.base)
        return pause
    }

    private func look(_ state: Playback.State?, _ seconds: TimeInterval, _ pause: MusicErrorPause) -> Date? {
        var pause = pause
        pause.take(state, lookBegan: Self.base.addingTimeInterval(seconds))
        return pause.at
    }

    @Test func nothingStandsBeforeARecord() {
        var pause = MusicErrorPause()
        #expect(pause.at == nil)
        let taken = pause.take(Self.command(.skipRequested, 0))
        pause.take(.paused, lookBegan: Self.base)
        #expect(!taken)
        #expect(pause.at == nil)
    }

    @Test func itStandsWhileMusicIsPausedAndEndsWhenItPlaysOrLetsGoOfTheTrack() throws {
        let pause = try standing()
        #expect(look(.paused, 1_200, pause) == Self.base)
        #expect(look(.playing, 1, pause) == nil)
        // Told to play the item it could not, Music has no track any more.
        #expect(look(.stopped, 5, pause) == nil)
    }

    /// Music gave no answer: that is not a Music that plays again.
    @Test func aLookWithoutAnAnswerLeavesItAsItIs() throws {
        #expect(look(nil, 5, try standing()) == Self.base)
    }

    /// Such a look can have found the track before, still playing.
    @Test func aLookFromBeforeOrAboutTheRecordLeavesItAsItIs() throws {
        let pause = try standing()
        for seconds in [-3, 0, 0.99] { #expect(look(.playing, seconds, pause) == Self.base) }
    }

    @Test(arguments: [MusicDecoderEvent.Kind.skipRequested, .backRequested])
    func aSkipOrAStepBackAfterItEndsIt(kind: MusicDecoderEvent.Kind) throws {
        var after = try standing(), before = after
        let first = after.take(Self.command(kind, 0.1)), second = before.take(Self.command(kind, -0.1))
        #expect(!first)
        #expect(!second)
        #expect(after.at == nil)
        // One logged before it, and read after it, led to it and does not end it.
        #expect(before.at == Self.base)
    }

    @Test func aSecondOneCountsFromItsOwnRecord() throws {
        var pause = try standing()
        let taken = pause.take(try #require(Self.event(Self.received, 40)))
        #expect(taken)
        #expect(pause.at == Self.base.addingTimeInterval(40))
    }

    @Test func otherRecordsDoNotEndIt() throws {
        var pause = try standing()
        for kind in [MusicDecoderEvent.Kind.queued, .reported, .levelSet, .streamChosen] {
            let taken = pause.take(Self.command(kind, 3))
            #expect(!taken)
        }
        #expect(pause.at == Self.base)
    }

    // MARK: - menu-status

    private func snapshot(pausedForErrorAt: Date?) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Self.base.addingTimeInterval(2), processIdentifier: 123, menuTitle: "RateCue",
            certainty: "Estimated", correlationScore: 0, correlatedDepth: nil, correlationConflict: false,
            usedHighRatePrior: false, correlationProvenance: [], playbackState: "paused", automaticPanelStatus: nil,
            pausedForErrorAt: pausedForErrorAt
        )
    }

    @Test func menuStatusSaysSinceWhenAndReadsSnapshotsWrittenBeforeIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(pausedForErrorAt: Self.base))
        #expect(try store.read().pausedForErrorAt == Self.base)
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains(#""pausedForErrorAt" : "2026-12-27T19:32:12Z""#))

        // A snapshot from a build without the field still reads, with it absent.
        try store.write(snapshot(pausedForErrorAt: nil))
        #expect(try store.read().pausedForErrorAt == nil)
        let older = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(!older.contains("pausedForErrorAt"))
    }
}
