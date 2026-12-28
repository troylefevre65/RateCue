// SPDX-License-Identifier: GPL-3.0-only

/// Which of Music's items the current track is while Music is paused in it.
///
/// RateCue finds the item by the position of a track that plays. In a pause it looks for none, and the menu
/// has neither a format nor a level then. `menu-status` gives the level in a pause all the same, for a program
/// that is about to put a song next. While a station plays, Music holds most tracks down, and a song put next
/// ends that for the current track as well (`MusicLevel`). By arithmetic, a track at 32% is 10 dB louder at
/// full level. RateCue Remote asks before it does that, and whoever paused to look for the song wants the
/// number too.
///
/// The item found last is kept with the persistent ID of its track, and holds for as long as Music gives the same
/// one in the pause. It gives another after a skip made in the pause, and where it paused by itself at a track
/// it could not play. There is no level then.
public struct PausedTrack: Equatable, Sendable {
    private var trackID: String?
    private var item: String?

    public init() {}

    /// Takes what a look at Music found, and the item RateCue has for the track where one plays. A track has
    /// none in its first moment, nor in the first moment after a pause. What was found before holds then.
    public mutating func note(_ playback: Playback?, item found: String?) {
        guard let track = playback?.trackID, let found else { return }
        trackID = track
        item = found
    }

    /// The item of the track that Music is paused in. Nil in any other state, and where RateCue had none.
    public func item(for playback: Playback?) -> String? {
        guard let track = playback?.pausedIn, track == trackID else { return nil }
        return item
    }
}
