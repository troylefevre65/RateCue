// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePolicy

/// Music's decoder report for the current track, corroborated by the variant Music chose when it buffered
/// the item and by the rate Music's scripting interface gives for the track.
public struct DecoderConfirmation: Equatable, Sendable {
    public let trackID: String
    public let rate: Int
    /// Nil when Music reported a lossy rendition.
    public let depth: Int?
    /// True for a change of format inside an item that was already confirmed for the track. Music's track
    /// rate agreed then; it does not always follow the change, so it is not asked again.
    public let followsConfirmedItem: Bool
    /// True when the stream's label and the report both say Dolby Atmos. Such a rendition has no depth.
    public let dolbyAtmos: Bool

    public init(
        trackID: String, rate: Int, depth: Int?, followsConfirmedItem: Bool = false, dolbyAtmos: Bool = false
    ) {
        self.trackID = trackID
        self.rate = rate
        self.depth = depth
        self.followsConfirmedItem = followsConfirmedItem
        self.dolbyAtmos = dolbyAtmos && depth == nil
    }
}

/// Music's decoder report for the current track that cannot be shown as confirmed: the variant Music
/// selected for the item says something else, or was not seen. When cues disagree, the best information
/// is shown as an estimate, and this is what Music says it is rendering.
public struct UnconfirmedDecoderReport: Equatable, Sendable {
    public let trackID: String
    public let rate: Int
    /// Nil when Music reported a rendition that is not lossless.
    public let depth: Int?
    /// True when the report's codec is the one Music reports for a Dolby Atmos stream. The stream's
    /// label did not say so, or the report would be confirmed.
    public let dolbyAtmos: Bool

    public init(trackID: String, rate: Int, depth: Int?, dolbyAtmos: Bool = false) {
        self.trackID = trackID
        self.rate = rate
        self.depth = depth
        self.dolbyAtmos = dolbyAtmos && depth == nil
    }

    /// The report to show as an estimate, if there is one. A 16- or 24-bit report is left to the bit-depth
    /// model, which shows it with its own estimate. A depth the model has no place for, such as 32 bits,
    /// and a rendition that is not lossless are shown from the report itself.
    public init?(trackID: String, trackRate: Int, evidence: DecoderLifecycleTracker.Evidence) {
        guard !evidence.corroborated, evidence.report.rate == trackRate else { return nil }
        if let depth = evidence.report.depth, DepthCandidate(rawValue: depth) != nil { return nil }
        self.init(
            trackID: trackID, rate: evidence.report.rate, depth: evidence.report.depth,
            dolbyAtmos: evidence.dolbyAtmos
        )
    }
}

extension DecoderLifecycleTracker.Evidence {
    /// What the stream's label says, for the diagnostics line of a report it does not back.
    public var selectionText: String {
        switch selection {
        case let .variant(rate, depth):
            "the stream's label says \(FormatText.rate(rate))" + (depth.map { " / \(FormatText.depth($0))" } ?? "")
        case .lossy: "the stream's label is not lossless"
        case .dolbyAtmos: "the stream's label says Dolby Atmos"
        case .unseen: "the stream's label was not seen"
        }
    }

    /// Why a rendition that one of Music's records calls Dolby Atmos is shown as `lossy` with no name:
    /// the other record does not say so. Nil when the two agree, and for a lossless report.
    public var dolbyAtmosDisagreement: String? {
        guard corroborated, report.depth == nil, !dolbyAtmos else { return nil }
        if report.atmos { return "the codec is Dolby Atmos's and the stream's label does not say Dolby Atmos" }
        return selection == .dolbyAtmos
            ? "the stream's label says Dolby Atmos and the report's codec is not the one RateCue knows for it"
            : nil
    }

