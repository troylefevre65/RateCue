// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RateCuePolicy
@testable import RateCuePlatform

/// What RateCue shows once a change of streams had its time, beside what is so. The names are those of `menu-status`,
/// which RateCue Remote's helper reads: so a remote can be held against the same cases.
struct VirtualState: Codable, Equatable, Sendable {
    struct Shown: Codable, Equatable, Sendable {
        var schemaVersion = 2
        var playbackState = "playing"
        var displayRateHz: Int?
        var displayBitDepth: Int?
        var displayLossy: Bool
        var certaintyLevel: String
        var certainty: String
        var deviceRateHz: Int?
        var deviceBitDepth: Int?
        var deviceMatch: String?
        var deviceMatchText: String?
        var switchesDevice: Bool
    }

    /// The stream that is heard, by the queue, and the format of the device that is chosen in RateCue.
    struct Fact: Codable, Equatable, Sendable {
        var rateHz: Int
        /// Nil for a stream that is not lossless.
        var bitDepth: Int?
        var deviceRateHz: Int
        var deviceBitDepth: Int
    }

    var name = ""
    var shown: Shown
    var isSo: Fact

    init(_ shown: VirtualHost.Shown, of stream: VirtualScenario.Stream, has: VirtualHardware.Format, switches: Bool) {
        self.shown = Shown(
            displayRateHz: shown.format.rate, displayBitDepth: shown.format.depth, displayLossy: shown.isLossy,
            certaintyLevel: shown.certainty.level, certainty: shown.certainty.rawValue,
            deviceRateHz: shown.device.rate, deviceBitDepth: shown.device.depth,
            deviceMatch: shown.match?.answer.rawValue, deviceMatchText: shown.match?.text, switchesDevice: switches
        )
        isSo = Fact(rateHz: stream.rate, bitDepth: stream.depth, deviceRateHz: has.rate, deviceBitDepth: has.depth)
    }
}

/// Runs a case that was written down, and judges what became of each stream that was heard.
///
/// What must hold of every write is held in `Bench`. This says of each change of streams whether the device was
/// at the format it is to have for it, once there was time for that and nothing else came between.
@MainActor
enum VirtualRun {
    /// What became of one change of streams.
    enum Outcome: String, Codable, CaseIterable, Sendable {
        /// The device was at the format before the stream was heard, and RateCue had set it for it.
        case ready
        /// It was set while the stream was heard already.
        case set
        /// It had the format, and nothing was written.
        case alreadyThere
        /// It is not RateCue's to set, or cannot be set to that, or is left on purpose. Nothing was written.
        case left
        /// A write was refused, was not confirmed, or led to another format, on a device that was made to do so.
        case failed
        /// The device was not set in time, in a run of changes. RateCue said so.
        case late
        /// Something else came before there was time to tell.
        case overtaken
        /// Music logged a skip in the track's first moments and did not carry it out. RateCue cannot tell then
        /// which track plays, for as long as it plays, or has prepared the device for the next one and has yet to
        /// give it back: its engineer's guide names both among what is not covered.
        case unknown
    }

    struct Change: Codable, Equatable, Sendable {
        /// When the stream was heard, in seconds after the first one.
        var at: Double
        var stream: VirtualScenario.Stream
        var outcome: Outcome
        /// From the stream being heard to the device having the format, in milliseconds. Less than nothing for a
        /// device that was ready before. Nil where nothing was written for it.
        var after: Int?
        var writes: Int
        /// How many of the writes asked for what the one before had asked for.
        var repeats: Int
    }

    struct Result: Equatable, Sendable {
        var changes: [Change] = []
        var problems: [String] = []
        /// Every write, every line of the session log and every stream that was heard, with the moment of each.
        /// Two runs of one case have the same.
        var transcript: [String] = []
        /// Writes made while the switcher was off, another program played to the device, Music did not play to it,
        /// or another device was chosen. There may be none.
        var writesWhereNoneMayBe = 0
        var changesWhereNoneMayBeWritten = 0
        /// What RateCue showed of each change that had its time.
        var states: [VirtualState] = []
    }

