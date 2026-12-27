// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// What the kernel says a process runs. It is asked where macOS's list of running applications has nobody, since that list has
/// left out a program for a moment that ran all the while: Music, and RateCue itself.
public enum RunningProgram {
    /// True while `pid` is a live process whose executable's path ends in `end`, such as `/Music.app/Contents/MacOS/Music`.
    public static func runs(_ pid: pid_t, _ end: String) -> Bool {
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = Int(proc_pidpath(pid, &path, UInt32(path.count)))
        guard length > 0 else { return false }
        return String(decoding: path.prefix(length), as: UTF8.self).hasSuffix(end)
    }
}
