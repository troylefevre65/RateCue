// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Why macOS's `log` tool would not hand over Music's records. The tool says why on standard error
/// and exits; without that text a refusal looks the same as a query that ran out of time.
public enum MusicLogAccess {
    /// macOS lets only a member of the `admin` group read the system log, with `log show` or `log stream`.
    public static let administratorNeeded =
        "macOS lets only an administrator account read the system log, and this account is not one."

    public static let menuTitle = "⚠ Formats Stay Estimates: This Account Is Not an Administrator"
    public static let toolTip = "RateCue confirms a format from the records Music writes to the system log. "
        + "macOS lets only an administrator account read that log. An administrator can turn on "
        + "“Allow this user to administer this computer” for this account in System Settings → "
        + "Users & Groups; then log out, log in and open RateCue again."

    /// Whether the account running this process is in the `admin` group.
    public static var accountIsAdministrator: Bool {
        guard let user = getpwuid(getuid()) else { return true }
        var count: Int32 = 128
        var groups = [Int32](repeating: 0, count: Int(count))
        guard getgrouplist(user.pointee.pw_name, Int32(user.pointee.pw_gid), &groups, &count) >= 0 else {
            return true
        }
        return groups.prefix(Int(count)).contains(80)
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
