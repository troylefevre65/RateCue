// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os
import RateCuePolicy
@testable import RateCuePlatform

/// RateCue without its menu: a host for the MIDI Setup Switcher, `SwitcherHost`, that runs on the bench's clock.
///
/// What is decided, written, read back and given up is the code of the program. This has what the app has
/// around it, in the same order: the loop of looks and the gate that ends its waits, the intake of Music's
/// log, the options, and one write at a time on a thread of its own. It has no panel and no read of the log
/// for records that the live stream left out.
@MainActor
final class VirtualHost: SwitcherHost {
    /// The options as they are now, which a write reads from its own thread, as the app's reads its store.
    private final class Store: @unchecked Sendable {
        var settings: RateCueSettings
        init(_ settings: RateCueSettings) { self.settings = settings }
    }

    private final class Write: @unchecked Sendable {
        var isCancelled = false
        var outcome: MIDISetupSwitcher.Outcome?
    }

    private final class Look: @unchecked Sendable {
        var sample: PlaybackSample?
    }

    let clock: VirtualClock
    let hardware: VirtualHardware
    let music: VirtualMusic

    init(clock: VirtualClock, hardware: VirtualHardware, music: VirtualMusic, settings: RateCueSettings) {
        self.clock = clock
        self.hardware = hardware
        self.music = music
        self.settings = settings
        store = Store(settings)
        looks = VirtualWorker(clock: clock)
        hardware.notify = { [weak self] in self?.signal() }
        music.deliver = { [weak self] in self?.receive($0) }
    }

    // MARK: The clocks and the options

    var uptime: TimeInterval { clock.now }
    var wallClock: Date { clock.wallClock }
    private(set) var settings: RateCueSettings { didSet { store.settings = settings } }
    private let store: Store
    var automation: Bool { settings.monitorMusic }
    var preferredUID: String? { settings.preferredOutputUID }

    // MARK: What the last look found

    var epoch = Epoch(playback: 0, route: 0)
    var playbackBoundary: TimeInterval = 0
    var previous: PlaybackSample?
    var previousDevice: OutputDevice?
    var previousMusicPID: pid_t?
    private(set) var sampleCost: TimeInterval = 0.14
    var observationHold = TransientPlaybackObservationHold()
    var trackChangeHoldSince: TimeInterval?
    var musicVolume: Int? = 100

    // MARK: What Music's log said

    var decoderTracker = DecoderLifecycleTracker()
    private(set) var decoderFeedRuns = false
    var levelTracker = MusicLevelTracker()
    var filePlayerTracker = FilePlayerTracker()
    var filePlayerLogged: String?
    var musicErrorPause = MusicErrorPause()
    var transportCommands = TransportCommandWatch()
    var stepBack = StepBackWatch()
    var stepBackOrigin = TransportCommandWatch.Origin.window
    var itemStarts = ItemStartWatch()
    var logPlaybackAnchor = MusicPlaybackLogAnchor()
    var trackStarts = TrackStartHistory()
    var resumedAt: Date?
    var pauses = SeenPauses()
    var lastPlayingTrackID: String?
    var lastPlayingTrackSeenAt: Date?
    var trackArrival: (trackID: String, sampleAt: TimeInterval, timing: TrackChangeTiming)?
    var decoderEvidenceMemo: DecoderEvidenceMemo?
    var appliedDecoderEvidence: AppliedDecoderEvidence?
    var depthCorrelation = BitDepthCorrelationEngine()
    var logEvidenceStatus = ""
    var logEvidenceBackfilledEpoch: Epoch?

    // MARK: The switcher's own

