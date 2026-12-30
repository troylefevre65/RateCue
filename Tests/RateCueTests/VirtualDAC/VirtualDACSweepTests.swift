// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import RateCuePlatform

/// Cases made from seeds. `swift test` runs a few of them, the same ones each time. `Scripts/virtual-dac.sh` runs
/// as many as it is told to, or the ones of a file, and writes a report.
///
/// One case after another, and `Task.yield` between the runs of one: a run keeps the main actor until it ends, and every
/// other suite shares that.
@Suite(.serialized) @MainActor
struct VirtualDACSweepTests {
    nonisolated private static let asked = ProcessInfo.processInfo.environment

    @Test(arguments: 0..<8)
    func theFirstSeeds(_ part: Int) async {
        for seed in UInt64(part * 5)..<UInt64(part * 5 + 5) {
            let scenario = VirtualScenario(seed: seed)
            #expect(VirtualRun.run(scenario).problems == [], "seed \(seed) on profile \(scenario.profile)")
            await Task.yield()
        }
    }

    /// Several things within moments of each other, which the seeds above keep apart.
    @Test(arguments: VirtualScenario.QuickDeeds.allCases)
    func theFirstSeedsOfQuickDeeds(_ kind: VirtualScenario.QuickDeeds) async {
        for seed in UInt64(0)..<6 {
            #expect(VirtualRun.run(VirtualScenario(kind, seed: seed), isStrict: true).problems == [], "seed \(seed)")
            await Task.yield()
        }
    }

    /// The same case twice is the same run, to the last line and the microsecond.
    @Test(arguments: [UInt64(3), 11, 19])
    func theSameSeedGivesTheSameRun(_ seed: UInt64) async {
        let first = VirtualRun.run(VirtualScenario(seed: seed))
        await Task.yield()
        let second = VirtualRun.run(VirtualScenario(seed: seed))
        #expect(first == second)
        #expect(!first.transcript.isEmpty)
    }

    /// A case is judged to the end of its queue, also one of twelve minutes.
    @Test func aLongQueueIsJudgedToItsEnd() {
        let streams = [VirtualScenario.Stream(rate: 44_100, depth: 16), .init(rate: 96_000, depth: 24), .init(rate: 192_000, depth: 24)]
        let result = VirtualRun.run(VirtualScenario(
            name: "twelve tracks", profile: "A", startsAt: .init(rate: 48_000, depth: 24),
            tracks: (0..<12).map { .init(stream: streams[$0 % 3], length: 60) }
        ))
        #expect(result.problems == [])
        #expect(result.changes.map(\.outcome) == Array(repeating: .set, count: 12))
        #expect(result.states.count == 12)
    }

    /// What RateCue has read of the device is said a moment later, and somebody can set the device by hand in between. The judge
    /// holds that against nobody. By the step, around the end of a track for whose next one the device is set ahead.
    @Test func whatIsSetByHandMeanwhileIsNoFault() async {
        for hundredths in stride(from: 0, to: 150, by: 5) {
            let result = VirtualRun.run(VirtualScenario(
                name: "by hand", profile: "A", startsAt: .init(rate: 44_100, depth: 16),
                options: .init(switcher: true, matchBitDepth: true, atLeast24Bits: false, lead: 300, hold: true),
                tracks: [.init(stream: .init(rate: 44_100, depth: 16), length: 30), .init(stream: .init(rate: 96_000, depth: 24), length: 20)],
                acts: [.init(at: 29 + Double(hundredths) / 100, deed: .setByHand)]
            ))
            #expect(result.problems == [], "\(hundredths) hundredths of a second after the 29th second")
            await Task.yield()
        }
    }

    /// A click that turns the switcher on has the device set for the track that plays. Another stream in that track some five
    /// seconds later has it set once more, and each of the two is one write for one change.
    @Test func whatAClickAskedForIsNotCountedForTheNextChange() async {
        for tenths in stride(from: 40, through: 60, by: 1) {
            let result = VirtualRun.run(VirtualScenario(
                name: "a click", profile: "A", startsAt: .init(rate: 48_000, depth: 24),
                tracks: [
                    .init(stream: .init(rate: 192_000, depth: 24), length: 15),
                    .init(stream: .init(rate: 44_100, depth: 16), length: 40, changes: [.init(after: 20, to: .init(rate: 96_000, depth: 24))])
                ],
                acts: [.init(at: 10, deed: .turnSwitcherOff), .init(at: 35 - Double(tenths) / 10, deed: .turnSwitcherOn)]
            ))
            #expect(result.problems == [], "\(tenths) tenths of a second before the change")
            await Task.yield()
        }
    }

