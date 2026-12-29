// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import RateCuePlatform

/// How often a second deed, soon after the first, leaves the made-up device at another format than the track's. Each count goes
/// through the moments one by one, where the seeds of RateCue's own sweep hardly ever fall. `count-the-moments.py` runs them,
/// each by its name in COUNT.
@MainActor
struct MomentCounts {
    nonisolated private static let asked = ProcessInfo.processInfo.environment["COUNT"]

    @MainActor
    private final class Tally {
        private var total = 0, wrong = 0, row: [Int] = []

        func add(_ bench: Bench, at moment: Int, isRight: Bool? = nil) async {
            total += 1
            if !(isRight ?? bench.isAligned) {
                wrong += 1
                row.append(moment)
            }
            bench.finish()
            await Task.yield()
        }

        func closeRow(_ words: String) {
            if !row.isEmpty { print("  \(words): \(row)") }
            row = []
        }

        func end() { print("COUNTED \(wrong) of \(total)") }
    }

    private static func a(_ seconds: Double) -> DeviceProfile { .a.named("A, \(seconds) s") { $0.changeTime = seconds } }

    private static func track(_ id: String, _ rate: Int, _ length: TimeInterval) -> VirtualTrack {
        VirtualTrack(id: id, rate: rate, depth: 24, length: length)
    }

    private static func bench(_ profile: DeviceProfile, _ tracks: [VirtualTrack], lead: Int? = nil, hold: Bool = false) -> Bench {
        Bench(profile, at: .init(rate: 44_100, depth: 24), tracks: tracks) {
            $0.midiSetupPredictiveLeadMilliseconds = lead
            $0.midiSetupPauseDuringSwitch = hold
        }
    }

    /// A skip 0 to 600 ms into a track. RateCue pull request 141, the first fault.
    @Test(.enabled(if: asked == "early-skips"))
    func earlySkips() async {
        let tally = Tally()
        for takes in [0.15, 0.2, 0.3, 0.45, 0.7] {
            for off in [0.05, 0.1, 0.15, nil] as [TimeInterval?] {
                for answers in [0.01, 0.02, 0.03] {
                    for milliseconds in stride(from: 0, through: 600, by: 5) {
                        let bench = Self.bench(Self.a(takes), [
                            Self.track("one", 44_100, 20), Self.track("two", 96_000, 30), Self.track("three", 44_100, 30)
                        ])
                        bench.music.timing.answerTakes = answers
                        bench.hardware.musicIsOffFor = off
                        bench.start()
                        _ = bench.runTo("two", and: Double(milliseconds) / 1_000)
                        bench.tell { $0.skip() }
                        _ = bench.runTo("three", and: 5)
                        await tally.add(bench, at: milliseconds)
                    }
                    let words = off.map { "\($0) s" } ?? "all of it"
                    tally.closeRow("change in \(takes) s, Music off it for \(words), answers in \(answers) s")
                }
            }
        }
        tally.end()
    }

    /// A skip that Music ignores, with Switch Ahead on. Pull request 141, the second fault.
    @Test(.enabled(if: asked == "ignored-skips"))
    func ignoredSkips() async {
        let tally = Tally()
        for profile in [DeviceProfile.a, Self.a(0.45), Self.a(0.6), Self.a(0.9), .b, .c, .slowAnswer] {
            for hold in [false, true] {
                for into in [0.3, 0.8, 1.5, 3, 12, 30] as [Double] {
                    let bench = Self.bench(profile, [
                        Self.track("one", 44_100, 20), Self.track("two", 96_000, 60), Self.track("three", 48_000, 40)
                    ], lead: 300, hold: hold)
                    bench.start()
                    _ = bench.runTo("two", and: into)
                    bench.tell { $0.skip(isCarriedOut: false) }
                    bench.run(12)
                    await tally.add(bench, at: Int(into * 1_000))
                }
                tally.closeRow("\(profile.name), hold \(hold)")
            }
        }
        tally.end()
    }

    /// A move back, or a pause, in a track's last 0.4 s, with Switch Ahead on. Pull request 141, the second fault.
    @Test(.enabled(if: asked == "moves-back"))
    func movesBack() async {
        let tally = Tally()
        let silent = DeviceProfile.silent.named("No notifications, 0.6 s") { $0.changeTime = 0.6 }
        for profile in [DeviceProfile.a, Self.a(0.45), Self.a(0.6), Self.a(0.9), .b, .c, .slowAnswer, silent] {
            for hold in [false, true] {
                for deed in ["seek", "pause, seek, play", "pause, play"] {
                    for before in stride(from: 10, through: 420, by: 10) {
                        let bench = Self.bench(profile, [
                            Self.track("one", 44_100, 20), Self.track("two", 96_000, 30), Self.track("three", 48_000, 40)
                        ], lead: 300, hold: hold)
                        bench.start()
                        _ = bench.runTo("two", and: 30 - Double(before) / 1_000)
                        if deed != "seek" {
                            bench.tell { $0.pause() }
                            bench.run(0.5)
                        }
                        if deed != "pause, play" { bench.tell { $0.seek(to: 5) } }
                        if deed != "seek" {
                            bench.run(0.5)
                            bench.tell { $0.play() }
                        }
                        bench.run(12)
                        await tally.add(bench, at: before)
                    }
                    tally.closeRow("\(profile.name), hold \(hold), \(deed), ms before the end")
                }
            }
        }
        tally.end()
    }

