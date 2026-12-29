// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import RateCuePolicy
import Foundation

public enum MIDISetupEvidenceSource: String, Sendable, Codable {
    case decoder
    case panel
    /// The format Music prebuffered for the next queue item, applied around the predicted track boundary.
    case prebuffer

    public var maximumSwitchAge: TimeInterval {
        switch self {
        case .decoder, .prebuffer: 2
        case .panel: 4
        }
    }

    /// A prediction is written before Music shows the track it describes.
    public var precedesPlayback: Bool { self == .prebuffer }

    /// Whether evidence from this source may set the device to `format` when Music's decoder has reported
    /// the track at `report`. The decoder's report outranks Music's panel on the device, as it does on the
    /// display: a panel reading that disagrees with it does not move the device. Without that, a stream
    /// whose label is wrong had the device set from the report and then set again from the panel, which
    /// shows the label.
    ///
    /// Nor does the panel move a device that is kept at the stream Music set aside for the track
    /// (`waitingForStepUp`): the panel names the stream the track plays now, and the device is ahead of it.
    public func maySwitch(
        to format: Format, decoderReport report: Format?, waitingForStepUp: Bool = false
    ) -> Bool {
        self != .panel || (!waitingForStepUp && (report == nil || report == format))
    }
}

/// From when a reading of Music's panel counts for the device. Such a reading has no time of its own, so it
/// counts from the look that first showed the track, or from the one that found another device or route.
///
/// A track that was playing already when RateCue was opened is another matter. It began before that look, by as
/// much as Music's position says, and to open RateCue is no reason to break into it. Without this a reading
/// made seconds after RateCue was opened had the device changed in the middle of the track, as on Dec 27, 2026.
public struct PanelBoundary: Equatable, Sendable {
    public private(set) var at: TimeInterval = 0
    /// The track that was playing when RateCue saw none before it.
    private var met: String?
    /// The devices Music played to when it was last seen to play to any.
    private var route: [UInt32]?

    public init() {}

    /// Takes a look that begins something new: another track, a pause or its end, another rate, another device.
    /// `deviceChosen` is true when the look found another device chosen, or connected, than the one before.
    ///
    /// Where Music plays to is known only while it plays. So a look that finds it playing again after a pause has
    /// a route where the one before had none, and that is no other route.
    public mutating func note(_ look: PlaybackSample, before: PlaybackSample?, deviceChosen: Bool) {
        let playback = look.playback
        if playback?.trackID != met {
            met = before?.playback?.trackID == nil && playback?.state == .playing ? playback?.trackID : nil
        }
        // Another device in the middle of a track is the listener's own act: the track is then one like any other.
        if before != nil, deviceChosen || (route != nil && look.route != nil && look.route != route) { met = nil }
        route = look.route ?? route
        at = look.at - (met == nil ? 0 : max(0, playback?.position ?? 0))
    }
}

public struct MIDISetupSwitchCandidate: Sendable {
    public let epoch: Epoch
    /// The track the evidence describes; for a prediction, the track that is ending.
    public let trackID: String
    public let rate: Int
    /// The source bit depth, when the evidence reports one.
    public let depth: Int?
    public let source: MIDISetupEvidenceSource
    /// When this format began: the track boundary, or the decoder report for a later change of rendition.
    public let playbackBoundary: TimeInterval
    public let observedAt: TimeInterval
    public let endpoint: String
    /// Music's track rate when it is not `rate`: the item changed format after it was confirmed for the
    /// track, and Music's track rate has not followed. Nil when the two agree.
    public let trackRate: Int?
    /// How long the write may wait before it is made: a write that pauses Music at the track's end
    /// waits for that moment first. The deadline is that much later.
    public let writeDelay: TimeInterval
    /// True when Music dropped the track to this stream from a lossless one, and the stream is neither
    /// lossless nor Dolby Atmos: `DecoderLifecycleTracker.Evidence.droppedFrom`.
    public let streamDropped: Bool
    /// True when the listener has just changed an option that says what the device is given, and this is
    /// the track that plays: `ListenersChoice`. The change is their own request, so it does not matter
    /// how long ago the track began.
    public let askedFor: Bool

    /// When it is too late to write. What RateCue learns of a track by itself counts for the track's first
    /// moments. What the listener asks for has as long, from the look that weighs it.
    public var deadline: TimeInterval {
        let limit = askedFor
            ? observedAt + source.maximumSwitchAge
            : min(playbackBoundary + source.maximumSwitchAge, observedAt + 0.5)
        return limit + writeDelay
    }

