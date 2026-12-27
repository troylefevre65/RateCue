// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// An option by which the listener has just said what the device is given, until that has been done.
///
/// By itself RateCue does not break into a track that is under way. What it learns of the track's format
/// counts for two seconds, and after that the device is left to the next one. A click of the listener's is
/// no such late news: it asks for the change there and then, with the moment of silence that comes with it.
/// So the track that plays is weighed once more by what was chosen, however long ago it began.
///
/// - The choice is remembered, not timed. While Music is paused there is nothing to weigh, and it is carried
///   out when the music goes on, with the same track or with another.
/// - A track in its last moments is left alone. The device can be at the next one's format by then, and to
///   set it back for the one that ends would be undone at once: two breaks for nothing. The next track is
///   then weighed by the choice.
public struct ListenersChoice: Equatable, Sendable {
    /// With less than this left of a track, in seconds, the device is left to the next one. A write ahead
    /// of a track is decided up to `PredictiveSwitchTiming.maximumLead` before the end, and one for the
    /// track that plays has to be over by then.
    public static let leftToTheNextTrack: TimeInterval = PredictiveSwitchTiming.maximumLead + 1

    /// True from the listener's change of an option until a track has been weighed by it.
    public private(set) var isPending = false

    public init() {}

    /// Takes a change of RateCue's options. Three of them say what the device is given for the track that
    /// plays: MIDI Setup Switcher and Match Bit Depth, turned on, and At Least 24 Bits When Music Changes
    /// the Level (`DepthRoom`), turned on or off while the other two are on. Match Bit Depth turned off
    /// asks for nothing, since RateCue then leaves the depth as it is. With the switcher off RateCue sets
    /// nothing at all, and a choice that was still to be carried out is dropped.
    ///
    /// `old` is nil for the options as RateCue first reads them. That is how they stand, and no change of
    /// them: a RateCue that is opened in the middle of a track leaves the track alone.
    public mutating func take(from old: RateCueSettings?, to new: RateCueSettings) {
        guard let old, new.midiSetupSwitcher else {
            isPending = false
            return
        }
        let setsDepthNow = new.midiSetupMatchBitDepth && !old.midiSetupMatchBitDepth
        let changesRoom = new.midiSetupMatchBitDepth && old.midiSetupDepthRoom != new.midiSetupDepthRoom
        if !old.midiSetupSwitcher || setsDepthNow || changesRoom { isPending = true }
    }

    /// Whether the track that plays is to be weighed by the choice, on evidence of `source` and with
    /// `remaining` seconds of it left. Nil is for a track Music gives no end for, such as a broadcast. It
    /// goes by the decoder's report: a reading of Music's panel can come minutes after the click, and would
    /// break into the track then.
    public func counts(for source: MIDISetupEvidenceSource, remaining: TimeInterval?) -> Bool {
        isPending && source == .decoder && (remaining.map { $0 >= Self.leftToTheNextTrack } ?? true)
    }

    /// Takes what came of a track that was weighed by the choice. It is done once the device is being set,
    /// or needs nothing, or cannot be set at all. It stays for a stream that Music dropped the track to,
    /// which leaves the device as it is, and for a moment in which RateCue cannot tell what Music plays to.
    public mutating func settle(by reason: MIDISetupSwitchReason) {
        switch reason {
        case .ready, .alreadyAligned, .unsupportedDevice, .unsupportedRate:
            isPending = false
        case .disabled, .unavailable, .wrongTrack, .wrongRate, .routeUnconfirmed, .tooLate, .streamDropped, .roomLater:
            break
        }
    }
}
