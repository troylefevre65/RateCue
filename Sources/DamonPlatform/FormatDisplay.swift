// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import DamonPolicy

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

    public init(trackID: String, rate: Int, depth: Int?, followsConfirmedItem: Bool = false) {
        self.trackID = trackID
        self.rate = rate
        self.depth = depth
        self.followsConfirmedItem = followsConfirmedItem
    }
}

public struct FormatDisplay {
    public enum Certainty: String {
        case verified = "Verified source format"
        case decoderConfirmed = "Confirmed by Music's decoder"
        case estimated = "Music-reported rate, unverified"
        case panelSnapshot = "Music panel snapshot, unverified"
        case correlated = "Correlated bit depth, unverified"
        case unknown = "Unknown source format"

        /// A stable key for tools that read the diagnostics snapshot.
        public var level: String {
            switch self {
            case .verified: "verified"
            case .decoderConfirmed: "decoderConfirmed"
            case .estimated: "estimated"
            case .panelSnapshot: "panelSnapshot"
            case .correlated: "correlated"
            case .unknown: "unknown"
            }
        }

        /// Shown in green. Describes the source format, never the device or the samples reaching it.
        public var isConfirmed: Bool { self == .verified || self == .decoderConfirmed }

        /// Shown in amber with a leading `≈`.
        public var isEstimate: Bool { self == .estimated || self == .panelSnapshot || self == .correlated }
    }

    public let format: Format
    public let certainty: Certainty
    /// Music reported a lossy rendition: there is a rate and no source bit depth.
    public let lossy: Bool

    public init(
        verified: Format, playback: Playback?, panel: PanelFormatSnapshot? = nil, epoch: Epoch? = nil,
        depthEstimate: DepthResolution? = nil, decoder: DecoderConfirmation? = nil
    ) {
        var lossy = false
        if playback?.state != .playing {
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
        } else if let epoch, let format = panel?.matchingFormat(playback: playback, epoch: epoch) {
            self.format = format
            certainty = .panelSnapshot
        } else if let rate = playback?.reportedRate, rate > 0,
                  let depth = depthEstimate?.candidate?.rawValue {
            format = Format(rate: rate, depth: depth)
            certainty = .correlated
        } else if let rate = playback?.reportedRate, rate > 0 {
            format = Format(rate: rate)
            certainty = .estimated
        } else {
            format = Format()
            certainty = .unknown
        }
        self.lossy = lossy
    }

    /// The format text without color, with `≈` in front of an estimate.
    public func text(showRate: Bool = true, showDepth: Bool = true) -> String {
        let label = format.label(showRate: showRate, showDepth: showDepth, lossy: lossy)
        return (certainty.isEstimate && showsKnownField(showRate: showRate, showDepth: showDepth) ? "≈" : "") + label
    }

    private func showsKnownField(showRate: Bool, showDepth: Bool) -> Bool {
        (showRate && format.rate != nil) || (showDepth && (format.depth != nil || lossy))
    }

    @MainActor
    public func statusBarTitle(showRate: Bool, showDepth: Bool, warning: Bool) -> NSAttributedString {
        let label = text(showRate: showRate, showDepth: showDepth)
        let known = showsKnownField(showRate: showRate, showDepth: showDepth)
        let title = NSMutableAttributedString(string: warning ? "⚠ " : "")
        let tint: NSColor? = if !known {
            nil
        } else if certainty.isConfirmed {
            .systemGreen
        } else if certainty.isEstimate {
            .systemOrange
        } else {
            nil
        }
        title.append(NSAttributedString(
            string: label.isEmpty ? "RateCue" : label, attributes: tint.map { [.foregroundColor: $0] } ?? [:]
        ))
        return title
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