    private static let other = "other"

    static func run(_ scenario: VirtualScenario) -> Result {
        guard let profile = DeviceProfile.all.first(where: { $0.name == scenario.profile }) else {
            return Result(problems: ["no profile is named \(scenario.profile)"])
        }
        let tracks = scenario.tracks.enumerated().map { VirtualTrack($0.element, id: "t\($0.offset + 1)") }
        let start = VirtualHardware.Format(rate: scenario.startsAt.rate, depth: scenario.startsAt.depth ?? 16)
        let bench = Bench(profile, at: start, tracks: tracks) {
            $0.midiSetupSwitcher = scenario.options.switcher
            $0.midiSetupMatchBitDepth = scenario.options.matchBitDepth
            $0.midiSetupDepthRoom = scenario.options.atLeast24Bits
            $0.midiSetupPredictiveLeadMilliseconds = scenario.options.lead
            $0.midiSetupPauseDuringSwitch = scenario.options.hold
        }
        bench.hardware.add(.perRate, uid: other, format: .init(rate: 44_100, depth: 16))
        bench.music.timing.take(scenario.timing)
        bench.start()
        guard let zero = bench.heard.first?.at else { return Result(problems: ["the first track was never heard"]) }
        var state = State(options: scenario.options), steps = [Step(at: bench.startedAt, state: state)]
        for (index, act) in scenario.acts.enumerated() {
            bench.run(max(0, zero + act.at - bench.clock.now))
            // What a deed changes of the state counts from the deed on.
            if carryOut(act, number: index, on: bench, profile: profile, start: start, state: &state) {
                steps.append(Step(at: bench.clock.now, state: state, deed: act.deed))
            }
        }
        // To the end of the queue, however long that is. Music that stays paused does not get there.
        bench.run(until: { bench.music.isOver }, within: bench.music.tracks.reduce(0) { $0 + $1.length + 5 })
        bench.run(3)
        let ended = bench.clock.now
        bench.finish()
        return judge(bench, steps: steps, profile: profile, zero: zero, ended: ended)
    }

    /// What a change of streams meets: whose the device is, and what the listener wants.
    private struct State: Equatable {
        var options: VirtualScenario.Options
        var isChosen = true
        var isConnected = true
        var isHere = true
        var isShared = false
        var isFaulty = false
        var isPaused = false

        /// Whether RateCue may write to the device at all.
        var mayBeSet: Bool { options.switcher && isChosen && isConnected && isHere && !isShared }
    }

    /// How things stood from a moment on, and what was done then.
    private struct Step {
        var at: TimeInterval
        var state: State
        var deed: VirtualScenario.Deed?
    }

