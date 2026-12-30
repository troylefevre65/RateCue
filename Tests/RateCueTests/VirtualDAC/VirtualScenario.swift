// SPDX-License-Identifier: GPL-3.0-only
import Foundation
@testable import RateCuePlatform

/// A case written down: a device, the options, a queue, and what is done to them and when. A seed gives one, a
/// line of JSON holds one, and the same one gives the same run.
struct VirtualScenario: Codable, Equatable, Sendable {
    struct Stream: Codable, Equatable, Sendable {
        var rate: Int
        /// Nil for a stream that is not lossless.
        var depth: Int?
    }

    struct Change: Codable, Equatable, Sendable {
        /// Seconds into the track.
        var after: Double
        var to: Stream
    }

    struct Track: Codable, Equatable, Sendable {
        var stream: Stream
        var length: Double
        /// What Music multiplies its samples by. Nil for 1.
        var level: Double?
        var changes: [Change]?
        /// What Music's log names for it, where that is another stream than the one it plays in.
        var labelled: Stream?
    }

    struct Options: Codable, Equatable, Sendable {
        var switcher = true
        var matchBitDepth = true
        var atLeast24Bits = false
        /// Switch Ahead of Track Change, in milliseconds. Nil is off.
        var lead: Int?
        /// Pause Music While the Device Switches.
        var hold = false
    }

    /// What is done, by the listener or to the device.
    enum Deed: String, Codable, CaseIterable, Sendable {
        case skip, skipFromRemote, skipNotCarriedOut, back, pause, play, seek, putNext
        case turnSwitcherOff, turnSwitcherOn, turnRoomOn, turnRoomOff, turnDepthOff, turnDepthOn
        case chooseOther, chooseBack, disconnect, connect, connectAnew, playElsewhere, playHere
        case otherProgramPlays, otherProgramStops, setByHand
        case refuseWrites, ignoreWrites, goElsewhere, giveNoFormat, behave
        /// Music gives no answer, for as long as `Act.lasting` says. No seed makes one: it is for a case that is written down.
        /// It is nobody's deed, so the judge takes a change of track near it as one that nothing came close to.
        case answerNothing
    }

    struct Act: Codable, Equatable, Sendable {
        /// Seconds after the first track was heard.
        var at: Double
        var deed: Deed
        /// Where to, in seconds, for a move inside the track.
        var to: Double?
        /// The track put next.
        var track: Track?
        /// For how many seconds Music gives no answer.
        var lasting: Double?
    }

    /// The figures of the made-up Music that differ from the ones it has by itself.
    struct Timing: Codable, Equatable, Sendable {
        var logDelay: Double?
        var answerTakes: Double?
        var queuesNextAfter: Double?
        var buffersBeforeEnd: Double?
        var nextAfterEnd: Double?
        var skipToBuffering: Double?
        var bufferingToReport: Double?
        var backToQueueing: Double?
        var queueingToBuffering: Double?
        var namesAfter: Double?
        var positionAfter: Double?
        var answersAfter: Double?
        var startsAfterDevice: Double?
        /// From and to: see `VirtualMusic.Timing.answersMeanwhile`.
        var answersMeanwhile: [Double]?
        var isToldOfEachStart: Bool?
        var reportsAsItLetsGo: Bool?
        /// How long Music has no device as that begins to change, or that it has none until the change is over: see
        /// `VirtualHardware.musicIsOffFor`.
        var musicIsOffFor: Double?
        var musicIsOffThroughout: Bool?
    }

    var name: String
    var seed: UInt64?
    var profile: String
    /// What the device is at when RateCue is opened.
    var startsAt: Stream
    var options = Options()
    var tracks: [Track]
    var acts: [Act] = []
    var timing = Timing()
}

/// The numbers a seed gives: SplitMix64, and what is made of them here, so that a seed gives the same case with
/// every version of Swift.
struct SeededNumbers: Sendable {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed }

    private mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }

    /// From 0 up to 1, and never 1.
    private mutating func share() -> Double { Double(next() >> 11) / 9_007_199_254_740_992 }

    mutating func below(_ limit: Int) -> Int { Int(next() % UInt64(limit)) }
    mutating func number(_ range: ClosedRange<Int>) -> Int { range.lowerBound + below(range.count) }
    /// To the millisecond, so that it is written down as it was used.
    mutating func seconds(_ range: ClosedRange<Double>) -> Double {
        ((range.lowerBound + share() * (range.upperBound - range.lowerBound)) * 1_000).rounded() / 1_000
    }

    mutating func chance(_ part: Double) -> Bool { share() < part }
    mutating func one<T>(of values: [T]) -> T { values[below(values.count)] }
}

