// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// How a track was mastered: how loud it was made, and what that left of its peaks.
///
/// No sample can be larger than full scale. To make a master louder than it comes out by itself, its peaks
/// are pressed down as a rule, and the rest is brought up to them. What is pressed out is not in the file,
/// so no sample rate, no bit depth and no turning down gives it back. Records were made louder and louder
/// that way for years, and that race has a name: the loudness war.
///
/// The numbers are Music's own. Core Audio logs what Music holds of a track just before the level that Music
/// gives it (`MusicLevel`), and `MusicLevelTracker` ties both to an item. RateCue measures nothing, and this
/// reaches nothing but the display: no format, no color and no device is changed by it. Nor do the numbers
/// say how they came about: a steady sound has small peaks by nature. The words keep to that. They say what
/// Music has of this track, and what a loud master costs as a rule.
public struct TrackMaster: Equatable, Sendable {
    /// From this loudness on RateCue speaks of the loudness war. It is 7 dB louder than what Music brings the
    /// tracks of a station to. RateCue Remote has the same line, as a level of 45%.
    public static let loud = -9.0
    /// With its peaks this far above its loudness, in dB, RateCue calls a master dynamic...
    public static let dynamic = 14.0
    /// ...if they also stand this far above its loudest passage. A track with quiet passages has a low average
    /// and can be pressed flat wherever it is loud.
    public static let dynamicPassage = 8.0
    /// What Music brings the tracks of a station to, in LUFS.
    static let stationLoudness = -16.0
    /// What the loudness of a track can be. The standard counts nothing below -70 LUFS, no track reaches 0,
    /// and a 0 can stand for one that was not measured.
    public static let loudnessRange = -70.0 ..< 0.0
    /// What a peak can be, in dB from full scale. The highest seen is 2.6.
    public static let truePeakRange = -70.0 ... 12.0
    /// What the loudest passage can be. It can go a little over 0. The loudest seen is -2.5.
    public static let passageRange = -70.0 ... 6.0

    /// How loud the track is on average, over the whole of it, in LUFS (ITU-R BS.1770).
    public let loudness: Double
    /// The highest peak, those between two samples included, in dB from full scale: above 0 it is over it.
    /// Nil when Music holds none.
    public let truePeak: Double?
    /// How loud the loudest three seconds are, in LUFS (EBU R 128, short-term). The average counts the quiet
    /// passages as well, so this shows better what is left of the peaks where the track is at its loudest.
    /// Nil when Music holds none.
    public let loudestPassage: Double?

    /// Nil when there is no number a loudness can be.
    public init?(loudness: Double?, truePeak: Double?, loudestPassage: Double? = nil) {
        guard let loudness, Self.loudnessRange.contains(loudness) else { return nil }
        self.loudness = loudness
        self.truePeak = truePeak.flatMap { Self.truePeakRange.contains($0) ? $0 : nil }
        self.loudestPassage = loudestPassage.flatMap { Self.passageRange.contains($0) ? $0 : nil }
    }

    public enum Kind: Equatable, Sendable {
        /// Made so loud that RateCue speaks of the loudness war.
        case loud
        /// Its peaks stand far above its average, and above its loudest passage as well.
        case dynamic
        case other
    }

    public var kind: Kind {
        if loudness >= Self.loud { return .loud }
        guard let peaksAbove, Self.reaches(peaksAbove, Self.dynamic) else { return .other }
        if let peaksAbovePassage, !Self.reaches(peaksAbovePassage, Self.dynamicPassage) { return .other }
        return .dynamic
    }

    /// Music's peaks lie 1/32 dB apart, so one can stand 13.97 dB above the average. That is shown as 14.0, and
    /// what is shown is what counts. RateCue Remote goes by the same.
    private static func reaches(_ distance: Double, _ limit: Double) -> Bool { tenths(distance) >= tenths(limit) }

    /// In tenths, with a half rounded away from zero.
    private static func tenths(_ value: Double) -> Int { Int((value * 10).rounded()) }

    /// How far the highest peak stands above the loudness, in dB. The louder a master is made, the smaller
    /// it is.
    public var peaksAbove: Double? { truePeak.map { $0 - loudness } }

