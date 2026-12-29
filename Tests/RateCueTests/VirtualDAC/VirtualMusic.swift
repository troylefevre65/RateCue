// SPDX-License-Identifier: GPL-3.0-only
import Foundation
@testable import RateCuePlatform

/// A track of the made-up queue: the stream Music plays it in, and what Music does to it.
struct VirtualTrack: Equatable, Sendable {
    /// Another stream inside the track, so long after it began.
    struct Change: Equatable, Sendable {
        var after: TimeInterval
        var rate: Int
        /// Nil for a stream that is not lossless.
        var depth: Int?
    }

    var id: String
    var rate: Int
    /// Nil for a stream that is not lossless.
    var depth: Int?
    var length: TimeInterval = 30
    /// What Music multiplies its samples by.
    var level = 1.0
    var changes: [Change] = []
    /// The rate Music's scripting interface gives, where that is not the stream's.
    var shownRate: Int?
    /// Music's log says nothing of the depth, or names another stream than the one it plays.
    var labelled: Change?
}

/// The made-up Music: a queue, a player, the records it logs and the answers it gives. RateCue meets the two
/// that it meets in the program, `MusicDecoderEvent` and `Playback`; nothing here decides anything about a device.
///
/// When Music logs what, and when it answers, is taken from the figures in RateCue's own comments. This is a
/// model of what was seen of Music, on one Mac. It is not Music, and a case that passes says nothing about a
/// Music that does otherwise.
final class VirtualMusic: @unchecked Sendable {
    /// The figures. A sweep draws each from the range that was seen.
    struct Timing: Sendable {
        /// From a record to RateCue's having it: within 9 ms.
        var logDelay = 0.009
        /// One question put to Music: about a display frame.
        var answerTakes = 0.02
        /// The longest a question of a look waits, as `MusicObserver` sets it.
        var questionLimit = 0.35
        /// Music queues the item after a new one within a second of its start.
        var queuesNextAfter = 0.6
        /// It begins to buffer it some seconds before the end.
        var buffersBeforeEnd = 15.0
        /// The next track is heard, and reported, this long after the end Music's `finish` gives.
        var nextAfterEnd = 0.1
        /// After a skip: 192 to 542 ms to the start of buffering for 32 of the 40 that were timed in December 2026, and 941 to
        /// 1,161 ms for the other 8. The report comes 32 to 52 ms after that.
        var skipToBuffering = 0.22
        var bufferingToReport = 0.035
        /// After a step back to the item before: 332 to 492 ms to the queueing record, 283 to 423 ms more to buffering.
        var backToQueueing = 0.4
        var queueingToBuffering = 0.33
        /// A track started by hand.
        var choiceToQueueing = 0.05
        /// Music's scripting interface names a new track this long after its item began.
        var namesAfter = 0.05
        /// It gives the new track's position this long after its item began, and goes on with the one of the track before
        /// until then. Music was seen to give a name before its position at a track's end. How it is at a skip is not known.
        var positionAfter = 0.0
        /// A pause: applied 5 to 16 ms after it was received, and shown later than that.
        var pauseTakes = 0.01
        var showsPauseAfter = 0.15
        /// Music goes on this long after `play`.
        var playTakes = 0.2
        /// Moving a paused track.
        var moveTakes = 0.058
        /// Music starts an item this long after the device it plays to has its format.
        var startsAfterDevice = 0.1
        /// Its audio goes on running this long after a pause.
        var outputStopsAfter = 0.3
        /// Core Audio tells of Music's output when that begins to run or stops. True: at every start of a track too.
        var isToldOfEachStart = false
        /// The item that a command leaves reports once more as Music lets go of it. Seen on one that Music was still going to,
        /// 24 ms after the next skip.
        var reportsAsItLetsGo = false
        /// From a command on, Music answers nothing until the item it leads to has begun, and for this long after that: it was
        /// seen to give no answer while it changes the track it shows.
        var answersAfter = 0.0
        /// While it goes to another item, Music can still answer a look, and name the track before: so long
        /// after the command, for one that was made on Dec 27, 2026. Nil: it answers none.
        var answersMeanwhile: ClosedRange<TimeInterval>?
    }

    private struct Item: Equatable {
        let tag: String
        let entry: Int
        let track: VirtualTrack
        var isBuffered = false
    }