    public init(
        epoch: Epoch, trackID: String, rate: Int, depth: Int? = nil, source: MIDISetupEvidenceSource,
        playbackBoundary: TimeInterval, observedAt: TimeInterval, endpoint: String, trackRate: Int? = nil,
        writeDelay: TimeInterval = 0, streamDropped: Bool = false, askedFor: Bool = false
    ) {
        self.epoch = epoch
        self.trackID = trackID
        self.rate = rate
        self.depth = depth
        self.source = source
        self.playbackBoundary = playbackBoundary
        self.observedAt = observedAt
        self.endpoint = endpoint
        self.trackRate = trackRate == rate ? nil : trackRate
        self.writeDelay = max(0, writeDelay)
        self.streamDropped = streamDropped
        self.askedFor = askedFor
    }
}

public enum MIDISetupSwitchReason: String, Sendable, Codable {
    case disabled
    case unavailable
    case wrongTrack
    case wrongRate
    case routeUnconfirmed
    case unsupportedDevice
    case unsupportedRate
    case tooLate
    case alreadyAligned
    /// Music dropped the track to a stream that is not lossless, and the device is left as it is.
    case streamDropped
    /// The device has the track's own format. Music changes the level of the track, and the device is
    /// given the room for that with its next change, not while this track plays: `DepthRoom`. When the
    /// listener has just asked for the room, it is given at once.
    case roomLater
    case ready
}

public struct MIDISetupSwitchRequest: Equatable, Sendable {
    public let epoch: Epoch
    public let rate: Int
    /// The advertised physical format to write. Nil writes the nominal rate only and leaves bit depth alone.
    public let format: PhysicalFormatPlan?
    public let requestedAt: TimeInterval
    public let deadline: TimeInterval
    public let endpoint: String
    /// True once RateCue has paused Music for this write. Music may then have stopped its own output, so
    /// the write's route guard does not require it to be playing.
    public var musicHeld = false

    /// The device bit depth this request sets, when it sets one.
    public var depth: Int? { format?.bitDepth }

    public var summary: String { FormatText.format(rate: rate, depth: depth) }
}

public struct MIDISetupSwitchDecision: Equatable, Sendable {
    public let reason: MIDISetupSwitchReason
    public let request: MIDISetupSwitchRequest?

    public var shouldWrite: Bool { request != nil }
}

/// When to write a predicted format relative to a dead-reckoned track boundary.
public enum PredictiveSwitchTiming: Equatable, Sendable {
    /// The evidence cannot place the boundary; do nothing.
    case implausible
    case wait(until: TimeInterval)
    case fire(boundary: TimeInterval)
    /// The predicted boundary has passed; the decoder report takes over.
    case missed

    /// A prebuffer younger than this belongs to a skip, whose decoder report arrives with it.
    public static let minimumPrebufferAge: TimeInterval = 1
    public static let maximumSampleAge: TimeInterval = 0.5
    public static let maximumLead: TimeInterval = 1
    /// How long after the predicted boundary a prediction may still be written.
    public static let grace: TimeInterval = 0.25
    /// One polling interval: firing this early keeps the write from landing a whole tick late.
    static let tolerance: TimeInterval = 0.04

    /// Music plays a track from `position` to `finish`, so the boundary is the sample time plus what remains.
    public static func evaluate(
        sampleAt: TimeInterval, position: Double, finish: Double, prebufferAge: TimeInterval,
        lead: TimeInterval, now: TimeInterval
    ) -> PredictiveSwitchTiming {
        let remaining = finish - position
        guard sampleAt.isFinite, now.isFinite, position.isFinite, finish.isFinite, position >= 0, finish > 0,
              remaining > -1, remaining < 3_600, prebufferAge.isFinite, prebufferAge >= minimumPrebufferAge,
              lead.isFinite, (0...maximumLead).contains(lead),
              now >= sampleAt, now - sampleAt <= maximumSampleAge else { return .implausible }
        let boundary = sampleAt + remaining
        if now > boundary + grace { return .missed }
        let fireAt = boundary - lead
        return now >= fireAt - tolerance ? .fire(boundary: boundary) : .wait(until: fireAt - tolerance / 2)
    }
}

