// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RateCuePolicy

// What RateCue says of the track that plays and of the device: which report of Music's is shown as confirmed, and
// whether the device matches it. The menu, `menu-status` and the remotes all have it from here.
extension SwitcherHost {
    /// The report shown as confirmed: it agrees with the variant Music buffered and with Music's track rate.
    /// Music's track rate is asked once for each item. A later change of format inside that item is
    /// confirmed by the variant Music switched it to.
    public func decoderConfirmation() -> DecoderConfirmation? {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence(),
              evidence.corroborated, evidence.agrees(withTrackRate: reportedRate) else { return nil }
        return DecoderConfirmation(
            trackID: trackID, rate: evidence.report.rate, depth: evidence.report.depth,
            followsConfirmedItem: evidence.report.rate != reportedRate, dolbyAtmos: evidence.dolbyAtmos
        )
    }

    /// The format Music's decoder reports for the track now showing, whether or not the stream's label
    /// backs it. Nil when there is no report, or Music's track rate does not agree with it.
    public var decoderReportForCurrentTrack: Format? {
        guard let (_, reportedRate, evidence) = currentDecoderEvidence(),
              evidence.agrees(withTrackRate: reportedRate) else { return nil }
        return Format(rate: evidence.report.rate, depth: evidence.report.depth)
    }

    /// The lossless stream Music dropped the current track from, while it plays the track in one that is
    /// not lossless. MIDI Setup Switcher leaves the device as it is for that time. Nil at every other.
    public var streamDroppedFrom: DecoderLifecycleTracker.Stamp? {
        guard let (_, reportedRate, evidence) = currentDecoderEvidence(),
              evidence.agrees(withTrackRate: reportedRate) else { return nil }
        return evidence.droppedFrom
    }

    /// True when the report shown as confirmed is backed by a stream label kept from an earlier run of
    /// RateCue. The conditions are those of `decoderConfirmation()`.
    public var confirmationRestsOnKeptLabel: Bool {
        guard let (_, reportedRate, evidence) = currentDecoderEvidence() else { return false }
        return evidence.corroborated && evidence.agrees(withTrackRate: reportedRate) && evidence.labelFromEarlierRun
    }

    /// A report the stream's label does not back, and that the bit-depth model has no place for. It is
    /// shown as an estimate: when cues disagree, the display gives the best information in amber.
    public func unconfirmedDecoderReport() -> UnconfirmedDecoderReport? {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence() else { return nil }
        return UnconfirmedDecoderReport(trackID: trackID, trackRate: reportedRate, evidence: evidence)
    }

    /// Whether the device has the format of the track on display, while RateCue can say.
    public func deviceMatch(_ display: FormatDisplay, sample: PlaybackSample?) -> DeviceMatch? {
        let reason: DeviceMatch.Reason? = if let wait = stepUpWait, wait.rate == previousDevice?.nominalRate,
                                             wait.trackID == sample?.playback?.trackID {
            .setAside
        } else if settings.midiSetupSwitcher, streamDroppedFrom != nil {
            .dropped
        } else if hasDepthRoom(display) {
            .room
        } else {
            nil
        }
        return DeviceMatch(
            display: display, device: previousDevice, route: sample?.route,
            matchBitDepth: settings.midiSetupMatchBitDepth, reason: reason
        )
    }

    /// Whether an option keeps the device at more bits than the track on display has.
    public func hasDepthRoom(_ display: FormatDisplay) -> Bool {
        settings.midiSetupSwitcher && depthRoom.explains(previousDevice, for: display.format)
    }
}