    /// Music can take a second to go on after a skip, and does so for each of two quick ones. The device is ahead of the track
    /// that is left from the first of them on, and the judge holds that against nobody.
    @Test func aDeviceThatIsAheadThroughTwoSkipsIsNoFault() async {
        var timing = VirtualScenario.Timing()
        timing.skipToBuffering = 1
        for tenths in stride(from: 0, through: 30, by: 2) {
            let skippedAt = 20.5 + Double(tenths) / 10
            let result = VirtualRun.run(VirtualScenario(
                name: "two skips", profile: "A", startsAt: .init(rate: 48_000, depth: 24),
                options: .init(switcher: true, matchBitDepth: true, atLeast24Bits: false, lead: 0, hold: false),
                tracks: [
                    .init(stream: .init(rate: 48_000, depth: 24), length: 20), .init(stream: .init(rate: 48_000, depth: 16), length: 40),
                    .init(stream: .init(rate: 88_200, depth: 24), length: 40), .init(stream: .init(rate: 96_000, depth: 24), length: 20)
                ],
                acts: [.init(at: skippedAt, deed: .skip), .init(at: skippedAt + 0.95, deed: .skip)], timing: timing
            ))
            #expect(result.problems == [], "\(tenths) tenths of a second after the first half")
            await Task.yield()
        }
    }

    /// A case is written down as one line and read again as it was.
    @Test func aCaseIsReadAsItWasWritten() throws {
        for seed in UInt64(0)..<40 {
            let scenario = VirtualScenario(seed: seed)
            #expect(try JSONDecoder().decode(VirtualScenario.self, from: Data(try scenario.line.utf8)) == scenario)
        }
    }

    /// The sweep of `Scripts/virtual-dac.sh`, which says by the environment what it wants.
    @Test(.enabled(if: asked["RATECUE_VIRTUAL_DAC_REPORT"] != nil))
    func theSweepThatWasAskedFor() throws {
        let path = try #require(Self.asked["RATECUE_VIRTUAL_DAC_REPORT"])
        var report: VirtualReport, states: [String] = []
        func take(_ all: [VirtualState]) throws { states += try all.map { try $0.line } }
        let first = Self.asked["RATECUE_VIRTUAL_DAC_SEED"].flatMap(UInt64.init) ?? 1
        if let replay = Self.asked["RATECUE_VIRTUAL_DAC_REPLAY"] {
            let lines = try String(contentsOfFile: replay, encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("{") }
            let scenarios = try lines.map { try JSONDecoder().decode(VirtualScenario.self, from: Data($0.utf8)) }
            let isStrict = Self.asked["RATECUE_VIRTUAL_DAC_STRICT"] != nil
            report = try VirtualSweep.report(of: scenarios, source: "from a file", isStrict: isStrict, took: take)
        } else if let name = Self.asked["RATECUE_VIRTUAL_DAC_QUICK"] {
            let kind = try #require(VirtualScenario.QuickDeeds(rawValue: name))
            let cases = Self.asked["RATECUE_VIRTUAL_DAC_CASES"].flatMap(UInt64.init) ?? 200
            report = try VirtualSweep.report(
                of: (first..<first + cases).lazy.map { VirtualScenario(kind, seed: $0) },
                source: "quick deeds (\(name)) from seed \(first) on", isStrict: true, took: take
            )
        } else {
            let changes = Self.asked["RATECUE_VIRTUAL_DAC_CHANGES"].flatMap(Int.init) ?? 1_000
            report = try VirtualSweep.report(
                of: (first...).lazy.map { VirtualScenario(seed: $0) }, source: "from seed \(first) on",
                enough: { $0 >= changes }, took: take
            )
        }
        report.revision = Self.asked["RATECUE_VIRTUAL_DAC_REVISION"]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(report).write(to: URL(fileURLWithPath: path + ".json"))
        try report.text.write(toFile: path + ".txt", atomically: true, encoding: .utf8)
        try (states.joined(separator: "\n") + "\n").write(toFile: path + "-states.jsonl", atomically: true, encoding: .utf8)
        #expect(report.isGood)
    }
}