/// Where the track now playing ends, for a write made ahead of the next one, and which items may be
/// written ahead of that end.
///
/// Music's scripting interface gives a track's end as `finish`. For a track Music plays with its file
/// player that is not always where the audio ends. On December 24, 2026 Music gave 242.200 s for a
/// file its player scheduled to end at 244.000 s, and played to there; for another, its `finish` lay
/// about 3 s past the 388.800 s the file player scheduled and played to. So for such a track the end
/// the file player scheduled takes the place of `finish`.
///
/// While its file player plays, Music does not buffer the streamed item that follows. It selects a
/// variant for that item about a second into the file, and begins to buffer it once the file has
/// ended. So ahead of such an end the queued selection is all there is to write, and it is accepted
/// when Music made it after the file player reported the item playing. One made before that is of
/// an item Music queued behind some earlier track. On that day neither held, and the device changed
/// 0.72 s into the track after one such file and 0.84 s into the track after another.
///
/// Without a scheduled end nothing changes: the end is Music's `finish`, and only an item Music is
/// buffering is written ahead.
public struct PredictedTrackEnd: Equatable, Sendable {
    /// How far apart the end Music's file player scheduled and the `finish` Music gives may lie and
    /// still be taken for one end. The earlier of the two is then the end, and Music, paused there,
    /// is moved to it before it is started again, as for any other track: it is never given a player
    /// position past its own `finish`. Further apart, to either side, the end is the file player's
    /// and Music is not moved. What Music does with a player position past its own `finish`, or with
    /// one at an end its file player scheduled well short of that `finish`, is not known. The figure
    /// is half of what is left of the track when Music is paused, `TrackEndHold.pauseBeforeEnd`. No
    /// measurement gives it.
    public static let finishAgreement: TimeInterval = 0.05

    /// The position at which the track stops playing, in seconds: the end the file player scheduled,
    /// or Music's `finish`.
    public let finish: Double
    /// The `finish` Music's scripting interface gives for the track.
    public let musicFinish: Double
    /// When Music's file player reported the item, when `finish` is the end that player scheduled
    /// for it. Nil when `finish` is Music's own.
    public let filePlayerReportedAt: Date?

    /// True when `finish` is the end Music's file player scheduled for the item.
    public var fromFilePlayer: Bool { filePlayerReportedAt != nil }

    /// `filePlayer` is the file player's evidence for the track now playing, and `streamReportedAt`
    /// when Music's streaming player last reported an item rendering. The file player's end is used
    /// when the evidence may be recorded as the track's, carries a scheduled end, and is of the item
    /// playing now: the streaming player has reported nothing since the file player's report. A
    /// report older than that is of an earlier play of the track.
    public init(musicFinish: Double, filePlayer: FilePlayerTracker.Evidence? = nil, streamReportedAt: Date? = nil) {
        self.musicFinish = musicFinish
        if let filePlayer, filePlayer.attributable, let end = filePlayer.mediaEnd, end.isFinite, end > 0,
           streamReportedAt.map({ $0 < filePlayer.at }) ?? true {
            finish = abs(end - musicFinish) <= Self.finishAgreement ? min(end, musicFinish) : end
            filePlayerReportedAt = filePlayer.at
        } else {
            finish = musicFinish
            filePlayerReportedAt = nil
        }
    }

    /// Whether a write may be made ahead of this end for an item at `stage`, which Music selected at
    /// `since`: always for one Music is buffering. For one it has only queued, when this is the end
    /// of a file player's item and Music queued the item after that one was reported.
    public func accepts(_ stage: DecoderLifecycleTracker.Upcoming.Stage, since: Date) -> Bool {
        switch stage {
        case .prebuffered: true
        case .queued: filePlayerReportedAt.map { since > $0 } ?? false
        }
    }

    /// Whether Music, paused near this end for the write, is moved to it before it is started again:
    /// see `TrackEndHold`. Not when the file player's end lies further from Music's `finish` than
    /// `finishAgreement`, to either side.
    public var movesToEnd: Bool { abs(finish - musicFinish) <= Self.finishAgreement }

    /// What the session log adds to its line for a write made by the file player's end. Empty for a
    /// write made by Music's `finish`.
    public var logNote: String {
        guard fromFilePlayer else { return "" }
        guard !movesToEnd else { return " (by the end Music's file player scheduled)" }
        let apart = finish - musicFinish
        return " (by the end Music's file player scheduled, \(String(format: "%.2f", abs(apart))) s "
            + "\(apart > 0 ? "after" : "before") Music's finish)"
    }
}

/// How the polling loop spends the time until a predicted write is due. Reading Music took about 140 ms
/// on hardware, so a sample begun at the moment the write was due made the decision that much late.
public enum PredictiveSwitchApproach: Equatable, Sendable {
    /// The sample in hand will still be fresh enough then: decide on it at `at`, without reading Music again.
    case decide(at: TimeInterval)
    /// Begin another sample no later than `by`, so that it is in hand just before the write is due.
    case sample(by: TimeInterval)

    /// The oldest sample a decision is made from. Below `PredictiveSwitchTiming.maximumSampleAge`, so
    /// that the decision still accepts the sample when the timer runs a little over.
    public static let maximumDecisionSampleAge: TimeInterval = 0.45
    /// How long before the write is due the last sample should be in hand.
    public static let sampleMargin: TimeInterval = 0.03

    /// `sampleCost` is how long the last sample took to collect.
    public static func plan(
        wake: TimeInterval, sampleAt: TimeInterval, sampleCost: TimeInterval
    ) -> PredictiveSwitchApproach {
        if wake - sampleAt <= maximumDecisionSampleAge { return .decide(at: wake) }
        return .sample(by: wake - min(max(sampleCost, 0.05), 0.3) - sampleMargin)
    }
}