    /// How far it stands above the loudest three seconds. Nil when one of the two is not known.
    public var peaksAbovePassage: Double? {
        guard let truePeak, let loudestPassage else { return nil }
        return truePeak - loudestPassage
    }

    // MARK: - In words

    /// One decimal, with a half rounded away from zero, and a minus where it is one.
    static func decimal(_ value: Double) -> String {
        let rounded = Double(tenths(value)) / 10
        let text = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), abs(rounded))
        return rounded < 0 ? "\u{2212}\(text)" : text
    }

    private var loudnessText: String { "\(Self.decimal(loudness)) LUFS" }

    /// `0.8 dB over full scale`, `0.4 dB under full scale` or `at full scale`.
    private static func fromFullScale(_ peak: Double) -> String {
        let text = decimal(abs(peak))
        return text == "0.0" ? "at full scale" : "\(text) dB \(peak > 0 ? "over" : "under") full scale"
    }

    /// The line in the menu.
    public var menuTitle: String {
        let peaks = peaksAbove.map {
            ", Peaks \(kind == .loud ? "Only " : "")\(Self.decimal($0)) dB Above Its Average"
        } ?? ""
        let title = switch kind {
        case .loud: "Loudness War: "
        case .dynamic: "Dynamic Master: "
        case .other: "Mastered at "
        }
        return title + loudnessText + peaks + "…"
    }

    /// What the menu line shows when the pointer rests on it.
    public static let toolTip = "How loud this track was mastered, as an average over the whole of it, and how far "
        + "its highest peak stands above that. As a rule, the louder a master is made, the more its peaks are "
        + "pressed down, and no sample rate and no bit depth gives back what that takes. The numbers are Music's own."

    /// What the menu line explains.
    public var explanation: (title: String, detail: String) {
        let title = switch kind {
        case .loud: "Loudness war: mastered at \(loudnessText)"
        case .dynamic: "Dynamic master: \(loudnessText)"
        case .other: "Mastered at \(loudnessText)"
        }
        let louder = kind == .loud
            ? " That is \(Self.decimal(loudness - Self.stationLoudness)) dB louder than the "
                + "\u{2212}16 LUFS to which Music brings the tracks of a station."
            : ""
        let peaks = truePeak.map { peak in
            " Its highest peak stands \(kind == .loud ? "only " : "")\(Self.decimal(peak - loudness)) dB above "
                + "that average" + (peak > 0.05
                    ? ", and goes \(Self.decimal(peak)) dB over full scale between two samples."
                    : ", \(Self.fromFullScale(peak)).")
        } ?? ""
        let passage = loudestPassage.map { passage in
            " In its loudest three seconds it is at \(Self.decimal(passage)) LUFS"
                + (peaksAbovePassage.map {
                    ", with \(kind == .loud ? "only " : "")\(Self.decimal($0)) dB from there to the highest peak"
                } ?? "") + "."
        } ?? ""
        let costs = kind == .loud
            ? "What that costs, as a rule: no sample can be larger than full scale, so a track is made this loud by "
                + "pressing its peaks down and bringing the rest up to them. What is pressed out is not in the file. "
                + "No sample rate and no bit depth gives it back, and nor does turning the track down."
            : "What that says, as a rule: no sample can be larger than full scale, so the louder a track is "
                + "mastered, the more its peaks are pressed down. What is pressed out of them is not in the file, "
                + "and no sample rate and no bit depth gives it back."
        return (title, """
            The loudness of this track is \(loudnessText), as an average over the whole of it.\(louder)\(peaks)\(passage)

            \(costs)

            RateCue speaks of the loudness war from \u{2212}9 LUFS on. It calls a master dynamic when its peaks stand 14 dB or more above the average and 8 dB or more above the loudest three seconds. The numbers are Music's own, from its log, and RateCue measures nothing. They say how much room the peaks have, not how that came about, since a steady sound has small peaks by nature, and nothing about how good the master is otherwise. The format on display is the track's, whatever they say.
            """)
    }

    /// The value for the line in Copy Diagnostics.
    public static func diagnosticsText(_ master: TrackMaster?) -> String {
        guard let master else { return "not read" }
        return master.loudnessText + (master.truePeak.map {
            ", highest peak \(fromFullScale($0)), \(decimal($0 - master.loudness)) dB above the average"
        } ?? "")
    }
}
