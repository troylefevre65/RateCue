// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// When Music paused by itself, for an error of its own, and has stood still since.
///
/// While a station's track plays, Music asks Apple for the one after it. On Dec 27, 2026, Apple's server
/// answered that with an error. Music played the track it had to its end, went to the next one all the
/// same and paused there at 0:00. Nothing on the screen said why, and it stood there until somebody chose
/// something else. Its log has the reason: `reason: error`, where a pause that somebody asked for has
/// `reason: user`.
///
/// RateCue does nothing about it. It has a line in the session log and a field in `menu-status`,
/// `pausedForErrorAt`, for a program that would go on to the next track, as RateCue Remote's helper can.
/// Music's scripting interface says "paused" for both kinds, so such a program cannot tell them apart by
/// itself, and is never to undo a pause of the listener's.
public struct MusicErrorPause: Equatable, Sendable {
    /// When Music logged it. Nil while there is no such pause, or no longer.
    public private(set) var at: Date?

    /// How long after the record a look at Music has to begin to count. One that began sooner can still
    /// have the track before as playing.
    static let settles: TimeInterval = 1

    public init() {}

    /// Takes a record of Music's log. True when it is such a pause. A skip or a step back after it is
    /// somebody acting, and ends it.
    public mutating func take(_ event: MusicDecoderEvent) -> Bool {
        switch event.kind {
        case .pausedForError:
            at = event.at
            return true
        case .skipRequested, .backRequested:
            if let at, event.at > at { self.at = nil }
        default:
            break
        }
        return false
    }

    /// Takes what a look at Music found that began at `began`. Music plays again, or has let go of the
    /// track and stopped, which it does when it is told to play that one: there is nothing to go on from
    /// then. A look that found nothing says nothing.
    public mutating func take(_ state: Playback.State?, lookBegan began: Date) {
        guard let at, let state, state != .paused, began.timeIntervalSince(at) >= Self.settles else { return }
        self.at = nil
    }
}