    /// Does what the act says. False for one that changes nothing, such as an option that was so already.
    private static func carryOut(
        _ act: VirtualScenario.Act, number: Int, on bench: Bench, profile: DeviceProfile, start: VirtualHardware.Format,
        state: inout State
    ) -> Bool {
        let before = state
        let elsewhere = VirtualHardware.Format.other(than: bench.format, of: profile)
        switch act.deed {
        case .skip: bench.tell { $0.skip() }
        case .skipFromRemote: bench.tell { $0.skip(inWindow: false) }
        case .skipNotCarriedOut: bench.tell { $0.skip(isCarriedOut: false) }
        case .back: bench.tell { $0.back() }
        case .pause:
            bench.tell { $0.pause() }
            state.isPaused = true
        case .play:
            bench.tell { $0.play() }
            state.isPaused = false
        case .seek: bench.tell { $0.seek(to: act.to ?? 0) }
        case .putNext:
            guard let track = act.track else { return false }
            bench.tell { $0.putNext(VirtualTrack(track, id: "n\(number + 1)")) }
        case .turnSwitcherOff, .turnSwitcherOn: state.options.switcher = act.deed == .turnSwitcherOn
        case .turnRoomOn, .turnRoomOff: state.options.atLeast24Bits = act.deed == .turnRoomOn
        case .turnDepthOn, .turnDepthOff: state.options.matchBitDepth = act.deed == .turnDepthOn
        case .chooseOther, .chooseBack: state.isChosen = act.deed == .chooseBack
        case .disconnect:
            bench.hardware.disconnect(Bench.dac)
            state.isConnected = false
            state.isHere = false
            state.isFaulty = false
        case .connect, .connectAnew:
            guard !state.isConnected else { return false }
            bench.hardware.add(
                profile, uid: Bench.dac, format: start, objectID: act.deed == .connect ? bench.lastNumber : nil
            )
            bench.hardware.route(to: Bench.dac)
            state.isConnected = true
            state.isHere = true
        case .playElsewhere, .playHere:
            guard state.isConnected else { return false }
            bench.hardware.route(to: act.deed == .playHere ? Bench.dac : other)
            state.isHere = act.deed == .playHere
        case .otherProgramPlays, .otherProgramStops:
            state.isShared = act.deed == .otherProgramPlays
            bench.hardware.otherProgramPlaysTo = state.isShared ? Bench.dac : nil
        case .setByHand:
            guard profile.isRateSettable, let elsewhere else { return false }
            bench.hardware.setByHand(Bench.dac, elsewhere)
        case .refuseWrites, .ignoreWrites, .goElsewhere, .giveNoFormat, .behave:
            guard let device = bench.device else { return false }
            device.faults = .init()
            switch act.deed {
            case .refuseWrites: device.faults.refuses = -1
            case .ignoreWrites: device.faults.ignoresWrites = true
            case .goElsewhere: device.faults.goesTo = elsewhere
            case .giveNoFormat: device.faults.givesNoFormat = true
            default: break
            }
            state.isFaulty = act.deed != .behave
        }
        let isOption = state.options != before.options || state.isChosen != before.isChosen
        if isOption {
            bench.change {
                $0.midiSetupSwitcher = state.options.switcher
                $0.midiSetupMatchBitDepth = state.options.matchBitDepth
                $0.midiSetupDepthRoom = state.options.atLeast24Bits
                $0.preferredOutputUID = state.isChosen ? Bench.dac : other
            }
        }
        let isOptionDeed: Set<VirtualScenario.Deed> = [
            .turnSwitcherOff, .turnSwitcherOn, .turnRoomOn, .turnRoomOff, .turnDepthOn, .turnDepthOff, .chooseOther, .chooseBack
        ]
        return isOption || !isOptionDeed.contains(act.deed)
    }

    // MARK: Judging it

    /// A stream that began to be heard: a track, or another stream inside one.
    private struct Beginning {
        var at: TimeInterval
        var stream: VirtualScenario.Stream
        var track: VirtualTrack
        /// True for another stream inside a track.
        var isInside = false
        /// True for a lossy stream that Music dropped the track to.
        var isDrop = false
    }