/// A write made when Music is told to skip to the next item, or to go back to the one before. Music logs
/// the command before it starts that item, which leaves time to change the device first.
public enum SkipSwitch {
    /// How long after the skip record the next item began buffering: 193–264 ms over 18 skips on
    /// December 4, 2026. Its first decoder report followed 231–296 ms after the record.
    public static let expectedStartDelay: TimeInterval = 0.2
    /// A skip record older than this reached RateCue too late: the item has all but begun, and its
    /// decoder report decides. The log stream delivered records within 9 ms on the same day.
    public static let maximumCommandAge: TimeInterval = 0.1
    /// The oldest playback sample such a write is made on. Music answers nothing until the item has
    /// started, so the write's own check uses that sample too.
    public static let maximumSampleAge: TimeInterval = 2
    /// Going back to the item before, Music queued that item 332–492 ms after the command, over the
    /// seven such steps on December 4, 2026. A queueing record later than this is not taken as its result.
    public static let maximumQueueingDelay: TimeInterval = 1
    /// How long after that queueing record the item began buffering: 283–423 ms over the same seven.
    public static let expectedStartDelayAfterQueueing: TimeInterval = 0.3
    /// The log's clock and the app's may differ by a little; a record may appear this far in the future.
    static let clockSlack: TimeInterval = 0.05

    /// Whether a record that old reached RateCue in time to act on.
    public static func isFresh(_ age: TimeInterval) -> Bool {
        age.isFinite && (-clockSlack...maximumCommandAge).contains(age)
    }

    public static func isActionable(commandAge: TimeInterval, sampleAge: TimeInterval) -> Bool {
        isFresh(commandAge) && sampleAge.isFinite && (0...maximumSampleAge).contains(sampleAge)
    }
}

/// When the change of tracks that the device was prepared for is taken not to come. The device then goes
/// back to the format of the track that plays on.
public enum PreparedChange {
    /// After a write at a track's predicted end: a track with more than this left, this long after the
    /// write, was moved back by the listener.
    static let movedBackAfter: TimeInterval = 1
    static let movedBackBy: TimeInterval = 1.5
    /// How long after the moment the change was expected at.
    static let patience: TimeInterval = 4
    /// How long Music may go on naming the track before, once it answers again after a skip or a step back. It answers
    /// nothing on its way to the next track, and gives that one's name a moment after it began: up to 0.37 s after, in 108
    /// changes of track on the Mac mini, as far as RateCue's looks can tell.
    static let namesWithin: TimeInterval = 1

    /// Asked while the last look at Music, begun at `lookedAt`, has the track before still playing with
    /// `left` seconds to its end.
    ///
    /// On a skip or a step back that says little for some seconds. Music goes on naming the track before
    /// until the next one is heard, and holds that one back while the device changes. On December 27,
    /// 2026 it did so 0.9 s after a skip, and the next track was heard at 2.1 s. RateCue had taken the
    /// skip for one Music had not acted on after a second, and the device changed twice more. In the
    /// month to that day it had done so for 16 of 208 commands, and Music had gone to the next track
    /// each time. So only a look begun after the whole wait counts: Music leaves most looks unanswered
    /// until then, and an older one says nothing of what it does now.
    ///
    /// On a slow connection the next track can take longer than the wait. The first look that Music answers again can fall
    /// between the track's start and its name. `answersSince` is when that one began, or the first of all where there was no
    /// gap. Nil while Music gives no answer.
    public static func isNotComing(
        onCommand: Bool, firedAt: TimeInterval, boundary: TimeInterval, lookedAt: TimeInterval, answersSince: TimeInterval?,
        left: TimeInterval?, now: TimeInterval
    ) -> Bool {
        if onCommand {
            guard let answersSince else { return false }
            return lookedAt > boundary + patience && lookedAt >= answersSince + namesWithin
        }
        let wasMovedBack = now > firedAt + movedBackAfter && (left ?? 0) > movedBackBy
        return wasMovedBack || now > boundary + patience
    }
}

/// Tells the two records Music logs for one transport command from two commands, and says where the
/// command came from.
///
/// A skip or a step back made in Music's window is logged by the window and, within a millisecond, by
/// Music's player. One that reaches Music from elsewhere is logged by the player alone: the iTunes Remote
/// app on iOS, on December 5, 2026. The log names no sender, so "elsewhere" is all that is known.
public struct TransportCommandWatch: Sendable {
    public enum Origin: String, Sendable {
        /// Music's window logged the command.
        case window
        /// Only Music's player logged it: the command came from outside Music's window.
        case elsewhere
    }