    /// A pause or a move in a track's first second. Pull request 142.
    @Test(.enabled(if: asked == "early-pauses"))
    func earlyPauses() async {
        let tally = Tally()
        for deed in ["pause 0.7 s", "pause 5 s", "seek to 0", "seek to 12", "pause, seek to 12, play"] {
            for profile in [DeviceProfile.a, .c, .b, .slowAnswer] {
                for lead in [nil, 300] as [Int?] {
                    for answers in [0.01, 0.02, 0.03] {
                        for into in stride(from: 0, through: 1_000, by: 20) {
                            let bench = Self.bench(profile, [
                                Self.track("one", 44_100, 20), Self.track("two", 96_000, 60), Self.track("three", 48_000, 40)
                            ], lead: lead)
                            bench.music.timing.answerTakes = answers
                            bench.start()
                            _ = bench.runTo("two", and: Double(into) / 1_000)
                            switch deed {
                            case "seek to 0": bench.tell { $0.seek(to: 0) }
                            case "seek to 12": bench.tell { $0.seek(to: 12) }
                            case "pause, seek to 12, play":
                                bench.tell { $0.pause() }
                                bench.run(1)
                                bench.tell { $0.seek(to: 12) }
                                bench.run(1)
                                bench.tell { $0.play() }
                            default:
                                bench.tell { $0.pause() }
                                bench.run(deed == "pause 5 s" ? 5 : 0.7)
                                bench.tell { $0.play() }
                            }
                            bench.run(9)
                            await tally.add(bench, at: into)
                        }
                        tally.closeRow("\(deed), \(profile.name), lead \(lead ?? 0), answers in \(answers) s")
                    }
                }
            }
        }
        tally.end()
    }

    private func skipAndPause(_ profile: DeviceProfile, lead: Int?, hold: Bool, into: Double, after: Int, paused: Double) -> Bench {
        let bench = Self.bench(profile, [
            Self.track("one", 44_100, 20), Self.track("two", 96_000, 60), Self.track("three", 44_100, 40)
        ], lead: lead, hold: hold)
        bench.start()
        _ = bench.runTo("two", and: into)
        bench.tell { $0.skip() }
        bench.run(Double(after) / 1_000)
        bench.tell { $0.pause() }
        bench.run(paused)
        bench.tell { $0.play() }
        bench.run(6)
        return bench
    }

    /// A skip in a track's first 0.4 s, and a pause of four seconds soon after it. Pull request 142.
    @Test(.enabled(if: asked == "pauses-after-early-skips"))
    func pausesAfterEarlySkips() async {
        let tally = Tally()
        for profile in [DeviceProfile.a, Self.a(0.3), Self.a(0.45), Self.a(0.7), .b, .slowAnswer] {
            for lead in [nil, 300] as [Int?] {
                for into in stride(from: 100, through: 400, by: 30) {
                    for after in stride(from: 100, through: 1_300, by: 60) {
                        let bench = skipAndPause(profile, lead: lead, hold: false, into: Double(into) / 1_000, after: after, paused: 4)
                        await tally.add(bench, at: after)
                    }
                    tally.closeRow("\(profile.name), lead \(lead ?? 0), skip at \(into) ms, ms from it to the pause")
                }
            }
        }
        tally.end()
    }

    /// A skip in the middle of a track, and a pause soon after it. Pull request 142.
    @Test(.enabled(if: asked == "pauses-after-skips"))
    func pausesAfterSkips() async {
        let tally = Tally()
        for paused in [0.7, 4] as [Double] {
            for profile in [DeviceProfile.a, Self.a(0.7), .b, .c, .slowAnswer] {
                for (lead, hold) in [(nil, false), (300, false), (300, true)] as [(Int?, Bool)] {
                    for into in [3.0, 12, 30] {
                        for after in stride(from: 40, through: 1_300, by: 30) {
                            let bench = skipAndPause(profile, lead: lead, hold: hold, into: into, after: after, paused: paused)
                            await tally.add(bench, at: after)
                        }
                        let words = "\(profile.name), lead \(lead ?? 0), hold \(hold)"
                        tally.closeRow("\(words), skip at \(into) s, paused \(paused) s, ms from the skip")
                    }
                }
            }
        }
        tally.end()
    }