    private static func judge(
        _ bench: Bench, steps: [Step], profile: DeviceProfile, zero: TimeInterval, ended: TimeInterval
    ) -> Result {
        var result = Result(problems: bench.problems)
        let beginnings = beginnings(of: bench)
        // What there is to wait for: two seconds until RateCue gives up, the look before and the device's change.
        let settle = 2.6 + profile.changeTime
        for (index, begun) in beginnings.enumerated() {
            let before = index > 0 ? beginnings[index - 1].at : -.infinity
            let after = index + 1 < beginnings.count ? beginnings[index + 1].at : .infinity
            let end = begun.at + settle
            let near = steps.dropFirst().filter { $0.at > begun.at - 5 && $0.at <= end }
            let state = steps.last { $0.at <= begun.at }!.state
            let writes = bench.writes.filter { $0.uid == Bench.dac && $0.at > max(before + settle, begun.at - 5) && $0.at <= end }
            let repeats = zip(writes, writes.dropFirst()).filter { $0.kind == $1.kind && $0.rate == $1.rate && $0.depth == $1.depth }.count
            func add(_ outcome: Outcome, after: Int? = nil) {
                result.changes.append(Change(
                    at: ((begun.at - zero) * 1_000).rounded() / 1_000, stream: begun.stream, outcome: outcome, after: after,
                    writes: writes.count, repeats: repeats
                ))
            }
            func problem(_ text: String) {
                let last = bench.host.log.last { $0.at <= end && $0.line.hasPrefix("MIDI Setup Switcher: ") }?.line ?? "nothing"
                result.problems.append(
                    "\(String(format: "%.3f", begun.at - bench.startedAt)) s, \(begun.track.id) at \(begun.stream.words): \(text). "
                        + "The device was at \(bench.format(at: end)?.words ?? "nothing"); RateCue said last: \(last)"
                )
            }
            let steady = near.allSatisfy { $0.state == state } && (steps.last { $0.at <= begun.at - 5 }?.state ?? state) == state
            if !state.mayBeSet, steady {
                result.changesWhereNoneMayBeWritten += 1
                result.writesWhereNoneMayBe += writes.count
                if !writes.isEmpty { problem("the device was written to, and is not RateCue's to set now") }
                add(.left)
                continue
            }
            // The device may be at the format of the next one some time before that is heard.
            guard after - Bench.ahead(of: profile) > end, end <= ended, bench.isHeard(from: begun.at, to: end),
                  !near.contains(where: { $0.deed == .setByHand }) else {
                add(.overtaken)
                continue
            }
            // What it shows is of the device that is chosen. One that was chosen meanwhile has not had its time.
            let isOneDevice = near.allSatisfy { $0.at <= begun.at || $0.state.isChosen == state.isChosen }
            if isOneDevice, let shown = bench.host.shown(at: end),
               let has = bench.format(at: end, of: state.isChosen ? Bench.dac : other) {
                if let words = notSo(shown, has: has, stream: begun.stream, mayBeOnPurpose: state.options.atLeast24Bits || begun.isDrop) {
                    problem(words)
                }
                result.states.append(VirtualState(shown, of: begun.stream, has: has, switches: state.options.switcher))
            }
            if state.isFaulty || !steady {
                add(state.isFaulty && steady ? .failed : .overtaken)
                continue
            }
            // The command that led to the track is its own. Any other deed near it is not.
            let own: Set<VirtualScenario.Deed?> = begun.isInside ? [] : [.skip, .skipFromRemote, .back]
            // A skip that Music does not carry out has the device prepared, and given back some seconds later.
            let isAfterIgnoredSkip = bench.music.ignoredSkips.contains {
                $0 < begun.at && $0 > begun.at - 6 - PreparedChange.patience
            }
            let isCrowded = before > begun.at - 5 || near.count > 1 || isAfterIgnoredSkip
                || !near.allSatisfy { own.contains($0.deed) && $0.at < begun.at }
            let wanted = begun.isDrop ? nil : Bench.wanted(
                profile, rate: begun.stream.rate, depth: begun.stream.depth, matchDepth: state.options.matchBitDepth
            )
            guard let wanted else {
                // A write ahead of a track goes by its label, and that can be a wrong one.
                if !writes.isEmpty, !isCrowded, begun.track.labelled == nil {
                    problem("the device was written to, and there is nothing to set it to")
                }
                add(.left)
                continue
            }
            // With the option for Music's changes of level, a device may have 24 bits for fewer.
            var depths = [begun.stream.depth]
            if state.options.atLeast24Bits, let depth = begun.stream.depth { depths.append(max(depth, 24)) }
            let allowed = depths.compactMap { depth in
                Bench.wanted(profile, rate: begun.stream.rate, depth: depth, matchDepth: state.options.matchBitDepth)
            }
            let has = bench.format(at: end)
            let isThere = allowed.contains { $0.rate == has?.rate && ($0.depth == nil || $0.depth == has?.depth) }
            guard isThere else {
                if isUnsure(begun, until: end, in: bench) {
                    if !writes.isEmpty, !isCrowded { problem("the device was written to, and RateCue cannot tell what plays") }
                    add(.unknown)
                    continue
                }
                let words = bench.host.log.filter { $0.at > begun.at - 1 && $0.at <= end }.map(\.line)
                let isSaid = words.contains { line in Self.explained.contains { line.contains($0) } }
                if !isCrowded || !isSaid {
                    problem("the device is not at \(wanted.rate) Hz\(wanted.depth.map { " and \($0) bits" } ?? "")")
                }
                add(.late)
                continue
            }
            // What was written ahead by a wrong label is put right by one write more. So are the 24 bits of the option for
            // Music's changes of level: after a command they are given ahead by the level of the track before, and
            // taken back where Music leaves the new one alone. RateCue's engineer's guide has both.
            let isPutRight = begun.track.labelled != nil
                || (state.options.atLeast24Bits && near.contains { own.contains($0.deed) } && begun.track.level == 1)
            let most = isPutRight ? 2 : 1
            // The same format can be asked for once more: when Music gives a track's name before its position, RateCue takes
            // the position going back for another start of the track. The report says how often it was.
            if !isCrowded, writes.count - repeats > most || repeats > 1 {
                problem("the device was written to \(writes.count) times for one change")
            }
            guard let last = writes.last(where: { $0.status == noErr }) else {
                add(.alreadyThere)
                continue
            }
            let had = last.at + profile.changeTime
            add(had <= begun.at ? .ready : .set, after: Int(((had - begun.at) * 1_000).rounded()))
        }
        // Music goes on by itself: a write that holds it lets it go again.
        for (index, step) in steps.enumerated() where !step.state.isPaused {
            let next = index + 1 < steps.count ? steps[index + 1].at : bench.clock.now
            if let still = bench.standsStill(from: step.at, to: next, longerThan: 4 + profile.changeTime) {
                result.problems.append("\(String(format: "%.3f", still - bench.startedAt)) s: Music stands still, and nobody paused it")
            }
        }
        result.transcript = bench.transcript
        return result
    }

