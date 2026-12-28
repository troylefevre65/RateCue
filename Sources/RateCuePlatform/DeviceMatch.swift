// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import RateCuePolicy

/// Whether the device Music plays to has the format of the track, which is what RateCue is there to
/// confirm. The menu's Status line says it of a streamed track, and `menu-status` gives it as a value and in
/// the same words.
///
/// A reader that compares the two formats itself cannot say it: they can differ with nothing wrong, while
/// RateCue holds the device at another format or leaves it there, and only RateCue knows when it does.
public struct DeviceMatch: Equatable, Sendable {
    public enum Answer: String, CaseIterable, Sendable {
        /// The device has the track's sample rate and, with Match Bit Depth on, its bit depth, or the one
        /// RateCue would choose where the device does not offer it. With Match Bit Depth off the listener
        /// has the device's bit depth in hand, and the rate alone is compared.
        case matches
        /// The device is at another format, and RateCue holds it there or leaves it there: see `Reason`.
        case onPurpose
        /// The device is at another format, and nothing RateCue does accounts for that. At a change of
        /// track it can be so for a moment.
        case differs
    }

    /// Why a device is at another format than the track's with nothing wrong.
    public enum Reason: CaseIterable, Sendable {
        /// It is set for the better stream Music set aside when it began the track in a lesser one.
        case setAside
        /// It was left as it was when Music dropped the track to a lossy stream.
        case dropped
        /// It has more bits than the track because Music changes the level of its tracks (`DepthRoom`).
        case room
    }

    public let answer: Answer
    /// The words on the menu's Status line.
    public let text: String

    /// Nil where RateCue does not say: with nothing playing, for a format that is not confirmed, and while
    /// Music is not known to play to `device` and to nothing else. `reason` counts only where the formats
    /// differ.
    public init?(
        display: FormatDisplay, device: OutputDevice?, route: [AudioObjectID]?, matchBitDepth: Bool, reason: Reason?
    ) {
        guard display.certainty.isConfirmed, let rate = display.format.rate,
              let device, let deviceRate = device.nominalRate, route == [device.objectID] else { return nil }
        let depthMatches = display.format.depth.map { depth in
            !matchBitDepth
                || device.physicalFormatPlan(rate: rate, sourceDepth: depth)
                    .map { $0.bitDepth == device.physicalFormat?.bitDepth } ?? true
        } ?? true
        guard deviceRate != rate || !depthMatches else {
            answer = .matches
            text = Self.words(track: display.format.depth, device: device.physicalFormat?.bitDepth)
            return
        }
        let format = FormatText.format(rate: deviceRate, depth: device.physicalFormat?.bitDepth)
        let track = display.text()
        answer = reason == nil ? .differs : .onPurpose
        text = switch reason {
        case .setAside: "Device is at \(format) for the stream Music set aside; track is \(track)"
        case .dropped: "Device was left at \(format); Music dropped the track to \(track)"
        case .room: "Device is at \(format), with room for Music's changes of level; track is \(track)"
        case nil: "Device is at \(format); track is \(track)"
        }
    }

    /// What is said of a device at the track's sample rate that RateCue has nothing to change on. Only one with the
    /// track's own bit depth has the track's format. Another can be all that the device offers, or the
    /// listener's choice with Match Bit Depth off, and up to 0.11.4 it was said to match all the same: for a 24-bit
    /// track on a device with 16 bits, that was not so. A lossy track has no bit depth to have.
    private static func words(track: Int?, device: Int?) -> String {
        guard let track, track != device else { return "Device matches the track format" }
        guard let device else { return "Device has the track's sample rate; its bit depth is not known" }
        return "Device has the track's sample rate, with \(device) bits for the track's \(track)"
    }
}