    let clock: VirtualClock
    private let hardware: VirtualHardware
    var timing = Timing()
    private(set) var tracks: [VirtualTrack] { didSet { queues.append((clock.now, tracks)) } }
    /// The queue as it was, one after another, with the moment of each.
    private(set) var queues: [(at: TimeInterval, tracks: [VirtualTrack])]
    /// A number of its own for each entry of the queue, which it keeps when another is put before it.
    private var entries: [Int]
    /// RateCue's side of the log.
    var deliver: @MainActor (MusicDecoderEvent) -> Void = { _ in }
    /// Called whenever another item is heard, or the same one from its start.
    var heard: @MainActor (_ track: VirtualTrack) -> Void = { _ in }

    private(set) var state = Playback.State.stopped { didSet { states.append((clock.now, state)) } }
    /// What the player did, one thing after another, with the moment of each.
    private(set) var states: [(at: TimeInterval, state: Playback.State)] = []
    /// When the track that played was to give way to the next, as it stood after each thing that changed it.
    private(set) var ends: [(at: TimeInterval, end: TimeInterval?)] = []
    /// The skips that Music logged and did not carry out, each with the track whose item it had begun to buffer on its way there.
    private(set) var ignoredSkips: [(at: TimeInterval, onTheWayTo: String?)] = []
    /// The streams that tracks changed to while they were heard. Music naming the stream it plays once more is none.
    private(set) var changesHeard: [(at: TimeInterval, rate: Int, depth: Int?)] = []
    /// True while Music answers nothing: between a command and the start of the item it leads to, and while
    /// the device it is about to play to changes its format.
    private var isSilent = false {
        didSet { if isSilent, !oldValue { silentSince = clock.now } }
    }
    private var silentSince = 0.0
    private var answersNothing: Bool {
        clock.now < answersNothingUntil || isSilent && !(timing.answersMeanwhile?.contains(clock.now - silentSince) ?? false)
    }
    /// Set by a test: Music answers nothing until then, whatever it does.
    var answersNothingUntil = 0.0
    private var playing: Item?
    /// How many of its track's changes of stream the item that plays has gone through. A move inside the track takes
    /// none of them back.
    private var changesMade = 0
    private var next: Item?
    private var positionWas = 0.0
    private var positionAt = 0.0
    /// The position of the track before, while the scripting interface still gives it.
    private var heldPosition: (value: TimeInterval, at: TimeInterval, until: TimeInterval)?
    /// The item its scripting interface names.
    private var named: Item?
    private var shownState = Playback.State.stopped
    private var plans: [VirtualClock.Ticket] = []
    /// What a command has under way until the item it leads to is heard.
    private var underWay: [VirtualClock.Ticket] = []
    private var goingTo: Item?
    /// Music was paused as it went to the track that is current now, and nothing of it was heard so far.
    private var isYetToBeHeard = false
    /// Music was told to play and has yet to: it waits for the device, or is on its way to another item.
    private var isToPlay = false
    private var outputRunsUntil = 0.0
    /// Whether its output ran when Core Audio told of it last.
    private var outputRan = false
    private var itemsMade: [Int: Int] = [:]
    private var lastAddress = 0x7c3c_9000_00
    private var pausesNext = false

    init(clock: VirtualClock, hardware: VirtualHardware, tracks: [VirtualTrack]) {
        self.clock = clock
        self.hardware = hardware
        self.tracks = tracks
        queues = [(clock.now, tracks)]
        entries = Array(tracks.indices)
        hardware.musicPlays = { [weak self] in self?.outputRuns ?? false }
    }

    /// Its audio runs while it plays, and for a moment after a pause.
    private var outputRuns: Bool { state == .playing || clock.now < outputRunsUntil }

    /// Core Audio tells of what has changed. One track after another is no news to it.
    private func outputMayHaveChanged(isStart: Bool = false) {
        guard outputRuns != outputRan || (isStart && timing.isToldOfEachStart) else { return }
        outputRan = outputRuns
        hardware.musicOutputChanged()
    }

    /// Where the player is in its track, in seconds.
    var position: TimeInterval { state == .playing ? positionWas + clock.now - positionAt : positionWas }
    /// What the scripting interface gives for it.
    private var shownPosition: TimeInterval {
        guard let heldPosition, state == .playing, clock.now < heldPosition.until else { return position }
        return heldPosition.value + clock.now - heldPosition.at
    }
    /// The track that is heard, or that Music is paused in.
    var track: VirtualTrack? { playing?.track }
    var isPlaying: Bool { state == .playing }
    /// True once the queue has been played to its end.
    var isOver: Bool { state == .stopped && playing != nil }
    /// What the track's stream is now, with the changes inside the track that have come.
    var stream: (rate: Int, depth: Int?)? {
        playing.map { item in
            item.track.changes.prefix(changesMade).last.map { ($0.rate, $0.depth) } ?? (item.track.rate, item.track.depth)
        }
    }