extension VirtualScenario {
    /// The case a seed stands for. Most tracks are left to play, some are skipped or gone back from, and now and
    /// then something happens to the device or to RateCue's options.
    init(seed: UInt64) {
        var random = SeededNumbers(seed)
        let profile = random.one(of: DeviceProfile.all)
        let rates = [44_100, 44_100, 44_100, 48_000, 48_000, 88_200, 96_000, 96_000, 176_400, 192_000]
        func stream(_ random: inout SeededNumbers) -> Stream {
            let rate = random.one(of: rates)
            if random.chance(0.06) { return Stream(rate: random.one(of: [44_100, 48_000]), depth: nil) }
            return Stream(rate: rate, depth: rate > 48_000 ? 24 : random.one(of: [16, 16, 24]))
        }
        func track(_ random: inout SeededNumbers) -> Track {
            var track = Track(stream: stream(&random), length: random.seconds(20...60))
            if random.chance(0.3) { track.level = random.one(of: [0.32, 0.5, 0.71, 1.12]) }
            if random.chance(0.08) {
                // A stream that Music steps up from, or one that it drops to and comes back from.
                let after = random.seconds(6...10)
                if track.stream.depth != nil, random.chance(0.5) {
                    track.changes = [
                        Change(after: after, to: Stream(rate: 44_100, depth: nil)),
                        Change(after: after + random.seconds(3...8), to: track.stream)
                    ]
                } else {
                    track.changes = [Change(after: after, to: Stream(rate: random.one(of: [96_000, 192_000]), depth: 24))]
                }
            } else if random.chance(0.03) {
                track.labelled = Stream(rate: random.one(of: [48_000, 96_000]), depth: 24)
            }
            return track
        }
        var options = Options()
        options.switcher = random.chance(0.94)
        options.matchBitDepth = random.chance(0.88)
        options.atLeast24Bits = random.chance(0.3)
        options.lead = random.chance(0.6) ? random.one(of: RateCueSettings.predictiveLeadChoices) : nil
        options.hold = options.lead != nil && random.chance(0.3)
        let tracks = (0..<random.number(4...8)).map { _ in track(&random) }

        var timing = Timing()
        if random.chance(0.8) {
            // The ranges are the ones that were seen of Music: `VirtualMusic.Timing` says where.
            timing.logDelay = random.seconds(0.001...0.009)
            timing.answerTakes = random.seconds(0.008...0.03)
            timing.queuesNextAfter = random.seconds(0.2...1)
            timing.buffersBeforeEnd = random.seconds(3...18)
            timing.nextAfterEnd = random.seconds(0...0.2)
            timing.skipToBuffering = random.seconds(0.192...0.542)
            timing.bufferingToReport = random.seconds(0.032...0.052)
            timing.backToQueueing = random.seconds(0.332...0.492)
            timing.queueingToBuffering = random.seconds(0.283...0.423)
            timing.namesAfter = random.seconds(0...0.12)
            timing.startsAfterDevice = random.seconds(0.02...0.3)
            // With numbers of their own: a seed's other figures stay what they were before these came.
            var more = SeededNumbers(~seed)
            if more.chance(0.3) { timing.positionAfter = more.seconds(0...0.3) }
            if more.chance(0.35) { timing.skipToBuffering = more.seconds(0.941...1.161) }
            if more.chance(0.25) { timing.answersAfter = more.seconds(0.02...0.2) }
            if more.chance(0.3) { timing.isToldOfEachStart = true }
            if more.chance(0.3) { timing.reportsAsItLetsGo = true }
            if more.chance(0.5) { timing.musicIsOffThroughout = true } else { timing.musicIsOffFor = more.seconds(0.09...0.15) }
            if random.chance(0.15) {
                timing.startsAfterDevice = random.seconds(0.8...1.3)
                let from = random.seconds(0.5...0.9)
                timing.answersMeanwhile = [from, from + 0.15]
            }
        }

        let length = tracks.reduce(0) { $0 + $1.length }
        var acts: [Act] = [], at = 0.0
        while true {
            at += random.seconds(4...45)
            guard at < length - 5 else { break }
            func add(_ deed: Deed, after: Double = 0, to: Double? = nil, track: Track? = nil) {
                acts.append(Act(at: ((at + after) * 1_000).rounded() / 1_000, deed: deed, to: to, track: track))
            }
            // What is begun is ended again, so that a case does not spend itself on one thing.
            let until = random.seconds(3...25)
            switch random.below(100) {
            case 0..<22: add(.skip)
            case 22..<30: add(.skipFromRemote)
            case 30..<36:
                let apart = random.seconds(0.08...0.9)
                for index in 0..<random.number(2...4) { add(.skip, after: Double(index) * apart) }
            case 36..<40: add(.skipNotCarriedOut)
            case 40..<48: add(.back)
            case 48..<56:
                add(.pause)
                add(.play, after: until)
            case 56..<61: add(.seek, to: random.seconds(0...55))
            case 61..<66: add(.putNext, track: track(&random))
            case 66..<71:
                add(options.switcher ? .turnSwitcherOff : .turnSwitcherOn)
                add(options.switcher ? .turnSwitcherOn : .turnSwitcherOff, after: until)
            case 71..<75: add(random.chance(0.5) ? .turnRoomOn : .turnRoomOff)
            case 75..<77: add(random.chance(0.5) ? .turnDepthOn : .turnDepthOff)
            case 77..<80:
                add(.chooseOther)
                add(.chooseBack, after: until)
            case 80..<84:
                add(.disconnect)
                add(random.chance(0.5) ? .connect : .connectAnew, after: until)
            case 84..<87:
                add(.playElsewhere)
                add(.playHere, after: until)
            case 87..<90:
                add(.otherProgramPlays)
                add(.otherProgramStops, after: until)
            case 90..<93: add(.setByHand)
            default:
                add(random.one(of: [.refuseWrites, .ignoreWrites, .goElsewhere, .giveNoFormat]))
                add(.behave, after: until + 20)
            }
        }
        let own = profile.streams[0].depths
        let rate = own[48_000] != nil ? 48_000 : profile.rates[0]
        self.init(
            name: "seed \(seed)", seed: seed, profile: profile.name,
            startsAt: Stream(rate: rate, depth: own[rate]?.max()), options: options, tracks: tracks,
            acts: acts.sorted { $0.at < $1.at }, timing: timing
        )
    }
}
