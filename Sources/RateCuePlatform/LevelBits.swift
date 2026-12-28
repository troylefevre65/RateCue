// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// How many of a track's bits get through to the device, as Music's level leaves them (`MusicLevel`).
///
/// This is arithmetic, and the explanation says so. Nothing was captured, and how Music rounds is not known.
/// Music multiplies every sample, and the products have to fit the depth the device is set to. So every 6 dB
/// that a track is turned down cost it one of the device's bits. A device with more bits than the track has
/// room for that: at 24 bits, a 16-bit track can be turned down by 48 dB before it is short of any of its
/// own. A track that Music leaves alone or turns up loses none that the device has.
///
/// RateCue Remote works it out by the same rule from the level in whole percent. The levels that turn a track
/// down lie a quarter of a decibel apart, and the nearest of those is taken, so down to 25% both have the same
/// number. Below that two of them can share one percent, and the remotes can be a tenth of a bit off. The
/// lowest level seen is 32%.
public struct LevelBits: Equatable, Sendable {
    /// How much a track has to be turned down to cost it one bit, in dB: half the size.
    static let decibelsPerBit = 20 * log10(2.0)

    /// The bits that get through, with one decimal: no more than the track has.
    public let kept: Double
    /// The bits of the track, and those of the device.
    public let track: Int
    public let device: Int

    /// Nil only where it is not known: the level, or the bits of the device or of the track, of which a lossy
    /// one has none. With Music's own volume below 100% more is taken off, and nobody has its rule. And where
    /// RateCue does not say how the device stands, or says that it differs, as for a moment at a change of
    /// track, its bits are not the ones the track plays with. So a reader can take a number for what is so,
    /// all of the track's bits included, and nothing for "not known".
    public init?(level: Double?, volume: Int?, track: Int?, device: Int?, match: DeviceMatch.Answer?) {
        guard let level = MusicLevel.reading(level), volume == MusicVolume.full, let track, let device,
              match == .matches || match == .onPurpose
        else { return nil }
        let down = max(0, (-20 * log10(level) * 4).rounded() / 4)
        let left = max(0, Double(device) - down / Self.decibelsPerBit)
        kept = (min(Double(track), left) * 10).rounded() / 10
        self.track = track
        self.device = device
    }

    /// Whether the track loses any of its bits, by a tenth of one or more.
    public var isLess: Bool { kept < Double(track) }

    /// `14.3 of 16`.
    public var text: String {
        String(format: "%.1f of %d", locale: Locale(identifier: "en_US_POSIX"), kept, track)
    }

    /// What the explanation of Music's level says of it.
    var sentence: String {
        isLess
            ? "By arithmetic, not by a measurement, \(String(text.prefix { $0 != " " })) of this track's \(track) "
                + "bits get through to the device."
            : "The device has \(device) bits now, which by arithmetic is room for all \(track) of this track's."
    }
}