    var midiSetupSwitchToken = 0
    var midiSetupSwitchIsPredictive = false
    var midiSetupSwitchHoldsPlayback = false
    var heldSwitchItemStarted: OSAllocatedUnfairLock<Bool>?
    var midiSetupAttempt: MIDISetupAttempt?
    var midiSetupStatus: String?
    var midiSetupWritten: (trackID: String, summary: String)?
    var answeredStream: ItemStream?
    var lateWrite: LateWrite?
    var depthRoom = DepthRoom()
    var listenersChoice = ListenersChoice()
    var predictiveSwitch: PredictiveSwitch?
    var preparedLifecycle: String?
    var predictiveAttemptLifecycle: String?
    var predictiveWakeAt: TimeInterval?
    var stepUpWait: StepUpWait?
    var stepUpSettled: String?
    var stepUpReleasedAt: TimeInterval?
    var predictedSwitchRecord: PredictedSwitchRecord?

    // MARK: One write at a time

    private var write: Write?
    /// A write that was begun, with when it ended and what became of it.
    struct Attempt {
        let work: SwitchWork
        let startedAt: TimeInterval
        var endedAt: TimeInterval?
        var outcome: MIDISetupSwitcher.Outcome?
        var wasCancelled = false
    }

    private(set) var attempts: [Attempt] = []
    /// How many writes have not ended, those that were given up included.
    private(set) var writesUnderWay = 0

    var isSwitching: Bool { write != nil }

    func run(_ work: SwitchWork, then: @escaping @MainActor (MIDISetupSwitcher.Outcome, _ wasCancelled: Bool) -> Void) {
        let write = Write()
        self.write = write
        let index = attempts.count
        attempts.append(Attempt(work: work, startedAt: clock.now))
        writesUnderWay += 1
        let worker = VirtualWorker(clock: clock)
        let store = store, music = music, hardware = hardware, clock = clock
        worker.start({
            CoreAudioCalls.$current.withValue(hardware.calls(waiting: { worker.sleep($0) })) {
                write.outcome = MIDISetupSwitcher.applyForTesting(
                    work.request, candidate: work.candidate, device: work.device, musicPID: work.pid,
                    settings: work.settings,
                    observe: { Self.check(work, music: music, sleep: worker.sleep) },
                    write: MIDISetupSwitcher.write, read: AudioHardware.readFormat,
                    now: { clock.now }, sleep: worker.sleep,
                    stillEnabled: { !write.isCancelled && work.isWanted(by: store.settings) },
                    hold: work.holdsPlayback
                        ? .holding(music.player(worker.sleep), pid: work.pid, device: work.device, trackEnd: work.trackEnd)
                        : nil
                )
            }
        }, ended: { [weak self] in
            worker.stop()
            guard let self, let outcome = write.outcome else { return }
            writesUnderWay -= 1
            attempts[index].endedAt = clock.now
            attempts[index].outcome = outcome
            attempts[index].wasCancelled = write.isCancelled
            then(outcome, write.isCancelled)
        })
    }

    /// The look a write makes for itself, as the app has it made for each kind of write.
    private nonisolated static func check(
        _ work: SwitchWork, music: VirtualMusic, sleep: @escaping (TimeInterval) -> Void
    ) -> PlaybackSample {
        if let lastPlayback = work.lastPlayback {
            return PlaybackSample.collectForSkipWrite(pid: work.pid, lastPlayback: lastPlayback)
        }
        guard work.candidate.source.precedesPlayback else {
            return look(pid: work.pid, automation: true, before: nil, music: music, sleep: sleep)
        }
        let at = music.clock.now
        let playback = try? music.observeForPredictedWrite(endingTrackID: work.candidate.trackID, sleep)
        return sample(playback, pid: work.pid, at: at)
    }

    func switchIsOver() { write = nil }

    func cancelSwitch() {
        write?.isCancelled = true
        write = nil
    }

    // MARK: What it says

    /// The session log, with the moment of each line.
    private(set) var log: [(at: TimeInterval, line: String)] = []
    var logged: @MainActor (String) -> Void = { _ in }

    func appendLog(_ message: String) {
        log.append((clock.now, message))
        logged(message)
    }

    /// Brings what it shows up to date, as the app does with its menu and with `menu-status`.
    func updateButton() {
        let display = display, device = previousDevice
        let now = Shown(
            format: display.format, isLossy: display.lossy, certainty: display.certainty,
            device: Format(rate: device?.nominalRate, depth: device?.physicalFormat?.bitDepth),
            match: deviceMatch(display, sample: previous)
        )
        if shown.last?.shown != now { shown.append((clock.now, now)) }
    }
    func lookAgain() { signal() }

