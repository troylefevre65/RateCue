// SPDX-License-Identifier: GPL-3.0-only
import CoreServices
import Foundation

/// Music's own volume control: the application's `sound volume` in its scripting dictionary, 0 to 100.
/// It is a digital control, separate from the Mac's volume and from any volume control on the device:
/// below 100 it makes the samples smaller. RateCue reads it, and warns when it is below full scale only
/// while RateCue is set to change the device's format: until then RateCue only shows the track's format,
/// which the volume does not alter. It never changes it.
public enum MusicVolume {
    /// Full scale: the one setting at which this control leaves the samples alone.
    public static let full = 100
    /// How often the running app asks Music for it. The control is moved by hand, so this is soon enough.
    public static let readInterval: TimeInterval = 2
    /// The longest a read is put off for a track change, when Music's answers are wanted for the format.
    public static let longestDeferral: TimeInterval = 8
    /// How long a reading stands after Music last gave one. Longer than any deferral.
    public static let staleAfter: TimeInterval = 15

    /// What Music gave, when it is a value the property can hold. Anything else is no reading.
    public static func reading(_ raw: Int?) -> Int? {
        raw.flatMap { (0...full).contains($0) ? $0 : nil }
    }

    /// What Music's reply holds, when it is a whole number the property can hold. A reply that is not
    /// a number is no reading, and is never taken for a volume of zero.
    static func reading(from reply: NSAppleEventDescriptor) -> Int? {
        reply.coerce(toDescriptorType: typeSInt32).flatMap { reading(Int($0.int32Value)) }
    }

    /// True when the volume is known and below full.
    public static func isReduced(_ volume: Int?) -> Bool {
        reading(volume).map { $0 < full } ?? false
    }

    /// Whether to ask Music now. `lastAsked` and `now` are on one clock. Around a track change the read
    /// waits, but not for longer than `longestDeferral`.
    public static func shouldRead(now: TimeInterval, lastAsked: TimeInterval, trackChangeNear: Bool) -> Bool {
        let waited = now - lastAsked
        return waited >= readInterval && (!trackChangeNear || waited >= longestDeferral)
    }

    /// Whether RateCue warns of it: below full scale, and only while RateCue is set to change the device's
    /// format.
    public static func warns(_ volume: Int?, rateCueSwitches: Bool) -> Bool {
        rateCueSwitches && isReduced(volume)
    }

    /// The line in the menu. Nil at full scale, when the volume is not known, and while RateCue only
    /// shows the format.
    public static func menuTitle(for volume: Int?, rateCueSwitches: Bool) -> String? {
        guard warns(volume, rateCueSwitches: rateCueSwitches), let volume else { return nil }
        return "⚠ Music's Digital Volume Is at \(volume)%…"
    }

    /// What the menu line shows when the pointer rests on it: why full scale matters to the sound.
    public static let toolTip = "A digital volume control turns music down by making every sample smaller. "
        + "The smaller samples may need more precision than the recording's bit depth, so the quietest detail can "
        + "be lost, and the music sits closer to the DAC's own noise. At full scale, 100%, Music's control leaves "
        + "the samples alone. That is louder: turn your DAC or amplifier down first, and set the level there."

    /// What the menu line explains. Nil at full scale, when the volume is not known, and while RateCue
    /// only shows the format.
    public static func warning(for volume: Int?, rateCueSwitches: Bool) -> (title: String, detail: String)? {
        guard warns(volume, rateCueSwitches: rateCueSwitches), let volume else { return nil }
        return ("Music's digital volume is at \(volume)%", """
            Music has its own volume control, separate from the Mac's volume, and it is below full scale. It is a digital control: Music turns the audio down by making every sample smaller, before the audio reaches your output device. The rate and bit depth RateCue shows are still the track's, but the device is sent a quieter copy of the track and not the samples Music decoded.

            Why full scale matters: the smaller samples may need more precision than the recording's bit depth. On a device set to that depth the quietest detail can be lost, and the music sits closer to the DAC's own noise. Only at full scale does this control leave the samples alone. \(DepthRoom.explanation)

            Before you change it, pause the music and turn your DAC or amplifier down: full scale is louder, and it is so at once. Then set the slider in Music's window to full, play, and set the listening level on your DAC or amplifier. If nothing after Music has a volume control of its own, leave the slider where the music is comfortable. RateCue does not change Music's volume.
            """)
    }

    /// A line for the session log when the volume goes below full scale or returns to it. A change from
    /// one reduced volume to another has no line: the menu, the snapshot and Copy Diagnostics give the value.
    public static func logLine(from previous: Int?, to current: Int?) -> String? {
        switch (isReduced(previous), isReduced(current)) {
        case (false, true):
            "Music's digital volume is at \(current ?? 0)%, below full scale. Music turns the audio down before it reaches the output device."
        case (true, false) where current == full:
            "Music's digital volume is back at full scale."
        default:
            nil
        }
    }

    /// The value for the line in Copy Diagnostics.
    public static func diagnosticsText(_ volume: Int?) -> String {
        guard let volume = reading(volume) else { return "not read" }
        return volume < full ? "\(volume)%, below full scale" : "\(volume)%, full scale"
    }
}