    /// Music goes on to another stream inside a track, and a pause comes at about that moment. Pull request 142.
    @Test(.enabled(if: asked == "pauses-at-another-stream"))
    func pausesAtAnotherStream() async {
        let tally = Tally()
        for paused in [0.7, 4] as [Double] {
            for profile in [DeviceProfile.a, .b, .c, .slowAnswer] {
                for lead in [nil, 300] as [Int?] {
                    for (rate, depth) in [(48_000, 24), (44_100, nil)] as [(Int, Int?)] {
                        for moves in [false, true] {
                            for after in stride(from: -300, through: 900, by: 30) {
                                var two = VirtualTrack(id: "two", rate: rate, depth: depth, length: 40)
                                two.changes = [.init(after: 8, rate: 96_000, depth: 24)]
                                let bench = Self.bench(profile, [Self.track("one", 44_100, 20), two], lead: lead)
                                bench.start()
                                _ = bench.runTo("two", and: 8 + Double(after) / 1_000)
                                bench.tell { $0.pause() }
                                bench.run(paused)
                                if moves {
                                    bench.tell { $0.seek(to: 20) }
                                    bench.run(0.5)
                                }
                                bench.tell { $0.play() }
                                bench.run(9)
                                await tally.add(bench, at: after)
                            }
                            tally.closeRow("\(profile.name), lead \(lead ?? 0), first at \(rate) Hz, paused \(paused) s, moved \(moves)")
                        }
                    }
                }
            }
        }
        tally.end()
    }

    /// Two pauses of three seconds, one soon after the other, in a track's first moments. Pull request 142.
    @Test(.enabled(if: asked == "two-pauses"))
    func twoPauses() async {
        let tally = Tally()
        for profile in [DeviceProfile.a, .b, .c, .slowAnswer] {
            for lead in [nil, 300] as [Int?] {
                for first in stride(from: 0, through: 400, by: 40) {
                    for second in stride(from: 0, through: 600, by: 40) {
                        let bench = Self.bench(profile, [Self.track("one", 44_100, 20), Self.track("two", 96_000, 40)], lead: lead)
                        bench.start()
                        _ = bench.runTo("two", and: Double(first) / 1_000)
                        bench.tell { $0.pause() }
                        bench.run(3)
                        bench.tell { $0.play() }
                        bench.run(0.2 + Double(second) / 1_000)
                        bench.tell { $0.pause() }
                        bench.run(3)
                        bench.tell { $0.play() }
                        bench.run(6)
                        await tally.add(bench, at: second)
                    }
                    tally.closeRow("\(profile.name), lead \(lead ?? 0), first pause at \(first) ms")
                }
            }
        }
        tally.end()
    }

    /// RateCue is opened in the middle of a track, as it plays or in a pause, and reads in Music's log when that began. The device
    /// is to be left for that track, also one that somebody sets by hand. The development Mac's finding on pull request 142.
    @Test(.enabled(if: asked == "openings"))
    func openings() async {
        let tally = Tally()
        for lead in [nil, 300] as [Int?] {
            for inAPause in [false, true] {
                for byHand in [false, true] {
                    for into in [2.5, 5, 12, 25] {
                        for readTakes in [100, 300, 800, 1_500, 4_000] {
                            let bench = Self.bench(.a, [Self.track("one", 96_000, 60), Self.track("two", 48_000, 30)], lead: lead)
                            var logged: [MusicDecoderEvent] = []
                            let deliver = bench.music.deliver
                            bench.music.deliver = { event in
                                logged.append(event)
                                deliver(event)
                            }
                            bench.tell { $0.choose(0) }
                            _ = bench.runTo("one", and: into)
                            if inAPause {
                                bench.tell { $0.pause() }
                                bench.run(5)
                            }
                            CoreAudioCalls.$current.withValue(bench.hardware.calls()) { bench.host.start() }
                            let before = logged
                            bench.run(Double(readTakes) / 1_000)
                            CoreAudioCalls.$current.withValue(bench.hardware.calls()) {
                                bench.host.decoderTracker.ingest(before)
                                bench.host.applyDecoderEvidence()
                            }
                            bench.run(1)
                            if byHand {
                                bench.hardware.setByHand(Bench.dac, .init(rate: 48_000, depth: 24))
                                bench.run(1)
                            }
                            if inAPause { bench.tell { $0.play() } }
                            bench.run(4)
                            await tally.add(bench, at: readTakes, isRight: bench.writes.isEmpty)
                        }
                        let words = "lead \(lead ?? 0), in a pause \(inAPause), by hand \(byHand)"
                        tally.closeRow("\(words), \(into) s into it, ms until the log is read")
                    }
                }
            }
        }
        tally.end()
    }
}