    // MARK: What it shows

    /// What RateCue says of the track that plays and of the device. The menu, `menu-status` and the remotes have it.
    struct Shown: Equatable, Sendable {
        var format: Format
        var isLossy: Bool
        var certainty: FormatDisplay.Certainty
        var device: Format
        /// Nil while RateCue does not say.
        var match: DeviceMatch?
    }

    /// What it showed, one after another, with the moment of each.
    private(set) var shown: [(at: TimeInterval, shown: Shown)] = []

    func shown(at moment: TimeInterval) -> Shown? { shown.last { $0.at <= moment }?.shown }

    /// What the app puts on display, with nothing read from Music's window and no file of the listener's own.
    private var display: FormatDisplay {
        FormatDisplay(
            verified: Format(), playback: automation ? previous?.playback : nil, epoch: epoch,
            depthEstimate: depthContext(for: previous).map {
                depthCorrelation.resolve(context: $0, rateHz: previous?.playback?.reportedRate, now: uptime)
            },
            decoder: decoderConfirmation(), decoderReport: unconfirmedDecoderReport()
        )
    }

    // MARK: At a look

    private lazy var changes = AudioChangeMonitor(
        driver: hardware.driver(), onChange: { [weak self] in self?.signal() }, onError: { [weak self] in self?.appendLog($0) }
    )

    func trackRateChanged() {}
    func follow(device: OutputDevice?, musicPID: pid_t?) { changes.update(preferred: device, musicPID: musicPID) }
    func epochWillChange() {}
    func epochBegan(_ sample: PlaybackSample, before: PlaybackSample?, deviceChosen: Bool) {
        logEvidenceBackfilledEpoch = nil
    }

    // MARK: The loop

    private let looks: VirtualWorker
    private var isRunning = false
    private(set) var isLooking = false
    private var version = 0
    private var spoilCount = 0
    private var sleeping: (ticket: VirtualClock.Ticket, then: VirtualClock.Work)?
    private var generation = 0
    private var appliedGeneration = -1
    private var decoderProcessID: pid_t?
    /// How many looks were made, and how many of them were thrown away.
    private(set) var looksMade = 0
    private(set) var looksSpoiled = 0

    func start() {
        isRunning = true
        changes.start()
        pass()
    }

    /// Ends the loop. The clock has to run on until nothing is under way: `isAtRest`.
    func stop() {
        isRunning = false
        changes.stop()
        nudge()
    }

    var isAtRest: Bool { !isRunning && !isLooking && writesUnderWay == 0 }

    func end() { looks.stop() }

    /// The two ends of a wait, as `AudioRefreshGate` has them.
    private func signal() {
        spoilCount += 1
        nudge()
    }

    private func nudge() {
        version += 1
        guard let (ticket, then) = sleeping else { return }
        clock.cancel(ticket)
        sleeping = nil
        clock.after(0, then)
    }

    private func wait(since version: Int, _ seconds: TimeInterval, then: @escaping VirtualClock.Work) {
        guard version == self.version else {
            clock.after(0, then)
            return
        }
        let ticket = clock.after(seconds) { [weak self] in
            self?.sleeping = nil
            then()
        }
        sleeping = (ticket, then)
    }

    private func pass() {
        guard isRunning, !isLooking else { return }
        let version = version
        if isHoldingMusic { return wait(since: version, 0.1) { [weak self] in self?.pass() } }
        followLog()
        let pid = hardware.musicPID, automation = automation, generation = generation, spoils = spoilCount
        let before = pid != nil && pid == previousMusicPID ? previous?.playback : nil
        let look = Look(), looks = looks, music = music, hardware = hardware
        isLooking = true
        looksMade += 1
        looks.start({
            CoreAudioCalls.$current.withValue(hardware.calls(waiting: { looks.sleep($0) })) {
                look.sample = Self.look(pid: pid, automation: automation, before: before, music: music, sleep: looks.sleep)
            }
        }, ended: { [weak self] in
            guard let self, let sample = look.sample else { return }
            isLooking = false
            guard isRunning else { return }
            take(sample, pid: pid, generation: generation, spoils: spoils)
            goOn(since: version)
        })
    }

