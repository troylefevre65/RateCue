// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Follows the Music process across lookups that come back empty for a moment while it is still running.
///
/// The running-application lookup has been observed to return nothing for one pass with Music playing.
/// Treating that as Music quitting discards the playback context, and the format evidence with it.
public struct MusicProcessFollower: Sendable {
    public private(set) var processID: pid_t?
    /// How many lookups in a row were answered from the process already being followed.
    public private(set) var consecutiveFallbacks = 0

    public init() {}

    public mutating func resolve(lookup: pid_t?, isMusic: (pid_t) -> Bool = MusicProcessFollower.isMusic) -> pid_t? {
        if let lookup {
            processID = lookup
            consecutiveFallbacks = 0
            return lookup
        }
        if let processID, isMusic(processID) {
            consecutiveFallbacks += 1
            return processID
        }
        processID = nil
        consecutiveFallbacks = 0
        return nil
    }

    /// True while `pid` is a live process running Music's executable. Asks the kernel, not LaunchServices.
    public static func isMusic(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &buffer, UInt32(buffer.count)))
        guard length > 0, length <= buffer.count else { return false }
        return String(decoding: buffer[..<length], as: UTF8.self).hasSuffix("/Music.app/Contents/MacOS/Music")
    }
}
