// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation

/// The calls `AudioHardware` makes to Core Audio, and the clock it holds a write's deadline against.
///
/// RateCue itself has `live` alone, which hands each call on to Core Audio as it comes. The other
/// value there can be is a test's: the bench of `Tests/RateCueTests/VirtualDAC` gives a made-up
/// device in its place, for the one task that runs a case, so that the code which finds the devices,
/// guards a write, makes it and reads it back is the code RateCue runs, with no device and no Music.
/// Nothing in the app sets it, and a call made outside such a task has `live`.
struct CoreAudioCalls: Sendable {
    /// `AudioObjectGetPropertyData`, without a qualifier.
    var getData: @Sendable (AudioObjectID, inout AudioObjectPropertyAddress, inout UInt32, UnsafeMutableRawPointer) -> OSStatus
    /// `AudioObjectGetPropertyDataSize`, without a qualifier.
    var getDataSize: @Sendable (AudioObjectID, inout AudioObjectPropertyAddress, inout UInt32) -> OSStatus
    /// `AudioObjectIsPropertySettable`.
    var isSettable: @Sendable (AudioObjectID, inout AudioObjectPropertyAddress, inout DarwinBoolean) -> OSStatus
    /// `AudioObjectSetPropertyData`, without a qualifier.
    var setData: @Sendable (AudioObjectID, inout AudioObjectPropertyAddress, UInt32, UnsafeRawPointer) -> OSStatus
    /// The seconds since the Mac started, as `ProcessInfo.systemUptime` gives them.
    var uptime: @Sendable () -> TimeInterval

    static let live = CoreAudioCalls(
        getData: { AudioObjectGetPropertyData($0, &$1, 0, nil, &$2, $3) },
        getDataSize: { AudioObjectGetPropertyDataSize($0, &$1, 0, nil, &$2) },
        isSettable: { AudioObjectIsPropertySettable($0, &$1, &$2) },
        setData: { AudioObjectSetPropertyData($0, &$1, 0, nil, $2, $3) },
        uptime: { ProcessInfo.processInfo.systemUptime }
    )

    @TaskLocal static var current = live
}