    /// How far apart the two records of one command may be. Music logged them 0.01 to 0.8 ms apart over
    /// 41 commands on December 5, 2026, and nobody gives two commands this close together.
    public static let pairWindow: TimeInterval = 0.02

    private var last: (kind: MusicDecoderEvent.Kind, fromPlayer: Bool, at: Date)?

    public init() {}

    /// Takes one record, in the order Music logged them. Returns where the command came from when the
    /// record is the first of a command, and nil when it is the other record of a command already
    /// returned, or no command at all.
    public mutating func origin(of event: MusicDecoderEvent) -> Origin? {
        guard event.kind == .skipRequested || event.kind == .backRequested else { return nil }
        if let last, last.kind == event.kind, last.fromPlayer != event.fromPlayer,
           abs(event.at.timeIntervalSince(last.at)) <= Self.pairWindow {
            self.last = nil
            return nil
        }
        last = (event.kind, event.fromPlayer, event.at)
        return event.fromPlayer ? .elsewhere : .window
    }
}

/// Follows a step back through Music's log to the item it leads to.
///
/// Music logs the command, then either starts the item playing again or makes a new item for the track
/// before it and logs the variant it selects for that item. That selection is the first record after the
/// command, and the item starts some 300 ms later.
///
/// The window's record of the command does not say which of the two will happen, so an item starting
/// ends the watch: the item playing has started again. The player logs its record only when Music goes
/// to the item before. Then an item starting says nothing about this command. It is the result of an
/// earlier one, as when two steps back come within a second and the item the first led to starts after
/// the second. Such a command is followed until Music selects an item or a second has passed.
public struct StepBackWatch: Sendable {
    private var requestedAt: TimeInterval?
    /// True when the player logged the command, so Music is going to the item before.
    private var goesToItemBefore = false

    public init() {}

    /// Takes one record, in the order Music logged them: `taken` is what the tracker made of it, `age`
    /// how old it was on arrival, and `now` the uptime then. Returns the uptime at which Music logged the
    /// step back when this record is the variant selection that follows it.
    public mutating func note(
        _ event: MusicDecoderEvent, taken: Bool, age: TimeInterval, now: TimeInterval
    ) -> TimeInterval? {
        switch event.kind {
        case .backRequested:
            // The window's record comes first and the player's within a millisecond: the player's
            // record of a command already taken confirms where it leads.
            let pending = requestedAt.map { now - $0 <= TransportCommandWatch.pairWindow } ?? false
            goesToItemBefore = event.fromPlayer
            if !(pending && event.fromPlayer) { requestedAt = SkipSwitch.isFresh(age) ? now - max(0, age) : nil }
        case .queued:
            defer { requestedAt = nil }
            if let requestedAt, now - requestedAt <= SkipSwitch.maximumQueueingDelay { return requestedAt }
        case .queuedLossy, .skipRequested:
            requestedAt = nil
        case .prebuffered, .prebufferedLossy, .orderedRendering, .reported:
            // An item started, or started again: the step back has been carried out, unless Music is
            // known to be going to the item before. Video items order rendering every few seconds, and
            // the tracker sets those records aside.
            if taken, !goesToItemBefore { requestedAt = nil }
        case .fileReported, .filePipelineCreated, .audioQueueBuilt, .fileEndScheduled, .streamChosen, .levelSet,
             .loudnessInfo, .pausedForError:
            // The file player's records, the audio queue behind either player, Music's record of how
            // it chose a stream, which it logs a millisecond before the selection itself, and the level
            // of a channel. A step back is followed through the streaming player's own records, as it
            // was before these were read.
            break
        }
        return nil
    }
}

