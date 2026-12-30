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
        /// give it back: its engineer's guide names both among what is not covered. Or the track before was over
        /// within moments, by no command: RateCue withholds two items that it cannot tell apart.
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
        /// How many stretches in which nothing happened were held against what they are to come to.
        var quiet = 0
    }

    private static let other = "other"

    /// How long a strict run goes on once the last thing was done, in seconds: time enough for all that RateCue waits for.
    private static let restOfAStrictRun = 14.0

    /// `isStrict` is for things that come on each other's heels: a device that is left at another format is wrong then as well where
    /// RateCue has said that it came too late. And the case ends some seconds after the last of them, and not with its queue.
    static func run(_ scenario: VirtualScenario, isStrict: Bool = false) -> Result {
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
        bench.hardware.take(scenario.timing)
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
        if isStrict {
            bench.run(restOfAStrictRun)
        } else {
            // To the end of the queue, however long that is. Music that stays paused does not get there.
            bench.run(until: { bench.music.isOver }, within: bench.music.tracks.reduce(0) { $0 + $1.length + 5 })
            bench.run(3)
        }
        let ended = bench.clock.now
        bench.finish()
        return judge(bench, steps: steps, profile: profile, zero: zero, ended: ended, isStrict: isStrict)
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

    /// Does what the act says. False for one that changes nothing, such as an option that was so already, and for a Music that
    /// gives no answer, which is nobody's deed.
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
        case .answerNothing:
            // Nobody's deed: a change of track near it is judged as one that nothing came close to.
            bench.music.answersNothingUntil = bench.clock.now + (act.lasting ?? 0)
            return false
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
        _ bench: Bench, steps: [Step], profile: DeviceProfile, zero: TimeInterval, ended: TimeInterval, isStrict: Bool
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
            // What a click or the device's coming back has asked for just before that is not written for this change.
            let asked = steps.last { $0.at <= begun.at - 5 && !Self.commands.contains($0.deed) }?.at ?? -.infinity
            let writes = bench.writes.filter {
                $0.uid == Bench.dac && $0.at > max(before + settle, asked + settle, begun.at - 5) && $0.at <= end
            }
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
            // The device may be at the format of the next one some time before that is heard: from a skip on, however long Music
            // takes to go there.
            let isLeft = steps.contains { step in
                Self.commands.contains(step.deed) && step.at > begun.at && step.at <= end
                    && !bench.music.ignoredSkips.contains { $0.at == step.at }
            }
            guard after - Bench.ahead(of: profile) > end, !isLeft, end <= ended, bench.isHeard(from: begun.at, to: end),
                  !near.contains(where: { $0.deed == .setByHand }) else {
                add(.overtaken)
                continue
            }
            // What it shows is of the device that is chosen. One that was chosen meanwhile has not had its time, and neither has
            // one that changed just before: RateCue has that from the look after it.
            let isOneDevice = near.allSatisfy { $0.at <= begun.at || $0.state.isChosen == state.isChosen }
            let uid = state.isChosen ? Bench.dac : other
            if isOneDevice, let shown = bench.host.shown(at: end), let has = bench.format(at: end, of: uid),
               bench.format(at: end - 1, of: uid) == has {
                // The option for more bits can have been clicked since the stream began.
                let hasRoom = state.options.atLeast24Bits || near.contains { $0.state.options.atLeast24Bits }
                if let words = notSo(shown, has: has, stream: begun.stream, mayBeOnPurpose: hasRoom || begun.isDrop) {
                    problem(words)
                }
                result.states.append(VirtualState(shown, of: begun.stream, has: has, switches: state.options.switcher))
            }
            if state.isFaulty || !steady {
                add(state.isFaulty && steady ? .failed : .overtaken)
                continue
            }
            // The command that led to the track is its own. Any other deed near it is not.
            let own = begun.isInside ? [] : Self.commands
            // A skip that Music does not carry out has the device prepared, and given back some seconds later.
            let isAfterIgnoredSkip = bench.music.ignoredSkips.contains {
                $0.at < begun.at && $0.at > begun.at - 6 - PreparedChange.patience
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
                if isUnsure(begun, until: end, in: bench, steps: steps) {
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
            // Where nothing else comes close, the same format is asked for once more for one reason alone: when Music gives a
            // track's name before its position, RateCue takes the position going back for another start of the track.
            let mayRepeat = bench.music.timing.positionAfter > 0 ? 1 : 0
            if !isCrowded, writes.count - repeats > most || repeats > mayRepeat {
                problem("the device was written to \(writes.count) times for one change")
            }
            guard let last = writes.last(where: { $0.status == noErr }) else {
                add(.alreadyThere)
                continue
            }
            let had = last.at + profile.changeTime
            add(had <= begun.at ? .ready : .set, after: Int(((had - begun.at) * 1_000).rounded()))
        }
        judgeWhereNothingHappens(
            bench, beginnings: beginnings, steps: steps, profile: profile, settle: settle, ended: ended, isStrict: isStrict, into: &result
        )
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

    /// Holds every stretch in which nothing happens against what it is to come to, however crowded the time before it was.
    ///
    /// A change of streams that something else comes close to is left alone above, and a fault can need just that: a pause, a
    /// second skip, an option. Once there was time for all that RateCue waits for, the device has what the stream is to be given
    /// or RateCue has said why not, the stream's own format is shown as confirmed, and what is said of the device follows from
    /// the two and from the options.
    private static func judgeWhereNothingHappens(
        _ bench: Bench, beginnings: [Beginning], steps: [Step], profile: DeviceProfile, settle: TimeInterval, ended: TimeInterval,
        isStrict: Bool, into result: inout Result
    ) {
        let ignored = bench.music.ignoredSkips.map(\.at)
        let moments = (beginnings.map(\.at) + steps.dropFirst().map(\.at)).sorted() + [ended]
        for (now, next) in zip(moments, moments.dropFirst()) {
            // That Music did not act on a skip shows only some seconds after it. The device is given back then.
            let wait = ignored.contains { $0 > now - Self.untilASkipIsGivenUp && $0 <= now + 0.001 } ? Self.untilASkipIsGivenUp : 0
            let at = now + settle + 2 + wait
            guard at < next - Bench.ahead(of: profile), bench.isHeard(from: now + 1, to: at),
                  let index = beginnings.lastIndex(where: { $0.at <= now }) else { continue }
            let begun = beginnings[index]
            guard !isHidden(begun, in: bench, steps: steps) else { continue }
            let near = steps.filter { $0.at > begun.at - 5 && $0.at <= at }
            let states = [(steps.last { $0.at <= begun.at - 5 } ?? steps[0]).state] + near.map(\.state), state = states.last!
            guard state.isConnected, !states.contains(where: \.isFaulty), let has = bench.format(at: at),
                  let shown = bench.host.shown(at: at) else { continue }
            result.quiet += 1
            func problem(_ text: String) {
                result.problems.append(
                    "\(String(format: "%.3f", at - bench.startedAt)) s, \(begun.track.id) at \(begun.stream.words), \(String(format: "%.1f", at - now)) s "
                        + "after anything happened: \(text). The device was at \(has.words)"
                )
            }
            // The device, where it was RateCue's to set all the while and nobody else has set it since.
            let isRateCues = states.allSatisfy(\.mayBeSet) && !near.contains { $0.deed == .setByHand }
            let wanted = begun.isDrop ? [] : formats(for: begun.stream, on: profile, with: state.options)
            if isRateCues, !wanted.isEmpty, !wanted.contains(where: { $0.isOf(has) }) {
                let words = bench.host.log.filter { $0.at > begun.at - 1 && $0.at <= at }.map(\.line)
                if !words.contains(where: { line in Self.explained.contains { line.contains($0) } }) {
                    problem("the device does not have the format, and RateCue said nothing")
                } else if isStrict {
                    problem("the device does not have the format, and RateCue said that it was too late")
                }
            }
            // The track. A stream that Music labelled as another one is not to be called confirmed: its two sources disagree.
            let format = Format(rate: begun.stream.rate, depth: begun.stream.depth)
            let isLabelledWrong = !begun.isInside && begun.track.labelled.map { Format(rate: $0.rate, depth: $0.depth) != format } ?? false
            if shown.format != format {
                problem("RateCue shows \(shown.format.rate ?? 0) Hz / \(shown.format.depth.map(String.init) ?? "–")")
            } else if shown.certainty.isConfirmed == isLabelledWrong {
                problem("the format is \(isLabelledWrong ? "confirmed, and Music labelled the stream as another" : "not confirmed")")
            } else if isLabelledWrong, shown.certainty != .decoderReported, shown.certainty != .correlated {
                problem("RateCue gives the format as \"\(shown.certainty.rawValue)\", and has the decoder's report of it")
            }
            // What is said of the device: nothing where the format is not confirmed or Music plays to another one than the one
            // chosen. Where another one is chosen and Music plays to that, it is said of that one, which is not held here.
            guard state.isChosen || state.isHere else { continue }
            let isSaid = shown.certainty.isConfirmed && state.isChosen && state.isHere
            let answers = isSaid ? answers(to: begun, has: has, profile: profile, options: state.options, isRateCues: isRateCues) : [nil]
            if !answers.contains(shown.match?.answer) {
                problem("of the device RateCue says \(shown.match?.answer.rawValue ?? "nothing"), and not \(answers[0]?.rawValue ?? "nothing")")
            }
        }
    }

    /// How long it takes until a skip that Music did not act on is given up: RateCue's own patience, and the look after it.
    private static let untilASkipIsGivenUp = PreparedChange.patience + 1

    /// The formats the device may have for a stream, by its profile and the options. None: it is left as it is.
    private static func formats(
        for stream: VirtualScenario.Stream, on profile: DeviceProfile, with options: VirtualScenario.Options
    ) -> [Wanted] {
        // With the option for Music's changes of level, a device may have 24 bits for fewer.
        var depths = [stream.depth]
        if options.atLeast24Bits, let depth = stream.depth { depths.append(max(depth, 24)) }
        return depths.compactMap { depth in
            Bench.wanted(profile, rate: stream.rate, depth: depth, matchDepth: options.matchBitDepth).map { Wanted(rate: $0.rate, depth: $0.depth) }
        }
    }

    private struct Wanted {
        var rate: Int
        var depth: Int?
        func isOf(_ format: VirtualHardware.Format) -> Bool { rate == format.rate && (depth == nil || depth == format.depth) }
    }

    /// What may be said of a device that Music plays to, by the stream, the device and the options alone.
    private static func answers(
        to begun: Beginning, has: VirtualHardware.Format, profile: DeviceProfile, options: VirtualScenario.Options, isRateCues: Bool
    ) -> [DeviceMatch.Answer?] {
        let stream = begun.stream
        // The bits it offers for the stream at that rate, also where RateCue does not set them.
        let offered = profile.isFormatSettable && profile.streams.count == 1 ? profile.streams[0].depths[stream.rate] : nil
        let bits = options.matchBitDepth ? stream.depth.flatMap { depth in offered?.filter { $0 >= depth }.min() ?? offered?.max() } : nil
        if has.rate == stream.rate, bits == nil || bits == has.depth { return [.matches] }
        guard options.switcher else { return [.differs] }
        // Left as it was when Music dropped the track to a lossy stream.
        if begun.isDrop { return [.onPurpose] }
        // More bits for Music's changes of level, on a device that RateCue sets. One that has them keeps them until Music is
        // known to leave a track alone.
        guard options.atLeast24Bits, has.rate == stream.rate, let depth = stream.depth, has.depth > depth,
              Bench.wanted(profile, rate: stream.rate, depth: depth) != nil else { return [.differs] }
        return begun.track.level != 1 && isRateCues ? [.onPurpose] : [.differs, .onPurpose]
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

    /// The commands that lead Music to another item.
    private static let commands: Set<VirtualScenario.Deed?> = [.skip, .skipFromRemote, .back]

    /// Whether RateCue cannot tell which item is that of a stream's track, for as long as the track plays. Its engineer's guide
    /// names the cases. Music ignored a skip in the track's first moments, or on its way there, once it had begun to buffer the
    /// item. Or the track before was over within moments and no command ended it: items that began so close together are withheld.
    private static func isHidden(_ begun: Beginning, in bench: Bench, steps: [Step]) -> Bool {
        guard let index = bench.heard.lastIndex(where: { $0.at <= begun.at }) else { return false }
        let (start, track) = bench.heard[index]
        if bench.music.ignoredSkips.contains(where: {
            $0.at < start + 1 && $0.at > start - ($0.onTheWayTo == track.id ? DecoderLifecycleTracker.startTolerance : 0.3)
        }) { return true }
        guard index > 0, start - bench.heard[index - 1].at < DecoderLifecycleTracker.competingMargin else { return false }
        return !steps.contains { commands.contains($0.deed) && $0.at >= bench.heard[index - 1].at && $0.at <= start }
    }

    /// Whether RateCue cannot tell what a stream is in its first moments: its track is hidden, or Music ignored a skip as the
    /// stream began. For another stream inside a track that can be one that still has the device prepared for the next.
    private static func isUnsure(_ begun: Beginning, until end: TimeInterval, in bench: Bench, steps: [Step]) -> Bool {
        let earliest = begun.at - (begun.isInside ? PreparedChange.patience + 0.5 : 0.3)
        return isHidden(begun, in: bench, steps: steps) || bench.music.ignoredSkips.contains { $0.at > earliest && $0.at <= end }
    }

    /// What RateCue says when it leaves the device as it is, since the track is too old by now. What it says of a write that was
    /// not confirmed is no reason for a wrong format: the device can still come to the one it was given, and RateCue looks for that.
    private static let explained = ["Switch deadline passed"]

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

extension VirtualHardware {
    func take(_ own: VirtualScenario.Timing) {
        musicIsOffFor = own.musicIsOffThroughout == true ? nil : own.musicIsOffFor ?? musicIsOffFor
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
