// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The app's bundle identifier. It is also the preferences domain, the prefix of the request
/// notification, and what a reader of the `menu-status` snapshot checks the writing process against.
/// `Packaging/Info.plist` carries the same value, and a test compares the two.
public enum AppIdentity {
    public static let bundleIdentifier = "org.ratecue.RateCue"

    /// The identifier of every build before 0.5.0. It is used for one thing: the preferences saved
    /// under it are copied, once, into the current domain.
    public static let earlierBundleIdentifier = "org.damon.BitStreamManager"
}
