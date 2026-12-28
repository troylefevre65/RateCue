// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import os
import RateCuePlatform
import RateCuePolicy
import Foundation
import ServiceManagement

// Before anything reads the app's version, name or settings from its bundle.
LinkedStart.follow()

let musicBundleID = PlaybackSample.musicBundleID

struct QualificationSnapshot: Encodable {
    let schemaVersion = 1
    let snapshotAt = Date()
    let status: String
    let music: String
    let observationAgeMilliseconds: Int?
    let playbackState: String?
    let activeOutputs: [String]
    let sourceRateHz: Int?
    let sourceBitDepth: Int?
    let preferredDeviceRateHz: Int?
    let autoSwitchEnabled: Bool
}

/// One switch target per playback epoch: a different target in the same epoch may still be written.
struct MIDISetupAttempt: Equatable {
    let epoch: Epoch
    let rate: Int
    let depth: Int?
}

struct AppliedDecoderEvidence: Equatable {
    let context: DepthContext
    let lifecycle: String
    let report: DecoderLifecycleTracker.Stamp
}

/// A format written ahead of a predicted track boundary, kept until Music confirms or contradicts it.
struct PredictiveSwitch {
    let lifecycle: String
    let endingTrackID: String
    let boundary: TimeInterval
    let firedAt: TimeInterval
    let previousRate: Int
    let previousDepth: Int?
    let summary: String
    /// Whether it was written on a skip or a step back, and not at the track's predicted end.
    let onCommand: Bool
    /// The end Music's file player scheduled for the ending track, when the write was made by it.
    /// Nil for a write made by the `finish` Music gives, and for one made on a skip or a step back.
    var filePlayerEnd: Double?
}

/// The timing of the last predicted write, published in the snapshot until the next one replaces it.
struct PredictedSwitchRecord {
    var timing: MenuDiagnosticsSnapshot.PredictedSwitch
    /// The queue item the write was made for, to find its decoder report.
    let lifecycle: String
    /// The decision, on the uptime clock the switcher stamps its write and readback with.
    let decidedUptime: TimeInterval
}

private enum TrackChangeHold {
    case none, holding, released
}

