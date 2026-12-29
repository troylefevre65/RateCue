// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os
import RateCuePolicy

/// One switch target per playback epoch: a different target in the same epoch may still be written.
public struct MIDISetupAttempt: Equatable {
    public let epoch: Epoch
    public let rate: Int
    public let depth: Int?
    /// When the track was weighed.
    public let at: Date

    public init(epoch: Epoch, rate: Int, depth: Int?, at: Date) {
        self.epoch = epoch
        self.rate = rate
        self.depth = depth
        self.at = at
    }

    public static func == (one: MIDISetupAttempt, other: MIDISetupAttempt) -> Bool {
        one.epoch == other.epoch && one.rate == other.rate && one.depth == other.depth
    }
}

/// A stream of an item in Music's queue. Music can go on to another one inside a track.
public struct ItemStream: Equatable {
    public let lifecycle: String
    public let rate: Int
    public let depth: Int?

    public init(lifecycle: String, rate: Int, depth: Int?) {
        self.lifecycle = lifecycle
        self.rate = rate
        self.depth = depth
    }
}

public struct AppliedDecoderEvidence: Equatable {
    public let context: DepthContext
    public let lifecycle: String
    public let report: DecoderLifecycleTracker.Stamp

    public init(context: DepthContext, lifecycle: String, report: DecoderLifecycleTracker.Stamp) {
        self.context = context
        self.lifecycle = lifecycle
        self.report = report
    }
}

/// A write that went out and was no longer waited for as the device came to its format: it was given up with its track, as at
/// a skip in a track's first moments, or its deadline was over. The track that plays may have been weighed before that.
public struct LateWrite: Equatable {
    let device: String
    let rate: Int
    let depth: Int?
    let givenUpAt: TimeInterval
    /// For one made ahead of a change of tracks: what stands from the moment on when the device is at that format.
    var ahead: PredictiveSwitch?

    /// How long the device is watched for it. The decoder's report of a track counts no longer.
    static let patience: TimeInterval = 2

    func hasArrived(on now: OutputDevice?, at time: TimeInterval) -> Bool {
        guard let now, now.uid == device, time - givenUpAt <= Self.patience else { return false }
        return now.nominalRate == rate && (depth == nil || now.physicalFormat?.bitDepth == depth)
    }
}

/// The pauses that RateCue saw. The two seconds within which a stream may set the device are counted without them.
public struct SeenPauses {
    private var began: Date?
    private var over: [(began: Date, ended: Date)] = []

    public init() {}

    /// Takes what a look found. The pauses of the track before are let go of as another one plays.
    mutating func note(_ state: Playback.State, isAnotherTrack: Bool, at now: Date) {
        if state == .paused, began == nil { began = now }
        guard state == .playing else { return }
        if isAnotherTrack { over = [] }
        if let began { over.append((began, now)) }
        began = nil
    }

    /// For how many of the seconds since `start` Music was paused.
    func seconds(since start: Date) -> TimeInterval {
        over.reduce(0) { $0 + max(0, $1.ended.timeIntervalSince(max($1.began, start))) }
    }
}

/// The timing of the last predicted write, published in the snapshot until the next one replaces it.
public struct PredictedSwitchRecord {
    public var timing: MenuDiagnosticsSnapshot.PredictedSwitch
    /// The queue item the write was made for, to find its decoder report.
    public let lifecycle: String
    /// The decision, on the uptime clock the switcher stamps its write and readback with.
    public let decidedUptime: TimeInterval

    public init(timing: MenuDiagnosticsSnapshot.PredictedSwitch, lifecycle: String, decidedUptime: TimeInterval) {
        self.timing = timing
        self.lifecycle = lifecycle
        self.decidedUptime = decidedUptime
    }
}

/// One guarded write that the switcher has decided on, with what `MIDISetupSwitcher.apply` is given for it.
/// The host has it made: the app off the main actor, against Music and the device.
public struct SwitchWork: Sendable {
    public let request: MIDISetupSwitchRequest
    public let candidate: MIDISetupSwitchCandidate
    public let device: OutputDevice
    public let pid: pid_t
    /// The options as they stood when the write was decided.
    public let settings: RateCueSettings
    /// True for a write that pauses Music while the device changes.
    public let holdsPlayback: Bool
    /// Where such a pause is aimed, for a write made ahead of a track's end.
    public let trackEnd: TrackEndHold.Target?
    /// What Music last said it plays, for a write after a skip or a step back, when Music is not asked again.
    public let lastPlayback: Playback?

    /// Whether the write may still be made, by the options as they are now. It is asked up to the last moment:
    /// a device switched off or away from is not written to.
    public func isWanted(by current: RateCueSettings) -> Bool {
        current.midiSetupSwitcher && current.monitorMusic && current.preferredOutputUID == device.uid
    }
}

/// What the MIDI Setup Switcher works on: the state RateCue keeps between its looks at Music and the device,
/// and the few things the switcher has somebody else do.
///
/// The switcher itself is the extensions of this protocol, in the files beside this one. RateCue's app is the
/// one host there is in the program. The other is a test's: the bench in `Tests/RateCueTests/VirtualDAC`, which
/// runs the same extensions against a made-up device and a made-up Music, on a clock of its own. So nothing
/// here asks the time, Music or Core Audio by itself: it asks the host.
///
/// The names are the app's own, as they were before the switcher was moved here.
@MainActor
public protocol SwitcherHost: AnyObject {
    // MARK: The clocks

    /// The seconds since the Mac started, which samples, writes and readbacks are stamped with.
    var uptime: TimeInterval { get }
    /// The time of day, which the records of Music's log are stamped with.
    var wallClock: Date { get }

    // MARK: What the listener set

