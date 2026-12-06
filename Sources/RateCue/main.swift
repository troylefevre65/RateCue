// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import AVFoundation
import RateCuePlatform
import RateCuePolicy
import Foundation
import ServiceManagement

private let musicBundleID = PlaybackSample.musicBundleID

private struct QualificationSnapshot: Encodable {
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
private struct MIDISetupAttempt: Equatable {
    let epoch: Epoch
    let rate: Int
    let depth: Int?
}

private struct AppliedDecoderEvidence: Equatable {
    let context: DepthContext
    let lifecycle: String
    let report: DecoderLifecycleTracker.Stamp
}

/// A format written ahead of a predicted track boundary, kept until Music confirms or contradicts it.
private struct PredictiveSwitch {
    let lifecycle: String
    let endingTrackID: String
    let boundary: TimeInterval
    let firedAt: TimeInterval
    let previousRate: Int
    let previousDepth: Int?
    let summary: String
}

/// The timing of the last predicted write, published in the snapshot until the next one replaces it.
private struct PredictedSwitchRecord {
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
private final class RateCueApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let defaults = UserDefaults.standard
    private let store = SettingsStore()
    private var settings = RateCueSettings()
    /// What GitHub answered the last time it was asked for the releases.
    private var updateOutcome: UpdateCheck.Outcome?
    private var updateCheckInFlight = false
    /// True when the listener asked for the check in flight, so its result is shown and not only logged.
    private var updateCheckAnnounces = false
    private var updateCheckFailedAt: Date?
    private var automaticUpdateTask: Task<Void, Never>?
    private let displayWake = DisplayWake()
    /// When Music was last seen playing, for Presentation Mode.
    private var lastPlayingAt: TimeInterval?
    /// Other apps running that change the device's sample rate, by name.
    private var otherSwitchers: [String] = []
    private var otherSwitchersCheckedAt = -Double.infinity
    /// What Keep Alerts Off the Output Device found on the last pass.
    private var alertsDecision = AlertsOutput.Decision.leave(.alertsDeviceUnknown)
    /// The name of the device macOS plays alerts and sound effects through.
    private var alertsDeviceName: String?
    /// True when that device is the one chosen under Select Output Device; nil when that is not known.
    private var alertsOnOutputDevice: Bool?
    private var alertsMoveTask: Task<Void, Never>?
    /// The chosen device for which a failed move, or a Mac with no built-in output, is already in the
    /// session log, so that neither is tried or written again on every pass.
    private var alertsNotedFor: String?
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// How the mark in the menu bar item is drawn now, so that its image is replaced only on a change.
    private var markStyle: MenuBarBrand.Style?
    private let menu = NSMenu()
    private var refresh: Task<Void, Never>?
    private var activationObserver: NSObjectProtocol?
    private let audioRefresh = AudioRefreshGate()
    private lazy var audioChanges = AudioChangeMonitor(
        onChange: { [weak self] in self?.audioRefresh.signal() },
        onError: { [weak self] message in self?.appendLog(message) }
    )
    private var model = AlignmentMachine()
    private var epoch = Epoch(playback: 0, route: 0)
    private var playbackBoundary: TimeInterval = 0
    private var observedTrackChange = false
    private let verifier = VerificationMonitor()
    private var previous: PlaybackSample?
    private var previousDevice: OutputDevice?
    private var previousMusicPID: pid_t?
    private var currentFormat = Format()
    private var panelSnapshot: PanelFormatSnapshot?
    private var depthCorrelation = BitDepthCorrelationEngine()
    private var logEvidenceTask: Task<Void, Never>?
    private var nextLogEvidenceProbeAt = 0.0
    private var logEvidenceBackfilledEpoch: Epoch?
    private var logEvidenceFailures = 0
    private var logEvidenceAttempts = 0
    private var logEvidenceStatus = "Not attempted"
    /// Music's description of the file of a track that has no decoder report, read once for the track.
    private var trackKindCue: TrackKindCue?
    private var trackKindReadFor: String?
    private var trackKindTask: Task<Void, Never>?
    private var trackKindRetryAt: TimeInterval = 0
    private var logPlaybackAnchor = MusicPlaybackLogAnchor()
    private var rateDetectionMilliseconds: Int?
    private var depthDetectionMilliseconds: Int?
    private var observationHold = TransientPlaybackObservationHold()
    private let developerController = StreamWatchDeveloper()
    private var developerStatus: StreamWatchDeveloper.Snapshot?
    private var developerStatusTask: Task<Void, Never>?
    /// What a menu item asked to be told when the status read ends. A menu closes when an item is
    /// chosen, so an item that only refreshed the rows would show nothing.
    private enum DeveloperAnnouncement { case model, status }
    private var developerAnnouncement: DeveloperAnnouncement?
    /// A full check was asked for while another read was under way; it runs when that one ends.
    private var developerFullCheckWanted = false
    private var lastDeveloperRefreshAt = 0.0
    private let developerModelStore = StreamWatchModels()
    private var developerModels: StreamWatchModels.State?
    /// The last answer the agent's model endpoint gave. A hosted endpoint is asked only on request.
    private var lastModelCheck: StreamWatchDeveloper.LLMSnapshot?
    private var midiSetupSwitchTask: Task<Void, Never>?
    private var midiSetupSwitchToken = 0
    private var midiSetupSwitchIsPredictive = false
    /// True while a write in flight may have Music paused, so that pause is not read as the listener's.
    private var midiSetupSwitchHoldsPlayback = false
    private var midiSetupAttempt: MIDISetupAttempt?
    private var midiSetupStatus: String?
    /// The track and format this app last wrote, so a later "already aligned" is not blamed on another switcher.
    private var midiSetupWritten: (trackID: String, summary: String)?
    private var musicProcess = MusicProcessFollower()
    private var decoderProcessID: pid_t?
    private var decoderTracker = DecoderLifecycleTracker()
    private var decoderFeed: MusicDecoderFeed?
    private var decoderFeedState: MusicDecoderFeed.State = .stopped
    private var decoderFeedNote: String?
    private var appliedDecoderEvidence: AppliedDecoderEvidence?
    private var lastPlayingTrackID: String?
    private var resumedAt: Date?
    private var trackChangeHoldSince: TimeInterval?
    private var predictiveSwitch: PredictiveSwitch?
    /// The item whose format was written ahead and whose decoder report has since arrived.
    private var preparedLifecycle: String?
    private var predictiveAttemptLifecycle: String?
    private var predictiveWakeAt: TimeInterval?
    /// How long the last sample of playing music took to collect.
    private var sampleCost: TimeInterval = 0.14
    private var predictedSwitchRecord: PredictedSwitchRecord?
    private var stepBack = StepBackWatch()
    private var transportCommands = TransportCommandWatch()
    /// Where the step back that `stepBack` is following came from.
    private var stepBackOrigin = TransportCommandWatch.Origin.window
    private let menuDiagnostics = MenuDiagnosticsStore()
    private var lastMenuDiagnosticsAt = 0.0
    private var lastMenuDiagnosticsSignature: String?
    private var lastMenuDiagnosticsWriteAt = 0.0
    private var menuDiagnosticsError: String?
    private var resourceMeter = ResourceMeter()
    private var resourcesSampledAt = 0.0
    private let firstTrackTraceEnabled = ProcessInfo.processInfo.environment["RATECUE_FIRST_TRACK_TRACE"] == "1"
    private var firstTrackTrace: FirstTrackTraceRecorder?
    private var tracedDisplay: String?
    private var tracedAlignment: String?
    private var panelTask: Task<Void, Never>?
    private var panelPrompt: String?
    private var automaticPanelTask: Task<Void, Never>?
    private var automaticPanelAttemptEpoch: Epoch?
    private var automaticPanelAttempts = 0
    private var automaticPanelRetryAt: TimeInterval?
    private var automaticPanelStatus: String?
    private var lastMessage = ""
    private var permissionMessage: String?
    private var settingsError: String?
    private var writeWarning: String?
    private var logs: [String] = []
    private var preferenceGeneration = 0
    private var appliedPreferenceGeneration = -1
    private var showRate: Bool { settings.showSampleRate }
    private var showDepth: Bool { settings.showBitDepth }
    private var automatic: Bool { settings.autoSwitch }
    private var automation: Bool { settings.monitorMusic }
    /// True when RateCue is set to change the device's format itself.
    private var rateCueSwitches: Bool { settings.midiSetupSwitcher || settings.autoSwitch }
    private var preferredUID: String? { settings.preferredOutputUID }
    private var approvedFolder: URL? { settings.authorizedAudio }
    private let qualifiedConfigurations = Bundle.main.object(forInfoDictionaryKey: "RateCueQualifiedLocalOutputs") as? [[String: String]] ?? []
    private var verificationProfiles: [SensorProfile] = []

