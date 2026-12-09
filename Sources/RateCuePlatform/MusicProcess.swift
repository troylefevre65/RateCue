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

/// One run of Music: its process identifier and the moment that process started. The system uses an
/// identifier again over time, so it takes both to say that a process is the one seen before.
public struct MusicProcessIdentity: Codable, Equatable, Sendable {
    public let processID: Int32
    /// When the process started, as the kernel gives it: seconds and microseconds since 1970.
    public let startSeconds: UInt64
    public let startMicroseconds: UInt64

    public init(processID: Int32, startSeconds: UInt64, startMicroseconds: UInt64) {
        self.processID = processID
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }

    /// The identity of `pid` now. Nil when it is not a live Music process or the kernel does not say
    /// when it started.
    public static func current(_ pid: pid_t) -> MusicProcessIdentity? {
        guard MusicProcessFollower.isMusic(pid) else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_start_tvsec > 0 else {
            return nil
        }
        return MusicProcessIdentity(
            processID: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec
        )
    }
}