public enum MIDISetupSwitcher {
    public static func decide(
        candidate: MIDISetupSwitchCandidate,
        enabled: Bool,
        matchBitDepth: Bool = true,
        playing: Bool,
        routeConfirmed: Bool,
        device: OutputDevice?,
        now: TimeInterval,
        room: DepthRoom = DepthRoom()
    ) -> MIDISetupSwitchDecision {
        guard enabled else { return .init(reason: .disabled, request: nil) }
        guard playing, device != nil else { return .init(reason: .unavailable, request: nil) }
        guard routeConfirmed else { return .init(reason: .routeUnconfirmed, request: nil) }
        guard let device, device.endpoint == candidate.endpoint else {
            return .init(reason: .wrongTrack, request: nil)
        }
        guard device.isWiredExternal else { return .init(reason: .unsupportedDevice, request: nil) }
        guard device.supports(candidate.rate) else { return .init(reason: .unsupportedRate, request: nil) }
        guard let currentRate = device.nominalRate else { return .init(reason: .unavailable, request: nil) }
        // Without a source depth, or a stream that can take one, only the nominal rate is managed.
        func plan(for depth: Int?) -> PhysicalFormatPlan? {
            guard matchBitDepth, let depth else { return nil }
            return device.physicalFormatPlan(rate: candidate.rate, sourceDepth: depth)
        }
        func isSet(to plan: PhysicalFormatPlan?) -> Bool {
            guard currentRate == candidate.rate else { return false }
            guard let plan else { return true }
            guard let current = device.physicalFormat, current.rate == candidate.rate else { return false }
            return current.bitDepth == plan.bitDepth
                || room.leaves(device, at: current.bitDepth, for: plan.bitDepth)
        }
        // A track whose level Music changes gives the device more bits than it has itself.
        let format = plan(for: candidate.depth.map(room.depth(for:)))
        if isSet(to: format) { return .init(reason: .alreadyAligned, request: nil) }
        // Not while it plays, when the device has the track's own format: that is a break for this alone.
        // The listener, who has just turned the option on, asks for it.
        if !candidate.source.precedesPlayback, !candidate.askedFor, isSet(to: plan(for: candidate.depth)) {
            return .init(reason: .roomLater, request: nil)
        }
        // A device is silent for most of a second while it changes format. To follow Music down to a
        // lossy stream and back up again is two such breaks inside the track, for a few seconds that
        // are not lossless on any setting. What the device is at does not matter: the stream that
        // comes next, or the next track, says what it needs.
        guard !candidate.streamDropped else { return .init(reason: .streamDropped, request: nil) }
        guard now < candidate.deadline else { return .init(reason: .tooLate, request: nil) }
        return .init(
            reason: .ready,
            request: MIDISetupSwitchRequest(
                epoch: candidate.epoch,
                rate: candidate.rate,
                format: format,
                requestedAt: now,
                deadline: candidate.deadline,
                endpoint: candidate.endpoint
            )
        )
    }

    public struct Outcome: Sendable {
        public let disposition: WriteDisposition
        public let readback: RateReadback?
        public let warning: String?
        public let verifiedSample: PlaybackSample?
        /// When the write was handed to Core Audio and when that call returned, on the clock of `readback.at`.
        /// Nil when the guards stopped the attempt before a write.
        public var writeStartedAt: TimeInterval? = nil
        public var writeReturnedAt: TimeInterval? = nil
        /// When Music was paused for the write, and when it was playing again. A pause without a resume
        /// means Music was left paused.
        public var pausedAt: TimeInterval? = nil
        public var resumedAt: TimeInterval? = nil
        /// For a pause aimed at the track's end: how much of the track was left, and whether Music was
        /// moved to the end before it was started again.
        public var trackEnd: TrackEndHold.Report? = nil
    }

    /// Pauses Music for the length of a write made ahead of playback, so nothing plays while the device
    /// changes format, and starts it again afterwards.
    public struct PlaybackHold {
        /// Pauses Music when that is safe; returns whether Music is now held.
        public let pause: () -> Bool
        /// Starts Music again; returns whether it is playing.
        public let resume: () -> Bool
        /// What a pause aimed at the track's end came to, once `resume` has returned. Nil for a pause
        /// that was not aimed there.
        public let report: () -> TrackEndHold.Report?

        public init(
            pause: @escaping () -> Bool, resume: @escaping () -> Bool,
            report: @escaping () -> TrackEndHold.Report? = { nil }
        ) {
            self.pause = pause
            self.resume = resume
            self.report = report
        }

        /// With `trackEnd`, the pause waits until a tenth of a second of the track is left, and Music
        /// is moved to the track's end before it is started again, unless the target says it is not
        /// to be moved: see `TrackEndHold`.
        public static func music(pid: pid_t, device: OutputDevice, trackEnd: TrackEndHold.Target? = nil) -> PlaybackHold {
            holding(MusicObserver.player(pid: pid), pid: pid, device: device, trackEnd: trackEnd)
        }

        /// What a hold asks of Music and tells it, and the clock it goes by. In the program this is Music
        /// itself: `MusicObserver.player`. A test has a Music of its own.
        struct Player {
            let state: () throws -> Playback.State
            let trackID: () throws -> String?
            let position: () throws -> Double
            let pause: () throws -> Void
            let play: () throws -> Void
            let move: (Double) throws -> Void
            let now: () -> TimeInterval
            let sleep: (TimeInterval) -> Void
        }