@MainActor
final class RateCueApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let defaults = UserDefaults.standard
    private let store = SettingsStore()
    var settings = RateCueSettings()
    /// What GitHub answered the last time it was asked for the releases.
    var updateOutcome: UpdateCheck.Outcome?
    var updateCheckInFlight = false
    /// True when the listener asked for the check in flight, so its result is shown and not only logged.
    var updateCheckAnnounces = false
    var updateCheckFailedAt: Date?
    var automaticUpdateTask: Task<Void, Never>?
    let displayWake = DisplayWake()
    /// When Music was last seen playing, for Presentation Mode.
    private var lastPlayingAt: TimeInterval?
    /// Other apps running that change the device's sample rate, by name.
    var otherSwitchers: [String] = []
    private var otherSwitchersCheckedAt = -Double.infinity
    /// Music's own volume, 0 to 100, as last read. Nil when Music is not being read or has not answered.
    var musicVolume: Int?
    private var musicVolumeTask: Task<Void, Never>?
    /// The Music process the reading came from, and when it was read and last asked for.
    private var musicVolumePID: pid_t?
    private var musicVolumeReadAt = -Double.infinity
    private var musicVolumeAskedAt = -Double.infinity
    /// The level Music plays the current track at, by Sound Check: see `MusicLevel`. Nil when nothing
    /// plays or Music's log did not say. The session log goes by the last one known.
    private(set) var musicLevel: Double?
    private var musicLevelLogged: Double?
    /// How the current track was mastered: see `TrackMaster`. Nil when nothing plays or Music's log did not
    /// say.
    private(set) var trackMaster: TrackMaster?
    /// What Keep Alerts Off the Output Device found on the last pass.
    var alertsDecision = AlertsOutput.Decision.leave(.alertsDeviceUnknown)
    /// The name of the device macOS plays alerts and sound effects through.
    var alertsDeviceName: String?
    /// True when that device is the one chosen under Select Output Device; nil when that is not known.
    var alertsOnOutputDevice: Bool?
    private var alertsMoveTask: Task<Void, Never>?
    /// The chosen device for which a failed move, or a Mac with no built-in output, is already in the
    /// session log, so that neither is tried or written again on every pass.
    private var alertsNotedFor: String?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// What the menu bar item's image holds now, so that it is replaced only on a change.
    private var picture: MenuBarBrand.Picture?
    let menu = NSMenu()
    private var refresh: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?
    let audioRefresh = AudioRefreshGate()
    private lazy var audioChanges = AudioChangeMonitor(
        onChange: { [weak self] in self?.audioRefresh.signal() },
        onError: { [weak self] message in self?.appendLog(message) }
    )
    var model = AlignmentMachine()
    var epoch = Epoch(playback: 0, route: 0)
    var playbackBoundary: TimeInterval = 0
    /// The same for a reading of Music's panel, but for a track that was playing already when RateCue was opened.
    var panelBoundary = PanelBoundary()
    var previous: PlaybackSample?
    var previousDevice: OutputDevice?
    var previousMusicPID: pid_t?
    var currentFormat = Format()
    var panelSnapshot: PanelFormatSnapshot?
    var depthCorrelation = BitDepthCorrelationEngine()
    var logEvidenceTask: Task<Void, Never>?
    var nextLogEvidenceProbeAt = 0.0
    var logEvidenceBackfilledEpoch: Epoch?
    var logEvidenceFailures = 0
    var logEvidenceAttempts = 0
    /// True once this tracker's first read of Music's log has been sent. That read reaches further
    /// back than the others: see `scheduleLogEvidenceRead`.
    var decoderHistoryRead = false
    /// The decoder evidence for the sample in hand, worked out once for each state of the tracker.
    /// A pass asks for it several times over: for the display, the status line, the switcher and
    /// the status file.
    var decoderEvidenceMemo: DecoderEvidenceMemo?
    /// Which of Music's records is the first of an item starting. See `ItemStartWatch`.
    var itemStarts = ItemStartWatch()
    /// True while Music is being asked what is playing. The answer is good for every record of a
    /// start whose first record came before the asking began.
    var samplingMusic = false
    var logEvidenceStatus = "Not attempted"
    /// Music's description of the file of a track that has no decoder report, read once for the track.
    var trackKindCue: TrackKindCue?
    var trackKindReadFor: String?
    var trackKindTask: Task<Void, Never>?
    var trackKindRetryAt: TimeInterval = 0
    /// The items Music plays with its file player: the cue for a track Music gives no rate for, and
    /// where such a track ends.
    var filePlayerTracker = FilePlayerTracker()
    /// The level Music gives each item it plays.
    var levelTracker = MusicLevelTracker()
    /// The item of the current track, kept while Music is paused in it.
    var pausedTrack = PausedTrack()
    /// Since when Music has stood still by itself, for an error of its own.
    var musicErrorPause = MusicErrorPause()
    /// What the session log last said about a file player report, so each is logged once.
    var filePlayerLogged: String?
    var filePlayerReadTask: Task<Void, Never>?
    /// The epoch in which the log was read once for a file player report the stream did not deliver.
    var filePlayerReadEpoch: Epoch?
    var logPlaybackAnchor = MusicPlaybackLogAnchor()
    var trackStarts = TrackStartHistory()
    var rateDetectionMilliseconds: Int?
    var depthDetectionMilliseconds: Int?
    private var observationHold = TransientPlaybackObservationHold()
    let developerController = StreamWatchDeveloper()
    var developerStatus: StreamWatchDeveloper.Snapshot?
    var developerStatusTask: Task<Void, Never>?
    /// What a menu item asked to be told when the status read ends. A menu closes when an item is
    /// chosen, so an item that only refreshed the rows would show nothing.
    enum DeveloperAnnouncement { case model, status }
    var developerAnnouncement: DeveloperAnnouncement?
    /// A full check was asked for while another read was under way; it runs when that one ends.
    var developerFullCheckWanted = false
    var lastDeveloperRefreshAt = 0.0
    let developerModelStore = StreamWatchModels()
    var developerModels: StreamWatchModels.State?
    /// The last answer the agent's model endpoint gave. A hosted endpoint is asked only on request.
    var lastModelCheck: StreamWatchDeveloper.LLMSnapshot?
    /// RateCue Remote's helper, shown in the menu when its app is on this Mac.
    let remoteHelper = RemoteHelper()
    var remoteStatus: RemoteHelper.Snapshot?
    var remoteStatusTask: Task<Void, Never>?
    /// The helper's submenu as the menu last built it, filled in again when a read ends.
    var remoteMenu: NSMenu?
    /// Asks the helper how it stands when its submenu opens. A menu does not keep its delegate alive.
    lazy var remoteMenuOpening = RemoteMenuOpening { [weak self] in self?.refreshRemoteHelper() }
    var remotePairingWindow: RemotePairingWindow?
    var midiSetupSwitchTask: Task<Void, Never>?
    var midiSetupSwitchToken = 0
    var midiSetupSwitchIsPredictive = false
    /// True while a write in flight may have Music paused, so that pause is not read as the listener's.
    var midiSetupSwitchHoldsPlayback = false
    /// Set while a write holds Music at a track's end: made true when Music's log says an item started.
    var heldSwitchItemStarted: OSAllocatedUnfairLock<Bool>?
    var midiSetupAttempt: MIDISetupAttempt?
    var midiSetupStatus: String?
    /// The track and format this app last wrote, so a later "already aligned" is not blamed on another switcher.
    var midiSetupWritten: (trackID: String, summary: String)?
    /// Whether the device has room for what Music does to the level of its tracks. What it was given is kept for
    /// the next run.
    var depthRoom = DepthRoom() {
        didSet { if depthRoom.given != oldValue.given { DepthRoom.Given.keep(depthRoom.given, in: defaults) } }
    }
    /// The listener's last change of an option that says what the device is given, until that is done.
    var listenersChoice = ListenersChoice()
    /// True once the options have been read. What is read first is how they stand, and no change of them.
    private var settingsRead = false
    private var musicProcess = MusicProcessFollower()
    var decoderProcessID: pid_t?
    var decoderTracker = DecoderLifecycleTracker()
    /// The stream labels kept from one run to the next; see `RateCueApp+KeptLabels.swift`.
    let decoderLabelStore = DecoderLabelStore()
    /// True until the kept labels have been read back into the tracker in use.
    var decoderLabelsAwaitRestore = true
    /// The Music process the tracker's tags belong to, as the kept file names it.
    var musicIdentity: MusicProcessIdentity?
    /// What the file last written holds, so that it is written again only on a change.
    var decoderLabelsSaved: DecoderLabels?
    var decoderLabelsWriteFailed = false
    /// The start of the stretch of Music's log followed without a break: the live stream's start,
    /// or an earlier run's once the log of the time between has been read.
    var decoderLabelsFollowedSince: Date?
    /// The kept file's times, while Music's log for the time since it was written is still to be read.
    var decoderLabelGap: (savedAt: Date, followedSince: Date)?
    var decoderLabelGapTask: Task<Void, Never>?
    var decoderLabelGapAttempts = 0
    /// What became of the kept labels, for Copy Diagnostics.
    var keptLabelsNote: String?
    var decoderFeed: MusicDecoderFeed?
    var decoderFeedState: MusicDecoderFeed.State = .stopped
    var decoderFeedNote: String?
    var logHelperTask: Task<Void, Never>?
    var logHelperWatch = MusicLogHelper.Watch()
    var logHelperAskedAt: TimeInterval?
    var logHelperWatchTask: Task<Void, Never>?
    var appliedDecoderEvidence: AppliedDecoderEvidence?
    private var lastPlayingTrackID: String?
    var resumedAt: Date?
    /// The first sight of the track now showing, when it followed another while music played: the
    /// look that showed it and how the two tracks stood. Nil once playback has changed in any other way.
    var trackArrival: (trackID: String, sampleAt: TimeInterval, timing: TrackChangeTiming)?
    var trackChangeHoldSince: TimeInterval?
    var predictiveSwitch: PredictiveSwitch?
    /// The item whose format was written ahead and whose decoder report has since arrived.
    var preparedLifecycle: String?
    var predictiveAttemptLifecycle: String?
    var predictiveWakeAt: TimeInterval?
    /// The item whose device format is that of the stream Music set aside for it, while Music has yet
    /// to step up to that stream.
    var stepUpWait: StepUpWait?
    /// The item a wait has ended for. It is not waited for again.
    var stepUpSettled: String?
    /// When the wait for `stepUpSettled` was given up, which bounds the write that then follows the
    /// decoder. Nil when Music stepped up.
    var stepUpReleasedAt: TimeInterval?
    /// How long the last sample of playing music took to collect.
    private var sampleCost: TimeInterval = 0.14
    var predictedSwitchRecord: PredictedSwitchRecord?
    var stepBack = StepBackWatch()
    var transportCommands = TransportCommandWatch()
    /// Where the step back that `stepBack` is following came from.
    var stepBackOrigin = TransportCommandWatch.Origin.window
    let menuDiagnostics = MenuDiagnosticsStore()
    var lastMenuDiagnosticsAt = 0.0
    var lastMenuDiagnosticsSignature: String?
    var lastMenuDiagnosticsWriteAt = 0.0
    var menuDiagnosticsError: String?
    var resourceMeter = ResourceMeter()
    private var resourcesSampledAt = 0.0
    let firstTrackTraceEnabled = ProcessInfo.processInfo.environment["RATECUE_FIRST_TRACK_TRACE"] == "1"
    var firstTrackTrace: FirstTrackTraceRecorder?
    var tracedDisplay: String?
    var tracedAlignment: String?
    var panelTask: Task<Void, Never>?
    var panelPrompt: String?
    var automaticPanelTask: Task<Void, Never>?
    var automaticPanelAttemptEpoch: Epoch?
    var automaticPanelAttempts = 0
    var automaticPanelRetryAt: TimeInterval?
    var automaticPanelStatus: String?
    /// The watch for the access to Music's interface, begun when RateCue opens System Settings for it.
    var accessWatch: Task<Void, Never>?
    /// When macOS last refused a panel read's message to Music while reporting RateCue as trusted.
    /// Cleared by the next read that gets through.
    var musicAccessWithheldAt: Date?
    private var lastMessage = ""
    var permissionMessage: String?
    private var settingsError: String?
    private var writeWarning: String?
    var logs: [String] = []
    var preferenceGeneration = 0
    var appliedPreferenceGeneration = -1
    var showRate: Bool { settings.showSampleRate }
    var showDepth: Bool { settings.showBitDepth }
    var automatic: Bool { settings.autoSwitch }
    var automation: Bool { settings.monitorMusic }
    /// True when RateCue is set to change the device's format itself. Until then it only shows the format,
    /// and neither another rate switcher nor Music's digital volume is warned of.
    var rateCueSwitches: Bool { settings.switchesDevice(autoSwitchOffered: !qualifiedConfigurations.isEmpty) }
    var preferredUID: String? { settings.preferredOutputUID }
    var approvedFolder: URL? { settings.authorizedAudio }
    let qualifiedConfigurations = Bundle.main.object(forInfoDictionaryKey: "RateCueQualifiedLocalOutputs") as? [[String: String]] ?? []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before anything reads a preference: what a build before 0.5.0 saved under the earlier identifier.
        if let adopted = store.adoptEarlierPreferences(), !adopted.isEmpty {
            appendLog(SettingsStore.adoptionLogLine(count: adopted.count))
        }
        if firstTrackTraceEnabled { restartFirstTrackTrace() }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(handleAppRequest(_:)),
            name: AppExchange.notification, object: nil, suspensionBehavior: .deliverImmediately
        )

        menu.delegate = self
        item.menu = menu
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleApplicationActivation()
            }
        }
        audioChanges.start()
        updateButton()
        refresh = Task { [weak self] in
            while let self, !Task.isCancelled {
                let version = self.audioRefresh.version
                // A write that holds Music times its pause by Music's position, and reads Music again
                // before it moves the track to its end. Music answers one question at a time, so it is
                // asked nothing else until that write is done.
                if self.midiSetupSwitchHoldsPlayback, self.midiSetupSwitchTask != nil {
                    await self.audioRefresh.wait(since: version, milliseconds: 100)
                    continue
                }
                await self.tick()
                self.keepDecoderLabels()
                self.updatePresentationMode()
                self.refreshOtherSwitchers()
                self.refreshMusicVolume()
                self.refreshLogHelperWatch()
                self.sampleResources()
                let pendingLogEvidence = self.automation
                    && self.previous?.playback?.state == .playing
                    && self.previous?.playback?.reportedRate != nil
                    && self.logEvidenceBackfilledEpoch != self.epoch
                    && self.logEvidenceAttempts < MusicLogProbeTiming.maximumAttempts
                var logProbeWake: Int?
                if pendingLogEvidence, self.logEvidenceTask == nil {
                    let delay = self.nextLogEvidenceProbeAt - ProcessInfo.processInfo.systemUptime
                    if delay < 0.3 {
                        logProbeWake = max(20, Int((delay * 1_000).rounded(.up)))
                    }
                }
                var interval = if self.model.state == .aligning {
                    50
                } else if let logProbeWake {
                    logProbeWake
                } else if self.previous?.playback?.state == .playing {
                    300
                } else {
                    self.automation && self.previous?.playback != nil ? 500 : 1_000
                }
                // Around a track boundary Music's scripting interface lags its decoder: look again quickly
                // while a new item has begun that no track has claimed, or a predicted write is due or pending.
                if self.automation, self.previous?.playback?.state == .playing {
                    if self.trackChangeHoldSince != nil
                        || self.decoderTracker.hasUnclaimedStart(since: Date().addingTimeInterval(-2)) {
                        interval = min(interval, 40)
                    }
                    if self.predictiveSwitch != nil { interval = min(interval, 100) }
                    if let wake = self.predictiveWakeAt, let sample = self.previous {
                        let now = ProcessInfo.processInfo.systemUptime
                        func milliseconds(until time: TimeInterval) -> Int { Int(((time - now) * 1_000).rounded(.up)) }
                        switch PredictiveSwitchApproach.plan(
                            wake: wake, sampleAt: sample.at, sampleCost: self.sampleCost
                        ) {
                        case let .decide(at):
                            let delay = max(1, milliseconds(until: at))
                            // A shorter wait that is due for another reason keeps its turn.
                            guard delay <= max(interval, 320) else { break }
                            // The write is decided on the sample in hand, at the moment it is due.
                            await self.audioRefresh.wait(since: version, milliseconds: delay, exact: true)
                            guard !Task.isCancelled, self.audioRefresh.version == version else { continue }
                            self.considerPredictiveSwitch()
                            // The write's own check reads Music next. The next sample waits for it.
                            if self.midiSetupSwitchTask != nil {
                                await self.audioRefresh.wait(since: version, milliseconds: 120)
                            }
                            continue
                        case let .sample(by):
                            interval = min(interval, max(15, milliseconds(until: by)))
                        }
                    }
                }
                await self.audioRefresh.wait(since: version, milliseconds: interval)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The file then says when RateCue stopped following Music's log.
        saveDecoderLabels(force: true)
        decoderLabelGapTask?.cancel()
        refresh?.cancel()
        automaticUpdateTask?.cancel()
        displayWake.hold(false)
        panelTask?.cancel()
        automaticPanelTask?.cancel()
        logEvidenceTask?.cancel()
        developerStatusTask?.cancel()
        midiSetupSwitchTask?.cancel()
        musicVolumeTask?.cancel()
        decoderFeed?.stopAndWait()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        audioRefresh.stop()
        audioChanges.stop()
    }

    /// Music can restart the position before its scripting interface shows the next track. While a decoder
    /// report says another item just began, wait briefly for the track to change instead of treating the
    /// sample as a replay of the old one. A track that really did replay is accepted once the wait ends.
    private func trackChangeHold(_ observed: PlaybackSample, pid: pid_t?, at now: TimeInterval) -> TrackChangeHold {
        guard pid != nil, pid == previousMusicPID,
              let old = previous?.playback, old.state == .playing,
              let new = observed.playback, new.state == .playing,
              let trackID = new.trackID, old.trackID == trackID,
              let oldPosition = old.position, let newPosition = new.position,
              oldPosition - newPosition > 0.5, newPosition >= 0 else {
            trackChangeHoldSince = nil
            return .none
        }
        if let since = trackChangeHoldSince {
            guard now - since >= 1.5 else { return .holding }
            trackChangeHoldSince = nil
            return .released
        }
        guard newPosition < 1.5, decoderTracker.hasUnclaimedStart(since: Date().addingTimeInterval(-3)) else {
            return .none
        }
        trackChangeHoldSince = now
        return .holding
    }

    /// Music's process now, nil when Music does not run. A look that misses it for a moment goes by the process found before.
    func resolveMusicPID() -> pid_t? {
        musicProcess.resolve(
            lookup: NSRunningApplication.runningApplications(withBundleIdentifier: musicBundleID).first?.processIdentifier
        )
    }

    private func tick() async {
        guard reloadSettings() else { return }
        updateDecoderFeed()
        let pid = resolveMusicPID()
        if musicProcess.consecutiveFallbacks == 1 {
            appendLog("Music process lookup came back empty; still following the running Music process")
        }
        let enabled = automation
        let folder = approvedFolder
        let generation = preferenceGeneration
        let spoilCount = audioRefresh.spoilCount
        // Music can leave the track's sample rate unanswered in one look and answer the rest. Read as it
        // came, that look would begin a new epoch for the same track, and the next one another.
        let before = pid != nil && pid == previousMusicPID ? previous?.playback : nil
        samplingMusic = true
        let (observedSample, alertsDevice) = await Task.detached {
            (PlaybackSample.collect(
                pid: pid, automation: enabled, folder: folder, includeRateEstimate: true, keepingRateOf: before
            ), AudioHardware.alertsOutput())
        }.value
        samplingMusic = false
        let sampleAvailableAt = ProcessInfo.processInfo.systemUptime
        if observedSample.playback?.state == .playing { sampleCost = sampleAvailableAt - observedSample.at }
        guard !Task.isCancelled, reloadSettings(), generation == preferenceGeneration, spoilCount == audioRefresh.spoilCount else {
            traceSample(
                observedSample, availableAt: sampleAvailableAt, disposition: .discarded,
                trackChanged: false, processChanged: pid != previousMusicPID
            )
            return
        }
        keepAlertsOffOutput(observedSample, alerts: alertsDevice)
        let holdPlayback = observationHold.retainPrevious(
            observedPlaybackAvailable: observedSample.playback != nil,
            sameProcess: pid != nil && pid == previousMusicPID,
            previousWasPlaying: previous?.playback?.state == .playing
        )
        let changeHold: TrackChangeHold = holdPlayback
            ? .none : trackChangeHold(observedSample, pid: pid, at: sampleAvailableAt)
        // RateCue itself pauses Music for a moment around a held write. That is not a change of playback.
        let switchHold = midiSetupSwitchHoldsPlayback && midiSetupSwitchTask != nil
            && pid != nil && pid == previousMusicPID
            && previous?.playback?.state == .playing && observedSample.playback?.state == .paused
        let sample: PlaybackSample
        if holdPlayback, let previous {
            appendLog("Holding current playback through transient Music observation failure")
            sample = previous
        } else if switchHold, let previous {
            sample = previous
        } else if changeHold == .holding, let previous {
            sample = previous
        } else {
            sample = observedSample
        }
        // Said once for a run of such looks, so that a Music that goes on not answering does not fill the log.
        if observedSample.rateKept, previous?.rateKept != true {
            appendLog("Music left the track's sample rate unanswered in one look; kept the rate it gave before")
        }
        if let pid, pid != decoderProcessID {
            // Lifecycle tags are local to one Music process. A lookup that merely failed is not a new process.
            if decoderProcessID != nil {
                resetDecoderTracking()
                lastPlayingTrackID = nil
                resumedAt = nil
            }
            decoderProcessID = pid
        }
        // What this look found, not what is kept through one without an answer.
        musicErrorPause.take(
            observedSample.playback?.state,
            lookBegan: Date(timeIntervalSinceNow: observedSample.at - ProcessInfo.processInfo.systemUptime)
        )
        // Before the evidence is applied below: a label read back can confirm a report in this pass.
        restoreDecoderLabels()
        if sample.playback?.state == .playing, let trackID = sample.playback?.trackID {
            if previous?.playback?.state != .playing {
                // Music logs the format again when a track resumes; a different track is matched by its start.
                resumedAt = lastPlayingTrackID == nil || lastPlayingTrackID == trackID ? Date() : nil
            } else if lastPlayingTrackID != trackID {
                resumedAt = nil
            }
            lastPlayingTrackID = trackID
        }
        let formatChanged = previous?.format != sample.format
        let repeatOrSeek = if changeHold == .released {
            true
        } else if let old = previous?.playback?.position, let new = sample.playback?.position {
            old - new > 0.5 && new >= 0 && new < 1
        } else { false }
        let playbackChanged = previous?.playback?.trackID != sample.playback?.trackID
            || previous?.playback?.state != sample.playback?.state
            || previous?.playback?.reportedRate != sample.playback?.reportedRate
            || previousMusicPID != pid || formatChanged || repeatOrSeek
        if changeHold != .holding {
            logPlaybackAnchor.observe(
                sample.playback, at: Date(),
                restarted: repeatOrSeek || previousMusicPID != pid
            )
            if sample.playback?.state == .playing, let trackID = sample.playback?.trackID,
               let startedAt = logPlaybackAnchor.startedAt(for: trackID) {
                trackStarts.note(trackID: trackID, startedAt: startedAt)
            }
        }
        if previous?.playback?.reportedRate != sample.playback?.reportedRate {
            automaticPanelTask?.cancel()
            automaticPanelAttemptEpoch = nil
            automaticPanelRetryAt = nil
            automaticPanelStatus = nil
            panelSnapshot = nil
        }
        let preferred = sample.preferredOutput(uid: preferredUID)
        audioChanges.update(preferred: preferred, musicPID: pid)
        let deviceChosen = previousDevice?.objectID != preferred?.objectID || previousDevice?.uid != preferred?.uid
            || appliedPreferenceGeneration != generation
        let routeChanged = previous?.route != sample.route || deviceChosen
        if playbackChanged || routeChanged || previous == nil {
            // A predicted write is meant to span the track change; everything else is tied to its epoch.
            if !midiSetupSwitchIsPredictive {
                midiSetupSwitchTask?.cancel()
                midiSetupSwitchTask = nil
                midiSetupStatus = nil
            }
            midiSetupAttempt = nil
            automaticPanelTask?.cancel()
            automaticPanelStatus = nil
            panelSnapshot = nil
            writeWarning = nil
            let trackChanged = if let old = previous?.playback?.trackID, let new = sample.playback?.trackID {
                old != new
            } else { false }
            trackArrival = nil
            if trackChanged, let before = previous, before.playback?.state == .playing,
               sample.playback?.state == .playing {
                let timing = TrackChangeTiming(
                    remainingBefore: TrackChangeTiming.remaining(
                        position: before.playback?.position, finish: before.playback?.finish,
                        sampleAge: sample.at - before.at
                    ),
                    positionNow: sample.playback?.position, sinceLastSample: sample.at - before.at,
                    positionBefore: TrackChangeTiming.carried(
                        position: before.playback?.position, sampleAge: sample.at - before.at
                    )
                )
                appendLog(timing.logLine)
                // How the track came to be showing decides how soon the item Music prepared for it is taken.
                if let trackID = sample.playback?.trackID { trackArrival = (trackID, sample.at, timing) }
            }
            playbackBoundary = sample.at
            panelBoundary.note(sample, before: previous, deviceChosen: deviceChosen)
            epoch = Epoch(playback: epoch.playback + (playbackChanged ? 1 : 0), route: epoch.route + (routeChanged ? 1 : 0))
            trace(.epoch, epoch: epoch)
            logEvidenceBackfilledEpoch = nil
            logEvidenceFailures = 0
            logEvidenceAttempts = 0
            nextLogEvidenceProbeAt = playbackBoundary + MusicLogProbeTiming.firstProbeDelay
            logEvidenceStatus = "Waiting for current-track decoder evidence…"
            rateDetectionMilliseconds = nil
            depthDetectionMilliseconds = nil
        }
        traceSample(
            observedSample, availableAt: sampleAvailableAt,
            disposition: holdPlayback || switchHold || changeHold == .holding ? .retainedPrevious : .used,
            trackChanged: !holdPlayback && !switchHold && changeHold != .holding && previous?.playback?.trackID != nil
                && sample.playback?.trackID != nil && previous?.playback?.trackID != sample.playback?.trackID,
            processChanged: pid != previousMusicPID
        )
        appliedPreferenceGeneration = generation
        previous = sample
        previousDevice = preferred
        previousMusicPID = pid
        let now = ProcessInfo.processInfo.systemUptime
        if rateDetectionMilliseconds == nil, sample.playback?.state == .playing,
           sample.playback?.reportedRate != nil {
            rateDetectionMilliseconds = max(0, Int(((now - playbackBoundary) * 1_000).rounded()))
        }
        // Decoder evidence first: a report that already arrived should reach the display and the switcher
        // in the same pass that first sees its track. Not in a pass whose look came back with nothing:
        // Music gives no answer while it changes the track it shows, and a report that arrived
        // meanwhile would be given to the track seen before.
        resolveStepUpWait()
        if !holdPlayback { applyDecoderEvidence() }
        applyFilePlayerEvidence()
        resolvePredictiveSwitch()
        considerPredictiveSwitch()
        let evidence = sample.format.map { [Evidence(epoch: epoch, source: .musicMetadata, at: sample.at, format: $0)] } ?? []
        let resolution = Confidence.resolve(evidence, epoch: epoch, since: playbackBoundary, now: now)
        let routeConfirmed = preferred.map { sample.route == [$0.objectID] } ?? false
        func alignmentInput(readback: Int?) -> AlignmentInput {
            var endpoints = sample.outputs.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.endpoint, $0.nominalRate) }) }
            if let preferred, readback != preferred.nominalRate {
                endpoints?[preferred.endpoint] = .some(readback)
            }
            return AlignmentInput(
                epoch: epoch, playbackBoundary: playbackBoundary, playing: sample.playback?.state == .playing,
                enabled: automatic, devicePresent: preferredUID == nil || preferred != nil,
                preferredIsConfirmedRoute: routeConfirmed, qualified: preferred.map(isQualified) ?? false,
                supportsTarget: resolution.format.rate.map { preferred?.supports($0) == true } ?? false,
                target: resolution.format.rate, readback: readback, endpoint: preferred?.endpoint, observedEndpoints: endpoints
            )
        }
        currentFormat = resolution.format
        let request = model.step(alignmentInput(readback: preferred?.nominalRate), now: now)
        traceAlignment()
        if let request {
            if let pid, let preferred {
                writeWarning = nil
                updateButton()
                let activeSettings = settings
                let worker = Task.detached(priority: .userInitiated) {
                    RateConfirmation.apply(request, device: preferred, sample: sample, musicPID: pid, settings: activeSettings)
                }
                let outcome = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                model.receive(outcome.disposition, for: request)
                guard !Task.isCancelled, reloadSettings(), generation == preferenceGeneration else { return }
                guard MusicProcessFollower.isMusic(pid) else { return }
                if let readback = outcome.readback, readback.rate == request.rate {
                    _ = model.step(alignmentInput(readback: readback.rate), now: readback.at)
                    if let confirmedSample = outcome.verifiedSample, model.confirmedWrite == request {
                        previous = confirmedSample
                        previousDevice = confirmedSample.preferredOutput(uid: preferredUID)
                        let elapsed = Int(((readback.at - request.requestedAt) * 1_000).rounded())
                        appendLog("Readback confirmed \(request.rate) Hz in \(elapsed) ms; playback and route rechecked")
                    }
                }
                writeWarning = outcome.warning
            } else {
                model.receive(.failed, for: request)
                writeWarning = "Music or the selected device disappeared before the rate write."
            }
        }
        let message = status(sample: previous)
        if message != lastMessage {
            appendLog(message)
            lastMessage = message
        }
        scheduleAutomaticPanelRead()
        scheduleLogEvidenceRead()
        scheduleTrackKindRead()
        scheduleFilePlayerRead()
        traceAlignment()
        if panelSnapshot != nil,
           let resolution = depthResolution(for: previous),
           resolution.provenance.contains(.decoderLog) {
            panelSnapshot = nil
        }
        let statusNow = ProcessInfo.processInfo.systemUptime
        if settings.developerMode, statusNow - lastDeveloperRefreshAt >= 5 {
            refreshDeveloperStatus(check: .localOnly)
        }
        updateButton()
    }

    private func isQualified(_ output: OutputDevice) -> Bool {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let version = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        return output.isWiredExternal && qualifiedConfigurations.contains {
            $0["macOS"] == version && $0["deviceUID"] == output.uid
        }
    }

    /// Keep Alerts Off the Output Device: when macOS plays alerts and sound effects through the device
    /// chosen under Select Output Device, send them to the Mac's built-in output. It is looked at on
    /// every pass, so it acts when a device is chosen, when RateCue starts, when the device reconnects
    /// and when macOS or a person sends alerts to that device again. Nothing is put back afterwards.
    private func keepAlertsOffOutput(_ sample: PlaybackSample, alerts: UInt32?) {
        let outputs = sample.outputs ?? []
        let chosen = sample.preferredOutput(uid: preferredUID)
        let decision = AlertsOutput.decide(
            enabled: settings.keepAlertsOffOutput, chosen: chosen, alerts: alerts, outputs: outputs
        )
        alertsDecision = decision
        alertsDeviceName = alerts.flatMap { id in outputs.first { $0.objectID == id }?.name }
        alertsOnOutputDevice = chosen.flatMap { device in alerts.map { $0 == device.objectID } }
        guard let chosen else {
            alertsNotedFor = nil
            return
        }
        switch decision {
        case .leave(.noBuiltInOutput):
            guard alertsNotedFor != chosen.endpoint else { return }
            alertsNotedFor = chosen.endpoint
            appendLog(AlertsOutput.noBuiltInLogLine(chosen: chosen.name))
        case .leave:
            alertsNotedFor = nil
        case let .move(target):
            guard alertsMoveTask == nil, alertsNotedFor != chosen.endpoint else { return }
            alertsMoveTask = Task { [weak self] in
                let attempt = await Task.detached { AlertsOutput.move(to: target) }.value
                guard let self else { return }
                self.alertsMoveTask = nil
                if attempt != .moved { self.alertsNotedFor = chosen.endpoint }
                self.appendLog(AlertsOutput.logLine(attempt, from: chosen.name, to: target.name))
                self.audioRefresh.signal()
            }
        }
    }

    func reloadSettings() -> Bool {
        do {
            let next = try store.read()
            if next.autoSwitch != automatic || next.monitorMusic != automation || next.preferredOutputUID != preferredUID
                || next.authorizedAudioPath != settings.authorizedAudioPath {
                preferenceGeneration += 1
                permissionMessage = nil
            }
            if next.invalidatesAutomaticPanelRead(comparedTo: settings) {
                automaticPanelTask?.cancel()
                automaticPanelAttemptEpoch = nil
                automaticPanelRetryAt = nil
                automaticPanelStatus = nil
                if next.monitorMusic != automation { panelSnapshot = nil }
            }
            if next.stopsSwitch(comparedTo: settings) {
                midiSetupSwitchTask?.cancel()
                midiSetupSwitchTask = nil
                midiSetupSwitchIsPredictive = false
                predictiveSwitch = nil
                settlePredictedSwitch("cancelled")
            }
            if next.weighsTrackAgain(comparedTo: settings) {
                midiSetupAttempt = nil
                midiSetupStatus = nil
                midiSetupWritten = nil
                depthRoom = DepthRoom()
                predictiveAttemptLifecycle = nil
                predictiveWakeAt = nil
                stepUpWait = nil
                // Let the current evidence be weighed again under the new options.
                appliedDecoderEvidence = nil
            }
            if !settingsRead {
                // The device is as the run before left it. With the option off, what that one kept is let go.
                let kept = next.midiSetupSwitcher && next.givesDepthRoom ? DepthRoom.Given.kept(in: defaults) : nil
                depthRoom = DepthRoom(given: kept)
                if kept == nil { DepthRoom.Given.keep(nil, in: defaults) }
            }
            listenersChoice.take(from: settingsRead ? settings : nil, to: next)
            settingsRead = true
            if next.developerMode != settings.developerMode {
                developerStatusTask?.cancel()
                developerStatusTask = nil
                developerStatus = nil
                developerModels = nil
                lastModelCheck = nil
                developerAnnouncement = nil
                developerFullCheckWanted = false
                if next.developerMode {
                    lastDeveloperRefreshAt = 0
                }
            }
            let updateOptionChanged = next.automaticUpdateCheck != settings.automaticUpdateCheck
            settings = next
            settingsError = nil
            if updateOptionChanged { scheduleAutomaticUpdateCheck() }
            return true
        } catch {
            automaticPanelTask?.cancel()
            let message = error.localizedDescription
            if settingsError != message { appendLog(message) }
            settingsError = message
            updateButton()
            return false
        }
    }

    func updatePreference(_ edit: SettingEdit) {
        do {
            try store.apply([edit])
            if reloadSettings() { updateButton() }
            // What the listener has asked for is not left to the look that is due next. The one that is
            // begun now weighs the track that plays by it, and sets the device.
            if listenersChoice.isPending { audioRefresh.signal() }
        } catch {
            alert("Could not update RateCue preferences", detail: error.localizedDescription)
        }
    }

    func status(sample: PlaybackSample?) -> String {
        if let settingsError { return settingsError }
        if let permissionMessage { return permissionMessage }
        if let sample, sample.outputs == nil { return "Core Audio device list unavailable" }
        if model.state == .unavailable { return model.state.rawValue }
        if preferredUID == nil && sample?.playback?.state == .playing { return "Select a preferred output device" }
        if let sample, sample.playback?.state != .playing { return sample.message }
        if let writeWarning { return writeWarning }
        // The alignment states describe authorized local files. Catalog playback is described by its evidence.
        if model.state == .unknown, sample?.format == nil {
            let display = formatDisplay()
            guard display.format.rate != nil else { return model.state.rawValue }
            if display.certainty == .decoderConfirmed, let match = deviceMatch(display, sample: sample) {
                return match.text
            }
            return display.certainty.isEstimate ? "Track format estimated" : display.certainty.rawValue
        }
        return model.state.rawValue
    }

    /// Whether the device has the format of the track on display, while RateCue can say.
    func deviceMatch(_ display: FormatDisplay, sample: PlaybackSample?) -> DeviceMatch? {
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
    func hasDepthRoom(_ display: FormatDisplay) -> Bool {
        settings.midiSetupSwitcher && depthRoom.explains(previousDevice, for: display.format)
    }

    func formatDisplay() -> FormatDisplay {
        // With Monitor Apple Music off there is no format to show, from the moment it is turned off: the
        // last sample taken while it was on is not shown until the next one replaces it.
        return FormatDisplay(
            verified: currentFormat, playback: automation ? previous?.playback : nil, panel: panelSnapshot, epoch: epoch,
            depthEstimate: depthResolution(for: previous), decoder: decoderConfirmation(),
            decoderReport: unconfirmedDecoderReport(), trackKind: currentTrackKind,
            filePlayer: currentFilePlayerCue
        )
    }

    func depthResolution(for sample: PlaybackSample?) -> DepthResolution? {
        guard let context = depthContext(for: sample) else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        let correlated = depthCorrelation.resolve(
            context: context, rateHz: sample?.playback?.reportedRate, now: now
        )
        return correlated
    }

    func depthContext(for sample: PlaybackSample?) -> DepthContext? {
        guard let trackID = sample?.playback?.trackID else { return nil }
        let routeID = sample?.route?.map(String.init).joined(separator: ",")
            ?? sample?.preferredOutput(uid: preferredUID)?.endpoint
            ?? previousDevice?.endpoint
            ?? "unconfirmed"
        guard !routeID.isEmpty else { return nil }
        return DepthContext(epoch: epoch, trackID: trackID, routeID: routeID)
    }

    func updateButton() {
        noteMusicLevel()
        guard let button = item.button else { return }
        let display = formatDisplay()
        if depthDetectionMilliseconds == nil, display.format.depth != nil {
            depthDetectionMilliseconds = max(
                0, Int(((ProcessInfo.processInfo.systemUptime - playbackBoundary) * 1_000).rounded())
            )
        }
        let warning = [.unavailable, .failed, .drift, .unsupportedRate, .unsupportedRoute, .unavailableReadback].contains(model.state)
            || writeWarning != nil
            // Another app switching the same device is a conflict only while RateCue switches too.
            || OtherRateSwitchers.warns(of: otherSwitchers, rateCueSwitches: rateCueSwitches)
            // Below full scale Music's digital volume makes the samples smaller: the format still matches.
            // That concerns a listener who has RateCue set the device, so it is a warning only then.
            || MusicVolume.warns(musicVolume, rateCueSwitches: rateCueSwitches)
        // So does the level Music gives a track by Sound Check, which its volume does not show. That is
        // Music's doing, and with a station nothing stops it, so it has an arrow of its own, after the format.
        let arrow = MusicLevel.arrow(for: musicLevel, rateCueSwitches: rateCueSwitches)
        let darkBar = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let title = if let panelPrompt {
            NSAttributedString(string: panelPrompt)
        } else {
            MenuBarBrand.title(
                display.statusBarTitle(showRate: showRate, showDepth: showDepth), arrow: arrow, darkBar: darkBar
            )
        }
        if !button.attributedTitle.isEqual(to: title) { button.attributedTitle = title }
        // The mark leads whatever the title says, unless the listener has switched it off, and stands alone
        // when the title is empty. A warning is put in the same image, to its left.
        // In the icon's colors while RateCue watches Music, in the set made for the bar's light or dark
        // look; in the bar's own color, and dimmed, while it does not.
        let picture = MenuBarBrand.Picture(
            style: MenuBarBrand.style(monitoring: automation, darkBar: darkBar),
            showsMark: MenuBarBrand.showsMark(settings.showMark, title: title.string), warning: warning
        )
        if self.picture != picture {
            self.picture = picture
            button.image = picture.image
        }
        let position: NSControl.ImagePosition =
            button.image == nil ? .noImage : title.length == 0 ? .imageOnly : .imageLeading
        if button.imagePosition != position { button.imagePosition = position }
        // Dimmed while RateCue is not watching Music. The item still opens its menu.
        if button.appearsDisabled == automation { button.appearsDisabled = !automation }
        // The model's scores explain an estimate; a confirmed format does not need them.
        // Nor does a decoder report shown as an estimate: its depth is one the model does not weigh.
        // Nor does a file Music describes as lossy: it has no bit depth to weigh.
        // Nor does a track shown from Music's file player report: Music gives the model no rate for it.
        let correlation = display.certainty.isConfirmed || display.certainty == .decoderReported
            || display.certainty == .trackKind || display.certainty == .filePlayer
            ? "" : depthResolution(for: previous).map {
            " • Bit depth: 16-bit \($0.posterior16)% / 24-bit \($0.posterior24)%"
        } ?? ""
        let statusText = status(sample: previous)
        button.toolTip = display.certainty.rawValue
            + (statusText == display.certainty.rawValue ? "" : " • \(statusText)") + correlation
            + (OtherRateSwitchers.warning(for: otherSwitchers, rateCueSwitches: rateCueSwitches).map { " • \($0.title)" } ?? "")
            + (MusicVolume.warning(for: musicVolume, rateCueSwitches: rateCueSwitches).map { " • \($0.title)" } ?? "")
            + (MusicLevel.warning(for: musicLevel, rateCueSwitches: rateCueSwitches).map { " • \($0.title)" } ?? "")
            + (trackMaster.map { $0.kind == .other ? "" : " • \($0.explanation.title)" } ?? "")
        button.setAccessibilityLabel(
            panelPrompt.map { "RateCue: \($0). \(display.certainty.rawValue)." }
                ?? display.spokenLabel(
                    showRate: showRate, showDepth: showDepth, warning: warning, arrow: arrow, status: statusText
                )
        )
        publishMenuDiagnostics(display: display, title: MenuBarBrand.itemText(title.string, warning: warning))
        if firstTrackTrace != nil {
            let source: FirstTrackTrace.DepthSource? = switch display.certainty {
            case .verified where display.format.depth != nil: .qualifiedLocal
            case .panelSnapshot where display.format.depth != nil: .panel
            // A confirmed depth comes from the same decoder record as a correlated one, corroborated.
            case .correlated where display.format.depth != nil,
                 .decoderConfirmed where display.format.depth != nil: .correlation
            default: nil
            }
            let depth = source == nil ? nil : display.format.depth
            let signature = "\(depth ?? 0)|\(source?.rawValue ?? "")|\(epoch.playback)|\(epoch.route)"
            if signature != tracedDisplay {
                tracedDisplay = signature
                trace(.display, epoch: epoch, depth: depth, depthSource: source)
            }
        }
    }

    func appendLog(_ message: String) {
        logs.append("\(Date().formatted(date: .omitted, time: .standard))  \(message)")
        if logs.count > 100 { logs.removeFirst(logs.count - 100) }
    }

    /// Explicit CLI, MCP or test-harness request. Every action mirrors a menu function, without its alerts.
    @objc private func handleAppRequest(_ notification: Notification) {
        guard let request = AppExchange.request(from: notification.userInfo) else { return }
        func reply(_ result: Result<Any, AppExchange.Failure>) {
            do { try AppExchange.respond(result, to: request.identifier) }
            catch { appendLog("Could not answer an app request") }
        }
        switch request.action {
        case .traceExport, .traceRestart, .traceStop:
            guard firstTrackTraceEnabled else { reply(.failure(.traceDisabled)); return }
            if request.action == .traceStop {
                deleteFirstTrackTrace()
                reply(.success(["stopped": true]))
                return
            }
            if request.action == .traceRestart { restartFirstTrackTrace() }
            guard let recorder = firstTrackTrace,
                  let trace = try? recorder.snapshot(at: ProcessInfo.processInfo.systemUptime).exchangeObject() else {
                reply(.failure(firstTrackTrace == nil ? .traceStopped : .failed))
                return
            }
            reply(.success(trace))
        case .logs:
            reply(.success(["logs": logs]))
        case .diagnostics:
            reply(.success([
                "text": diagnosticsText(), "accessibilityAccess": MusicFormatPanel.hasAccessibilityAccess,
                "musicAccessWithheld": musicAccessWithheld != nil,
                "firstTrackTraceEnabled": firstTrackTraceEnabled, "firstTrackCaptureActive": firstTrackTrace != nil
            ] as [String: Any]))
        case .qualificationSnapshot:
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(qualificationSnapshot()),
                  let object = try? JSONSerialization.jsonObject(with: data) else { reply(.failure(.failed)); return }
            reply(.success(object))
        case .loginItem:
            do {
                if request.argument == "on" { try SMAppService.mainApp.register() }
                if request.argument == "off" { try SMAppService.mainApp.unregister() }
            } catch {
                appendLog("Launch at Login: \(error.localizedDescription)")
                reply(.failure(.failed))
                return
            }
            let status = switch SMAppService.mainApp.status {
            case .enabled: "enabled"
            case .requiresApproval: "requiresApproval"
            case .notRegistered: "notRegistered"
            default: "notFound"
            }
            reply(.success(["status": status]))
        case .playback:
            guard let command = request.argument, let pid = resolveMusicPID() else { reply(.failure(.musicUnavailable)); return }
            Task {
                let outcome = await Task.detached { MusicObserver.transport(command, pid: pid) }.value
                reply(outcome.map { .success($0.object) } ?? .failure(.musicUnavailable))
            }
        case .quit:
            reply(.success(["quitting": true]))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
        }
    }

    /// Takes or releases the display assertion to match the option and what Music is doing.
    func updatePresentationMode() {
        let now = ProcessInfo.processInfo.systemUptime
        let playing = automation && previous?.playback?.state == .playing
        if playing { lastPlayingAt = now }
        let keep = PresentationMode.keepsDisplayAwake(
            enabled: settings.presentationMode && automation, playing: playing, lastPlayingAt: lastPlayingAt, now: now
        )
        guard displayWake.hold(keep) else { return }
        appendLog(PresentationMode.logLine(keepingAwake: keep))
        updateButton()
    }

    /// Reads what RateCue and the processes it started have used, for the Processor and Memory lines.
    func sampleResources(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - resourcesSampledAt >= ResourceMeter.interval else { return }
        resourcesSampledAt = now
        if let sample = ResourceSample.current() { resourceMeter.note(sample) }
    }

    /// Looks for other apps that change the device's sample rate. It only reports them, and warns of
    /// them only while RateCue switches too.
    func refreshOtherSwitchers(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - otherSwitchersCheckedAt >= 5 else { return }
        otherSwitchersCheckedAt = now
        let found = OtherRateSwitchers.running(among: NSWorkspace.shared.runningApplications.map {
            RunningAppIdentity(bundleIdentifier: $0.bundleIdentifier, executableName: $0.executableURL?.lastPathComponent)
        })
        guard found != otherSwitchers else { return }
        OtherRateSwitchers.logLines(from: otherSwitchers, to: found).forEach(appendLog)
        otherSwitchers = found
        updateButton()
    }

    @objc func showOtherSwitcherWarning() {
        guard let warning = OtherRateSwitchers.warning(for: otherSwitchers, rateCueSwitches: rateCueSwitches) else { return }
        alert(warning.title, detail: warning.detail)
    }

    /// Reads Music's digital volume, for `menu-status` and Copy Diagnostics, and for the warning shown
    /// while it is below full scale and RateCue switches. One Apple Event every two seconds while Music
    /// can be read, playing or not, whether or not RateCue switches. It waits out a track change, when
    /// Music's answers are wanted for the format. RateCue never changes the volume.
    func refreshMusicVolume() {
        let now = ProcessInfo.processInfo.systemUptime
        // A reading belongs to the Music it came from, and is dropped when Music stops giving one.
        if musicVolume != nil, !automation || previousMusicPID != musicVolumePID
            || now - musicVolumeReadAt > MusicVolume.staleAfter {
            noteMusicVolume(nil)
        }
        let trackChangeNear = model.state == .aligning || midiSetupSwitchTask != nil || predictiveSwitch != nil
            || trackChangeHoldSince != nil || (predictiveWakeAt.map { $0 - now < 2 } ?? false)
            || decoderTracker.hasUnclaimedStart(since: Date().addingTimeInterval(-2))
        guard automation, musicVolumeTask == nil, let pid = previousMusicPID, previous?.playback != nil,
              MusicVolume.shouldRead(now: now, lastAsked: musicVolumeAskedAt, trackChangeNear: trackChangeNear)
        else { return }
        musicVolumeAskedAt = now
        musicVolumeTask = Task { [weak self] in
            let volume = await Task.detached { (try? MusicObserver.soundVolume(pid: pid)) ?? nil }.value
            guard let self else { return }
            self.musicVolumeTask = nil
            guard !Task.isCancelled, let volume, self.automation, self.previousMusicPID == pid else { return }
            self.musicVolumePID = pid
            self.musicVolumeReadAt = ProcessInfo.processInfo.systemUptime
            self.noteMusicVolume(volume)
        }
    }

    private func noteMusicVolume(_ volume: Int?) {
        guard volume != musicVolume else { return }
        if let line = MusicVolume.logLine(from: musicVolume, to: volume) { appendLog(line) }
        musicVolume = volume
        if volume == nil { musicVolumePID = nil }
        updateButton()
    }

    @objc func showMusicVolumeWarning() {
        guard let warning = MusicVolume.warning(for: musicVolume, rateCueSwitches: rateCueSwitches) else { return }
        alert(warning.title, detail: warning.detail)
    }

    /// Takes the level Music plays the current track at, from what its log said so far. The session log
    /// says when Music begins or stops changing it. A level that is not known has no line, so a pause
    /// and a change of track have none.
    private func noteMusicLevel() {
        trackMaster = currentTrackMaster
        musicLevel = currentMusicLevel
        pausedTrack.note(previous?.playback, item: currentLevelledItem)
        guard let musicLevel else { return }
        if let line = MusicLevel.logLine(from: musicLevelLogged, to: musicLevel) { appendLog(line) }
        musicLevelLogged = musicLevel
    }

    @objc func showMusicLevelWarning() {
        guard let warning = MusicLevel.warning(
            for: musicLevel, rateCueSwitches: rateCueSwitches, bits: levelBits(formatDisplay(), sample: previous)
        ) else { return }
        alert(warning.title, detail: warning.detail)
    }

    /// How many of the track's bits get through to the device, as Music's level leaves them.
    func levelBits(_ display: FormatDisplay, sample: PlaybackSample?) -> LevelBits? {
        LevelBits(
            level: musicLevel, volume: musicVolume, track: display.format.depth,
            device: previousDevice?.physicalFormat?.bitDepth, match: deviceMatch(display, sample: sample)?.answer
        )
    }

    @objc func showTrackMaster() {
        guard let explanation = trackMaster?.explanation else { return }
        alert(explanation.title, detail: explanation.detail)
    }

    @objc func quit() { NSApp.terminate(self) }

    func alert(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate()
        alert.runModal()
    }
}