    /// Holds what RateCue shows against what is so: the format that it calls confirmed is the one that is heard, the one it
    /// gives for the device is the device's, and a device that it says matches the track has the track's.
    private static func notSo(
        _ shown: VirtualHost.Shown, has: VirtualHardware.Format, stream: VirtualScenario.Stream, mayBeOnPurpose: Bool
    ) -> String? {
        if shown.certainty.isConfirmed, shown.format != Format(rate: stream.rate, depth: stream.depth) {
            return "RateCue shows \(shown.format.rate ?? 0) Hz / \(shown.format.depth.map(String.init) ?? "–") as confirmed"
        }
        if let rate = shown.device.rate, rate != has.rate || (shown.device.depth ?? has.depth) != has.depth {
            return "RateCue shows the device at \(rate) Hz / \(shown.device.depth.map(String.init) ?? "–"), and it is at another format"
        }
        let hasIt = has.rate == stream.rate && (stream.depth == nil || has.depth == stream.depth)
        switch shown.match?.answer {
        case .matches where has.rate != stream.rate: return "RateCue says that the device matches, and it has another rate"
        case .matches where !hasIt && shown.match?.text == "Device matches the track format":
            return "RateCue says that the device matches the format, and it has another depth"
        case .differs where hasIt: return "RateCue says that the device differs, and it has the format"
        case .onPurpose where !mayBeOnPurpose:
            return "RateCue says that the device is at another format on purpose, and nothing asks for that"
        default: return nil
        }
    }