    var settings: RateCueSettings { get }
    /// Monitor Apple Music.
    var automation: Bool { get }
    /// The device chosen under Select Output Device.
    var preferredUID: String? { get }

    // MARK: What the last look found

    var epoch: Epoch { get set }
    var playbackBoundary: TimeInterval { get set }
    var previous: PlaybackSample? { get set }
    var previousDevice: OutputDevice? { get set }
    var previousMusicPID: pid_t? { get set }
    /// How long the last look at a playing Music took.
    var sampleCost: TimeInterval { get }
    var observationHold: TransientPlaybackObservationHold { get set }
    /// Since when a track that seems to start over is waited for.
    var trackChangeHoldSince: TimeInterval? { get set }
    /// Music's own volume, 0 to 100, as last read.
    var musicVolume: Int? { get }

    // MARK: What Music's log said

    var decoderTracker: DecoderLifecycleTracker { get set }
    /// True while the records of Music's log arrive as they are written.
    var decoderFeedRuns: Bool { get }
    var levelTracker: MusicLevelTracker { get set }
    /// The items Music plays with its file player, and where such a track ends.
    var filePlayerTracker: FilePlayerTracker { get set }
    /// What the session log last said about a file player report, so each is logged once.
    var filePlayerLogged: String? { get set }
    /// Since when Music has stood still by itself, for an error of its own.
    var musicErrorPause: MusicErrorPause { get set }
    var transportCommands: TransportCommandWatch { get set }
    var stepBack: StepBackWatch { get set }
    /// Where the step back that `stepBack` is following came from.
    var stepBackOrigin: TransportCommandWatch.Origin { get set }
    /// Which of Music's records is the first of an item starting.
    var itemStarts: ItemStartWatch { get set }
    var logPlaybackAnchor: MusicPlaybackLogAnchor { get set }
    var trackStarts: TrackStartHistory { get set }
    /// When the track that plays was started again after a pause, where it was.
    var resumedAt: Date? { get set }
    /// The pauses of the track that plays, as far as RateCue saw them.
    var pauses: SeenPauses { get set }
    /// The track that was last seen playing.
    var lastPlayingTrackID: String? { get set }
    /// When the look began that last saw it play.
    var lastPlayingTrackSeenAt: Date? { get set }
    /// The first sight of the track now showing, when it followed another while music played.
    var trackArrival: (trackID: String, sampleAt: TimeInterval, timing: TrackChangeTiming)? { get set }
    /// The decoder evidence for the sample in hand, worked out once for each state of the tracker.
    var decoderEvidenceMemo: DecoderEvidenceMemo? { get set }
    var appliedDecoderEvidence: AppliedDecoderEvidence? { get set }
    var depthCorrelation: BitDepthCorrelationEngine { get set }
    var logEvidenceStatus: String { get set }
    var logEvidenceBackfilledEpoch: Epoch? { get set }

    // MARK: The switcher's own

    var midiSetupSwitchToken: Int { get set }
    var midiSetupSwitchIsPredictive: Bool { get set }
    /// True while a write in flight may have Music paused, so that pause is not read as the listener's.
    var midiSetupSwitchHoldsPlayback: Bool { get set }
    /// Set while a write holds Music at a track's end: made true when Music's log says an item started.
    var heldSwitchItemStarted: OSAllocatedUnfairLock<Bool>? { get set }
    var midiSetupAttempt: MIDISetupAttempt? { get set }
    var midiSetupStatus: String? { get set }
    /// The track and format last written, so a later "already aligned" is not blamed on another switcher.
    var midiSetupWritten: (trackID: String, summary: String)? { get set }
    /// The stream of Music's that RateCue has set the device for, or has left it for.
    var answeredStream: ItemStream? { get set }
    /// A write that was given up and that the device may still come to.
    var lateWrite: LateWrite? { get set }
    var depthRoom: DepthRoom { get set }
    var listenersChoice: ListenersChoice { get set }
    var predictiveSwitch: PredictiveSwitch? { get set }
    /// The item whose format was written ahead and whose decoder report has since arrived.
    var preparedLifecycle: String? { get set }
    var predictiveAttemptLifecycle: String? { get set }
    var predictiveWakeAt: TimeInterval? { get set }
    var stepUpWait: StepUpWait? { get set }
    var stepUpSettled: String? { get set }
    var stepUpReleasedAt: TimeInterval? { get set }
    var predictedSwitchRecord: PredictedSwitchRecord? { get set }

    // MARK: What the host does for the switcher

    /// True from `run` until `switchIsOver` or `cancelSwitch`.
    var isSwitching: Bool { get }
    /// Has the write made, and calls `then` on the main actor with what became of it, and with whether the
    /// write was cancelled meanwhile. A cancelled write's `then` may come after a newer write was begun.
    func run(_ work: SwitchWork, then: @escaping @MainActor (MIDISetupSwitcher.Outcome, _ wasCancelled: Bool) -> Void)
    /// The write that `run` began has ended and was the newest: no write is in flight.
    func switchIsOver()
    /// Gives up the write in flight, if there is one. Its `then` is still called, as cancelled.
    func cancelSwitch()
    /// A line for the session log.
    func appendLog(_ message: String)
    /// What is shown has changed.
    func updateButton()
    /// Look at Music and the device again soon, without waiting for the next pass.
    func lookAgain()

    // MARK: What the host does at a look, beside the switcher

    /// Music gives another rate for the track than at the look before.
    func trackRateChanged()
    /// The device and the Music process whose changes are to be listened for from now on.
    func follow(device: OutputDevice?, musicPID: pid_t?)
    /// A new epoch is about to begin: playback or the route changed.
    func epochWillChange()
    /// A new epoch has begun with `sample`. `before` is the sample of the look before.
    func epochBegan(_ sample: PlaybackSample, before: PlaybackSample?, deviceChosen: Bool)
}