    // MARK: The log

    private func log(_ kind: MusicDecoderEvent.Kind, _ item: Item? = nil, as format: (rate: Int, depth: Int?)? = nil,
                     fromPlayer: Bool = false, plays: Bool? = nil, channel: String? = nil, scale: Double? = nil) {
        let event = MusicDecoderEvent(
            kind: kind, lifecycle: item?.tag ?? "", at: clock.wallClock, rate: format?.rate, depth: format?.depth,
            fromPlayer: fromPlayer, player: kind == .prebuffered || kind == .prebufferedLossy || kind == .reported ? "P/DN" : nil,
            plays: plays, channel: channel, scale: scale, thread: 1
        )
        clock.after(timing.logDelay) { [weak self] in self?.deliver(event) }
    }

    private func label(_ track: VirtualTrack) -> (rate: Int, depth: Int?) {
        track.labelled.map { ($0.rate, $0.depth) } ?? (track.rate, track.depth)
    }

    private func make(_ entry: Int) -> Item {
        let id = entries[entry]
        itemsMade[id, default: 0] += 1
        lastAddress += 0x100
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        let code = String([letters[id / 576 % 24], letters[id / 24 % 24], letters[id % 24]])
        let number = itemsMade[id]!
        let tag = "<0x\(String(lastAddress, radix: 16))|I/\(code).\(number < 10 ? "0" : "")\(number)>"
        return Item(tag: tag, entry: entry, track: tracks[entry])
    }

    /// Music makes an item for an entry of its queue, and logs the stream it selects for it.
    private func queue(_ entry: Int) -> Item {
        let item = make(entry)
        log(item.track.labelIsLossy ? .queuedLossy : .queued, item, as: item.track.labelIsLossy ? nil : label(item.track))
        return item
    }

    private func channel(of item: Item) -> String { "0x77\(String(item.track.rate, radix: 16))" }

    private func buffer(_ item: inout Item, plays: Bool) {
        guard !item.isBuffered else { return }
        item.isBuffered = true
        // An item on an audio queue of its own has its level logged just before.
        log(.levelSet, channel: channel(of: item), scale: item.track.level)
        log(item.track.labelIsLossy ? .prebufferedLossy : .prebuffered, item,
            as: item.track.labelIsLossy ? nil : label(item.track), plays: plays)
        log(.orderedRendering, item)
    }

    // MARK: The player

    private func later(_ seconds: TimeInterval, _ work: @escaping VirtualClock.Work) {
        plans.append(clock.after(max(0, seconds), work))
    }

    private func soon(_ seconds: TimeInterval, _ work: @escaping VirtualClock.Work) {
        underWay.append(clock.after(max(0, seconds), work))
    }

    private func dropPlans() {
        plans.forEach(clock.cancel)
        plans = []
        ends.append((clock.now, nil))
    }

    private func dropCommand() {
        underWay.forEach(clock.cancel)
        underWay = []
        goingTo = nil
    }

    /// Does `work` once the device Music plays to has its format. Music answers nothing meanwhile.
    private func whenDeviceIsReady(_ work: @escaping VirtualClock.Work) {
        let left = hardware.changesFor
        guard left > 0 else { return soon(0, work) }
        isSilent = true
        soon(left + timing.startsAfterDevice) { [weak self] in self?.whenDeviceIsReady(work) }
    }

    /// The item is heard from here on.
    private func begin(_ item: Item) {
        dropPlans()
        dropCommand()
        var item = item
        item.isBuffered = true
        if next?.tag == item.tag { next = nil }
        // A Music that had stopped gave no position to go on with.
        heldPosition = playing == nil || state == .stopped ? nil : (position, clock.now, clock.now + timing.positionAfter)
        playing = item
        isYetToBeHeard = false
        isToPlay = false
        changesMade = 0
        state = .playing
        shownState = .playing
        positionWas = 0
        positionAt = clock.now
        if isSilent, timing.answersAfter > 0 {
            soon(timing.answersAfter) { [weak self] in self?.isSilent = false }
        } else {
            isSilent = false
        }
        log(.reported, item, as: (item.track.rate, item.track.depth))
        outputMayHaveChanged(isStart: true)
        clock.after(timing.namesAfter) { [weak self] in
            guard let self, playing?.tag == item.tag else { return }
            named = item
        }
        clock.after(0) { [weak self] in self?.heard(item.track) }
        plan()
        if pausesNext {
            pausesNext = false
            applyPause()
        }
    }