    /// Whether Music ignored a skip that leaves RateCue unsure of a stream: one near the start of its track, or, for another
    /// stream inside the track, one that has the device prepared for the next.
    private static func isUnsure(_ begun: Beginning, until end: TimeInterval, in bench: Bench) -> Bool {
        let start = bench.heard.last { $0.at <= begun.at }?.at ?? begun.at
        return bench.music.ignoredSkips.contains { skip in
            begun.isInside
                ? (skip > start - 0.3 && skip < start + 1) || (skip > begun.at - PreparedChange.patience - 0.5 && skip <= end)
                : skip > begun.at - 0.3 && skip <= end
        }
    }

    /// What RateCue says when it has not set the device in time.
    private static let explained = [
        "Switch deadline passed", "was not confirmed within the MIDI switch deadline", "Playback changed or the switch deadline expired",
        "Playback, route or device format changed after readback", "Playback continuity was not confirmed", "Could not restore"
    ]

    private static func beginnings(of bench: Bench) -> [Beginning] {
        var all: [Beginning] = []
        for (index, heard) in bench.heard.enumerated() {
            let end = index + 1 < bench.heard.count ? bench.heard[index + 1].at : bench.clock.now
            all.append(Beginning(at: heard.at, stream: .init(rate: heard.track.rate, depth: heard.track.depth), track: heard.track))
            var former = VirtualScenario.Stream(rate: heard.track.rate, depth: heard.track.depth)
            for change in bench.changesHeard(from: heard.at, to: end) {
                let stream = VirtualScenario.Stream(rate: change.rate, depth: change.depth)
                all.append(Beginning(
                    at: change.at, stream: stream, track: heard.track, isInside: true,
                    isDrop: stream.depth == nil && former.depth != nil
                ))
                former = stream
            }
        }
        return all
    }
}

extension VirtualTrack {
    init(_ track: VirtualScenario.Track, id: String) {
        self.init(
            id: id, rate: track.stream.rate, depth: track.stream.depth, length: track.length, level: track.level ?? 1,
            changes: (track.changes ?? []).map { .init(after: $0.after, rate: $0.to.rate, depth: $0.to.depth) },
            labelled: track.labelled.map { .init(after: 0, rate: $0.rate, depth: $0.depth) }
        )
    }
}

extension VirtualScenario.Stream {
    var words: String { "\(rate) Hz\(depth.map { " / \($0) bits" } ?? ", lossy")" }
}

extension VirtualHardware.Format {
    var words: String { "\(rate) Hz / \(depth) bits" }

    /// A format of the device that is not the one it has.
    static func other(than format: Self?, of profile: DeviceProfile) -> Self? {
        let all = profile.streams[0].depths.sorted { $0.key < $1.key }.flatMap { rate, depths in
            depths.map { VirtualHardware.Format(rate: rate, depth: $0) }
        }
        return all.first { $0.rate != format?.rate }
    }
}

extension VirtualMusic.Timing {
    mutating func take(_ own: VirtualScenario.Timing) {
        logDelay = own.logDelay ?? logDelay
        answerTakes = own.answerTakes ?? answerTakes
        queuesNextAfter = own.queuesNextAfter ?? queuesNextAfter
        buffersBeforeEnd = own.buffersBeforeEnd ?? buffersBeforeEnd
        nextAfterEnd = own.nextAfterEnd ?? nextAfterEnd
        skipToBuffering = own.skipToBuffering ?? skipToBuffering
        bufferingToReport = own.bufferingToReport ?? bufferingToReport
        backToQueueing = own.backToQueueing ?? backToQueueing
        queueingToBuffering = own.queueingToBuffering ?? queueingToBuffering
        namesAfter = own.namesAfter ?? namesAfter
        positionAfter = own.positionAfter ?? positionAfter
        answersAfter = own.answersAfter ?? answersAfter
        startsAfterDevice = own.startsAfterDevice ?? startsAfterDevice
        isToldOfEachStart = own.isToldOfEachStart ?? isToldOfEachStart
        reportsAsItLetsGo = own.reportsAsItLetsGo ?? reportsAsItLetsGo
        if let from = own.answersMeanwhile?.first, let to = own.answersMeanwhile?.last { answersMeanwhile = from...to }
    }
}