    /// The diagnostics line for this report. `time` is when Music logged it.
    public func statusText(time: String) -> String {
        let kind = dolbyAtmos ? "Dolby Atmos" : "not lossless"
        // Music reported a prepared item while the track before was playing: the time is not this track's start.
        let format = (report.depth.map { "decoder \(report.rate) Hz / \($0)-bit at \(time)" }
            ?? "decoder \(report.rate) Hz, \(kind), at \(time)")
            + (preparedAhead ? ", when Music prepared the item ahead of this track" : "")
        guard corroborated else { return "\(format); shown as an estimate: \(selectionText)" }
        if let dolbyAtmosDisagreement { return "\(format); shown as lossy: \(dolbyAtmosDisagreement)" }
        // The report is this run's own. Where the label it agrees with came from is said when it was kept.
        return labelFromEarlierRun ? "\(format); the stream's label was kept from an earlier run of RateCue" : format
    }
}

extension DecoderLifecycleTracker.UpcomingDolbyAtmos {
    /// The words after "Up Next:". What Music queued is its first choice for the item, not necessarily
    /// the stream it will play.
    public var text: String {
        switch (stage, changesCurrentItem) {
        case (.prebuffered, true): "\(FormatText.dolbyAtmos) (this track, buffering)"
        case (.prebuffered, false): "\(FormatText.dolbyAtmos) (buffered)"
        case (.queued, _): "≈\(FormatText.dolbyAtmos) (queued)"
        }
    }
}

/// What RateCue says about a track Music plays as a Dolby Atmos stream.
public enum DolbyAtmosNote {
    /// The line in the menu while such a track is on display.
    public static let menuTitle = "Music Is Playing the Dolby Atmos Mix, Not Lossless…"
    /// What the menu line shows when the pointer rests on it.
    public static let toolTip = "Dolby Atmos is a separate, lossy stream of the track. Music plays it in "
        + "place of the lossless stereo stream when its Dolby Atmos setting allows."
    public static let title = "Music is playing the Dolby Atmos mix"
    /// What the menu line explains.
    public static let detail = """
        This track has a Dolby Atmos mix, and Music is playing that mix in place of the track's lossless stereo stream. Dolby Atmos is a lossy stream, Dolby Digital Plus, so it has a sample rate and no source bit depth. That is why RateCue shows Dolby Atmos where a bit depth would be.

        Music decides between the two with its Dolby Atmos setting, in Music > Settings > Playback. Left on Automatic, Music plays the Dolby Atmos mix on an output it takes to support one, such as a MacBook's built-in speakers or AirPods. Set to Off, Music plays the stereo stream, which is lossless when Lossless Audio is on in the same settings.

        With MIDI Setup Switcher on, RateCue sets the device's sample rate for a Dolby Atmos track and leaves its bit depth alone. RateCue does not change Music's settings.
        """
}

public struct FormatDisplay {
    public enum Certainty: String, CaseIterable, Sendable {
        case verified = "Verified source format"
        case decoderConfirmed = "Confirmed by Music's decoder"
        case decoderReported = "Music's decoder report, unconfirmed"
        case estimated = "Music-reported rate, unverified"
        case trackKind = "Music's track rate and file kind, unverified"
        case filePlayer = "Music's file player report, unverified"
        case panelSnapshot = "Music panel snapshot, unverified"
        case correlated = "Correlated bit depth, unverified"
        case unknown = "Unknown source format"

        /// A stable key for tools that read the diagnostics snapshot.
        public var level: String {
            switch self {
            case .verified: "verified"
            case .decoderConfirmed: "decoderConfirmed"
            case .decoderReported: "decoderReported"
            case .estimated: "estimated"
            case .trackKind: "trackKind"
            case .filePlayer: "filePlayer"
            case .panelSnapshot: "panelSnapshot"
            case .correlated: "correlated"
            case .unknown: "unknown"
            }
        }

        /// Shown in green. Describes the source format, never the device or the samples reaching it.
        public var isConfirmed: Bool { self == .verified || self == .decoderConfirmed }