    /// What Music does of itself while the track plays on from where it is.
    private func plan() {
        dropPlans()
        guard let item = playing, state == .playing else { return }
        let at = position, length = item.track.length
        if next == nil, tracks.indices.contains(item.entry + 1) {
            later(timing.queuesNextAfter - at) { [weak self] in
                guard let self, next == nil else { return }
                next = queue(item.entry + 1)
            }
        }
        if tracks.indices.contains(item.entry + 1) {
            let buffersAt = max(length - timing.buffersBeforeEnd, min(5, length / 2))
            later(max(buffersAt, timing.queuesNextAfter + 0.1) - at) { [weak self] in
                guard let self, next != nil else { return }
                // One that follows at the same rate plays on the same audio queue, whose level is set later.
                if next!.track.rate == item.track.rate {
                    next!.isBuffered = true
                    log(next!.track.labelIsLossy ? .prebufferedLossy : .prebuffered, next!,
                        as: next!.track.labelIsLossy ? nil : label(next!.track), plays: false)
                    log(.orderedRendering, next!)
                } else {
                    buffer(&next!, plays: false)
                }
            }
            later(length + timing.nextAfterEnd - 1.5 - at) { [weak self] in
                guard let self, let next, next.track.rate == item.track.rate else { return }
                log(.levelSet, channel: channel(of: item), scale: next.track.level)
            }
        }
        for (index, change) in item.track.changes.enumerated().dropFirst(changesMade) {
            // One that the track was moved past comes soon.
            later(max(change.after - at, 0.1 * Double(index - changesMade + 1))) { [weak self] in
                guard let self, let before = stream else { return }
                changesMade = index + 1
                let lossy = change.depth == nil
                if before != (change.rate, change.depth) { changesHeard.append((clock.now, change.rate, change.depth)) }
                log(lossy ? .prebufferedLossy : .prebuffered, item, as: lossy ? nil : (change.rate, change.depth), plays: true)
                report(item, as: (change.rate, change.depth), after: 0.03)
            }
        }
        ends.append((clock.now, clock.now + length + timing.nextAfterEnd - at))
        later(length + timing.nextAfterEnd - at) { [weak self] in self?.ended() }
    }

    /// The report of what is heard comes whatever is planned anew meanwhile, as it is for a track put next.
    private func report(_ item: Item, as format: (rate: Int, depth: Int?)?, after seconds: TimeInterval) {
        clock.after(seconds) { [weak self] in
            guard let self, state == .playing, goingTo == nil, playing?.tag == item.tag else { return }
            log(.reported, item, as: format)
        }
    }

    private func ended() {
        dropPlans()
        guard let item = playing, tracks.indices.contains(item.entry + 1) else {
            positionWas = playing?.track.length ?? 0
            state = .stopped
            shownState = .stopped
            outputMayHaveChanged()
            return
        }
        let following = next ?? queue(item.entry + 1)
        whenDeviceIsReady { [weak self] in self?.begin(following) }
    }

    private func moveTo(_ seconds: TimeInterval) {
        positionWas = seconds
        positionAt = clock.now
    }

    // MARK: What the listener does

    /// Starts an entry of the queue by hand.
    func choose(_ entry: Int) {
        dropPlans()
        dropCommand()
        isSilent = state == .playing
        next = nil
        soon(timing.choiceToQueueing) { [weak self] in
            guard let self else { return }
            var item = queue(entry)
            soon(timing.skipToBuffering) { [weak self] in
                guard let self else { return }
                buffer(&item, plays: true)
                soon(timing.bufferingToReport) { [weak self] in
                    self?.whenDeviceIsReady { [weak self] in self?.begin(item) }
                }
            }
        }
    }

