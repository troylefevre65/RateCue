// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A device that was set ahead of a change of tracks: which one it is, what it had before, and what it was
/// found at once it was set.
public struct PreparedDevice: Equatable, Sendable {
    public let endpoint: String
    public let rateBefore: Int
    public let depthBefore: Int?
    /// The room for Music's changes of level that it had in that format, if it had any.
    public let roomBefore: DepthRoom.Given?
    public let rate: Int
    /// Nil where the write did not read it.
    public let depth: Int?
    /// When it was found so, on the uptime clock.
    public let foundAt: TimeInterval

    /// `before` is the device as it was when the write was decided. Nil where a rate is missing: there would be
    /// nothing to give back.
    public init?(before: OutputDevice, room: DepthRoom.Given? = nil, readback: RateReadback) {
        guard let rateBefore = before.nominalRate, let rate = readback.rate else { return nil }
        endpoint = before.endpoint
        self.rateBefore = rateBefore
        depthBefore = before.physicalFormat?.bitDepth
        roomBefore = room
        self.rate = rate
        depth = readback.depth
        foundAt = readback.at
    }

    public enum Standing: Equatable, Sendable {
        /// Another device is chosen now, or this one was connected anew. What was written says nothing of it.
        case otherDevice
        /// The look does not say what the device has now: it began before the device was found as written, or
        /// the device gave no rate.
        case notKnown
        /// It has what was written.
        case asWritten
        /// It has something else. Somebody has set it since, in Audio MIDI Setup or with another program.
        case setByOthers
    }

    /// `chosen` is the output device chosen in RateCue, as a look begun at `lookedAt` found it.
    public func standing(of chosen: OutputDevice, lookedAt: TimeInterval) -> Standing {
        guard chosen.endpoint == endpoint else { return .otherDevice }
        guard lookedAt >= foundAt, let rateNow = chosen.nominalRate else { return .notKnown }
        let depthNow = chosen.physicalFormat?.bitDepth
        return rateNow == rate && (depth == nil || depthNow == nil || depthNow == depth) ? .asWritten : .setByOthers
    }
}

/// A format written ahead of a predicted track boundary, kept until Music confirms or contradicts it.
public struct PredictiveSwitch: Equatable, Sendable {
    /// The queue item the write was made for.
    public let lifecycle: String
    public let endingTrackID: String
    public let boundary: TimeInterval
    public let firedAt: TimeInterval
    public let device: PreparedDevice
    public let summary: String
    /// Whether it was written on a skip or a step back, and not at the track's predicted end.
    public let onCommand: Bool
    /// The end Music's file player scheduled for the ending track, when the write was made by it.
    /// Nil for a write made by the `finish` Music gives, and for one made on a skip or a step back.
    public let filePlayerEnd: Double?

    public init(
        lifecycle: String, endingTrackID: String, boundary: TimeInterval, firedAt: TimeInterval,
        device: PreparedDevice, summary: String, onCommand: Bool, filePlayerEnd: Double? = nil
    ) {
        self.lifecycle = lifecycle
        self.endingTrackID = endingTrackID
        self.boundary = boundary
        self.firedAt = firedAt
        self.device = device
        self.summary = summary
        self.onCommand = onCommand
        self.filePlayerEnd = filePlayerEnd
    }

    /// What becomes of the write.
    public enum Resolution: Equatable, Sendable {
        /// Nothing has settled it yet.
        case standing
        /// RateCue sets the device no more.
        case cancelled
        /// Another output device was chosen, or the one that was set was connected anew. What was written is
        /// left as it is, and the device chosen now is weighed for the track that plays.
        case otherDevice
        /// The item the write was made for has begun, with this report.
        case began(DecoderLifecycleTracker.Stamp)
        /// Another track is showing. Its own decoder report decides what the device needs.
        case superseded
        /// The change of tracks does not come. The device has what was written, and gets back what it had.
        case giveBack
        /// The change of tracks does not come, and the device is left as it is: somebody has set it since, or
        /// it is gone.
        case leave
    }

    /// `switching` is false once RateCue is told to set the device no more. `report` is the first decoder report
    /// of the item the write was made for. `sample` is the last look at Music and the devices, `answersSince` when the
    /// first of those began that Music has answered without a gap, and `chosenUID` the output device chosen in RateCue.
    public func resolution(
        switching: Bool, report: DecoderLifecycleTracker.Stamp?, sample: PlaybackSample?, answersSince: TimeInterval?,
        chosenUID: String?, now: TimeInterval
    ) -> Resolution {
        guard switching else { return .cancelled }
        let standing = sample.flatMap { look in
            look.preferredOutput(uid: chosenUID).map { device.standing(of: $0, lookedAt: look.at) }
        }
        if standing == .otherDevice { return .otherDevice }
        if let report { return .began(report) }
        guard let sample, let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID else { return .standing }
        guard trackID == endingTrackID else { return .superseded }
        // To the end the write was made by: the file player's, when that is not Music's own.
        let left = (filePlayerEnd ?? playback.finish).flatMap { finish in playback.position.map { finish - $0 } }
        guard PreparedChange.isNotComing(
            onCommand: onCommand, firedAt: firedAt, boundary: boundary, lookedAt: sample.at, answersSince: answersSince,
            left: left, now: now
        ) else { return .standing }
        return switch standing {
        // The next look says what the device has.
        case .notKnown: .standing
        case .asWritten: .giveBack
        case .setByOthers, .otherDevice, nil: .leave
        }
    }
}