        /// Shown in amber with a leading `≈`.
        public var isEstimate: Bool {
            self == .decoderReported || self == .estimated || self == .trackKind || self == .filePlayer
                || self == .panelSnapshot || self == .correlated
        }
    }

    public let format: Format
    public let certainty: Certainty
    /// Music reported a lossy rendition, or describes the track's file as one: there is a rate and no
    /// source bit depth.
    public let lossy: Bool
    /// The lossy rendition is a Dolby Atmos stream, by Music's decoder records. It is named in place of
    /// the word `lossy`.
    public let dolbyAtmos: Bool
    /// A track is playing. Only then is there a format to show, known or not.
    public let playing: Bool

    public init(
        verified: Format, playback: Playback?, panel: PanelFormatSnapshot? = nil, epoch: Epoch? = nil,
        depthEstimate: DepthResolution? = nil, decoder: DecoderConfirmation? = nil,
        decoderReport: UnconfirmedDecoderReport? = nil, trackKind: TrackKindCue? = nil,
        filePlayer: FilePlayerCue? = nil
    ) {
        var lossy = false
        var dolbyAtmos = false
        playing = playback?.state == .playing
        if !playing {
            format = Format()
            certainty = .unknown
        } else if verified.rate != nil || verified.depth != nil {
            format = verified
            certainty = .verified
        } else if let decoder, decoder.rate > 0, decoder.trackID == playback?.trackID,
                  decoder.rate == playback?.reportedRate || decoder.followsConfirmedItem {
            format = Format(rate: decoder.rate, depth: decoder.depth)
            certainty = .decoderConfirmed
            lossy = decoder.depth == nil
            dolbyAtmos = decoder.dolbyAtmos
        } else if let decoderReport, decoderReport.rate > 0, decoderReport.trackID == playback?.trackID,
                  decoderReport.rate == playback?.reportedRate {
            // Not confirmed, and still what Music's decoder says it is rendering: better information than
            // a reading of Music's panel or the model's estimate.
            format = Format(rate: decoderReport.rate, depth: decoderReport.depth)
            certainty = .decoderReported
            lossy = decoderReport.depth == nil
            dolbyAtmos = decoderReport.dolbyAtmos
        } else if let epoch, let format = panel?.matchingFormat(playback: playback, epoch: epoch) {
            self.format = format
            certainty = .panelSnapshot
        } else if let rate = playback?.reportedRate, rate > 0,
                  let depth = depthEstimate?.candidate?.rawValue {
            format = Format(rate: rate, depth: depth)
            certainty = .correlated
        } else if let rate = playback?.reportedRate, rate > 0 {
            format = Format(rate: rate)
            if let trackKind, trackKind.trackID == playback?.trackID, trackKind.isLossy == true {
                // Nothing else says anything about the depth, and Music describes the file as a lossy
                // one. That is better information than a blank, and still only Music's description.
                certainty = .trackKind
                lossy = true
            } else {
                certainty = .estimated
            }
        } else if let filePlayer, filePlayer.trackID == playback?.trackID, let rate = filePlayer.rate, rate > 0 {
            // Music's scripting interface gives no rate for the track, so nothing above has anything to
            // show. Music's file player reported the item: its codec, and the rate of the audio queue
            // built for it. That is better information than a blank, and still only Music's own record.
            // Without the rate nothing is shown from it: a lossy rendition is shown with its rate.
            format = Format(rate: rate)
            certainty = .filePlayer
            lossy = filePlayer.isLossy == true
        } else {
            format = Format()
            certainty = .unknown
        }
        self.lossy = lossy
        self.dolbyAtmos = dolbyAtmos
    }

    /// The certainty for a reader that has no menu beside it, such as a remote: `certainty` in `menu-status`. Where there is no
    /// format because RateCue asks Music nothing, or may not, the words give that reason. "Unknown source format" would have the
    /// reader look for it in the track.
    public func certaintyForOthers(monitoring: Bool, refused: Bool) -> String {
        guard certainty == .unknown else { return certainty.rawValue }
        if !monitoring { return "Monitor Apple Music is off in RateCue" }
        return refused ? "macOS does not let RateCue ask Music what plays" : certainty.rawValue
    }