    /// Skips to the next track. `inWindow` is false for a command from a remote, which Music's player logs
    /// alone. Music logs some commands that it does not carry out: `isCarriedOut` false.
    func skip(inWindow: Bool = true, isCarriedOut: Bool = true) {
        if inWindow { log(.skipRequested) }
        clock.after(0.0005) { [weak self] in self?.log(.skipRequested, fromPlayer: true) }
        guard isCarriedOut, let from = goingTo?.entry ?? playing?.entry, tracks.indices.contains(from + 1) else {
            ignoredSkips.append((clock.now, goingTo.flatMap { $0.isBuffered ? $0.track.id : nil }))
            return
        }
        go(to: from + 1, queueing: timing.choiceToQueueing, buffering: timing.skipToBuffering)
    }

    /// Goes back: to the item before when the track has only begun, and to the start of the track otherwise.
    func back(inWindow: Bool = true) {
        if inWindow { log(.backRequested) }
        guard let item = goingTo ?? playing else { return }
        guard goingTo == nil, position > 3 || item.entry == 0 else {
            clock.after(0.0005) { [weak self] in self?.log(.backRequested, fromPlayer: true) }
            next = nil
            return go(
                to: max(0, item.entry - 1), queueing: timing.backToQueueing,
                buffering: timing.backToQueueing + timing.queueingToBuffering
            )
        }
        seek(to: 0)
    }

    private func go(to entry: Int, queueing: TimeInterval, buffering: TimeInterval) {
        if timing.reportsAsItLetsGo, state == .playing, let left = goingTo ?? playing, left.isBuffered {
            let format = goingTo == nil ? stream : (left.track.rate, left.track.depth)
            clock.after(0.024) { [weak self] in self?.log(.reported, left, as: format) }
        }
        dropPlans()
        dropCommand()
        isSilent = true
        // The item Music has queued for that entry, and one that it makes now where it has none.
        if let item = next, item.entry == entry {
            goingTo = item
            next = nil
            // One that it had begun to buffer is heard at once.
            land(after: item.isBuffered ? 0.03 : buffering)
        } else {
            next = nil
            let item = make(entry)
            goingTo = item
            soon(queueing) { [weak self] in
                guard let self else { return }
                log(item.track.labelIsLossy ? .queuedLossy : .queued, item, as: item.track.labelIsLossy ? nil : label(item.track))
            }
            land(after: max(buffering, queueing + 0.05))
        }
    }

    /// Music that is paused stays so, unless it was told to play meanwhile.
    private func land(after seconds: TimeInterval) {
        soon(seconds) { [weak self] in
            guard let self, var item = goingTo else { return }
            buffer(&item, plays: state != .paused || isToPlay)
            goingTo = item
            soon(timing.bufferingToReport) { [weak self] in
                guard let self else { return }
                guard state != .paused || isToPlay else {
                    // It is the current track then, and has yet to be heard.
                    dropCommand()
                    isYetToBeHeard = true
                    playing = item
                    changesMade = 0
                    named = item
                    moveTo(0)
                    isSilent = false
                    return
                }
                whenDeviceIsReady { [weak self] in self?.begin(item) }
            }
        }
    }

    /// Puts a track next in the queue. Music makes an item for it at once, and does without the one it had made
    /// for the track that was next before. Not while it is on its way to another item.
    func putNext(_ track: VirtualTrack) {
        guard let entry = playing?.entry, goingTo == nil else { return }
        entries.insert(entries.count, at: entry + 1)
        tracks.insert(track, at: entry + 1)
        next = nil
        plan()
    }

    func seek(to seconds: TimeInterval) {
        guard let item = playing, goingTo == nil else { return }
        moveTo(min(max(0, seconds), item.track.length))
        plan()
        guard state == .playing else { return }
        log(.orderedRendering, item)
        report(item, as: stream, after: 0.05)
    }

    func pause() {
        clock.after(timing.pauseTakes) { [weak self] in self?.applyPause() }
    }

    func play() {
        clock.after(timing.playTakes) { [weak self] in self?.applyPlay() }
    }

    private func applyPause() {
        guard state == .playing, goingTo == nil, let item = playing else { return }
        // One that arrives in a track's last moments is applied to the next track.
        let left = item.track.length - position
        guard left > 0.03 || !tracks.indices.contains(item.entry + 1) else {
            pausesNext = true
            return
        }
        dropPlans()
        moveTo(position)
        state = .paused
        outputRunsUntil = clock.now + timing.outputStopsAfter
        clock.after(timing.outputStopsAfter) { [weak self] in self?.outputMayHaveChanged() }
        clock.after(timing.showsPauseAfter) { [weak self] in
            guard let self, state == .paused else { return }
            shownState = .paused
        }
    }

