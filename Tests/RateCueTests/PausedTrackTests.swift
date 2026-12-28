// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Testing

/// The item of the current track, kept while Music is paused in it.
struct PausedTrackTests {
    private static func playing(_ track: String?) -> Playback {
        Playback(state: .playing, trackID: track, position: 40, file: nil, reportedRate: 44_100)
    }

    /// What a look finds in a pause: no `trackID`, and the track in a field of its own.
    private static func paused(in track: String?) -> Playback {
        Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil, pausedIn: track)
    }

    private static let stopped = Playback(state: .stopped, trackID: nil, position: nil, file: nil, reportedRate: nil)

    private static func followed(_ looks: [(Playback?, String?)]) -> PausedTrack {
        var track = PausedTrack()
        for (playback, item) in looks { track.note(playback, item: item) }
        return track
    }

    @Test func aPauseKeepsTheItemOfTheTrackThatPlayed() {
        let track = Self.followed([(Self.playing("one"), "A")])
        #expect(track.item(for: Self.paused(in: "one")) == "A")
        // While a track plays its item is found by its position, and nothing is taken from here.
        #expect(track.item(for: Self.playing("one")) == nil)
        #expect(track.item(for: Self.stopped) == nil)
        #expect(track.item(for: nil) == nil)
    }

    /// After a skip made in the pause, or where Music paused by itself at a track it could not play.
    @Test func anotherTrackInThePauseHasNoItem() {
        let track = Self.followed([(Self.playing("one"), "A")])
        #expect(track.item(for: Self.paused(in: "two")) == nil)
        // Back at the first, it is that one's again.
        #expect(track.item(for: Self.paused(in: "one")) == "A")
    }

    @Test func aPauseInWhichMusicNamesNoTrackHasNoItem() {
        #expect(Self.followed([(Self.playing("one"), "A")]).item(for: Self.paused(in: nil)) == nil)
        #expect(PausedTrack().item(for: Self.paused(in: nil)) == nil)
        #expect(PausedTrack().item(for: Self.paused(in: "one")) == nil)
    }

    /// Music reports the item again when a track goes on, and until then none is found for it. Paused once more
    /// in that moment, it is still the same track.
    @Test func aTrackKeepsItsItemThroughALookThatFoundNone() {
        let track = Self.followed([
            (Self.playing("one"), "A"), (Self.paused(in: "one"), nil), (Self.playing("one"), nil)
        ])
        #expect(track.item(for: Self.paused(in: "one")) == "A")
    }

    /// The next track has no item in its first moment. The one before is not its item.
    @Test func theNextTrackDoesNotTakeTheItemOfTheOneBefore() {
        var track = Self.followed([(Self.playing("one"), "A"), (Self.playing("two"), nil)])
        #expect(track.item(for: Self.paused(in: "two")) == nil)
        track.note(Self.playing("two"), item: "B")
        #expect(track.item(for: Self.paused(in: "two")) == "B")
        #expect(track.item(for: Self.paused(in: "one")) == nil)
    }

    /// Played again, or after a jump in it, a track can have another item.
    @Test func theItemFoundLastCounts() {
        let track = Self.followed([(Self.playing("one"), "A"), (Self.playing("one"), "B")])
        #expect(track.item(for: Self.paused(in: "one")) == "B")
    }

    @Test func aLookThatShowsNoTrackPlayingChangesNothing() {
        let track = Self.followed([
            (Self.playing("one"), "A"), (nil, nil), (Self.stopped, nil), (Self.paused(in: "two"), "B"), (Self.playing(nil), "C")
        ])
        #expect(track.item(for: Self.paused(in: "one")) == "A")
        #expect(track.item(for: Self.paused(in: "two")) == nil)
    }
}
