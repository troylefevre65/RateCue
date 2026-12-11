// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Where RateCue reads Music's records: the system log itself, or the file the log helper keeps.
public enum MusicLogSource: Equatable, Sendable {
    case systemLog
    case helper(MusicLogHelper.Paths)
}

/// Why macOS's `log` tool would not hand over Music's records. The tool says why on standard error
/// and exits; without that text a refusal looks the same as a query that ran out of time.
public enum MusicLogAccess {
    /// macOS lets only a member of the `admin` group read the system log, with `log show` or `log stream`.
    public static let administratorNeeded =
        "macOS lets only an administrator account read the system log, and this account is not one."

    public static let menuTitle = "⚠ Formats Stay Estimates: This Account Is Not an Administrator…"
    public static let toolTip = "RateCue confirms a format from the records Music writes to the system log. "
        + "macOS lets only an administrator account read that log. Choose this to install RateCue's log "
        + "helper, which keeps this account as it is, or to see how to use an administrator account."

    /// Whether the account running this process is in the `admin` group.
    public static var accountIsAdministrator: Bool {
        // The reentrant lookup: this is asked from more than one thread.
        var user = passwd()
        var found: UnsafeMutablePointer<passwd>?
        var text = [CChar](repeating: 0, count: 4096)
        guard getpwuid_r(getuid(), &user, &text, text.count, &found) == 0, found != nil else { return true }
        var count: Int32 = 128
        var groups = [Int32](repeating: 0, count: Int(count))
        guard getgrouplist(user.pw_name, Int32(user.pw_gid), &groups, &count) >= 0 else { return true }
        return groups.prefix(Int(count)).contains(80)
    }

    /// An administrator account reads the log itself. Any other reads the helper's file when the
    /// helper is installed, and otherwise asks the log and is refused.
    public static func source(
        accountIsAdministrator: Bool = accountIsAdministrator, helper paths: MusicLogHelper.Paths = .system
    ) -> MusicLogSource {
        !accountIsAdministrator && MusicLogHelper.feedIsTrusted(paths: paths) ? .helper(paths) : .systemLog
    }

    /// The reason in what `log` wrote to standard error, or nil when it wrote nothing.
    /// `log stream` names the cause. `log show` says only that the store could not be opened, which is
    /// the administrator rule when the account is not one.
    public static func reason(errorOutput: String, accountIsAdministrator: Bool = accountIsAdministrator) -> String? {
        let lines = errorOutput.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        if lines.contains(where: { $0.localizedCaseInsensitiveContains("must be admin") }) {
            return administratorNeeded
        }
        if !accountIsAdministrator,
           lines.contains(where: { $0.localizedCaseInsensitiveContains("could not open local log store") }) {
            return administratorNeeded
        }
        let text = first.hasPrefix("log: ") ? String(first.dropFirst(5)) : first
        return "The log tool said: \(text.prefix(200))"
    }
}