    private var profile: SensorProfile? { verificationProfiles.first { $0.deviceUID == preferredUID } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if firstTrackTraceEnabled { restartFirstTrackTrace() }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(handleAppRequest(_:)),
            name: AppExchange.notification, object: nil, suspensionBehavior: .deliverImmediately
        )
        if let raw = Bundle.main.object(forInfoDictionaryKey: "RateCueSensorProfiles") {
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0)
                verificationProfiles = try PropertyListDecoder().decode([SensorProfile].self, from: data)
            } catch {
                appendLog("Hardware verification profiles could not be read: \(error.localizedDescription)")
            }
        }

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
                await self.tick()
                self.updatePresentationMode()
                self.refreshOtherSwitchers()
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
        refresh?.cancel()
        automaticUpdateTask?.cancel()
        displayWake.hold(false)
        panelTask?.cancel()
        automaticPanelTask?.cancel()
        logEvidenceTask?.cancel()
        developerStatusTask?.cancel()
        midiSetupSwitchTask?.cancel()
        decoderFeed?.stopAndWait()
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        audioRefresh.stop()
        audioChanges.stop()
        verifier.stop()
    }

    /// Follows Music's decoder records as they are written while monitoring is on.
    private func updateDecoderFeed() {
        if automation, decoderFeed == nil {
            let feed = MusicDecoderFeed(
                onEvents: { [weak self] events in
                    Task { @MainActor [weak self] in self?.receiveDecoderEvents(events) }
                },
                onState: { [weak self] state in
                    Task { @MainActor [weak self] in self?.decoderFeedChanged(state) }
                }
            )
            decoderFeed = feed
            feed.start()
        } else if !automation, let feed = decoderFeed {
            feed.stop()
            decoderFeed = nil
            decoderFeedState = .stopped
            decoderFeedNote = nil
            resetDecoderTracking()
        }
    }

    private func resetDecoderTracking() {
        decoderTracker = DecoderLifecycleTracker()
        appliedDecoderEvidence = nil
        predictiveSwitch = nil
        settlePredictedSwitch("cancelled")
        preparedLifecycle = nil
        predictiveAttemptLifecycle = nil
        predictiveWakeAt = nil
        trackChangeHoldSince = nil
    }

    private func decoderFeedChanged(_ state: MusicDecoderFeed.State) {
        guard decoderFeed != nil else { return }
        decoderFeedState = state
        if case let .retrying(reason) = state, decoderFeedNote != reason {
            decoderFeedNote = reason
            appendLog("Decoder feed: \(reason) Retrying; log backfill continues.")
        }
        audioRefresh.signal()
    }

    private func receiveDecoderEvents(_ events: [MusicDecoderEvent]) {
        guard automation, decoderFeed != nil else { return }
        var look = false
        var skip: (at: Date, origin: TransportCommandWatch.Origin)?
        for event in events {
            let taken = decoderTracker.ingest(event)
            if event.kind == .skipRequested || event.kind == .backRequested {
                look = true
                // Music logs a command made in its window twice. The second record is the same command:
                // it starts nothing, and for a step back it tells the watch where Music is going.
                if let origin = transportCommands.origin(of: event) {
                    if event.kind == .skipRequested { skip = (event.at, origin) } else { stepBackOrigin = origin }
                }
            }
            let backAt = stepBack.note(
                event, taken: taken, age: Date().timeIntervalSince(event.at),
                now: ProcessInfo.processInfo.systemUptime
            )
            if let backAt { considerBackSwitch(queued: event, requestedAt: backAt, origin: stepBackOrigin) }
            switch event.kind {
            case .queued, .queuedLossy, .skipRequested, .backRequested: break
            // Video items order rendering every few seconds; the tracker sets those records aside.
            case .prebuffered, .prebufferedLossy, .orderedRendering, .reported: look = look || taken
            }
        }
        if let skip { considerSkipSwitch(requestedAt: skip.at, origin: skip.origin) }
        // A report is the audible boundary and a prebuffer arms the next one: look at Music now.
        if look { audioRefresh.signal() }
    }

    private var decoderFeedDescription: String {
        switch decoderFeedState {
        case .stopped: "off"
        case let .running(since): "live since \(since.formatted(date: .omitted, time: .standard))"
        case let .retrying(reason): "unavailable (\(reason))"
        }
    }

    private func estimatedStart(of playback: Playback, trackID: String) -> Date {
        let elapsed = max(0, playback.position ?? ProcessInfo.processInfo.systemUptime - playbackBoundary)
        return logPlaybackAnchor.startedAt(for: trackID) ?? Date().addingTimeInterval(-elapsed)
    }

    /// The decoder evidence for the track now showing, if the tracker holds any.
    private func currentDecoderEvidence() -> (trackID: String, reportedRate: Int, evidence: DecoderLifecycleTracker.Evidence)? {
        guard automation, let sample = previous, let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID, let reportedRate = playback.reportedRate else { return nil }
        // Music can show a track while it is still buffering it: the position stays at zero and the report
        // comes when the audio starts. The current position then places the start better than the anchor.
        let observedAt = Date().addingTimeInterval(-max(0, ProcessInfo.processInfo.systemUptime - sample.at))
        let starts = [estimatedStart(of: playback, trackID: trackID)]
            + (playback.position.map { [observedAt.addingTimeInterval(-max(0, $0))] } ?? [])
        guard let evidence = starts.lazy.compactMap({
            self.decoderTracker.evidence(
                trackID: trackID, estimatedStart: $0, resumedAt: self.resumedAt, now: Date()
            )
        }).first else { return nil }
        return (trackID, reportedRate, evidence)
    }

    /// The report shown as confirmed: it agrees with the variant Music buffered and with Music's track rate.
    /// Music's track rate is asked once for each item. A later change of format inside that item is
    /// confirmed by the variant Music switched it to.
    private func decoderConfirmation() -> DecoderConfirmation? {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence(),
              evidence.corroborated, evidence.agrees(withTrackRate: reportedRate) else { return nil }
        return DecoderConfirmation(
            trackID: trackID, rate: evidence.report.rate, depth: evidence.report.depth,
            followsConfirmedItem: evidence.report.rate != reportedRate
        )
    }

    /// A report the stream's label does not back, and that the bit-depth model has no place for. It is
    /// shown as an estimate: when cues disagree, the display gives the best information in amber.
    private func unconfirmedDecoderReport() -> UnconfirmedDecoderReport? {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence() else { return nil }
        return UnconfirmedDecoderReport(trackID: trackID, trackRate: reportedRate, evidence: evidence)
    }

    /// Publishes Music's decoder report for the track now showing as soon as the tracker holds it.
    private func applyDecoderEvidence() {
        guard let (trackID, reportedRate, evidence) = currentDecoderEvidence(),
              let context = depthContext(for: previous) else { return }
        if evidence.attributable { decoderTracker.attribute(evidence.lifecycle, to: trackID) }
        let applied = AppliedDecoderEvidence(context: context, lifecycle: evidence.lifecycle, report: evidence.report)
        guard applied != appliedDecoderEvidence else { return }
        guard evidence.agrees(withTrackRate: reportedRate) else {
            // Music can show the rate of a rendition it is still buffering; its report follows.
            logEvidenceStatus = "Decoder reports \(evidence.report.rate) Hz; Music's track rate is \(reportedRate) Hz."
            return
        }
        // Music's track rate vouches for an item once, when the item is confirmed for the track.
        let followsItem = evidence.report.rate != reportedRate
        if !followsItem, evidence.corroborated {
            decoderTracker.noteRateAgreement(evidence.lifecycle, trackID: trackID)
        }
        appliedDecoderEvidence = applied
        logEvidenceBackfilledEpoch = epoch
        let now = ProcessInfo.processInfo.systemUptime
        let time = evidence.report.at.formatted(date: .omitted, time: .standard)
            + (followsItem ? "; Music's track rate reads \(reportedRate) Hz" : "")
        if let depth = evidence.report.depth, let candidate = DepthCandidate(rawValue: depth) {
            depthCorrelation.observe(
                DepthObservation(
                    context: context, at: now, source: .decoderLog, candidate: candidate,
                    strength: .direct, persistsForContext: true
                )
            )
        }
        logEvidenceStatus = evidence.statusText(time: time)
        // The report time, not the moment Music's scripting interface caught up, bounds a switch.
        considerMIDISetupSwitch(
            rate: evidence.report.rate, depth: evidence.report.depth, source: .decoder,
            boundary: now - max(0, Date().timeIntervalSince(evidence.since)),
            trackID: trackID, observedSample: previous, trackRate: reportedRate
        )
    }

    /// Reads the log around the track start for records the live stream did not deliver: the app or the
    /// stream started after them, or the stream is unavailable.
    private func scheduleLogEvidenceRead() {
        let now = ProcessInfo.processInfo.systemUptime
        guard logEvidenceTask == nil,
              now >= nextLogEvidenceProbeAt,
              logEvidenceBackfilledEpoch != epoch,
              logEvidenceAttempts < MusicLogProbeTiming.maximumAttempts,
              automation, let pid = previousMusicPID,
              let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID, playback.reportedRate != nil else { return }
        let estimatedStart = estimatedStart(of: playback, trackID: trackID)
        if case let .running(since) = decoderFeedState,
           since < estimatedStart.addingTimeInterval(-DecoderLifecycleTracker.startTolerance),
           resumedAt.map({ since < $0.addingTimeInterval(-DecoderLifecycleTracker.startTolerance) }) ?? true {
            // The stream covered this track from before it began. One late read guards against a dropped record.
            guard now >= playbackBoundary + 3 else {
                nextLogEvidenceProbeAt = playbackBoundary + 3
                return
            }
            guard logEvidenceAttempts == 0 else {
                logEvidenceBackfilledEpoch = epoch
                if appliedDecoderEvidence?.context != depthContext(for: previous) {
                    logEvidenceStatus = "No rate-consistent decoder report for the current track."
                }
                return
            }
        }
        let selectedEpoch = epoch
        logEvidenceAttempts += 1
        let attempt = logEvidenceAttempts
        trace(.probeStarted, epoch: selectedEpoch, attempt: attempt)
        logEvidenceTask = Task { [weak self] in
            let outcome = await Task.detached {
                Result { try MusicLogEvidenceReader.collectEvents(around: estimatedStart, radius: 30) }
            }.value
            guard let self else { return }
            self.logEvidenceTask = nil
            defer { self.audioRefresh.signal() }
            guard !Task.isCancelled, self.automation, self.previousMusicPID == pid else {
                self.trace(.probeCompleted, epoch: selectedEpoch, attempt: attempt, probeOutcome: .discarded)
                return
            }
            switch outcome {
            case let .success(events):
                self.logEvidenceFailures = 0
                // Records stay useful to the tracker even when playback has moved on since the read began.
                self.decoderTracker.ingest(events)
                guard self.epoch == selectedEpoch, self.previous?.playback?.trackID == trackID,
                      self.previous?.playback?.state == .playing else {
                    self.trace(.probeCompleted, epoch: selectedEpoch, attempt: attempt, probeOutcome: .discarded)
                    return
                }
                self.applyDecoderEvidence()
                let selected = self.logEvidenceBackfilledEpoch == selectedEpoch ? self.appliedDecoderEvidence : nil
                if self.firstTrackTrace != nil {
                    self.trace(
                        .probeCompleted, epoch: selectedEpoch, attempt: attempt,
                        probeOutcome: selected == nil ? .noSelection : .selected,
                        parsedEventCount: events.count,
                        eligibleEventCount: events.filter { $0.kind == .reported }.count,
                        selectedLogWallOffsetMilliseconds: selected.flatMap {
                            self.firstTrackTrace?.logWallOffset($0.report.at)
                        },
                        depth: selected?.report.depth
                    )
                }
                if selected == nil {
                    self.logEvidenceStatus = "No current rate-consistent decoder format event in backfill."
                    if self.logEvidenceAttempts >= MusicLogProbeTiming.maximumAttempts {
                        self.logEvidenceBackfilledEpoch = selectedEpoch
                    } else if let next = MusicLogProbeTiming.nextProbe(
                        after: ProcessInfo.processInfo.systemUptime, attempts: self.logEvidenceAttempts
                    ) {
                        self.nextLogEvidenceProbeAt = next
                    }
                }
                self.updateButton()
            case let .failure(error):
                self.trace(.probeCompleted, epoch: selectedEpoch, attempt: attempt, probeOutcome: .failed)
                self.logEvidenceFailures += 1
                self.nextLogEvidenceProbeAt = ProcessInfo.processInfo.systemUptime
                    + (self.logEvidenceFailures == 1 ? 12 : 57)
                let message = "Music log read failed: \(error.localizedDescription)"
                self.logEvidenceStatus = message
                self.appendLog(message)
                if self.logEvidenceAttempts >= MusicLogProbeTiming.maximumAttempts {
                    self.logEvidenceBackfilledEpoch = selectedEpoch
                }
            }
        }
    }

    /// The kind Music gives for the track now playing, if it was read.
    private var currentTrackKind: TrackKindCue? {
        guard let cue = trackKindCue, let playback = previous?.playback, playback.state == .playing,
              playback.trackID == cue.trackID else { return nil }
        return cue
    }

    /// Reads Music's description of the track's file, once, for a track left with nothing but its rate
    /// after the search for a decoder report has ended. Music plays a file the listener uploaded, matched
    /// or bought outside its streaming player and logs no report for it. A stream has its report within
    /// about a second of starting, so this is not sent for one.
    private func scheduleTrackKindRead() {
        // The cheap tests come first: for a track with a decoder report this returns at the fifth line.
        guard trackKindTask == nil, automation, logEvidenceBackfilledEpoch == epoch,
              let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID, trackKindReadFor != trackID,
              appliedDecoderEvidence?.context != depthContext(for: previous),
              ProcessInfo.processInfo.systemUptime >= trackKindRetryAt,
              formatDisplay().certainty == .estimated else { return }
        trackKindTask = Task { [weak self] in
            let outcome = await Task.detached { Result { try MusicObserver.trackKind(pid: pid) } }.value
            guard let self else { return }
            self.trackKindTask = nil
            guard !Task.isCancelled, self.automation, self.previousMusicPID == pid else { return }
            switch outcome {
            case let .success(cue?) where cue.trackID == trackID:
                self.trackKindReadFor = trackID
                self.trackKindCue = cue
                self.appendLog("Track kind: \(cue.statusText)")
                self.updateButton()
            case .success:
                // The track changed during the read. The next pass reads the new one if it needs it.
                break
            case .failure:
                self.trackKindRetryAt = ProcessInfo.processInfo.systemUptime + 10
            }
        }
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

    private func tick() async {
        guard reloadSettings() else { return }
        updateDecoderFeed()
        let pid = musicProcess.resolve(
            lookup: NSRunningApplication.runningApplications(withBundleIdentifier: musicBundleID).first?.processIdentifier
        )
        if musicProcess.consecutiveFallbacks == 1 {
            appendLog("Music process lookup came back empty; still following the running Music process")
        }
        let enabled = automation
        let folder = approvedFolder
        let generation = preferenceGeneration
        let audioVersion = audioRefresh.version
        let (observedSample, alertsDevice) = await Task.detached {
            (PlaybackSample.collect(pid: pid, automation: enabled, folder: folder, includeRateEstimate: true),
             AudioHardware.alertsOutput())
        }.value
        let sampleAvailableAt = ProcessInfo.processInfo.systemUptime
        if observedSample.playback?.state == .playing { sampleCost = sampleAvailableAt - observedSample.at }
        guard !Task.isCancelled, reloadSettings(), generation == preferenceGeneration, audioVersion == audioRefresh.version else {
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
        if let pid, pid != decoderProcessID {
            // Lifecycle tags are local to one Music process. A lookup that merely failed is not a new process.
            if decoderProcessID != nil {
                resetDecoderTracking()
                lastPlayingTrackID = nil
                resumedAt = nil
            }
            decoderProcessID = pid
        }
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
        let routeChanged = previous?.route != sample.route || previousDevice?.objectID != preferred?.objectID
            || previousDevice?.uid != preferred?.uid || appliedPreferenceGeneration != generation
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
            observedTrackChange = if let old = previous?.playback?.trackID, let new = sample.playback?.trackID {
                old != new
            } else { false }
            playbackBoundary = sample.at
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
        // in the same pass that first sees its track.
        applyDecoderEvidence()
        resolvePredictiveSwitch()
        considerPredictiveSwitch()
        let evidence = sample.format.map { [Evidence(epoch: epoch, source: .musicMetadata, at: sample.at, format: $0)] } ?? []
        let resolution = Confidence.resolve(evidence, epoch: epoch, since: playbackBoundary, now: now)
        let routeConfirmed = preferred.map { sample.route == [$0.objectID] } ?? false
        verifier.configure(profile: profile, playing: sample.playback?.state == .playing && routeConfirmed,
                           cameraEnabled: defaults.bool(forKey: "cameraVerification"),
                           microphoneEnabled: defaults.bool(forKey: "relayVerification"))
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
        var verified: WriteRequest?
        var confirmedAt: TimeInterval?
        if let request {
            if let pid, let preferred {
                writeWarning = nil
                verifier.advance(epoch: epoch, target: currentFormat.rate, state: .aligning, write: nil,
                                 trackChanged: observedTrackChange, profile: profile, now: now)
                updateButton()
                let activeSettings = settings
                let worker = Task.detached(priority: .userInitiated) {
                    RateConfirmation.apply(request, device: preferred, sample: sample, musicPID: pid, settings: activeSettings)
                }
                let outcome = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                model.receive(outcome.disposition, for: request)
                guard !Task.isCancelled, reloadSettings(), generation == preferenceGeneration else { return }
                guard NSRunningApplication.runningApplications(withBundleIdentifier: musicBundleID).first?.processIdentifier == pid else {
                    return
                }
                if let readback = outcome.readback, readback.rate == request.rate {
                    _ = model.step(alignmentInput(readback: readback.rate), now: readback.at)
                    if let confirmedSample = outcome.verifiedSample, model.confirmedWrite == request {
                        previous = confirmedSample
                        previousDevice = confirmedSample.preferredOutput(uid: preferredUID)
                        verified = request
                        confirmedAt = readback.at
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
        verifier.advance(epoch: epoch, target: resolution.format.rate, state: writeWarning == nil ? model.state : .failed,
                         write: verified, trackChanged: observedTrackChange, profile: profile,
                         now: ProcessInfo.processInfo.systemUptime, confirmedAt: confirmedAt)
        let message = status(sample: previous)
        if message != lastMessage {
            appendLog(message)
            lastMessage = message
        }
        scheduleAutomaticPanelRead()
        scheduleLogEvidenceRead()
        scheduleTrackKindRead()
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

    private func reloadSettings() -> Bool {
        do {
            let next = try store.read()
            if next.autoSwitch != automatic || next.monitorMusic != automation || next.preferredOutputUID != preferredUID
                || next.authorizedAudioPath != settings.authorizedAudioPath {
                preferenceGeneration += 1
                permissionMessage = nil
            }
            // Verification toggles can also arrive from `config set`; apply them as the menu would.
            if next.cameraVerification != settings.cameraVerification
                || next.relayVerification != settings.relayVerification {
                preferenceGeneration += 1
                if (settings.cameraVerification && !next.cameraVerification)
                    || (settings.relayVerification && !next.relayVerification) { verifier.stop() }
            }
            if next.invalidatesAutomaticPanelRead(comparedTo: settings) {
                automaticPanelTask?.cancel()
                automaticPanelAttemptEpoch = nil
                automaticPanelRetryAt = nil
                automaticPanelStatus = nil
                if next.monitorMusic != automation { panelSnapshot = nil }
            }
            if next.midiSetupSwitcher != settings.midiSetupSwitcher
                || next.midiSetupMatchBitDepth != settings.midiSetupMatchBitDepth
                || next.midiSetupPredictiveLeadMilliseconds != settings.midiSetupPredictiveLeadMilliseconds {
                midiSetupSwitchTask?.cancel()
                midiSetupSwitchTask = nil
                midiSetupSwitchIsPredictive = false
                midiSetupAttempt = nil
                midiSetupStatus = nil
                midiSetupWritten = nil
                predictiveSwitch = nil
                settlePredictedSwitch("cancelled")
                predictiveAttemptLifecycle = nil
                predictiveWakeAt = nil
                // Let the current evidence be weighed again under the new options.
                appliedDecoderEvidence = nil
            }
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

    private func updatePreference(_ edit: SettingEdit) {
        do {
            try store.apply([edit])
            if reloadSettings() { updateButton() }
        } catch {
            alert("Could not update RateCue preferences", detail: error.localizedDescription)
        }
    }

    private func status(sample: PlaybackSample?) -> String {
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
            guard let rate = display.format.rate else { return model.state.rawValue }
            guard display.certainty == .decoderConfirmed, let device = previousDevice,
                  let deviceRate = device.nominalRate, sample?.route == [device.objectID] else {
                return display.certainty.isEstimate ? "Track format estimated" : display.certainty.rawValue
            }
            let depthMatches = display.format.depth.map { depth in
                !settings.midiSetupMatchBitDepth
                    || device.physicalFormatPlan(rate: rate, sourceDepth: depth)
                        .map { $0.bitDepth == device.physicalFormat?.bitDepth } ?? true
            } ?? true
            return deviceRate == rate && depthMatches
                ? "Device matches the track format"
                : "Device is at \(deviceFormatText(device)); track is \(display.text())"
        }
        return model.state.rawValue
    }

    private func formatDisplay() -> FormatDisplay {
        // With Monitor Apple Music off there is no format to show, from the moment it is turned off: the
        // last sample taken while it was on is not shown until the next one replaces it.
        return FormatDisplay(
            verified: currentFormat, playback: automation ? previous?.playback : nil, panel: panelSnapshot, epoch: epoch,
            depthEstimate: depthResolution(for: previous), decoder: decoderConfirmation(),
            decoderReport: unconfirmedDecoderReport(), trackKind: currentTrackKind
        )
    }

    private func depthResolution(for sample: PlaybackSample?) -> DepthResolution? {
        guard let context = depthContext(for: sample) else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        let correlated = depthCorrelation.resolve(
            context: context, rateHz: sample?.playback?.reportedRate, now: now
        )
        return correlated
    }

    private func depthContext(for sample: PlaybackSample?) -> DepthContext? {
        guard let trackID = sample?.playback?.trackID else { return nil }
        let routeID = sample?.route?.map(String.init).joined(separator: ",")
            ?? sample?.preferredOutput(uid: preferredUID)?.endpoint
            ?? previousDevice?.endpoint
            ?? "unconfirmed"
        guard !routeID.isEmpty else { return nil }
        return DepthContext(epoch: epoch, trackID: trackID, routeID: routeID)
    }

    private func updateButton() {
        guard let button = item.button else { return }
        let display = formatDisplay()
        if depthDetectionMilliseconds == nil, display.format.depth != nil {
            depthDetectionMilliseconds = max(
                0, Int(((ProcessInfo.processInfo.systemUptime - playbackBoundary) * 1_000).rounded())
            )
        }
        let warning = [.unavailable, .failed, .drift, .unsupportedRate, .unsupportedRoute, .unavailableReadback].contains(model.state)
            || writeWarning != nil || verifier.outcome == .failed
            // Another app switching the same device is a conflict only while RateCue switches too.
            || (rateCueSwitches && !otherSwitchers.isEmpty)
        let title = if let panelPrompt {
            NSAttributedString(string: panelPrompt)
        } else {
            display.statusBarTitle(showRate: showRate, showDepth: showDepth, warning: warning)
        }
        if !button.attributedTitle.isEqual(to: title) { button.attributedTitle = title }
        // The mark leads whatever the title says, and stands alone when the title is empty.
        // In the icon's colors while RateCue watches Music, in the set made for the bar's light or dark
        // look; in the bar's own color, and dimmed, while it does not.
        let darkBar = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let style = MenuBarBrand.style(monitoring: automation, darkBar: darkBar)
        if markStyle != style || button.image == nil {
            markStyle = style
            button.image = MenuBarBrand.mark(style)
        }
        let position: NSControl.ImagePosition = title.length == 0 ? .imageOnly : .imageLeading
        if button.imagePosition != position { button.imagePosition = position }
        // Dimmed while RateCue is not watching Music. The item still opens its menu.
        if button.appearsDisabled == automation { button.appearsDisabled = !automation }
        // The model's scores explain an estimate; a confirmed format does not need them.
        // Nor does a decoder report shown as an estimate: its depth is one the model does not weigh.
        // Nor does a file Music describes as lossy: it has no bit depth to weigh.
        let correlation = display.certainty.isConfirmed || display.certainty == .decoderReported
            || display.certainty == .trackKind
            ? "" : depthResolution(for: previous).map {
            " • Bit depth: 16-bit \($0.posterior16)% / 24-bit \($0.posterior24)%"
        } ?? ""
        let statusText = status(sample: previous)
        button.toolTip = display.certainty.rawValue
            + (statusText == display.certainty.rawValue ? "" : " • \(statusText)") + correlation
            + (OtherRateSwitchers.warning(for: otherSwitchers, rateCueSwitches: rateCueSwitches).map { " • \($0.title)" } ?? "")
        button.setAccessibilityLabel(
            panelPrompt.map { "RateCue: \($0). \(display.certainty.rawValue)." }
                ?? display.spokenLabel(showRate: showRate, showDepth: showDepth, warning: warning, status: statusText)
        )
        publishMenuDiagnostics(display: display, title: title.string)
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

    /// Records the existing alignment state when it changes; it never influences that state.
    private func traceAlignment() {
        guard firstTrackTrace != nil else { return }
        let state: FirstTrackTrace.Alignment = switch model.state {
        case .idle: .idle
        case .unavailable: .unavailable
        case .unknown: .unknown
        case .unsupportedRoute: .unsupportedRoute
        case .monitorOnly: .monitorOnly
        case .unsupportedRate: .unsupportedRate
        case .unavailableReadback: .unavailableReadback
        case .off: .off
        case .aligning: .aligning
        case .aligned: .aligned
        case .failed: .failed
        case .drift: .drift
        }
        let target = currentFormat.rate.flatMap { (1...768_000).contains($0) ? $0 : nil }
        let signature = "\(state.rawValue)|\(target ?? 0)|\(epoch.playback)|\(epoch.route)"
        guard signature != tracedAlignment else { return }
        tracedAlignment = signature
        trace(.alignment, epoch: epoch, alignmentState: state, targetRateHz: target)
    }

    private func traceSample(
        _ sample: PlaybackSample, availableAt: TimeInterval,
        disposition: FirstTrackTrace.Disposition, trackChanged: Bool, processChanged: Bool
    ) {
        guard let recorder = firstTrackTrace else { return }
        let state = sample.playback.flatMap { FirstTrackTrace.State(rawValue: $0.state.rawValue) } ?? .unavailable
        trace(
            .sample, epoch: epoch, collectionStartMilliseconds: recorder.milliseconds(at: sample.at),
            availableAtMilliseconds: recorder.milliseconds(at: availableAt),
            state: state, disposition: disposition, reportedRateHz: sample.playback?.reportedRate,
            trackChanged: trackChanged, processChanged: processChanged
        )
    }

    private func trace(
        _ kind: FirstTrackTrace.Kind, epoch: Epoch, collectionStartMilliseconds: Int? = nil,
        availableAtMilliseconds: Int? = nil,
        state: FirstTrackTrace.State? = nil, disposition: FirstTrackTrace.Disposition? = nil,
        reportedRateHz: Int? = nil, trackChanged: Bool? = nil, processChanged: Bool? = nil, attempt: Int? = nil,
        probeOutcome: FirstTrackTrace.ProbeOutcome? = nil, parsedEventCount: Int? = nil,
        eligibleEventCount: Int? = nil, selectedLogWallOffsetMilliseconds: Int? = nil,
        depth: Int? = nil, depthSource: FirstTrackTrace.DepthSource? = nil,
        alignmentState: FirstTrackTrace.Alignment? = nil, targetRateHz: Int? = nil
    ) {
        guard let recorder = firstTrackTrace else { return }
        firstTrackTrace?.append(.init(
            kind: kind, atMilliseconds: recorder.milliseconds(at: ProcessInfo.processInfo.systemUptime),
            playbackGeneration: Int(epoch.playback), routeGeneration: Int(epoch.route),
            collectionStartMilliseconds: collectionStartMilliseconds, availableAtMilliseconds: availableAtMilliseconds,
            state: state,
            disposition: disposition, reportedRateHz: reportedRateHz, trackChanged: trackChanged,
            processChanged: processChanged,
            attempt: attempt, probeOutcome: probeOutcome, parsedEventCount: parsedEventCount,
            eligibleEventCount: eligibleEventCount,
            selectedLogWallOffsetMilliseconds: selectedLogWallOffsetMilliseconds,
            depth: depth, depthSource: depthSource, alignmentState: alignmentState, targetRateHz: targetRateHz
        ))
    }

    private func publishMenuDiagnostics(display: FormatDisplay, title: String) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastMenuDiagnosticsAt >= 0.25 else { return }
        lastMenuDiagnosticsAt = now
        let resolution = depthResolution(for: previous)
        let snapshot = MenuDiagnosticsSnapshot(
            snapshotAt: Date(),
            processIdentifier: ProcessInfo.processInfo.processIdentifier,
            menuTitle: title,
            certainty: display.certainty.rawValue,
            correlationScore: resolution?.score ?? 0,
            correlatedDepth: resolution?.candidate?.rawValue,
            correlationConflict: resolution?.conflict ?? false,
            usedHighRatePrior: resolution?.usedHighRatePrior ?? false,
            correlationProvenance: resolution?.provenance.map(\.rawValue) ?? [],
            playbackState: previous?.playback?.state.rawValue,
            automaticPanelStatus: automaticPanelStatus,
            logEvidenceStatus: logEvidenceStatus,
            mostLikelyDepth: (resolution?.posterior24 ?? 50) > (resolution?.posterior16 ?? 50) ? 24 : 16,
            publicationStatus: {
                guard let resolution else { return "noContext" }
                if resolution.candidate != nil { return "published" }
                if resolution.conflict { return "withheldForConflict" }
                if !resolution.evidenceAvailable { return "priorOnly" }
                return "belowNinetyPercentThreshold"
            }(),
            posterior16: resolution?.posterior16 ?? 50,
            posterior24: resolution?.posterior24 ?? 50,
            evidenceAvailable: resolution?.evidenceAvailable ?? false,
            correlationModelVersion: resolution?.modelVersion ?? 1,
            prior16: resolution?.prior16 ?? 50,
            prior24: resolution?.prior24 ?? 50,
            unroundedProbability24: resolution?.unroundedProbability24 ?? 0.5,
            contributions: resolution?.contributions.map {
                MenuDiagnosticsSnapshot.Contribution(
                    source: $0.source,
                    candidate: $0.candidate?.rawValue,
                    strength: $0.strength,
                    likelihoodRatio: $0.likelihoodRatio,
                    logOddsContribution: $0.logOddsContribution
                )
            } ?? [],
            rateDetectionMilliseconds: rateDetectionMilliseconds,
            depthDetectionMilliseconds: depthDetectionMilliseconds,
            decoderFeed: {
                switch decoderFeedState {
                case .stopped: "off"
                case .running: "live"
                case .retrying: "retrying"
                }
            }(),
            upcoming: decoderTracker.upcoming(now: Date()).map {
                MenuDiagnosticsSnapshot.Upcoming(
                    stage: $0.stage.rawValue, rateHz: $0.rate, bitDepth: $0.depth,
                    changesCurrentItem: $0.changesCurrentItem
                )
            },
            deviceRateHz: previousDevice?.nominalRate,
            deviceBitDepth: previousDevice?.physicalFormat?.bitDepth,
            midiSetupStatus: midiSetupStatus,
            displayRateHz: display.format.rate,
            displayBitDepth: display.format.depth,
            displayLossy: display.lossy,
            certaintyLevel: display.certainty.level,
            predictedSwitch: predictedSwitchRecord?.timing,
            displayKeptAwake: displayWake.isHeld,
            otherRateSwitchers: otherSwitchers,
            resourceUse: resourceMeter.report,
            trackKind: currentTrackKind?.kind,
            availableUpdateVersion: {
                guard case let .available(release, _) = updateOutcome else { return nil }
                return release.version.description
            }(),
            alertsOnOutputDevice: alertsOnOutputDevice
        )
        let signature = "\(snapshot.menuTitle)|\(snapshot.certainty)|\(snapshot.posterior16)|\(snapshot.posterior24)|"
            + "\(displayWake.isHeld)|\(otherSwitchers.joined(separator: ","))|"
            + "\(alertsOnOutputDevice.map(String.init) ?? "")|"
            + "\(snapshot.evidenceAvailable)|\(snapshot.correlationConflict)|\(snapshot.publicationStatus)|"
            + "\(snapshot.correlationProvenance.joined(separator: ","))|"
            + "\(snapshot.automaticPanelStatus ?? "")|\(snapshot.logEvidenceStatus)|"
            + "\(snapshot.playbackState ?? "")|"
            + "\(snapshot.rateDetectionMilliseconds ?? -1)|\(snapshot.depthDetectionMilliseconds ?? -1)|"
            + "\(snapshot.decoderFeed ?? "")|\(snapshot.upcoming?.stage ?? "")|\(snapshot.upcoming?.rateHz ?? 0)|"
            + "\(snapshot.upcoming?.bitDepth ?? 0)|\(snapshot.deviceRateHz ?? 0)|\(snapshot.deviceBitDepth ?? 0)|"
            + "\(snapshot.midiSetupStatus ?? "")|\(snapshot.trackKind ?? "")|\(snapshot.availableUpdateVersion ?? "")|"
            + "\(snapshot.predictedSwitch.map { "\($0.decidedAt.timeIntervalSince1970):\($0.timingText)" } ?? "")|"
            + "\(snapshot.contributions.map { "\($0.source):\($0.candidate ?? 0):\($0.logOddsContribution)" }.joined(separator: ","))"
        guard signature != lastMenuDiagnosticsSignature || now - lastMenuDiagnosticsWriteAt >= 2 else { return }
        do {
            try menuDiagnostics.write(snapshot)
            lastMenuDiagnosticsSignature = signature
            lastMenuDiagnosticsWriteAt = now
            menuDiagnosticsError = nil
        } catch {
            let message = error.localizedDescription
            if menuDiagnosticsError != message {
                appendLog("Could not publish menu diagnostics: \(message)")
                menuDiagnosticsError = message
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshOtherSwitchers(force: true)
        sampleResources(force: true)
        let sample = previous
        let preferred = previousDevice
        let display = formatDisplay()
        menu.removeAllItems()

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        append(version.map { "RateCue \($0)" } ?? "RateCue")
        append("Track Format: \(display.text())")
        append("Evidence: \(display.certainty.rawValue)")
        append(
            "Detection: rate "
                + (rateDetectionMilliseconds.map { "\($0) ms" } ?? "—")
                + "; depth "
                + (depthDetectionMilliseconds.map { "\($0) ms" } ?? "—")
        )
        if automation, sample?.playback?.state == .playing, let upcoming = decoderTracker.upcoming(now: Date()) {
            append("Up Next: \(upcomingText(upcoming))")
        }
        append("Status: \(status(sample: sample))")
        if let title = OtherRateSwitchers.menuTitle(for: otherSwitchers) {
            append(title, action: #selector(showOtherSwitcherWarning))
        }
        append("Preferred Device: " + (preferred?.name ?? (preferredUID == nil ? "Not selected" : "Unavailable")))
        let active = sample?.activeOutputs ?? []
        append("Active Output: " + (active.isEmpty ? "Unconfirmed" : active.map(\.name).joined(separator: ", ")))
        menu.addItem(.separator())

        let devices = NSMenu(title: "Select Output Device")
        for device in sample?.outputs ?? [] {
            let entry = NSMenuItem(title: device.name, action: #selector(selectDevice(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = device.uid
            entry.state = device.uid == preferredUID ? .on : .off
            entry.toolTip = device.uid
            devices.addItem(entry)
        }
        if devices.items.isEmpty {
            devices.addItem(NSMenuItem(title: "No output devices", action: nil, keyEquivalent: ""))
        }
        append("Select Output Device").submenu = devices
        let keepAlertsOff = append("Keep Alerts Off the Output Device", action: #selector(toggleKeepAlertsOffOutput))
        keepAlertsOff.state = settings.keepAlertsOffOutput ? .on : .off
        keepAlertsOff.toolTip = "When macOS plays alerts and sound effects through the device chosen above, "
            + "RateCue sends them to this Mac's built-in output. Now: " + alertsStatusText() + "."
        append("Monitor Apple Music", action: #selector(toggleAutomation)).state = automation ? .on : .off
        let canAutoSwitch = !qualifiedConfigurations.isEmpty
        if canAutoSwitch {
            append("Auto Switch Sample Rate", action: #selector(toggleAutomatic)).state =
                automatic ? .on : .off
        }
        append(
            "MIDI Setup Switcher (Experimental)",
            action: #selector(toggleMIDISetupSwitcher)
        ).state = settings.midiSetupSwitcher ? .on : .off
        if settings.midiSetupSwitcher {
            let matchDepth = append("Match Bit Depth", action: #selector(toggleMIDIMatchBitDepth))
            matchDepth.indentationLevel = 1
            matchDepth.state = settings.midiSetupMatchBitDepth ? .on : .off
            let predictive = NSMenu(title: "Switch Ahead of Track Change")
            let lead = settings.midiSetupPredictiveLeadMilliseconds
            for choice in [nil] + RateCueSettings.predictiveLeadChoices.map(Optional.some) {
                let title = switch choice {
                case nil: "Off"
                case 0?: "At the Predicted Track End"
                case let value?: "\(value) ms Before the Predicted Track End"
                }
                let entry = append(title, action: #selector(selectPredictiveLead(_:)), to: predictive)
                entry.tag = choice ?? -1
                entry.state = choice == lead ? .on : .off
            }
            predictive.addItem(.separator())
            append(
                "Pause Music While the Device Switches (Experimental)",
                action: #selector(togglePauseDuringSwitch), to: predictive
            ).state = settings.midiSetupPauseDuringSwitch ? .on : .off
            let parent = append("Switch Ahead of Track Change (Experimental)")
            parent.indentationLevel = 1
            parent.submenu = predictive
        }

        let displayOptions = NSMenu(title: "Display Options")
        append("Show Sample Rate", action: #selector(toggleRate), to: displayOptions).state = showRate ? .on : .off
        append("Show Bit Depth", action: #selector(toggleDepth), to: displayOptions).state = showDepth ? .on : .off
        append("Display Options").submenu = displayOptions
        menu.addItem(.separator())

        let musicEvidence = NSMenu(title: "Music Evidence")
        append(
            "Automatically Read Music Panel (Experimental)",
            action: #selector(toggleAutomaticPanelRead), to: musicEvidence
        ).state = settings.autoReadMusicPanel ? .on : .off
        let panelAvailable = panelTask == nil && automaticPanelTask == nil
        append(
            "Read Open Music Lossless Panel…",
            action: panelAvailable ? #selector(readMusicFormatPanel) : nil, to: musicEvidence
        )
        append(
            panelAvailable ? "Read Fresh Music Lossless Panel…" : "Reading Music Lossless Panel…",
            action: panelAvailable ? #selector(readFreshMusicFormatPanel) : nil, to: musicEvidence
        )
        musicEvidence.addItem(.separator())
        append("Accessibility Access…", action: #selector(showAccessibilityAccess), to: musicEvidence)
        append("Music Evidence").submenu = musicEvidence

        let verification = NSMenu(title: "Verification")
        verification.addItem(NSMenuItem(
            title: profile == nil ? "No calibrated profile for the preferred device" : verifier.description,
            action: nil, keyEquivalent: ""
        ))
        if let profile {
            if profile.camera?.isValid == true {
                let camera = NSMenuItem(
                    title: "Verify DAC LEDs with Camera", action: #selector(toggleCamera), keyEquivalent: ""
                )
                camera.target = self
                camera.state = defaults.bool(forKey: "cameraVerification") ? .on : .off
                verification.addItem(camera)
            }
            if profile.microphone?.isValid == true {
                let relay = NSMenuItem(
                    title: "Confirm DAC Relay with Microphone", action: #selector(toggleRelay), keyEquivalent: ""
                )
                relay.target = self
                relay.state = defaults.bool(forKey: "relayVerification") ? .on : .off
                verification.addItem(relay)
            }
        }
        verification.addItem(NSMenuItem(
            title: "Digital sample integrity not established", action: nil, keyEquivalent: ""
        ))
        append("Verification").submenu = verification

        let diagnostics = NSMenu(title: "Advanced Diagnostics")
        if let resolution = depthResolution(for: sample) {
            let candidate = resolution.candidate.map { "\($0.rawValue)-bit" } ?? "unknown"
            let provenance = resolution.provenance.map(\.rawValue).joined(separator: ", ")
            let sources = provenance.isEmpty ? "no contributing observations" : provenance
            let prior = resolution.usedHighRatePrior ? "; high-rate prior" : ""
            append(
                "Bit-depth: 16-bit \(resolution.posterior16)% / 24-bit \(resolution.posterior24)%",
                to: diagnostics
            )
            append(
                "Correlation: \(resolution.evidenceAvailable ? "evidence" : "prior only")"
                    + " (\(candidate); \(sources)\(prior))",
                to: diagnostics
            )
            append(
                "Depth prior: 16-bit \(resolution.prior16)% / 24-bit \(resolution.prior24)%",
                to: diagnostics
            )
            for contribution in resolution.contributions {
                let candidate = contribution.candidate.map { "\($0.rawValue)-bit" } ?? "unknown"
                let ratio = contribution.likelihoodRatio.map { String(format: "%.2fx", $0) } ?? "—"
                let odds = String(format: "%+.3f", contribution.logOddsContribution)
                append(
                    "Influence: \(contribution.source) → \(candidate), "
                        + "\(contribution.strength), LR \(ratio), log-odds \(odds)",
                    to: diagnostics
                )
            }
        } else {
            append("Bit-depth: 50% / 50% (no current playback context)", to: diagnostics)
        }
        if settings.autoReadMusicPanel, let automaticPanelStatus {
            append("Automatic depth: \(automaticPanelStatus)", to: diagnostics)
        }
        append(
            "MIDI Setup Switcher: \(settings.midiSetupSwitcher ? "on" : "off")"
                + (midiSetupStatus.map { "; \($0)" } ?? ""),
            to: diagnostics
        )
        append("Preferred Device Format: \(deviceFormatText(preferred))", to: diagnostics)
        if let preferred, let rate = sample?.playback?.reportedRate {
            let depths = preferred.bitDepths(at: rate)
            append(
                "Device bit depths at \(FormatText.rate(rate)): "
                    + (depths.isEmpty ? "not switchable" : depths.map(FormatText.depth).joined(separator: ", ")),
                to: diagnostics
            )
        }
        append("Decoder feed: \(decoderFeedDescription)", to: diagnostics)
        if let upcoming = decoderTracker.upcoming(now: Date()) {
            append("Up Next: \(upcomingText(upcoming))", to: diagnostics)
        }
        if let sample, sample.message != status(sample: sample) {
            append("Music: \(sample.message)", to: diagnostics)
        }
        if let resources = resourceMeter.report {
            diagnostics.addItem(.separator())
            append(resources.processorLine, to: diagnostics).toolTip = resources.explanation
            append(resources.memoryLine, to: diagnostics).toolTip = resources.explanation
        }
        diagnostics.addItem(.separator())
        append("Logs…", action: #selector(showLogs), to: diagnostics)
        append("Copy Diagnostics", action: #selector(copyDiagnostics), to: diagnostics)
        if firstTrackTraceEnabled {
            if firstTrackTrace != nil {
                append("Copy First-Track Trace (Experimental)", action: #selector(copyFirstTrackTrace), to: diagnostics)
                append("Delete First-Track Trace / Stop Capture", action: #selector(deleteFirstTrackTrace), to: diagnostics)
            }
            append("Restart First-Track Capture", action: #selector(restartFirstTrackTrace), to: diagnostics)
        }
        append("Qualification Snapshot…", action: #selector(showQualificationSnapshot), to: diagnostics)
        diagnostics.addItem(.separator())
        append("Choose Authorized Local Audio…", action: #selector(chooseLocalAudio), to: diagnostics)
        if approvedFolder != nil {
            append("Stop Inspecting Local Audio Files", action: #selector(removeFolder), to: diagnostics)
        }
        let developer = NSMenu(title: "Developer Mode")
        append(
            "Developer Mode (Experimental)",
            action: #selector(toggleDeveloperMode), to: developer
        ).state = settings.developerMode ? .on : .off
        developer.addItem(.separator())
        if settings.developerMode {
            if let snapshot = developerStatus {
                for line in snapshot.statusLines { append(line, to: developer) }
                developer.addItem(.separator())
                append(
                    snapshot.collector.running ? "Stop Collector" : "Start Collector",
                    action: #selector(toggleDeveloperCollector), to: developer
                )
                append("Restart Collector", action: #selector(restartDeveloperCollector), to: developer)
                append(
                    snapshot.agent.running ? "Stop Agent" : "Start Agent",
                    action: #selector(toggleDeveloperAgent), to: developer
                )
                append("Restart Agent", action: #selector(restartDeveloperAgent), to: developer)
                append("Agent Model", to: developer).submenu = agentModelMenu()
                append("Check Model Endpoint", action: #selector(checkDeveloperModel), to: developer)
                append("Open StreamWatch Report", action: #selector(openDeveloperReport), to: developer)
                append("Copy Developer Status", action: #selector(copyDeveloperStatus), to: developer)
                append("Refresh Status", action: #selector(refreshDeveloperStatusNow), to: developer)
            } else {
                append("Checking StreamWatch services…", to: developer)
                refreshDeveloperStatus(check: .localOnly)
            }
        } else {
            append("Enable Developer Mode to show and control StreamWatch services.", to: developer)
        }
        diagnostics.addItem(.separator())
        append("Developer Mode…", to: diagnostics).submenu = developer
        append("Advanced Diagnostics").submenu = diagnostics
        menu.addItem(.separator())

        append("About RateCue…", action: #selector(showAbout))
        if case let .available(release, _) = updateOutcome {
            append(UpdateCheck.menuTitle(for: release), action: #selector(showAvailableUpdate))
        }
        if updateCheckInFlight {
            append("Checking for Updates…")
        } else {
            append("Check for Updates…", action: #selector(checkForUpdates))
        }
        append("Help…", action: #selector(showHelp))
        append("Credits…", action: #selector(showCredits))
        menu.addItem(.separator())
        append("Check for Updates Automatically", action: #selector(toggleAutomaticUpdateCheck)).state =
            settings.automaticUpdateCheck ? .on : .off
        let presentation = append(
            "Presentation Mode (Keep Display Awake While Music Plays)", action: #selector(togglePresentationMode)
        )
        presentation.state = settings.presentationMode ? .on : .off
        presentation.toolTip = !settings.presentationMode ? nil
            : !automation ? "Waiting for Monitor Apple Music to be turned on."
            : displayWake.isHeld ? "Keeping the display awake." : "Music is not playing."
        let login = SMAppService.mainApp.status
        append("Launch at Login", action: #selector(toggleLogin)).state =
            login == .enabled ? .on : login == .requiresApproval ? .mixed : .off
        append("Quit RateCue", action: #selector(quit), key: "q")
    }

    @discardableResult
    private func append(
        _ title: String, action: Selector? = nil, key: String = "", to targetMenu: NSMenu? = nil
    ) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
        row.target = self
        (targetMenu ?? menu).addItem(row)
        return row
    }

    private func appendLog(_ message: String) {
        logs.append("\(Date().formatted(date: .omitted, time: .standard))  \(message)")
        if logs.count > 100 { logs.removeFirst(logs.count - 100) }
    }

    @objc private func toggleRate() {
        updatePreference(.showSampleRate(!showRate))
    }

    @objc private func toggleDepth() {
        updatePreference(.showBitDepth(!showDepth))
    }

    @objc private func toggleKeepAlertsOffOutput() {
        updatePreference(.keepAlertsOffOutput(!settings.keepAlertsOffOutput))
        // The next pass acts on the new setting, and writes what it did to the session log.
        audioRefresh.signal()
    }

    private func alertsStatusText() -> String {
        AlertsOutput.statusText(
            enabled: settings.keepAlertsOffOutput, decision: alertsDecision,
            alerts: alertsDeviceName, chosen: previousDevice?.name
        )
    }

    @objc private func toggleDeveloperMode() {
        updatePreference(.developerMode(!settings.developerMode))
    }

    @objc private func toggleDeveloperCollector() {
        controlDeveloper(service: .collector, command: developerStatus?.collector.running == true ? .stop : .start)
    }

    @objc private func restartDeveloperCollector() {
        controlDeveloper(service: .collector, command: .restart)
    }

    @objc private func toggleDeveloperAgent() {
        controlDeveloper(service: .agent, command: developerStatus?.agent.running == true ? .stop : .start)
    }

    @objc private func restartDeveloperAgent() {
        controlDeveloper(service: .agent, command: .restart)
    }

    @objc private func checkDeveloperModel() {
        refreshDeveloperStatus(check: .full, announce: .model)
    }

    @objc private func refreshDeveloperStatusNow() {
        refreshDeveloperStatus(check: .full, announce: .status)
    }

    private func agentModelMenu() -> NSMenu {
        let models = NSMenu(title: "Agent Model")
        let state = developerModels
        let profiles = state?.profiles ?? []
        if profiles.isEmpty {
            append(state == nil ? "Reading saved models…" : "No saved models", to: models)
        }
        for profile in profiles {
            let place = profile.reach == .internet ? "hosted, \(profile.host ?? "internet")" : profile.reach.label
            let title = profile.name == profile.model ? profile.name : "\(profile.name): \(profile.model)"
            let row = append("\(title) (\(place))", action: #selector(selectDeveloperModel(_:)), to: models)
            row.representedObject = profile.id
            row.state = profile.id == state?.activeID ? .on : .off
        }
        models.addItem(.separator())
        append("Add Model…", action: #selector(addDeveloperModel), to: models)
        guard !profiles.isEmpty else { return models }
        let edit = NSMenu(title: "Edit Model")
        let remove = NSMenu(title: "Remove Model")
        for profile in profiles {
            append("\(profile.name)…", action: #selector(editDeveloperModel(_:)), to: edit)
                .representedObject = profile.id
            // The model in use is removed by selecting another one first.
            if profile.id != state?.activeID {
                append("\(profile.name)…", action: #selector(removeDeveloperModel(_:)), to: remove)
                    .representedObject = profile.id
            }
        }
        append("Edit Model", to: models).submenu = edit
        if remove.numberOfItems > 0 { append("Remove Model", to: models).submenu = remove }
        return models
    }

    private func developerModel(_ sender: NSMenuItem) -> ModelProfile? {
        guard settings.developerMode, let id = sender.representedObject as? String else { return nil }
        return developerModels?.profiles.first { $0.id == id }
    }

    @objc private func selectDeveloperModel(_ sender: NSMenuItem) {
        guard let profile = developerModel(sender) else { return }
        guard profile.id != developerModels?.activeID else {
            // Choosing the model already in use checks its endpoint.
            refreshDeveloperStatus(check: .full, announce: .model)
            return
        }
        useDeveloperModel(profile)
    }

    /// Points the agent at a model and restarts it. A hosted model is confirmed first, every time.
    private func useDeveloperModel(_ profile: ModelProfile) {
        guard settings.developerMode else { return }
        if profile.reach == .internet {
            let prompt = NSAlert()
            prompt.messageText = "Use a hosted model for the StreamWatch agent?"
            prompt.informativeText = profile.hostedNotice(
                agentVerified: developerModelStore.agentSupport() == .supported
            )
            prompt.addButton(withTitle: "Use Hosted Model")
            prompt.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard prompt.runModal() == .alertFirstButtonReturn else { return }
        }
        Task.detached { [developerController, developerModelStore] in
            let outcome = Result { () -> (StreamWatchDeveloper.Snapshot, Bool) in
                try developerModelStore.activate(id: profile.id)
                // The agent reads its settings when it starts. One that was stopped stays stopped.
                let running = developerController.snapshot(checkLLM: false).agent.running
                if running { _ = try developerController.control(service: .agent, command: .restart) }
                return (developerController.snapshot(check: .full), running)
            }
            let models = developerModelStore.state()
            Task { @MainActor in
                self.developerModels = models
                switch outcome {
                case let .success((snapshot, restarted)):
                    self.developerStatus = snapshot
                    self.lastModelCheck = snapshot.llm
                    self.appendLog(
                        "StreamWatch agent model: \(snapshot.llm.statusText)"
                            + (restarted ? "; agent restarted" : "; the agent is stopped and will use it when started")
                    )
                case let .failure(error):
                    self.alert("Could not switch the agent's model", detail: error.localizedDescription)
                }
                self.updateButton()
            }
        }
    }

    @objc private func addDeveloperModel() {
        presentModelEditor(existing: nil)
    }

    @objc private func editDeveloperModel(_ sender: NSMenuItem) {
        guard let profile = developerModel(sender) else { return }
        presentModelEditor(existing: profile)
    }

    private func presentModelEditor(existing: ModelProfile?) {
        guard settings.developerMode else { return }
        let state = developerModels
        let editor = ModelEditor(
            existing: existing,
            hasSavedKey: existing.map { state?.keyed.contains($0.id) == true } ?? false,
            isActive: existing != nil && existing?.id == state?.activeID,
            store: developerModelStore
        )
        NSApp.activate()
        while let outcome = editor.run() {
            do {
                try developerModelStore.save(outcome.profile, key: outcome.key)
            } catch {
                editor.show(error: error.localizedDescription)
                continue
            }
            developerModels = developerModelStore.state()
            updateButton()
            if outcome.use { useDeveloperModel(outcome.profile) }
            return
        }
    }

    @objc private func removeDeveloperModel(_ sender: NSMenuItem) {
        guard let profile = developerModel(sender) else { return }
        let prompt = NSAlert()
        prompt.messageText = "Remove \(profile.name)?"
        prompt.informativeText = "Its endpoint, model name and any saved API key are deleted from this Mac."
        prompt.addButton(withTitle: "Remove")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        do {
            try developerModelStore.remove(id: profile.id)
        } catch {
            alert("Could not remove the model", detail: error.localizedDescription)
        }
        developerModels = developerModelStore.state()
        updateButton()
    }

    @objc private func openDeveloperReport() {
        guard settings.developerMode else { return }
        if !NSWorkspace.shared.open(developerController.reportURL) {
            alert("StreamWatch report unavailable", detail: "The report file has not been created yet.")
        }
    }

    @objc private func copyDeveloperStatus() {
        guard settings.developerMode else { return }
        let value = developerStatus
            ?? developerController.snapshot(checkLLM: false)
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else {
            alert("Could not read StreamWatch status", detail: "The developer status could not be encoded.")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func controlDeveloper(service: StreamWatchDeveloper.Service, command: StreamWatchDeveloper.Control) {
        guard settings.developerMode else { return }
        Task.detached { [developerController] in
            let outcome = Result { try developerController.control(service: service, command: command) }
            Task { @MainActor in
                switch outcome {
                case let .success(snapshot):
                    self.developerStatus = snapshot
                    self.appendLog(snapshot.controlLogLine(service: service, command: command))
                    self.updateButton()
                case let .failure(error):
                    self.appendLog("StreamWatch \(service.rawValue): \(command.rawValue) failed")
                    self.alert("StreamWatch control failed", detail: error.localizedDescription)
                }
            }
        }
    }

    /// Reads the StreamWatch status. `announce` is what the person asked to be told: the read is then a
    /// full one, and its result is shown when it ends.
    private func refreshDeveloperStatus(
        check: StreamWatchDeveloper.ModelCheck, announce: DeveloperAnnouncement? = nil
    ) {
        guard settings.developerMode else { return }
        if let announce { developerAnnouncement = announce }
        guard developerStatusTask == nil else {
            // A read is under way, and it may not ask a hosted endpoint. The check asked for follows it.
            if announce != nil { developerFullCheckWanted = true }
            return
        }
        lastDeveloperRefreshAt = ProcessInfo.processInfo.systemUptime
        developerStatusTask = Task.detached { [developerController, developerModelStore, lastModelCheck] in
            let snapshot = developerController.snapshot(check: check, carrying: lastModelCheck)
            // The first look saves the agent's present settings as a model, so switching away loses nothing.
            _ = try? developerModelStore.adoptCurrentConfiguration()
            let models = developerModelStore.state()
            Task { @MainActor in
                self.developerStatus = snapshot
                if snapshot.llm.checked { self.lastModelCheck = snapshot.llm }
                self.developerModels = models
                self.developerStatusTask = nil
                self.updateButton()
                guard self.settings.developerMode else { return }
                if self.developerFullCheckWanted {
                    self.developerFullCheckWanted = false
                    self.refreshDeveloperStatus(check: .full)
                    return
                }
                guard check == .full, let announcement = self.developerAnnouncement else { return }
                self.developerAnnouncement = nil
                self.announce(announcement, snapshot)
            }
        }
    }

    /// Tells the person what the check they asked for found, and leaves it in the session log.
    private func announce(_ announcement: DeveloperAnnouncement, _ snapshot: StreamWatchDeveloper.Snapshot) {
        switch announcement {
        case .model:
            let notice = snapshot.llm.checkNotice
            appendLog("Model endpoint checked: \(snapshot.llm.statusText)")
            alert(notice.title, detail: notice.detail)
        case .status:
            appendLog("StreamWatch status read: \(snapshot.statusLines.joined(separator: "; "))")
            alert("StreamWatch status", detail: snapshot.statusLines.joined(separator: "\n"))
        }
    }

    @objc private func toggleAutomaticPanelRead() {
        if settings.autoReadMusicPanel {
            updatePreference(.autoReadMusicPanel(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Automatically read Music's Lossless panel?"
        prompt.informativeText = """
            This experimental feature reads Music's Lossless panel after playback, route, or reported-rate changes, including while Music is active. It opens a closed panel or closes and reopens an existing panel to establish freshness, then restores the open state. The interaction can be interrupted by playback or interface changes.

            Music's Now Playing view must be available and RateCue needs Accessibility access. The result can be stale, remains amber and unverified, and never authorizes a DAC rate change.
            """
        prompt.addButton(withTitle: "Enable Experimental Reading")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        if prompt.runModal() == .alertFirstButtonReturn {
            updatePreference(.autoReadMusicPanel(true))
        }
    }

    @objc private func toggleAutomatic() {
        updatePreference(.autoSwitch(!automatic))
    }

    private func upcomingText(_ upcoming: DecoderLifecycleTracker.Upcoming) -> String {
        let format = FormatText.format(rate: upcoming.rate, depth: upcoming.depth)
        return switch (upcoming.stage, upcoming.changesCurrentItem) {
        case (.prebuffered, true): "\(format) (this track, buffering)"
        case (.prebuffered, false): "\(format) (buffered)"
        // What Music queued is the best variant on offer, not necessarily the one it will play.
        case (.queued, _): "≈\(format) (queued)"
        }
    }

    @objc private func toggleMIDIMatchBitDepth() {
        updatePreference(.midiSetupMatchBitDepth(!settings.midiSetupMatchBitDepth))
    }

    @objc private func selectPredictiveLead(_ sender: NSMenuItem) {
        guard sender.tag >= 0 else {
            updatePreference(.midiSetupPredictiveLead(nil))
            return
        }
        if settings.midiSetupPredictiveLeadMilliseconds == nil {
            let prompt = NSAlert()
            prompt.messageText = "Switch ahead of the track change?"
            prompt.informativeText = """
                Music buffers the next track several seconds early and logs the format it chose. With this option RateCue writes that format to the selected device at, or slightly before, the moment the current track is predicted to end, so the device is ready when the next track starts. When Music is told to skip to the next track, or to go back to the one before, RateCue writes the format Music queued for it at once.

                The write happens before Music shows the next track. An early write cuts into the end of the current track. If the track change does not happen, RateCue restores the previous format. This option has not been qualified on any hardware.
                """
            prompt.addButton(withTitle: "Enable")
            prompt.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard prompt.runModal() == .alertFirstButtonReturn else { return }
        }
        updatePreference(.midiSetupPredictiveLead(sender.tag))
    }

    @objc private func togglePauseDuringSwitch() {
        guard !settings.midiSetupPauseDuringSwitch else {
            updatePreference(.midiSetupPauseDuringSwitch(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Pause Music while the device switches?"
        prompt.informativeText = """
            With this option, a write made just before a track ends pauses Music first and starts it again when the device reports the new format. Nothing is skipped, but there is a short silence, and Music shows as paused for that moment. A write made when you skip to the next track or go back to the one before does not pause Music.

            It applies only while Switch Ahead of Track Change is on. If Music does not start again, press Play. If you pause Music yourself in that moment, RateCue will start it again. This option has not been qualified on any hardware.
            """
        prompt.addButton(withTitle: "Enable")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        updatePreference(.midiSetupPauseDuringSwitch(true))
    }

    @objc private func toggleMIDISetupSwitcher() {
        if settings.midiSetupSwitcher {
            updatePreference(.midiSetupSwitcher(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Enable MIDI Setup Switcher?"
        prompt.informativeText = """
            This experimental module consumes only current RateCue decoder or freshly observed panel evidence for the active track. It may change the selected Core Audio device's sample rate and, with Match Bit Depth on, its output bit depth before the short switch deadline. Late evidence never triggers a write.

            A missed deadline leaves the current track unchanged. The current device, route, and playback context must remain stable for a write.
            """ + OtherRateSwitchers.enablingNote(for: otherSwitchers)
        prompt.addButton(withTitle: "Enable Experimental Switching")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        if prompt.runModal() == .alertFirstButtonReturn {
            updatePreference(.midiSetupSwitcher(true))
        }
    }

    @objc private func toggleAutomation() {
        permissionMessage = nil
        preferenceGeneration += 1
        if automation {
            updatePreference(.monitorMusic(false))
            return
        }
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: musicBundleID).first?.processIdentifier else {
            alert("Open Music first", detail: "Start Apple Music, then enable monitoring to grant read-only Automation access.")
            return
        }
        let generation = preferenceGeneration
        Task {
            let status = await Task.detached { MusicObserver.requestPermission(pid: pid) }.value
            guard reloadSettings(), generation == preferenceGeneration else { return }
            if status == 0 {
                updatePreference(.monitorMusic(true))
            } else {
                permissionMessage = "Music Automation not enabled (status \(status))"
                alert("Music Automation not enabled", detail: "Review System Settings > Privacy & Security > Automation. Status: \(status).")
            }
        }
    }

    @objc private func selectDevice(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        updatePreference(.device(uid))
    }

    @objc private func chooseLocalAudio() {
        let panel = NSOpenPanel()
        panel.title = "Authorize inspection of local stereo lossless files"
        panel.message = "Choose one fixture file or a dedicated folder. RateCue checks only the file associated with the current Music track."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.canCreateDirectories = false
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            self.updatePreference(.localAudio(url))
        }
    }

    @objc private func removeFolder() {
        updatePreference(.localAudio(nil))
    }

    @objc private func toggleCamera() { toggleVerification("cameraVerification", media: .video) }
    @objc private func toggleRelay() { toggleVerification("relayVerification", media: .audio) }

    private func toggleVerification(_ key: String, media: AVMediaType) {
        if defaults.bool(forKey: key) {
            defaults.set(false, forKey: key)
            verifier.stop()
            preferenceGeneration += 1
        } else {
            Task {
                if await AVCaptureDevice.requestAccess(for: media) {
                    defaults.set(true, forKey: key)
                    preferenceGeneration += 1
                } else {
                    alert("Hardware verification access denied", detail: "Access can be granted in System Settings > Privacy & Security.")
                }
            }
        }
    }

    private func considerMIDISetupSwitch(
        rate: Int, depth: Int?, source: MIDISetupEvidenceSource, boundary: TimeInterval,
        trackID: String, observedSample: PlaybackSample?, trackRate: Int? = nil
    ) {
        let attempt = MIDISetupAttempt(epoch: epoch, rate: rate, depth: depth)
        // While a predicted write stands, the device is deliberately ahead of the track that is ending.
        guard predictiveSwitch?.endingTrackID != trackID else { return }
        guard settings.midiSetupSwitcher, midiSetupAttempt != attempt,
              let sample = observedSample, sample.format == nil,
              let pid = previousMusicPID,
              let preferred = sample.preferredOutput(uid: preferredUID) else { return }
        guard midiSetupSwitchTask == nil else {
            // A write is in flight. Weigh this evidence again once it settles.
            appliedDecoderEvidence = nil
            return
        }
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: trackID, rate: rate, depth: depth, source: source,
            playbackBoundary: boundary,
            observedAt: ProcessInfo.processInfo.systemUptime,
            endpoint: preferred.endpoint, trackRate: trackRate
        )
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate,
            enabled: settings.midiSetupSwitcher,
            matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: sample.playback?.state == .playing,
            routeConfirmed: sample.route == [preferred.objectID],
            device: preferred,
            now: candidate.observedAt
        )
        func report(_ status: String) {
            guard midiSetupStatus != status else { return }
            midiSetupStatus = status
            appendLog("MIDI Setup Switcher: \(status)")
            updateButton()
        }
        let target = FormatText.format(rate: rate, depth: depth)
        switch decision.reason {
        case .ready:
            break
        case .alreadyAligned:
            midiSetupAttempt = attempt
            let device = deviceFormatText(preferred)
            if predictiveSwitch != nil || preparedLifecycle.map({ $0 == appliedDecoderEvidence?.lifecycle }) == true {
                report("Device set to \(device) ahead of the track change.")
            } else if midiSetupWritten?.trackID == trackID {
                report("Device set to \(device).")
            } else {
                report("Device already at \(device); no change needed.")
            }
            return
        case .tooLate:
            report("Switch deadline passed for \(target); late evidence was not applied.")
            return
        case .unsupportedRate:
            report("The selected device cannot be set to \(FormatText.rate(rate)).")
            return
        default:
            return
        }
        guard let request = decision.request else { return }
        midiSetupAttempt = attempt
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid,
            status: "Switching to \(request.summary) from \(source.rawValue) evidence…"
        ) { [weak self] outcome in
            guard let self, self.epoch == candidate.epoch,
                  self.previous?.playback?.trackID == candidate.trackID else { return }
            if outcome.disposition == .submitted, outcome.warning == nil {
                self.midiSetupWritten = (candidate.trackID, request.summary)
                self.midiSetupStatus = "Device set to \(request.summary)."
            } else {
                self.midiSetupStatus = outcome.warning ?? "Switch did not complete."
            }
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
            if let sample = outcome.verifiedSample {
                self.previous = sample
                self.previousDevice = sample.preferredOutput(uid: preferred.uid)
            }
        }
    }

    private func deviceFormatText(_ device: OutputDevice?) -> String {
        guard let device, let rate = device.nominalRate else { return FormatText.unknown }
        return FormatText.format(rate: rate, depth: device.physicalFormat?.bitDepth)
    }

    /// Runs one guarded write off the main actor. `completion` runs only if the switcher is still enabled.
    /// With `lastPlayback`, the check before the write does not ask Music anything.
    private func startMIDISetupSwitch(
        _ request: MIDISetupSwitchRequest, candidate: MIDISetupSwitchCandidate, device preferred: OutputDevice,
        pid: pid_t, status: String, holdPlayback: Bool = false, lastPlayback: Playback? = nil,
        completion: @escaping @MainActor (MIDISetupSwitcher.Outcome) -> Void
    ) {
        midiSetupSwitchToken += 1
        let token = midiSetupSwitchToken
        midiSetupSwitchIsPredictive = candidate.source.precedesPlayback
        midiSetupSwitchHoldsPlayback = holdPlayback
        midiSetupStatus = status
        appendLog("MIDI Setup Switcher: \(status)")
        updateButton()
        let activeSettings = settings
        midiSetupSwitchTask = Task {
            let worker = Task.detached(priority: .userInitiated) {
                MIDISetupSwitcher.apply(
                    request,
                    candidate: candidate,
                    device: preferred,
                    musicPID: pid,
                    settings: activeSettings,
                    observe: {
                        if let lastPlayback {
                            return PlaybackSample.collectForSkipWrite(pid: pid, lastPlayback: lastPlayback)
                        }
                        // A write made ahead of the track change has no time for a full sample.
                        return candidate.source.precedesPlayback
                            ? PlaybackSample.collectForPredictedWrite(pid: pid, endingTrackID: candidate.trackID)
                            : PlaybackSample.collect(
                                pid: pid, automation: true, folder: nil, includeRateEstimate: true
                            )
                    },
                    stillEnabled: {
                        guard let current = try? SettingsStore().read() else { return false }
                        return current.midiSetupSwitcher && current.monitorMusic
                            && current.preferredOutputUID == preferred.uid
                    },
                    hold: holdPlayback ? .music(pid: pid, device: preferred) : nil
                )
            }
            let outcome = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            // A cancelled task may finish after a newer one started; only the current one clears the slot.
            if midiSetupSwitchToken == token {
                midiSetupSwitchTask = nil
                midiSetupSwitchIsPredictive = false
                midiSetupSwitchHoldsPlayback = false
            }
            if outcome.pausedAt != nil, outcome.resumedAt == nil {
                appendLog("MIDI Setup Switcher: Music was paused for the switch and did not start again; press Play.")
            }
            guard !Task.isCancelled, settings.midiSetupSwitcher else { return }
            completion(outcome)
            // Evidence that arrived during the write is weighed against the device as it is now.
            appliedDecoderEvidence = nil
            updateButton()
            audioRefresh.signal()
        }
    }

    /// Writes the format Music has buffered for the next track shortly before the dead-reckoned boundary,
    /// so the device is already reconfigured when that track begins.
    private func considerPredictiveSwitch() {
        predictiveWakeAt = nil
        guard settings.midiSetupSwitcher, let leadMilliseconds = settings.midiSetupPredictiveLeadMilliseconds,
              automation, decoderFeedState.isRunning, midiSetupSwitchTask == nil, predictiveSwitch == nil,
              let sample = previous, sample.format == nil,
              let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID, let position = playback.position, let finish = playback.finish,
              let pid = previousMusicPID, let preferred = sample.preferredOutput(uid: preferredUID),
              let upcoming = decoderTracker.upcoming(now: Date()),
              upcoming.stage == .prebuffered, !upcoming.changesCurrentItem,
              predictiveAttemptLifecycle != upcoming.lifecycle else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let timing = PredictiveSwitchTiming.evaluate(
            sampleAt: sample.at, position: position, finish: finish,
            prebufferAge: Date().timeIntervalSince(upcoming.since),
            lead: Double(leadMilliseconds) / 1_000, now: now
        )
        switch timing {
        case .implausible:
            return
        case let .wait(until):
            predictiveWakeAt = until
            return
        case .missed:
            predictiveAttemptLifecycle = upcoming.lifecycle
            return
        case let .fire(boundary):
            startPredictedWrite(
                of: upcoming, endingTrackID: trackID, sample: sample, preferred: preferred, pid: pid,
                leadMilliseconds: leadMilliseconds, boundary: boundary, now: now
            )
        }
    }

    /// Music logs a skip to the next item about 200 ms before that item starts, whether the skip was made
    /// in its window or reached it from elsewhere. With Switch Ahead on, the format Music queued or
    /// buffered for the item is written at once, so the device changes as the item starts. A decoder
    /// report would change it half a second into the track.
    private func considerSkipSwitch(requestedAt: Date, origin: TransportCommandWatch.Origin) {
        let now = ProcessInfo.processInfo.systemUptime
        let commandAge = Date().timeIntervalSince(requestedAt)
        guard let context = commandWriteContext(recordAge: commandAge, now: now),
              let upcoming = decoderTracker.upcoming(now: Date()), !upcoming.changesCurrentItem else { return }
        let skipAt = now - max(0, commandAge)
        startPredictedWrite(
            of: upcoming, endingTrackID: context.trackID, sample: context.sample, preferred: context.preferred,
            pid: context.pid, leadMilliseconds: context.leadMilliseconds,
            boundary: skipAt + SkipSwitch.expectedStartDelay, now: now, command: (.skip, skipAt, origin)
        )
    }

    /// Music logs a step back. When that goes to the item before, and not to the start of the item
    /// playing, Music makes a new item, logs the variant it queues for it about 400 ms after the command,
    /// and starts it some 300 ms after that. With Switch Ahead on, that format is written as soon as it
    /// is logged, so the device changes before the item starts.
    private func considerBackSwitch(
        queued event: MusicDecoderEvent, requestedAt backAt: TimeInterval, origin: TransportCommandWatch.Origin
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let queueingAge = Date().timeIntervalSince(event.at)
        guard let context = commandWriteContext(recordAge: queueingAge, now: now),
              decoderTracker.isNewlyQueued(event.lifecycle),
              let upcoming = decoderTracker.upcoming(now: Date()), upcoming.stage == .queued,
              upcoming.lifecycle == event.lifecycle else { return }
        let queuedAt = now - max(0, queueingAge)
        startPredictedWrite(
            of: upcoming, endingTrackID: context.trackID, sample: context.sample, preferred: context.preferred,
            pid: context.pid, leadMilliseconds: context.leadMilliseconds,
            boundary: queuedAt + SkipSwitch.expectedStartDelayAfterQueueing, now: now,
            command: (.back, backAt, origin)
        )
    }

    /// What a write made on one of Music's transport commands needs: Switch Ahead on, no other write in
    /// flight or standing, a record that arrived in time, and a recent sample of Music playing.
    private func commandWriteContext(recordAge: TimeInterval, now: TimeInterval) -> (
        sample: PlaybackSample, trackID: String, pid: pid_t, preferred: OutputDevice, leadMilliseconds: Int
    )? {
        guard settings.midiSetupSwitcher, let leadMilliseconds = settings.midiSetupPredictiveLeadMilliseconds,
              automation, decoderFeedState.isRunning, midiSetupSwitchTask == nil, predictiveSwitch == nil,
              let sample = previous, sample.format == nil,
              let playback = sample.playback, playback.state == .playing, let trackID = playback.trackID,
              let pid = previousMusicPID, let preferred = sample.preferredOutput(uid: preferredUID),
              SkipSwitch.isActionable(commandAge: recordAge, sampleAge: now - sample.at) else { return nil }
        return (sample, trackID, pid, preferred, leadMilliseconds)
    }

    private enum TransportCommand { case skip, back }

    /// Starts a write of the format expected for the next item, before that item plays: at the predicted
    /// end of the current track, or, with `command`, when Music was told to skip or to go back. Returns
    /// whether a write was started; none is needed when the device already has the format.
    @discardableResult
    private func startPredictedWrite(
        of upcoming: DecoderLifecycleTracker.Upcoming, endingTrackID trackID: String, sample: PlaybackSample,
        preferred: OutputDevice, pid: pid_t, leadMilliseconds: Int, boundary: TimeInterval, now: TimeInterval,
        command: (kind: TransportCommand, at: TimeInterval, origin: TransportCommandWatch.Origin)? = nil
    ) -> Bool {
        // The mark keeps the loop from trying a predicted boundary again on every pass. A command is a new
        // occasion each time: an item that needed no write on one skip may need one on the next, and a
        // write in flight or standing is already refused by `commandWriteContext`.
        if command == nil { predictiveAttemptLifecycle = upcoming.lifecycle }
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: trackID, rate: upcoming.rate, depth: upcoming.depth, source: .prebuffer,
            playbackBoundary: now, observedAt: now, endpoint: preferred.endpoint
        )
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: true, routeConfirmed: sample.route == [preferred.objectID], device: preferred, now: now
        )
        // Nothing to do when the next track plays in the format the device already has.
        guard decision.reason == .ready, let request = decision.request,
              let previousRate = preferred.nominalRate else { return false }
        let lifecycle = upcoming.lifecycle
        let early = Int(((boundary - now) * 1_000).rounded())
        var timing = MenuDiagnosticsSnapshot.PredictedSwitch(
            decidedAt: Date(), leadMilliseconds: leadMilliseconds,
            predictedRateHz: upcoming.rate, predictedBitDepth: upcoming.depth,
            deviceRateHzBefore: previousRate, deviceBitDepthBefore: preferred.physicalFormat?.bitDepth,
            sampleAgeMilliseconds: MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: sample.at, to: now),
            predictedBoundaryMilliseconds: early
        )
        let status: String
        timing.commandOrigin = command?.origin.rawValue
        // The log names no sender. A command its window did not log reached Music from somewhere else.
        let from = command?.origin == .elsewhere ? " from outside its window" : ""
        switch command {
        case let (.skip, at, _)?:
            timing.skipMilliseconds = MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: now, to: at)
            status = "Preparing \(request.summary) for the track skipped to, "
                + "\(MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: at, to: now)) ms after Music logged the skip\(from)…"
        case let (.back, at, _)?:
            timing.backMilliseconds = MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: now, to: at)
            status = "Preparing \(request.summary) for the track gone back to, "
                + "\(MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: at, to: now)) ms after Music logged the step back\(from)…"
        case nil:
            status = "Preparing \(request.summary) for the next track, \(early) ms before its predicted start…"
        }
        predictedSwitchRecord = PredictedSwitchRecord(timing: timing, lifecycle: lifecycle, decidedUptime: now)
        // Music answers nothing between a skip or a step back and the start of the item it goes to: asked
        // to pause, it pauses that item a tenth of a second in. Such a write therefore neither pauses Music
        // nor reads it again.
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid, status: status,
            holdPlayback: command == nil && settings.midiSetupPauseDuringSwitch,
            lastPlayback: command == nil ? nil : sample.playback
        ) { [weak self] outcome in
            guard let self else { return }
            if self.predictedSwitchRecord?.decidedUptime == now {
                self.predictedSwitchRecord?.timing.note(outcome, decidedUptime: now)
                // A write that completed is logged once the next track settles it.
                if self.predictedSwitchRecord?.timing.isPending == false { self.logPredictedSwitchTiming() }
            }
            if outcome.disposition == .submitted, outcome.warning == nil {
                self.predictiveSwitch = PredictiveSwitch(
                    lifecycle: lifecycle, endingTrackID: trackID, boundary: boundary, firedAt: now,
                    previousRate: previousRate, previousDepth: preferred.physicalFormat?.bitDepth,
                    summary: request.summary
                )
                self.midiSetupStatus = "Prepared \(request.summary) ahead of the next track; awaiting its decoder report."
            } else {
                self.midiSetupStatus = "Predicted switch did not complete: "
                    + (outcome.warning ?? "the write was not accepted.")
            }
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
        }
        return true
    }

    /// Settles a predicted write: the predicted item began, another track took over, or the current
    /// track kept playing and the device goes back to what it was.
    private func resolvePredictiveSwitch() {
        notePredictedDecoderReport()
        guard let pending = predictiveSwitch, midiSetupSwitchTask == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard settings.midiSetupSwitcher, automation else {
            predictiveSwitch = nil
            settlePredictedSwitch("cancelled")
            return
        }
        if let report = decoderTracker.firstReport(of: pending.lifecycle) {
            predictiveSwitch = nil
            preparedLifecycle = pending.lifecycle
            let offset = Int(((now - max(0, Date().timeIntervalSince(report.at)) - pending.firedAt) * 1_000).rounded())
            let reported = FormatText.format(rate: report.rate, depth: report.depth)
            appendLog(
                "MIDI Setup Switcher: predicted track began \(offset) ms after the decision to write; "
                    + "decoder reports \(reported), prepared \(pending.summary)"
            )
            if let timing = predictedSwitchRecord?.timing {
                settlePredictedSwitch(predictedOutcome(of: report, for: timing))
            }
            return
        }
        guard let sample = previous, let playback = sample.playback, playback.state == .playing,
              let trackID = playback.trackID else { return }
        guard trackID == pending.endingTrackID else {
            // Another track is showing; its own decoder report decides what the device needs.
            predictiveSwitch = nil
            settlePredictedSwitch("superseded")
            return
        }
        let farFromEnd = now > pending.firedAt + 1
            && (playback.finish.flatMap { finish in playback.position.map { finish - $0 > 1.5 } } ?? false)
        guard farFromEnd || now > pending.boundary + 4 else { return }
        predictiveSwitch = nil
        settlePredictedSwitch("trackChangeDidNotHappen")
        guard let pid = previousMusicPID, let preferred = sample.preferredOutput(uid: preferredUID) else { return }
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: trackID, rate: pending.previousRate, depth: pending.previousDepth,
            source: .prebuffer, playbackBoundary: now, observedAt: now, endpoint: preferred.endpoint
        )
        let decision = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, matchBitDepth: settings.midiSetupMatchBitDepth,
            playing: true, routeConfirmed: sample.route == [preferred.objectID], device: preferred, now: now
        )
        guard decision.reason == .ready, let request = decision.request else {
            midiSetupStatus = "The predicted track change did not happen."
            appendLog("MIDI Setup Switcher: \(midiSetupStatus!)")
            return
        }
        startMIDISetupSwitch(
            request, candidate: candidate, device: preferred, pid: pid,
            status: "The predicted track change did not happen; restoring \(request.summary)…"
        ) { [weak self] outcome in
            guard let self else { return }
            self.midiSetupStatus = outcome.disposition == .submitted && outcome.warning == nil
                ? "Restored \(request.summary) after a predicted track change did not happen."
                : "Could not restore \(request.summary): " + (outcome.warning ?? "the write was not accepted.")
            self.appendLog("MIDI Setup Switcher: \(self.midiSetupStatus!)")
        }
    }

    /// Adds the next track's decoder report to the timing record, whether or not the write completed.
    private func notePredictedDecoderReport() {
        guard let record = predictedSwitchRecord, record.timing.decoderReportMilliseconds == nil,
              let report = decoderTracker.firstReport(of: record.lifecycle) else { return }
        let reportUptime = ProcessInfo.processInfo.systemUptime - max(0, Date().timeIntervalSince(report.at))
        predictedSwitchRecord?.timing.decoderReportMilliseconds =
            MenuDiagnosticsSnapshot.PredictedSwitch.milliseconds(from: record.decidedUptime, to: reportUptime)
        guard !record.timing.isPending else { return }
        // Music can show the next track before its decoder report arrives; the report still settles it.
        if record.timing.outcome == "superseded" {
            predictedSwitchRecord?.timing.outcome = predictedOutcome(of: report, for: record.timing)
        }
        // A write that did not complete has no later moment at which to log its timing.
        logPredictedSwitchTiming()
    }

    private func predictedOutcome(
        of report: DecoderLifecycleTracker.Stamp, for timing: MenuDiagnosticsSnapshot.PredictedSwitch
    ) -> String {
        report.rate == timing.predictedRateHz && report.depth == timing.predictedBitDepth
            ? "confirmed" : "differentFormat"
    }

    /// Closes the timing record of a predicted write that is still open.
    private func settlePredictedSwitch(_ outcome: String) {
        guard predictedSwitchRecord?.timing.isPending == true else { return }
        predictedSwitchRecord?.timing.outcome = outcome
        logPredictedSwitchTiming()
    }

    private func logPredictedSwitchTiming() {
        guard let timing = predictedSwitchRecord?.timing else { return }
        appendLog("MIDI Setup Switcher: predicted switch timing: \(timing.timingText)")
    }

    @objc private func showLogs() {
        alert("RateCue session diagnostics", detail: logs.isEmpty ? "No events yet." : logs.suffix(16).joined(separator: "\n"))
    }

    private func depthDiagnosticText() -> String {
        guard let resolution = depthResolution(for: previous) else { return "unavailable" }
        let contributions = resolution.contributions.map { contribution in
            let candidate = contribution.candidate.map { "\($0.rawValue)-bit" } ?? "unknown"
            let ratio = contribution.likelihoodRatio.map { String(format: "%.2fx", $0) } ?? "—"
            let odds = String(format: "%+.3f", contribution.logOddsContribution)
            return "\(contribution.source): \(candidate), \(contribution.strength), LR \(ratio), log-odds \(odds)"
        }.joined(separator: "; ")
        let mostLikely = resolution.posterior16 == resolution.posterior24
            ? "tied"
            : resolution.posterior16 > resolution.posterior24 ? "16-bit" : "24-bit"
        let candidate = if let candidate = resolution.candidate {
            "\(candidate.rawValue)-bit"
        } else if resolution.conflict {
            "withheld (conflict)"
        } else if !resolution.evidenceAvailable {
            "withheld (prior only)"
        } else {
            "withheld (below 90%)"
        }
        return "16-bit \(resolution.posterior16)% / 24-bit \(resolution.posterior24)%; "
            + "model \(resolution.modelVersion); most likely \(mostLikely); candidate \(candidate); "
            + "conflict \(resolution.conflict); evidence available \(resolution.evidenceAvailable); "
            + "prior \(resolution.prior16)/\(resolution.prior24); contributions: \(contributions)"
    }

    @objc private func deleteFirstTrackTrace() {
        if firstTrackTrace != nil { appendLog("First-track capture stopped; its buffer was dropped") }
        firstTrackTrace = nil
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
            guard let command = request.argument,
                  let pid = NSRunningApplication.runningApplications(withBundleIdentifier: musicBundleID)
                      .first?.processIdentifier else { reply(.failure(.musicUnavailable)); return }
            Task {
                let outcome = await Task.detached { MusicObserver.transport(command, pid: pid) }.value
                reply(outcome.map { .success($0.object) } ?? .failure(.musicUnavailable))
            }
        case .quit:
            reply(.success(["quitting": true]))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
        }
    }

    /// Drops any buffered trace and waits for the next accepted playing sample.
    @objc private func restartFirstTrackTrace() {
        guard firstTrackTraceEnabled else { return }
        appendLog("First-track capture restarted; waiting for playback")
        firstTrackTrace = FirstTrackTraceRecorder(startedAt: ProcessInfo.processInfo.systemUptime, wallStart: Date())
        tracedDisplay = nil
        tracedAlignment = nil
    }

    @objc private func copyFirstTrackTrace() {
        guard let recorder = firstTrackTrace else { return }
        do {
            let data = try recorder.snapshot(at: ProcessInfo.processInfo.systemUptime).encoded()
            guard let text = String(data: data, encoding: .utf8) else { return }
            NSPasteboard.general.clearContents()
            if !NSPasteboard.general.setString(text, forType: .string) {
                alert("Could not copy first-track trace", detail: "The clipboard could not accept the trace.")
            }
        } catch {
            alert("Could not export first-track trace", detail: "The bounded trace failed validation.")
        }
    }

    private func diagnosticsText() -> String {
        let display = formatDisplay()
        return """
            Track format: \(display.text())
            Evidence: \(display.certainty.rawValue)
            Rate detection: \(rateDetectionMilliseconds.map { "\($0) ms" } ?? "—")
            Depth detection: \(depthDetectionMilliseconds.map { "\($0) ms" } ?? "—")
            Bit-depth posterior: \(depthDiagnosticText())
            Music monitoring: \(automation ? "on" : "off")
            Accessibility access: \(MusicFormatPanel.hasAccessibilityAccess ? "enabled" : "not enabled")
            Automatic panel reading: \(settings.autoReadMusicPanel ? "on" : "off")
            Automatic depth: \(automaticPanelStatus ?? "No automatic check result")
            MIDI Setup Switcher: \(settings.midiSetupSwitcher ? "on" : "off")\(midiSetupStatus.map { "; \($0)" } ?? "")
            Match bit depth: \(settings.midiSetupMatchBitDepth ? "on" : "off")
            Switch ahead of track change: \(settings.midiSetupPredictiveLeadMilliseconds.map { "\($0) ms early" } ?? "off")
            Pause Music while the device switches: \(settings.midiSetupPauseDuringSwitch ? "on" : "off")
            Last predicted switch: \(predictedSwitchRecord?.timing.timingText ?? "none")
            Preferred device format: \(deviceFormatText(previousDevice))
            Decoder feed: \(decoderFeedDescription)
            Up next: \(decoderTracker.upcoming(now: Date()).map(upcomingText) ?? "unknown")
            Decoder evidence: \(logEvidenceStatus)
            Track kind: \(currentTrackKind?.statusText ?? "not read; it is read when a track has no decoder report")
            Presentation Mode: \(settings.presentationMode ? "on" : "off")\(displayWake.isHeld ? "; keeping the display awake" : "")
            Keep alerts off the output device: \(alertsStatusText())
            Other rate switchers running: \(otherSwitchers.isEmpty ? "none" : otherSwitchers.joined(separator: ", "))
            \((resourceMeter.report?.diagnosticsLines ?? ["Processor and memory: no reading"]).joined(separator: "\n"))
            Status: \(status(sample: previous))
            """
    }

    @objc private func copyDiagnostics() {
        NSPasteboard.general.clearContents()
        if !NSPasteboard.general.setString(diagnosticsText(), forType: .string) {
            alert("Could not copy diagnostics", detail: "The clipboard could not accept the diagnostic text.")
        }
    }

    private func qualificationSnapshot() -> QualificationSnapshot {
        let sample = appliedPreferenceGeneration == preferenceGeneration ? previous : nil
        let outputs = sample?.activeOutputs ?? []
        return QualificationSnapshot(
            status: sample == nil ? "No current observation" : status(sample: sample),
            music: sample?.message ?? "No observation yet",
            observationAgeMilliseconds: sample.map { Int(max(0, ProcessInfo.processInfo.systemUptime - $0.at) * 1_000) },
            playbackState: sample?.playback?.state.rawValue,
            activeOutputs: outputs.map(\.name), sourceRateHz: sample == nil ? nil : currentFormat.rate,
            sourceBitDepth: sample == nil ? nil : currentFormat.depth,
            preferredDeviceRateHz: sample == nil ? nil : previousDevice?.nominalRate,
            autoSwitchEnabled: automatic
        )
    }

    @objc private func showQualificationSnapshot() {
        let snapshot = qualificationSnapshot()
        let route = snapshot.activeOutputs.isEmpty ? "Unconfirmed" : snapshot.activeOutputs.joined(separator: ", ")
        let rate = snapshot.sourceRateHz.map(FormatText.rate) ?? "Unknown"
        let depth = snapshot.sourceBitDepth.map(FormatText.depth) ?? "Unknown"
        let deviceRate = snapshot.preferredDeviceRateHz.map(FormatText.rate) ?? "Unknown"
        let text = """
            Status: \(snapshot.status)
            Music: \(snapshot.music)
            Active Output: \(route)
            Source Rate / Bit Depth: \(rate) / \(depth)
            Preferred Device Rate: \(deviceRate)
            """
        let prompt = NSAlert()
        prompt.messageText = "RateCue qualification snapshot"
        prompt.informativeText = text
        prompt.addButton(withTitle: "Done")
        prompt.addButton(withTitle: "Copy")
        prompt.addButton(withTitle: "Save JSON…")
        NSApp.activate()
        switch prompt.runModal() {
        case .alertSecondButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case .alertThirdButtonReturn:
            saveQualificationSnapshot(snapshot)
        default:
            break
        }
    }

    private func saveQualificationSnapshot(_ snapshot: QualificationSnapshot) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "RateCue-qualification.json"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(snapshot).write(to: url, options: .atomic)
            } catch {
                self?.alert("Could not save qualification snapshot", detail: error.localizedDescription)
            }
        }
    }

    private func handleApplicationActivation() {
        guard settings.autoReadMusicPanel else { return }
        updateButton()
        audioRefresh.signal()
    }

    private func scheduleAutomaticPanelRead() {
        let correlatedDepthAvailable = depthResolution(for: previous)?.candidate != nil
        let panelProbeReady = previous?.playback?.reportedRate == nil
            || MusicFormatPanel.automaticProbeReady(
                playbackBoundary: playbackBoundary,
                now: ProcessInfo.processInfo.systemUptime
            )
        guard settings.autoReadMusicPanel, automation, panelTask == nil, automaticPanelTask == nil,
              panelSnapshot == nil, !correlatedDepthAvailable,
              panelProbeReady,
              automaticPanelAttemptEpoch != epoch
                || automaticPanelRetryAt.map({ $0 <= ProcessInfo.processInfo.systemUptime }) == true,
              currentFormat.rate == nil, currentFormat.depth == nil,
              let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID else { return }
        guard NSRunningApplication(processIdentifier: pid) != nil else {
            automaticPanelStatus = "Music is unavailable."
            return
        }
        let selectedEpoch = epoch
        automaticPanelAttempts = automaticPanelAttemptEpoch == selectedEpoch ? automaticPanelAttempts + 1 : 1
        let attempts = automaticPanelAttempts
        automaticPanelAttemptEpoch = selectedEpoch
        automaticPanelRetryAt = nil
        automaticPanelStatus = "Reading Music's panel…"
        automaticPanelTask = Task { [weak self] in
            let worker = Task.detached {
                try MusicObserver.readAutomaticPanel(pid: pid, expectedTrackID: trackID)
            }
            let outcome = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self else { return }
            self.automaticPanelTask = nil
            defer { self.audioRefresh.signal() }
            guard !Task.isCancelled, self.settings.autoReadMusicPanel,
                  self.epoch == selectedEpoch, self.previousMusicPID == pid else { return }
            switch outcome {
            case let .success(reading):
                if !self.acceptPanelReading(
                    reading, epoch: selectedEpoch, trackID: trackID, pid: pid,
                    automatic: true, allowMIDISwitch: true
                ) {
                    self.automaticPanelRetryAt = ProcessInfo.processInfo.systemUptime
                        + MusicFormatPanel.automaticRetryDelay(attempts: attempts, depthNotShown: false)
                }
            case let .failure(error):
                let depthNotShown = (error as? MusicFormatPanel.AutomaticError) == .depthNotShown
                let delay = MusicFormatPanel.automaticRetryDelay(attempts: attempts, depthNotShown: depthNotShown)
                let message = "\(error.localizedDescription) Next check in \(Int(delay)) s."
                self.automaticPanelStatus = message
                self.automaticPanelRetryAt = ProcessInfo.processInfo.systemUptime + delay
                self.appendLog("Automatic panel read: \(message)")
                self.updateButton()
            }
        }
    }

    @objc private func readMusicFormatPanel() {
        guard panelTask == nil, automaticPanelTask == nil else { return }
        guard automation, let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID else {
            alert("Music is not being monitored", detail: "Enable Monitor Apple Music and start a track before reading the panel.")
            return
        }
        let selectedEpoch = epoch
        panelSnapshot = nil
        updateButton()
        panelTask = Task {
            defer {
                panelTask = nil
                audioRefresh.signal()
            }
            let outcome = await Task.detached { () -> Result<MusicFormatPanel.Result, Error> in
                Result { try MusicObserver.readOpenPanel(pid: pid, expectedTrackID: trackID) }
            }.value
            let reading: MusicFormatPanel.Result
            switch outcome {
            case let .success(result): reading = result
            case let .failure(error):
                alert("Music panel check failed", detail: error.localizedDescription)
                return
            }
            let text: String
            switch reading {
            case .accessibilityDenied:
                text = "\(MusicFormatPanel.accessibilityGuidance) This manual check only reads the panel."
            case .unavailable:
                text = "Music's Now Playing view could not be observed reliably. Make the Now Playing view visible and try again."
            case .noOpenPanel:
                text = "No readable Lossless panel was found. Open the Lossless badge in Music's Now Playing view and leave the panel open while requesting this diagnostic."
            case .unrecognizedFormat:
                text = "The open panel did not expose exactly one recognizable ALAC format."
            case let .reading(format):
                guard format.bitDepth != nil else {
                    alert("Music Lossless panel diagnostic", detail: "\(FormatText.rate(format.rate)) ALAC, bit depth not shown. RateCue will not infer a bit depth.")
                    return
                }
                let prompt = NSAlert()
                prompt.messageText = "Music reports \(FormatText.format(rate: format.rate, depth: format.bitDepth))"
                prompt.informativeText = """
                    Music's panel can retain a previous track's format. Only display this snapshot if you just opened the panel on the current track.

                    RateCue will show it in amber as unverified. It will not authorize a DAC rate change.
                    """
                prompt.addButton(withTitle: "Display Estimate")
                prompt.addButton(withTitle: "Cancel")
                NSApp.activate()
                if prompt.runModal() == .alertFirstButtonReturn {
                    acceptPanelReading(format, epoch: selectedEpoch, trackID: trackID, pid: pid)
                }
                return
            }
            alert("Music Lossless panel diagnostic", detail: text)
        }
    }

    @objc private func showAccessibilityAccess() {
        if MusicFormatPanel.hasAccessibilityAccess {
            alert("Accessibility access enabled", detail: "macOS reports that this running RateCue build can access Music's interface. Manual panel checks only read it; the opt-in experimental reader can also open and close its Lossless panel.")
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Accessibility access is not enabled"
        prompt.informativeText = """
            RateCue needs Accessibility access to read Music's Lossless panel. This permission can allow an app to control other apps. Manual panel checks only read it; the opt-in experimental reader can also open and close Music's Lossless panel.

            Select Request Access to let macOS show its permission prompt. \(MusicFormatPanel.accessibilityGuidance)
            """
        prompt.addButton(withTitle: "Request Access")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        if prompt.runModal() == .alertFirstButtonReturn {
            MusicFormatPanel.requestAccessibilityAccess()
        }
    }

    @objc private func readFreshMusicFormatPanel() {
        guard panelTask == nil, automaticPanelTask == nil else { return }
        let instructions = NSAlert()
        instructions.messageText = "Read Music's Lossless Panel"
        instructions.informativeText = """
            Leave the current track playing and close Music's Lossless panel. Select Start, then open the Lossless badge in Music when the menu bar says “Open Music badge”.

            If Music explicitly shows bit depth, RateCue displays it in amber as an unverified snapshot. It clears when playback or the output route changes. The separately enabled MIDI Setup Switcher may use a freshly opened panel's matching rate; the snapshot does not qualify the source format.
            """
        instructions.addButton(withTitle: "Start")
        instructions.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard instructions.runModal() == .alertFirstButtonReturn else { return }
        guard automation, let pid = previousMusicPID, let playback = previous?.playback, playback.state == .playing,
              let trackID = playback.trackID else {
            alert("Music is not being monitored", detail: "Enable Monitor Apple Music and start a track before reading the panel.")
            return
        }
        let selectedEpoch = epoch
        panelSnapshot = nil
        panelPrompt = "Checking Music…"
        updateButton()
        let notifyReady: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                guard self.panelTask != nil, self.epoch == selectedEpoch else { return }
                self.panelPrompt = "Open Music badge"
                self.updateButton()
            }
        }
        panelTask = Task { [weak self] in
            let worker = Task.detached {
                try MusicObserver.readFreshPanel(pid: pid, expectedTrackID: trackID, onReady: notifyReady)
            }
            let outcome = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self else { return }
            self.panelTask = nil
            self.panelPrompt = nil
            guard !Task.isCancelled else { self.updateButton(); return }
            guard self.automation, self.epoch == selectedEpoch, self.previousMusicPID == pid,
                  self.previous?.playback?.state == .playing, self.previous?.playback?.trackID == trackID else {
                self.updateButton()
                self.alert("Music changed during the panel check", detail: "No bit-depth snapshot was saved. Start the check again on the current track.")
                return
            }
            switch outcome {
            case let .success(reading):
                self.acceptPanelReading(
                    reading, epoch: selectedEpoch, trackID: trackID, pid: pid,
                    allowMIDISwitch: true
                )
            case let .failure(error):
                self.updateButton()
                self.alert("Music panel check failed", detail: error.localizedDescription)
            }
        }
    }

    @discardableResult
    private func acceptPanelReading(
        _ reading: MusicFormatPanel.Reading, epoch selectedEpoch: Epoch, trackID: String,
        pid: pid_t, automatic: Bool = false, allowMIDISwitch: Bool = false
    ) -> Bool {
        func fail(_ title: String, _ detail: String) {
            updateButton()
            if automatic {
                automaticPanelStatus = detail
                appendLog("Automatic panel read: \(detail)")
            } else {
                alert(title, detail: detail)
            }
        }
        guard automation, epoch == selectedEpoch, previousMusicPID == pid,
              previous?.playback?.state == .playing, previous?.playback?.trackID == trackID else {
            fail("Music changed during the panel check", "No bit-depth snapshot was saved because playback changed.")
            return false
        }
        guard let depth = reading.bitDepth else {
            fail("Bit depth not shown", "Music's panel did not report a bit depth. RateCue will not infer one.")
            return false
        }
        if let rate = previous?.playback?.reportedRate, rate != reading.rate {
            fail("Music format readings disagree", "The panel and track sample-rate readings differ, so no bit-depth snapshot was saved.")
            return false
        }
        panelSnapshot = PanelFormatSnapshot(format: Format(rate: reading.rate, depth: depth), epoch: selectedEpoch, trackID: trackID)
        if automatic { automaticPanelStatus = "Unverified Music panel snapshot." }
        if let context = depthContext(for: previous), let candidate = DepthCandidate(rawValue: reading.bitDepth ?? 0) {
            depthCorrelation.observe(
                DepthObservation(
                    context: context, at: ProcessInfo.processInfo.systemUptime, source: .musicPanel,
                    candidate: candidate, strength: .moderate, persistsForContext: true
                )
            )
            if allowMIDISwitch {
                considerMIDISetupSwitch(
                    rate: reading.rate, depth: reading.bitDepth, source: .panel, boundary: playbackBoundary,
                    trackID: trackID, observedSample: previous
                )
            }
        }
        updateButton()
        return true
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            appendLog("Launch at Login: \(error.localizedDescription)")
            alert("Launch at Login could not be changed", detail: error.localizedDescription)
        }
    }

    @objc private func showAbout() {
        do {
            let info = try AppInformation()
            let credits = try AppInformation.credits()
            let formatted = NSAttributedString(
                string: credits,
                attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
            )
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(options: [
                .applicationName: info.name,
                .applicationVersion: info.version,
                .version: info.build,
                .credits: formatted
            ])
        } catch {
            alert("About RateCue is unavailable", detail: error.localizedDescription)
        }
    }

    /// Takes or releases the display assertion to match the option and what Music is doing.
    private func updatePresentationMode() {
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

    @objc private func togglePresentationMode() {
        guard !settings.presentationMode else {
            updatePreference(.presentationMode(false))
            updatePresentationMode()
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Turn on Presentation Mode?"
        prompt.informativeText = """
            While Music is playing, RateCue will keep the display awake. The screen saver will not start, and the Mac will not lock its screen on its own. A minute after Music stops or is paused, the display follows your usual settings again.

            It works only while Monitor Apple Music is on, because that is how RateCue knows Music is playing. Lock the screen yourself when you leave the Mac with others around.
            """
        prompt.addButton(withTitle: "Turn On")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        updatePreference(.presentationMode(true))
        updatePresentationMode()
    }

    /// Reads what RateCue and the processes it started have used, for the Processor and Memory lines.
    private func sampleResources(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - resourcesSampledAt >= ResourceMeter.interval else { return }
        resourcesSampledAt = now
        if let sample = ResourceSample.current() { resourceMeter.note(sample) }
    }

    /// Looks for other apps that change the device's sample rate. It only reports them.
    private func refreshOtherSwitchers(force: Bool = false) {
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

    @objc private func showOtherSwitcherWarning() {
        guard let warning = OtherRateSwitchers.warning(for: otherSwitchers, rateCueSwitches: rateCueSwitches) else { return }
        alert(warning.title, detail: warning.detail)
    }

    @objc private func checkForUpdates() {
        Task { [weak self] in await self?.runUpdateCheck(announce: true) }
    }

    @objc private func showAvailableUpdate() {
        guard let updateOutcome else { return }
        show(UpdateCheck.notice(for: .success(updateOutcome)))
    }

    /// Asks GitHub for the releases. A check the listener asked for reports whatever comes back. The daily
    /// one only adds a line to the menu when there is a newer release.
    private func runUpdateCheck(announce: Bool) async {
        if announce { updateCheckAnnounces = true }
        guard !updateCheckInFlight else { return }
        updateCheckInFlight = true
        let version = (try? AppInformation().version) ?? ""
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<UpdateCheck.Outcome, UpdateCheck.Failure>, Never>) in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: UpdateCheck.run(currentVersion: version))
            }
        }
        updateCheckInFlight = false
        appendLog(UpdateCheck.summary(of: result))
        switch result {
        case let .success(outcome):
            updateOutcome = outcome
            updateCheckFailedAt = nil
            defaults.set(Date().timeIntervalSince1970, forKey: "updateCheckedAt")
        case .failure:
            updateCheckFailedAt = Date()
        }
        guard updateCheckAnnounces else { return }
        updateCheckAnnounces = false
        show(UpdateCheck.notice(for: result))
    }

    /// When GitHub last answered a check, by hand or automatic. It is kept across launches.
    private var updateAnsweredAt: Date? {
        let answered = defaults.double(forKey: "updateCheckedAt")
        return answered > 0 ? Date(timeIntervalSince1970: answered) : nil
    }

    private func show(_ notice: UpdateNotice) {
        let prompt = NSAlert()
        prompt.messageText = notice.title
        prompt.informativeText = notice.detail
        let pageButton: NSApplication.ModalResponse = notice.offersDownload ? .alertFirstButtonReturn : .alertSecondButtonReturn
        if notice.offersDownload {
            prompt.addButton(withTitle: notice.pageButton)
            prompt.addButton(withTitle: "Not Now")
        } else {
            prompt.addButton(withTitle: "OK")
            prompt.addButton(withTitle: notice.pageButton)
        }
        NSApp.activate()
        guard prompt.runModal() == pageButton else { return }
        if !NSWorkspace.shared.open(notice.page) {
            alert("The page could not be opened", detail: notice.page.absoluteString)
        }
    }

    /// Starts or stops the daily check to match the option. A check made by hand counts as that day's.
    private func scheduleAutomaticUpdateCheck() {
        automaticUpdateTask?.cancel()
        automaticUpdateTask = nil
        guard settings.automaticUpdateCheck else { return }
        automaticUpdateTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let delay = UpdateCheck.automaticDelay(
                    lastAnswered: self.updateAnsweredAt, lastFailed: self.updateCheckFailedAt, now: Date()
                )
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                // A check made by hand while this one waited puts it off.
                guard UpdateCheck.automaticCheckIsDue(
                    lastAnswered: self.updateAnsweredAt, lastFailed: self.updateCheckFailedAt, now: Date()
                ) else { continue }
                await self.runUpdateCheck(announce: false)
            }
        }
    }

    @objc private func toggleAutomaticUpdateCheck() {
        guard !settings.automaticUpdateCheck else {
            updatePreference(.automaticUpdateCheck(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Check for updates automatically?"
        prompt.informativeText = """
            Once a day, RateCue will ask GitHub for the list of its releases and add a line to this menu when there is a newer one. It downloads and installs nothing.

            The request shows GitHub this Mac's network address, as any visit to a website does, and the version of RateCue you have. It carries nothing about you, your library or what you play. With this option off, RateCue contacts GitHub only when you choose Check for Updates.
            """
        prompt.addButton(withTitle: "Check Automatically")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        updatePreference(.automaticUpdateCheck(true))
    }

    @objc private func showHelp() {
        alert("RateCue Help", detail: """
            Getting started
            Open Music, turn on Monitor Apple Music, and pick your output under Select Output Device. Allow Music Automation when macOS asks; if you declined, enable it in System Settings > Privacy & Security > Automation.

            Reading the display
            Green, such as 96 kHz / 24-bit, means the format is confirmed: by Music's own decoder for a streamed track, or by the file header for an authorized local file. Amber with ≈ is an estimate, and — means unknown. A lossy stream shows its rate and the word lossy. Green describes what Music is decoding. It does not prove what reaches your DAC.

            Up Next
            Music buffers the next track early. Up Next shows the format it has chosen (buffered) or the best one on offer (queued) before the track starts.

            Matching your DAC
            MIDI Setup Switcher (Experimental) sets the selected device's sample rate, and with Match Bit Depth its bit depth, when a track's confirmed format differs. Switch Ahead of Track Change makes that change just before the predicted end of the current track, or as soon as Music is told to skip to the next one or go back to the one before, and Pause Music While the Device Switches holds Music still for the change made before a track ends.

            Alerts and sound effects
            Keep Alerts Off the Output Device is on by default. When macOS plays its alerts and sound effects through the device you chose under Select Output Device, RateCue sends them to this Mac's built-in output, and leaves them there. Turn the option off to hear alerts through that device.

            Other switchers
            If LosslessSwitcher is running, the menu says so. It changes the device's sample rate too, and with RateCue's switching on as well, each can undo the other's change. Use one of them. RateCue does not quit other apps.

            Presentation Mode
            Keeps the display awake while Music is playing, so the screen saver does not start and the screen does not lock on its own. It needs Monitor Apple Music.

            Updates
            Check for Updates asks GitHub for RateCue's releases and tells you whether there is a newer one. It installs nothing: the new version is a download that replaces the app in Applications. Check for Updates Automatically does the same once a day and adds a line to this menu when there is one.

            Diagnostics
            Advanced Diagnostics holds the evidence behind the display, the device's formats, how much of the processor and of memory RateCue is using, session logs, and tools for local test files. Copy Diagnostics puts a summary on the clipboard.

            Command line
            The app's executable is also a CLI. Run it with --help for the commands.
            """)
    }

    @objc private func showCredits() {
        do {
            alert("RateCue Credits", detail: try AppInformation.credits())
        } catch {
            alert("Credits are unavailable", detail: error.localizedDescription)
        }
    }

    @objc private func quit() { NSApp.terminate(self) }

    private func alert(_ title: String, detail: String) {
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