    private func take(_ observed: PlaybackSample, pid: pid_t?, generation: Int, spoils: Int) {
        let now = clock.now
        if observed.playback?.state == .playing { sampleCost = now - observed.at }
        guard generation == self.generation, spoils == spoilCount else {
            looksSpoiled += 1
            return
        }
        let look = reading(of: observed, pid: pid, at: now)
        if let pid, pid != decoderProcessID {
            if decoderProcessID != nil {
                forgetEvidence()
                lastPlayingTrackID = nil
                lastPlayingTrackSeenAt = nil
                resumedAt = nil
            }
            decoderProcessID = pid
        }
        musicErrorPause.take(observed.playback?.state, lookBegan: VirtualClock.date(at: observed.at))
        let preferred = takeLook(look, pid: pid, preferencesChanged: appliedGeneration != generation)
        appliedGeneration = generation
        previous = look.sample
        previousDevice = preferred
        previousMusicPID = pid
        weighEvidence(lookHadAnswer: !look.isUnanswered)
        updateButton()
    }

    private func goOn(since version: Int) {
        let next: VirtualClock.Work = { [weak self] in self?.pass() }
        switch pace(regular: regularLookInterval) {
        case let .look(milliseconds):
            wait(since: version, Double(milliseconds) / 1_000, then: next)
        case let .decide(milliseconds):
            wait(since: version, Double(milliseconds) / 1_000) { [weak self] in
                guard let self, self.version == version else { return next() }
                considerPredictiveSwitch()
                guard isSwitching else { return next() }
                wait(since: version, 0.12, then: next)
            }
        }
    }

    /// What `PlaybackSample.collect` finds, with the made-up Music asked in the place of Music.
    private nonisolated static func look(
        pid: pid_t?, automation: Bool, before: Playback?, music: VirtualMusic, sleep: @escaping (TimeInterval) -> Void
    ) -> PlaybackSample {
        let at = music.clock.now
        guard automation, let pid, let observed = try? music.observe(sleep) else { return sample(nil, pid: pid, at: at) }
        let playback = observed.keepingRate(of: before)
        return sample(playback, pid: pid, at: at, rateKept: observed.reportedRate == nil && playback.reportedRate != nil)
    }

    private nonisolated static func sample(
        _ playback: Playback?, pid: pid_t?, at: TimeInterval, rateKept: Bool = false
    ) -> PlaybackSample {
        let route = playback?.state == .playing ? pid.flatMap { AudioHardware.confirmedMusicOutputs(pid: $0) } : nil
        return PlaybackSample(
            outputs: AudioHardware.outputs(), playback: playback, format: nil, route: route, message: "", at: at,
            rateKept: rateKept
        )
    }

    // MARK: Music's log

    /// Follows the log while Music is monitored, and forgets what it said when it is not.
    private func followLog() {
        guard decoderFeedRuns != automation else { return }
        decoderFeedRuns = automation
        if !automation { forgetEvidence() }
    }

    private func receive(_ event: MusicDecoderEvent) {
        guard automation, decoderFeedRuns else { return }
        let taken = takeDecoderEvents([event])
        if taken.look || taken.stands || (taken.follow && !isLooking) { nudge() }
    }

    // MARK: What the listener sets

    /// Changes RateCue's options, as a click in its menu does.
    func change(_ edit: (inout RateCueSettings) -> Void) {
        var next = settings
        edit(&next)
        if next.autoSwitch != settings.autoSwitch || next.monitorMusic != settings.monitorMusic
            || next.preferredOutputUID != settings.preferredOutputUID {
            generation += 1
        }
        optionsChange(to: next)
        listenersChoice.take(from: settings, to: next)
        settings = next
        if listenersChoice.isPending { signal() }
    }
}