        static func holding(
            _ player: Player, pid: pid_t, device: OutputDevice, trackEnd: TrackEndHold.Target? = nil
        ) -> PlaybackHold {
            final class Progress {
                var pausedAt: TimeInterval?
                var report: TrackEndHold.Report?
            }
            let progress = Progress()
            return PlaybackHold(
                pause: {
                    // The write that follows cannot ask a paused Music to be playing, so confirm the route here.
                    guard AudioHardware.musicHasExclusiveOutput(pid: pid, deviceID: device.objectID) else { return false }
                    if let trackEnd {
                        _ = TrackEndHold.approach(
                            finish: trackEnd.finish, position: player.position, now: player.now, sleep: player.sleep
                        )
                    }
                    do {
                        let sentAt = player.now()
                        try player.pause()
                        progress.pausedAt = sentAt
                        return true
                    } catch {
                        // Music may have paused without answering in time. Do not leave it that way.
                        _ = MusicObserver.resumeAfterHold(player)
                        return false
                    }
                },
                resume: {
                    if let trackEnd, let pausedAt = progress.pausedAt {
                        progress.report = MusicObserver.settleTrackEnd(trackEnd, pausedAt: pausedAt, player: player)
                    }
                    return MusicObserver.resumeAfterHold(player)
                },
                report: { progress.report }
            )
        }
    }

    static func write(_ request: MIDISetupSwitchRequest, device: OutputDevice, musicPID: pid_t) -> OSStatus {
        if let format = request.format {
            return AudioHardware.setPhysicalFormat(
                format, device: device, musicPID: musicPID, deadline: request.deadline, musicHeld: request.musicHeld
            )
        }
        return AudioHardware.setRate(
            request.rate, device: device, musicPID: musicPID, deadline: request.deadline, musicHeld: request.musicHeld
        )
    }

    public static func apply(
        _ request: MIDISetupSwitchRequest,
        candidate: MIDISetupSwitchCandidate,
        device: OutputDevice,
        musicPID: pid_t,
        settings: RateCueSettings,
        observe: () -> PlaybackSample,
        stillEnabled: () -> Bool = { true },
        hold: PlaybackHold? = nil
    ) -> Outcome {
        apply(
            request, candidate: candidate, device: device, musicPID: musicPID, settings: settings,
            observe: observe, write: write, read: AudioHardware.readFormat,
            now: { ProcessInfo.processInfo.systemUptime }, sleep: Thread.sleep(forTimeInterval:),
            stillEnabled: stillEnabled, hold: hold
        )
    }

    static func applyForTesting(
        _ request: MIDISetupSwitchRequest,
        candidate: MIDISetupSwitchCandidate,
        device: OutputDevice,
        musicPID: pid_t,
        settings: RateCueSettings,
        observe: () -> PlaybackSample,
        write: (MIDISetupSwitchRequest, OutputDevice, pid_t) -> OSStatus,
        read: (OutputDevice) -> RateReadback,
        now: () -> TimeInterval,
        sleep: (TimeInterval) -> Void,
        stillEnabled: () -> Bool,
        hold: PlaybackHold? = nil
    ) -> Outcome {
        apply(
            request, candidate: candidate, device: device, musicPID: musicPID, settings: settings,
            observe: observe, write: write, read: read, now: now, sleep: sleep, stillEnabled: stillEnabled,
            hold: hold
        )
    }

    /// Runs the guarded write and stamps when the write itself began and returned. The guards before it
    /// read Music and the device again, so the write is later than the decision that asked for it.
    private static func apply(
        _ request: MIDISetupSwitchRequest,
        candidate: MIDISetupSwitchCandidate,
        device: OutputDevice,
        musicPID: pid_t,
        settings: RateCueSettings,
        observe: () -> PlaybackSample,
        write: (MIDISetupSwitchRequest, OutputDevice, pid_t) -> OSStatus,
        read: (OutputDevice) -> RateReadback,
        now: () -> TimeInterval,
        sleep: (TimeInterval) -> Void,
        stillEnabled: () -> Bool,
        hold: PlaybackHold?
    ) -> Outcome {
        var started: TimeInterval?
        var returned: TimeInterval?
        var pausedAt: TimeInterval?
        // Only a write made ahead of playback is held. Every other write is confirmed against playing music.
        let hold = candidate.source.precedesPlayback ? hold : nil
        var outcome = perform(
            request, candidate: candidate, device: device, musicPID: musicPID, settings: settings,
            observe: observe,
            write: { request, device, pid in
                var request = request
                // Every guard has passed. Music stops here and starts again once the device has answered.
                if let hold {
                    if hold.pause() {
                        pausedAt = now()
                        request.musicHeld = true
                    }
                    // The pause waits for the end of the track, for up to half a second. What was turned off
                    // meanwhile, or another device chosen, is not written over.
                    guard !Task.isCancelled, stillEnabled() else { return nil }
                }
                started = now()
                defer { returned = now() }
                return write(request, device, pid)
            },
            read: read, now: now, sleep: sleep, stillEnabled: stillEnabled
        )
        outcome.writeStartedAt = started
        outcome.writeReturnedAt = returned
        if let hold, let pausedAt {
            // Whatever became of the write, Music is started again.
            outcome.pausedAt = pausedAt
            if hold.resume() { outcome.resumedAt = now() }
            outcome.trackEnd = hold.report()
        }
        return outcome
    }

