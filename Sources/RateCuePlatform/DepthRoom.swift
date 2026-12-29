// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RateCuePolicy

/// The bit depth a device is given for a track whose level Music changes. It is an option, and off by
/// default (`RateCueSettings.midiSetupDepthRoom`).
///
/// RateCue is there to confirm that a device has the format of the track it plays. So by itself it gives a
/// device each track's own depth, whatever Music does to the track's level. This is for a listener who
/// would rather have the bits.
///
/// Music multiplies every sample of a track that it turns down or up, by Sound Check (`MusicLevel`) or by
/// its volume slider (`MusicVolume`). What comes of it may need more precision than the recording's bit
/// depth has. So with this and Match Bit Depth on, a track like that gives the device no fewer than 24 bits,
/// to reduce the risk of losing some. That is a reason and not a finding. By arithmetic a 16-bit track on a
/// device at 16 bits is short of 1.7 bits at the lowest level seen, and at 24 bits it has eight to spare.
/// Nobody has captured what reaches a device, how Music rounds is not known, and what is said of the option
/// anywhere keeps to that (`LevelBits`).
///
/// A device is silent for a moment while it changes format. That was measured, and the loss was not. So a
/// track is not broken into to give the room:
///
/// - The device is given the room along with a change that is due anyway, or ahead of a track that has not
///   begun. While a track plays it is not changed for this alone, but for the moment in which the listener
///   turns the option on or off: that is a request, and is done at once (`ListenersChoice`).
/// - A track whose level Music is known to leave alone has its own depth, as it has without the option. The
///   bits would do nothing for it, and the device would not be at the format that is confirmed. Music's log
///   has the level before the track is heard. Between two tracks that is early enough to set the device
///   before the second begins. After a skip it is not, and the device changes in that track's first moment.
/// - While the level of a track is not known, a device that has the room keeps it.
public struct DepthRoom: Equatable, Sendable {
    /// The fewest bits of a device that has the room.
    public static let bitDepth = 24
    /// The option's name in the menu.
    public static let optionTitle = "At Least \(bitDepth) Bits When Music Changes the Level"

    /// Whether the option is on and Music changes the level of the track that the device is wanted for.
    public internal(set) var isNeeded = false
    /// Whether the option is on and Music is known to leave the samples of that track alone. The device then
    /// has the track's own depth, and does not keep the room it was given before.
    public internal(set) var isLeftAlone = false
    /// The item Music was last known to change. It has the room to its end, also when Music leaves its level
    /// alone from some moment on, as it does once a track is put next.
    private var changedItem: String?
    /// The format in which the device was given the room.
    public private(set) var given: Given?

    /// RateCue keeps this for its next run, which finds the device as this one left it. A device that is still
    /// at that format has the room, and a track that is playing then is not broken into to take it back.
    public struct Given: Codable, Equatable, Sendable {
        let device: String
        let rate: Int
        let bitDepth: Int

        private static let key = "midiSetupDepthRoomGiven"

        public static func kept(in defaults: UserDefaults) -> Given? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Given.self, from: $0) }
        }

        public static func keep(_ given: Given?, in defaults: UserDefaults) {
            guard let data = given.flatMap({ try? JSONEncoder().encode($0) }) else {
                return defaults.removeObject(forKey: key)
            }
            defaults.set(data, forKey: key)
        }
    }

    /// `given` is what the run before kept.
    public init(given: Given? = nil) { self.given = given }

    /// What the explanations of Music's level and of its volume say of it.
    static let explanation = "\(optionTitle), an option under MIDI Setup Switcher that is off by default, selects at "
        + "least \(bitDepth)-bit output for such a track when available, to reduce the risk of losing precision. The "
        + "device is then not at the track's own bit depth."

    /// Takes what Music does to the track that the device is wanted for: the level it plays it at, and where
    /// its volume slider stands. `item` is Music's tag for the track. While the level is not known, it is
    /// taken to go on as it was with the track `before`. That can give a device the room, and never takes it
    /// away. With the option off nothing is needed, and a device that was given the room before does not
    /// keep it.
    public mutating func weigh(item: String?, level: Double?, before: Double? = nil, volume: Int?, isOn: Bool) {
        let known = MusicLevel.reading(level)
        isNeeded = isOn && (MusicLevel.isChanged(known ?? before) || MusicVolume.isReduced(volume))
        if let item, MusicLevel.isChanged(known) || MusicVolume.isReduced(volume) { changedItem = item }
        isLeftAlone = isOn && !isNeeded && known != nil && MusicVolume.reading(volume) != nil
            && item != nil && item != changedItem
        if !isOn { given = nil }
    }

    /// The bit depth to give the device for a track of `depth` bits.
    func depth(for depth: Int) -> Int { isNeeded ? max(depth, Self.bitDepth) : depth }

    /// True while the device is at the format in which it was given the room. Once something else has set
    /// it to another one, it has the room no more.
    public func isGiven(to device: OutputDevice) -> Bool {
        guard let given, let format = device.physicalFormat else { return false }
        return given == Given(device: device.uid, rate: format.rate, bitDepth: format.bitDepth)
    }

    /// Whether it is for the room, and for nothing else, that `device` is not at the format of the track:
    /// it has the track's rate, and more bits than the track would be given by itself. The menu and
    /// `menu-status` say so, because such a device is a mismatch otherwise (`DeviceMatch`).
    public func explains(_ device: OutputDevice?, for track: Format) -> Bool {
        guard let device, let rate = track.rate, let depth = track.depth, device.nominalRate == rate,
              let bits = device.physicalFormat?.bitDepth,
              let own = device.physicalFormatPlan(rate: rate, sourceDepth: depth) else { return false }
        return bits > own.bitDepth && isGiven(to: device)
    }

    /// Whether a device at `bitDepth` is left there for a track that would be given `planned` bits.
    func leaves(_ device: OutputDevice, at bitDepth: Int, for planned: Int) -> Bool {
        bitDepth > planned && (isNeeded || (isGiven(to: device) && !isLeftAlone))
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

    /// Takes the room back that the device had before it was set for a track that does not come. It gets its
    /// format back, and has it for the same reason as before.
    public mutating func giveBack(_ given: Given?) { self.given = given }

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
