// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The bit depth a device is given for a track whose level Music changes.
///
/// Music multiplies every sample of a track that it turns down or up, by Sound Check (`MusicLevel`) or by
/// its volume slider (`MusicVolume`), and what comes of it is rounded to the depth the device is set to. On
/// a device at 16 bits that comes off a 16-bit track itself: a bit and a half of it at the lowest level
/// seen. At 24 bits there are eight bits of room below such a track, and nothing it has is rounded away.
/// So with Match Bit Depth on, a track like that gives the device no fewer than 24 bits.
///
/// A device is silent for most of a second while it changes format, which is worse than the rounding. So
/// this never costs a break inside a track, and it spares some between two:
///
/// - The device is given the room along with a change that is due anyway, or ahead of a track that has not
///   begun. While a track plays it is not changed for this alone.
/// - Once it has the room it keeps it, for every track at the same rate, until another change is due. Music
///   sets the level of most tracks only as they begin, and a track whose level it leaves alone loses
///   nothing at a greater depth.
public struct DepthRoom: Equatable, Sendable {
    /// The fewest bits of a device that has the room.
    public static let bitDepth = 24

    /// Whether Music changes the level of the track that the device is wanted for.
    public var isNeeded = false
    /// The format in which the device was given the room.
    private var given: Given?

    private struct Given: Equatable, Sendable {
        let device: String
        let rate: Int
        let bitDepth: Int
    }

    public init() {}

    /// What the explanations of Music's level and of its volume say of it.
    static let explanation = "With Match Bit Depth on, MIDI Setup Switcher gives the device at least \(bitDepth) bits for "
        + "such a track, so that the rounding stays below what a 16-bit recording holds."

    /// Whether Music changes the samples of a track it plays at this level, with its volume slider there.
    /// What is not known is taken for unchanged.
    public static func isNeeded(level: Double?, volume: Int?) -> Bool {
        MusicLevel.isChanged(level) || MusicVolume.isReduced(volume)
    }

    /// The bit depth to give the device for a track of `depth` bits.
    func depth(for depth: Int) -> Int { isNeeded ? max(depth, Self.bitDepth) : depth }

    /// True while the device is at the format in which it was given the room. Once something else has set
    /// it to another one, it has the room no more.
    public func isGiven(to device: OutputDevice) -> Bool {
        guard let given, let format = device.physicalFormat else { return false }
        return given == Given(device: device.uid, rate: format.rate, bitDepth: format.bitDepth)
    }

    /// Whether a device at `bitDepth` is left there for a track that would be given `planned` bits.
    func leaves(_ device: OutputDevice, at bitDepth: Int, for planned: Int) -> Bool {
        bitDepth > planned && (isNeeded || isGiven(to: device))
    }

    /// Takes what was decided for the track. A write that turns out not to have been made does no harm:
    /// the device is then not at the format it is remembered by.
    public mutating func note(_ decision: MIDISetupSwitchDecision, on device: OutputDevice) {
        switch decision.reason {
        case .ready:
            given = nil
            if isNeeded, let request = decision.request, let depth = request.depth, depth >= Self.bitDepth {
                given = Given(device: device.uid, rate: request.rate, bitDepth: depth)
            }
        case .alreadyAligned:
            // A track with no depth of its own is aligned at any depth, and a device at 16 bits has no room.
            if isNeeded, let format = device.physicalFormat, format.bitDepth >= Self.bitDepth {
                given = Given(device: device.uid, rate: format.rate, bitDepth: format.bitDepth)
            }
        default:
            break
        }
    }

    /// What the session log adds to a format of the device that has more bits than the track gives it by
    /// itself. Empty for every other. `deviceDepth` is the depth the device has, or is about to be given.
    public static func logNote(
        trackDepth: Int?, rate: Int, device: OutputDevice, deviceDepth: Int?, matchBitDepth: Bool
    ) -> String {
        guard matchBitDepth, let trackDepth, let deviceDepth,
              let own = device.physicalFormatPlan(rate: rate, sourceDepth: trackDepth), deviceDepth > own.bitDepth
        else { return "" }
        return " (the track is \(trackDepth)-bit; the rest is room for Music's changes of level)"
    }
}
