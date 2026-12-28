// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation

/// What a made-up device can do and how it behaves. The profiles are fictional: none of them is a product, and
/// what passes on them says nothing of one.
struct DeviceProfile: Sendable {
    struct Stream: Sendable {
        /// The bit depths the stream takes at each rate.
        var depths: [Int: [Int]]
        var channels = 2
        var isMixable = true
        /// Further entries that the stream advertises and that RateCue has to leave alone.
        var others: [Offered] = []
    }

    /// One advertised entry that is not of the stream's own channels and mixing mode, or no integer format.
    struct Offered: Sendable, Equatable {
        var rate: Int
        var depth: Int
        var channels = 2
        var isMixable = true
        var isFloat = false
    }

    /// What Core Audio answers about the device while it changes its format.
    enum WhileChanging: String, Sendable {
        /// The format it had.
        case former
        /// Nothing.
        case nothing
        /// The new format, but only once the device is there: the question itself takes that long.
        case waits
    }

    var name: String
    var transport: UInt32 = kAudioDeviceTransportTypeUSB
    var streams: [Stream]
    /// Rates the device lists beyond those its streams have depths for, for a device with no depth to set.
    var furtherRates: [Int] = []
    /// From a write that was taken to the device having the format.
    var changeTime: TimeInterval
    var whileChanging = WhileChanging.former
    /// How long after a change each notification of it comes, in turn and from the start again. Nil: it does
    /// not come at all.
    var notificationDelays: [TimeInterval?] = [0]
    var isRateSettable = true
    var isFormatSettable = true
    /// Once the interface has its format, how long what follows it takes to lock to it. Core Audio says nothing
    /// of this, and neither can RateCue: it is reported beside the result and never changes one.
    var relockTime: TimeInterval = 0

    var rates: [Int] { Set(streams.flatMap(\.depths.keys) + furtherRates).sorted() }
}

extension DeviceProfile {
    private static func both(_ rates: Int..., depths: [Int] = [16, 24]) -> [Int: [Int]] {
        Dictionary(uniqueKeysWithValues: rates.map { ($0, depths) })
    }

    static let a = DeviceProfile(
        name: "A", streams: [.init(depths: both(44_100, 48_000, 88_200, 96_000, 176_400, 192_000))], changeTime: 0.15
    )
    static let b = DeviceProfile(
        name: "B", streams: [.init(depths: both(44_100, 48_000, 96_000, depths: [24]))], changeTime: 0.8,
        whileChanging: .nothing, notificationDelays: [0, 0.9, 0.05, 2.4], relockTime: 1.2
    )
    static let c = DeviceProfile(
        name: "C", streams: [
            .init(depths: both(44_100, 48_000, 88_200, 96_000)), .init(depths: both(44_100, 48_000, 88_200, 96_000))
        ], changeTime: 0.3, notificationDelays: [0.02]
    )
    static let perRate = DeviceProfile(
        name: "Per-rate", streams: [.init(depths: [44_100: [16, 24], 48_000: [16, 24], 96_000: [24], 192_000: [24]])],
        changeTime: 0.25
    )

    /// Profile A on Thunderbolt.
    static let thunderbolt = a.named("A on Thunderbolt") { $0.transport = kAudioDeviceTransportTypeThunderbolt }
    /// One rate, and nothing to set.
    static let fixedRate = DeviceProfile(
        name: "Fixed rate", streams: [.init(depths: [48_000: [24]])], changeTime: 0.15, isRateSettable: false,
        isFormatSettable: false
    )
    /// The rate can be set and the stream's format cannot.
    static let rateOnly = a.named("Rate only") { $0.isFormatSettable = false }
    /// Depths in 16 and 32 bits: a 24-bit track is given 32.
    static let wide = a.named("Wide containers") { profile in
        profile.streams[0].depths = profile.streams[0].depths.mapValues { _ in [16, 32] }
    }
    /// Nothing over 16 bits.
    static let narrow = a.named("16 bits only") { profile in
        profile.streams[0].depths = profile.streams[0].depths.mapValues { _ in [16] }
    }
    /// 24 bits only in eight channels, in a mode that does not mix, or as numbers with a point. RateCue is
    /// to change neither the channels nor the mode for a depth.
    static let otherModes = a.named("24 bits in other modes") { profile in
        profile.streams[0].depths = profile.streams[0].depths.mapValues { _ in [16] }
        profile.streams[0].others = [44_100, 96_000].flatMap { rate in
            [
                Offered(rate: rate, depth: 24, channels: 8), Offered(rate: rate, depth: 24, isMixable: false),
                Offered(rate: rate, depth: 32, isFloat: true)
            ]
        }
    }
    /// HDMI and the like: a screen with sound, which RateCue does not set.
    static let monitor = a.named("Monitor") { $0.transport = kAudioDeviceTransportTypeHDMI }
    /// Core Audio's answer waits for the device.
    static let slowAnswer = a.named("Slow answer") {
        $0.changeTime = 0.57
        $0.whileChanging = .waits
    }
    /// No notification ever comes.
    static let silent = a.named("No notifications") { $0.notificationDelays = [nil] }

    static let all: [DeviceProfile] = [
        a, b, c, perRate, thunderbolt, fixedRate, rateOnly, wide, narrow, otherModes, monitor, slowAnswer, silent
    ]

    func named(_ name: String, _ change: (inout DeviceProfile) -> Void) -> DeviceProfile {
        var profile = self
        profile.name = name
        change(&profile)
        return profile
    }
}
