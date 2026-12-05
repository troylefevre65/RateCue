// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Presentation Mode keeps the display awake while Music is playing, which also keeps the screen saver
/// from starting and the screen from locking itself. It changes nothing about what RateCue reads or writes.
public enum PresentationMode {
    /// How long after Music was last seen playing the display is still kept awake. It covers a track
    /// change, a short pause and a reading of Music that failed, none of which should let the screen
    /// saver in.
    public static let gracePeriod: TimeInterval = 60

    /// The reason shown beside the assertion in `pmset -g assertions`.
    public static let reason = "RateCue Presentation Mode: Music is playing"

    public static func keepsDisplayAwake(
        enabled: Bool, playing: Bool, lastPlayingAt: TimeInterval?, now: TimeInterval
    ) -> Bool {
        guard enabled else { return false }
        if playing { return true }
        guard let lastPlayingAt, now >= lastPlayingAt else { return false }
        return now - lastPlayingAt < gracePeriod
    }

    public static func logLine(keepingAwake: Bool) -> String {
        keepingAwake
            ? "Presentation Mode: keeping the display awake while Music plays."
            : "Presentation Mode: no longer keeping the display awake."
    }
}

/// Holds the system's assertion against idle display sleep. One instance holds at most one.
public final class DisplayWake {
    private var activity: NSObjectProtocol?
    private let reason: String

    public init(reason: String = PresentationMode.reason) {
        self.reason = reason
    }

    public var isHeld: Bool { activity != nil }

    /// Takes or releases the assertion. Returns true when that changed anything.
    @discardableResult
    public func hold(_ held: Bool) -> Bool {
        if held, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: reason)
            return true
        }
        if !held, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
            return true
        }
        return false
    }

    deinit {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
    }
}
