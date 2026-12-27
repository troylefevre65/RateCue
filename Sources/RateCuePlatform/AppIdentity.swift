// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation

/// The app's bundle identifier. It is also the preferences domain, the prefix of the request
/// notification, and what a reader of the `menu-status` snapshot checks the writing process against.
/// `Packaging/Info.plist` carries the same value, and a test compares the two.
public enum AppIdentity {
    public static let bundleIdentifier = "org.ratecue.RateCue"

    /// The identifier of every build before 0.5.0. It is used for one thing: the preferences saved
    /// under it are copied, once, into the current domain.
    public static let earlierBundleIdentifier = "org.damon.BitStreamManager"

    /// Whether `pid` is the menu app, running, for a reader of its snapshot.
    ///
    /// macOS's list of running applications has it by its identifier. That list has left RateCue out for a moment that ran all
    /// the while, and `menu-status` then said that it did not run. So where the list has nobody at that number, the kernel is
    /// asked what the process runs. An application of another name there is not RateCue, and nobody else is asked.
    public static func isMenuApp(
        _ pid: pid_t,
        listed: (pid_t) -> String? = { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier },
        runs: (pid_t, String) -> Bool = RunningProgram.runs
    ) -> Bool {
        if let identifier = listed(pid) { return identifier == bundleIdentifier }
        return runs(pid, "/RateCue.app/Contents/MacOS/RateCue")
    }
}