    private static func perform(
        _ request: MIDISetupSwitchRequest,
        candidate: MIDISetupSwitchCandidate,
        device: OutputDevice,
        musicPID: pid_t,
        settings: RateCueSettings,
        observe: () -> PlaybackSample,
        /// Nil when nothing was written, because RateCue was told meanwhile to set the device no more.
        write: (MIDISetupSwitchRequest, OutputDevice, pid_t) -> OSStatus?,
        read: (OutputDevice) -> RateReadback,
        now: () -> TimeInterval,
        sleep: (TimeInterval) -> Void,
        stillEnabled: () -> Bool
    ) -> Outcome {
        func valid(_ sample: PlaybackSample) -> Bool {
            guard let playback = sample.playback, playback.state == .playing,
                  sample.route == [device.objectID],
                  sample.preferredOutput(uid: settings.preferredOutputUID)?.uid == device.uid else {
                return false
            }
            if candidate.source.precedesPlayback {
                // Either the ending track is still current, or Music already moved to a track at the predicted rate.
                return playback.trackID == candidate.trackID
                    || (playback.trackID != nil && playback.reportedRate == candidate.rate)
            }
            // Music's track rate is the candidate's, or still the one it had when the candidate was made.
            return playback.trackID == candidate.trackID
                && (playback.reportedRate == candidate.rate
                    || (candidate.trackRate != nil && playback.reportedRate == candidate.trackRate))
        }

        func matches(_ rate: Int?, _ depth: Int?) -> Bool {
            rate == request.rate && (request.depth == nil || depth == request.depth)
        }

        func enabled() -> Bool {
            !Task.isCancelled && stillEnabled()
        }

        let settingsChanged = Outcome(
            disposition: .failed, readback: nil,
            warning: "MIDI Setup Switcher settings changed before the write.", verifiedSample: nil
        )
        guard enabled() else { return settingsChanged }
        guard now() < request.deadline, valid(observe()), enabled(), now() < request.deadline else {
            return Outcome(disposition: .failed, readback: nil,
                           warning: "Playback changed or the switch deadline expired.", verifiedSample: nil)
        }
        guard let status = write(request, device, musicPID) else { return settingsChanged }
        let disposition = AudioHardware.writeDisposition(status)
        guard disposition == .submitted else {
            return Outcome(disposition: disposition, readback: nil,
                           warning: disposition == .failed ? "Core Audio rejected the format write." : nil,
                           verifiedSample: nil)
        }
        var readback = RateReadback(rate: nil, at: now())
        // Core Audio answers no question about a device that is starting again. After a change of rate
        // a USB DAC took 0.57 s for that, and the answer, the right one, came just after the deadline.
        // So a device that answers late is judged by when it was asked.
        var askedAt = readback.at
        while true {
            askedAt = now()
            let observed = read(device)
            let at = now()
            readback = RateReadback(rate: observed.rate, at: at, depth: observed.depth)
            let remaining = request.deadline - at
            if matches(observed.rate, observed.depth) || remaining <= 0 { break }
            sleep(min(0.01, remaining))
        }
        guard matches(readback.rate, readback.depth), askedAt <= request.deadline else {
            return Outcome(disposition: disposition, readback: readback,
                           warning: "Device format was not confirmed within the MIDI switch deadline.",
                           verifiedSample: nil)
        }
        // A prediction is confirmed later by the decoder report for the track it described, not here.
        if candidate.source.precedesPlayback {
            return Outcome(disposition: disposition, readback: readback, warning: nil, verifiedSample: nil)
        }
        let continuityDeadline = readback.at + 2
        while enabled() {
            let sample = observe()
            let completedAt = now()
            guard enabled() else { break }
            let current = sample.preferredOutput(uid: device.uid)
            guard valid(sample), matches(current?.nominalRate, current?.physicalFormat?.bitDepth) else {
                return Outcome(disposition: disposition, readback: readback,
                               warning: "Playback, route or device format changed after readback.",
                               verifiedSample: nil)
            }
            if sample.at >= readback.at, sample.at <= continuityDeadline, completedAt <= continuityDeadline {
                return Outcome(disposition: disposition, readback: readback, warning: nil, verifiedSample: sample)
            }
            let remaining = continuityDeadline - completedAt
            guard remaining > 0 else {
                return Outcome(disposition: disposition, readback: readback,
                               warning: "Playback continuity was not confirmed after readback.",
                               verifiedSample: nil)
            }
            sleep(min(0.02, remaining))
        }
        return Outcome(disposition: disposition, readback: readback,
                       warning: "MIDI Setup Switcher was disabled or cancelled before continuity confirmation.",
                       verifiedSample: nil)
    }
}