    private func applyPlay() {
        guard state == .paused, let item = playing else { return }
        isToPlay = true
        // The item it is on its way to is played as it gets there.
        guard goingTo == nil else { return }
        whenDeviceIsReady { [weak self] in
            guard let self, state == .paused else { return }
            isSilent = false
            isToPlay = false
            // A track that was moved to its end is over, and the next begins.
            guard position < item.track.length - 0.005 else {
                state = .playing
                shownState = .playing
                moveTo(item.track.length)
                return ended()
            }
            moveTo(position)
            state = .playing
            shownState = .playing
            log(.orderedRendering, item)
            log(.reported, item, as: stream)
            outputMayHaveChanged(isStart: true)
            if isYetToBeHeard {
                isYetToBeHeard = false
                clock.after(0) { [weak self] in self?.heard(item.track) }
            }
            plan()
        }
    }

    // MARK: What it answers

    /// Puts one question to Music, on the thread that `sleep` halts.
    private func ask<T>(_ sleep: (TimeInterval) -> Void, limit: TimeInterval? = nil, _ answer: () -> T) throws -> T {
        let asked = clock.now
        sleep(timing.answerTakes)
        while answersNothing {
            let left = asked + (limit ?? timing.questionLimit) - clock.now
            guard left > 0 else { throw MusicObservationError.rejected(-1712) }
            sleep(min(0.01, left))
        }
        return answer()
    }

    private var namedTrack: VirtualTrack? { (named ?? playing)?.track }
    private var namedRate: Int? {
        namedTrack.map { track in
            // Music's track rate is that of the stream the item began in.
            track.shownRate ?? track.rate
        }
    }

    /// What `MusicObserver.observe` finds, with the same questions in the same order.
    func observe(_ sleep: (TimeInterval) -> Void) throws -> Playback {
        let state = try ask(sleep) { shownState }
        guard state == .playing else {
            let id = state == .paused ? try? ask(sleep) { namedTrack?.id } : nil
            return Playback(state: state, trackID: nil, position: nil, file: nil, reportedRate: nil, pausedIn: id ?? nil)
        }
        let id = try ask(sleep) { namedTrack?.id }
        let position = try? ask(sleep) { shownPosition }
        let rate = try? ask(sleep) { namedRate }
        let finish = try? ask(sleep) { namedTrack?.length }
        guard let id, try ask(sleep, { namedTrack?.id }) == id, try ask(sleep, { shownState }) == .playing else {
            throw MusicObservationError.changedDuringRead
        }
        return Playback(
            state: .playing, trackID: id, position: position, file: nil, reportedRate: rate ?? nil, finish: finish ?? nil
        )
    }

    /// What `MusicObserver.observeForPredictedWrite` finds.
    func observeForPredictedWrite(endingTrackID: String, _ sleep: (TimeInterval) -> Void) throws -> Playback {
        let state = try ask(sleep) { shownState }
        guard state == .playing else {
            return Playback(state: state, trackID: nil, position: nil, file: nil, reportedRate: nil)
        }
        guard let id = try ask(sleep, { namedTrack?.id }) else { throw MusicObservationError.unexpectedResponse }
        let rate = id != endingTrackID ? try? ask(sleep) { namedRate } : nil
        return Playback(state: .playing, trackID: id, position: nil, file: nil, reportedRate: rate ?? nil)
    }

    /// What a write that holds Music asks it and tells it.
    func player(_ sleep: @escaping (TimeInterval) -> Void) -> MIDISetupSwitcher.PlaybackHold.Player {
        .init(
            state: { [self] in try ask(sleep) { shownState } },
            trackID: { [self] in try ask(sleep) { namedTrack?.id } },
            position: { [self] in try ask(sleep) { shownPosition } },
            pause: { [self] in
                try ask(sleep) { pause() }
            },
            play: { [self] in
                try ask(sleep, limit: 2) { play() }
            },
            move: { [self] seconds in
                // Taken when the device has its format.
                _ = try ask(sleep, limit: 2) {
                    clock.after(timing.moveTakes + hardware.changesFor) { [weak self] in
                        guard let self, state == .paused else { return }
                        moveTo(seconds)
                    }
                }
            },
            now: { [clock] in clock.now }, sleep: sleep
        )
    }
}

private extension VirtualTrack {
    var labelIsLossy: Bool { labelled.map { $0.depth == nil } ?? (depth == nil) }
}