    /// The format text without color, with `≈` in front of an estimate.
    public func text(showRate: Bool = true, showDepth: Bool = true) -> String {
        let label = format.label(showRate: showRate, showDepth: showDepth, lossy: lossy, dolbyAtmos: dolbyAtmos)
        return (certainty.isEstimate && showsKnownField(showRate: showRate, showDepth: showDepth) ? "≈" : "") + label
    }

    private func showsKnownField(showRate: Bool, showDepth: Bool) -> Bool {
        (showRate && format.rate != nil) || (showDepth && (format.depth != nil || lossy))
    }

    /// Whether the menu bar has a format to show: a track is playing and at least one field is switched
    /// on. Otherwise it shows the app's mark, with the app's name if `MenuBarBrand.idleName` gives one.
    public func showsFormat(showRate: Bool, showDepth: Bool) -> Bool {
        playing && (showRate || showDepth)
    }

    /// The text beside the mark in the menu bar. While a track plays it is the format, with `—` for a
    /// field that is not known. With nothing playing, or with both fields hidden, it is `idleName`, or
    /// nothing when that is nil. The warning mark is not part of it: that stands to the left of RateCue's
    /// mark, in the image (`MenuBarBrand.Picture`). Nor is the arrow, which `MenuBarBrand.title` adds.
    @MainActor
    public func statusBarTitle(
        showRate: Bool, showDepth: Bool, idleName: String? = MenuBarBrand.idleName
    ) -> NSAttributedString {
        guard showsFormat(showRate: showRate, showDepth: showDepth) else {
            return NSAttributedString(string: idleName ?? "")
        }
        let label = text(showRate: showRate, showDepth: showDepth)
        let known = showsKnownField(showRate: showRate, showDepth: showDepth)
        let tint: NSColor? = if !known {
            nil
        } else if certainty.isConfirmed {
            .systemGreen
        } else if certainty.isEstimate {
            .systemOrange
        } else {
            nil
        }
        return NSAttributedString(string: label, attributes: tint.map { [.foregroundColor: $0] } ?? [:])
    }

    /// What VoiceOver reads for the menu bar item. With a format on show it is the format and how sure
    /// it is. Otherwise it is the app's name and why there is none: `status`, the app's status line, or
    /// the certainty when a track is playing with both fields hidden. The warning mark stands where it
    /// does in the menu bar. The arrow is said in words, at the end.
    public func spokenLabel(
        showRate: Bool, showDepth: Bool, warning: Bool, arrow: MenuBarBrand.LevelArrow?, status: String
    ) -> String {
        let mark = warning ? "\(MenuBarBrand.warning) " : ""
        let after = arrow.map { " \($0.spoken)" } ?? ""
        if showsFormat(showRate: showRate, showDepth: showDepth) {
            return "RateCue: \(mark)\(text(showRate: showRate, showDepth: showDepth)). \(certainty.rawValue)." + after
        }
        let detail = playing ? certainty.rawValue : status
        return "RateCue. \(mark)\(detail)" + (detail.hasSuffix(".") ? "" : ".") + after
    }
}

public struct PanelFormatSnapshot: Sendable {
    private let format: Format
    private let epoch: Epoch
    private let trackID: String

    public init(format: Format, epoch: Epoch, trackID: String) {
        self.format = format
        self.epoch = epoch
        self.trackID = trackID
    }

    public func matchingFormat(playback: Playback?, epoch: Epoch) -> Format? {
        guard self.epoch == epoch, let playback, playback.state == .playing, playback.trackID == trackID,
              let rate = format.rate, rate > 0, let depth = format.depth, (8...32).contains(depth),
              playback.reportedRate == nil || playback.reportedRate == rate else { return nil }
        return format
    }
}
