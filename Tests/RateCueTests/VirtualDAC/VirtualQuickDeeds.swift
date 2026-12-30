// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Cases in which one thing comes on the heels of another. `VirtualScenario(seed:)` leaves 4 to 45 seconds between two of them,
/// which is time enough for all that RateCue waits for. The faults that need less were found with these.
extension VirtualScenario {
    /// What the deeds are drawn from.
    enum QuickDeeds: String, CaseIterable, Sendable {
        /// What a listener does with Music: a skip, a step back, a pause, a move along the track, a track put next.
        case plain
        /// The same, and now and then Music's log names another stream for a track than the one it plays in.
        case labels
        /// Clicks in RateCue as well.
        case options
        /// The device goes and comes back, Music plays to another one for a while, or somebody sets the device by hand.
        case device
        /// Music ignores a skip now and then.
        case ignored
    }

    /// Five times two to five deeds within moments of each other, and then time enough that nothing happens for a while. The
    /// first five are about the end of the first track. The figures of Music, the options and the device are those of the seed.
    init(_ kind: QuickDeeds, seed: UInt64) {
        self.init(seed: seed)
        var random = SeededNumbers(seed ^ 0xc105_e000_0000)
        name = "quick deeds, \(kind.rawValue) \(seed)"
        options.switcher = true
        // Long enough for all the skips: Music ignores one at the end of its queue.
        let drawn = tracks
        tracks = (0..<26).map { drawn[$0 < drawn.count ? $0 : random.below(drawn.count)] }
        for index in tracks.indices { tracks[index].length = random.seconds(46...70) }
        if kind != .labels { for index in tracks.indices { tracks[index].labelled = nil } }
        var at = tracks[0].length + random.seconds(-1.2...1.6)
        var all: [Act] = []
        for _ in 0..<5 {
            for index in 0..<random.number(2...5) {
                if index > 0 { at += random.seconds(0.02...(random.chance(0.75) ? 0.9 : 2.6)) }
                // A deed that takes a while, such as a pause, can be over before the next one comes, or not.
                all += Self.deed(of: kind, at: &at, among: tracks, &random)
            }
            at += random.seconds(17...30)
        }
        acts = all.sorted { $0.at < $1.at }
    }

    private static func deed(of kind: QuickDeeds, at moment: inout Double, among tracks: [Track], _ random: inout SeededNumbers) -> [Act] {
        let at = moment
        func act(_ deed: Deed, after: Double = 0, to: Double? = nil, track: Track? = nil) -> Act {
            Act(at: ((at + after) * 1_000).rounded() / 1_000, deed: deed, to: to, track: track)
        }
        switch random.below(kind == .plain || kind == .labels ? 100 : 160) {
        case 0..<30: return [act(.skip)]
        case 30..<36: return [act(.skipFromRemote)]
        case 36..<52: return [act(.back)]
        case 52..<72:
            let until = random.chance(0.6) ? random.seconds(0.05...1.2) : random.seconds(1.2...6)
            if random.chance(0.7) { moment += until }
            return [act(.pause), act(.play, after: until)]
        case 72..<84: return [act(.seek, to: random.seconds(0...20))]
        case 84..<92: return [act(.seek, to: 0)]
        case 92..<100: return [act(.putNext, track: random.one(of: tracks))]
        default: break
        }
        if kind == .ignored { return [act(.skipNotCarriedOut)] }
        if kind == .device {
            let which = random.below(3)
            if which == 0 { return [act(.setByHand)] }
            let until = random.seconds(0.2...4)
            let comes = which == 2 ? Deed.playHere : random.chance(0.5) ? .connect : .connectAnew
            if random.chance(0.6) { moment += until }
            return [act(which == 1 ? .disconnect : .playElsewhere), act(comes, after: until)]
        }
        switch random.below(5) {
        case 0: return [act(random.chance(0.5) ? .turnRoomOn : .turnRoomOff)]
        case 1: return [act(random.chance(0.5) ? .turnDepthOn : .turnDepthOff)]
        case 2: return [act(.chooseOther), act(.chooseBack, after: random.seconds(0.1...3))]
        default: return [act(.turnSwitcherOff), act(.turnSwitcherOn, after: random.seconds(0.1...3))]
        }
    }
}