let arguments = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
if let command = arguments.first, ["--make-fixtures", "--make-qualification-kit"].contains(command) {
    guard arguments.count == 2 else {
        FileHandle.standardError.write(Data("Usage: RateCue \(command) <new-folder>\n".utf8))
        exit(2)
    }
    do {
        let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
        if command == "--make-qualification-kit" {
            try QualificationFixtures.generateKit(at: folder)
        } else {
            try QualificationFixtures.generate(at: folder)
        }
        print("Generated ALAC fixtures and WAV references in \(folder.path)")
    } catch {
        FileHandle.standardError.write(Data("Fixture generation failed: \(error.localizedDescription)\n".utf8))
        exit(1)
    }
    exit(0)
}

if arguments.first == "--compare-pcm" {
    let offset: Int64?
    if arguments.count == 3 {
        offset = nil
    } else if arguments.count == 5, arguments[3] == "--offset-frames",
              let parsed = Int64(arguments[4]), parsed >= 0 {
        offset = parsed
    } else {
        FileHandle.standardError.write(Data("Usage: RateCue --compare-pcm <reference> <candidate> [--offset-frames <nonnegative-integer>]\n".utf8))
        exit(2)
    }
    do {
        let report = try PCMComparison.compare(reference: URL(fileURLWithPath: arguments[1]),
                                               candidate: URL(fileURLWithPath: arguments[2]), offset: offset)
        print(report.summary)
        exit(report.verdict == .identical ? 0 : 1)
    } catch {
        FileHandle.standardError.write(Data("PCM comparison failed: \(error.localizedDescription)\n".utf8))
        exit(2)
    }
}

if arguments.first == "--diagnose" {
    guard let outputs = AudioHardware.outputs() else {
        FileHandle.standardError.write(Data("Core Audio device list unavailable\n".utf8))
        exit(1)
    }
    for output in outputs {
        let format = output.nominalRate.map { FormatText.format(rate: $0, depth: output.physicalFormat?.bitDepth) }
            ?? "rate unknown"
        let rates = output.availableRates.map {
            $0.lowerBound == $0.upperBound
                ? FormatText.rate(Int($0.lowerBound))
                : "\(FormatText.rate(Int($0.lowerBound)))–\(FormatText.rate(Int($0.upperBound)))"
        }.joined(separator: ", ")
        let depths = output.nominalRate.map(output.bitDepths(at:)) ?? []
        let depthChoices = depths.isEmpty
            ? "bit depth not switchable" : "bit depths " + depths.map(FormatText.depth).joined(separator: ", ")
        print("\(output.name): \(format); \(output.isRateSettable ? "rate writable" : "rate read-only"); \(rates); \(depthChoices)")
    }
    exit(0)
}

if !arguments.isEmpty {
    exit(RateCueCLI.run(arguments))
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
private let delegate = RateCueApp()
app.delegate = delegate
app.run()
