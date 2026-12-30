// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// What a run of many cases found: for whoever reads it, and as JSON for a program.
struct VirtualReport: Codable, Sendable {
    struct Times: Codable, Sendable {
        /// Milliseconds from a stream being heard to the device having its format. Less than nothing: before.
        var median: Int
        var least: Int
        var most: Int

        init?(_ all: [Int]) {
            guard !all.isEmpty else { return nil }
            let sorted = all.sorted()
            median = sorted[sorted.count / 2]
            least = sorted[0]
            most = sorted[sorted.count - 1]
        }
    }

    struct Profile: Codable, Sendable {
        var cases = 0
        var changes = 0
        /// How many changes of streams came to what: `VirtualRun.Outcome`.
        var outcomes: [String: Int] = [:]
        var writes = 0
        var readyBefore: Times?
        var setAfter: Times?
    }

    struct Failure: Codable, Sendable {
        var name: String
        var problems: [String]
        /// The same fault with as little as there can be around it. A line of a replay.
        var smallest: VirtualScenario
        var problemsOfTheSmallest: [String]
    }

    var revision: String?
    var source: String
    var cases = 0
    var changes = 0
    /// Stretches in which nothing happened, each held against what it is to come to.
    var quiet = 0
    var profiles: [String: Profile] = [:]
    /// The other way round: changes during which RateCue is to write nothing, and what it wrote then.
    var changesWhereNoneMayBeWritten = 0
    var writesWhereNoneMayBe = 0
    /// Writes that asked for what the one before had asked for, for the same change.
    var repeats = 0
    /// Cases whose second run was not the same as the first.
    var differentTheSecondTime: [String] = []
    var failedCases = 0
    /// The names of those, of which `failures` has the first few made small.
    var failed: [String] = []
    var failures: [Failure] = []

    var isGood: Bool { failedCases == 0 && differentTheSecondTime.isEmpty && writesWhereNoneMayBe == 0 && changes > 0 }

    var text: String {
        var lines = [
            "RateCue's MIDI Setup Switcher against made-up devices and a made-up Music",
            "Revision: \(revision ?? "not given")",
            "Cases: \(cases), \(source), each run twice",
            "Changes of streams: \(changes)",
            "Stretches in which nothing happened: \(quiet)", ""
        ]
        let names = VirtualRun.Outcome.allCases.map(\.rawValue)
        lines.append("profile | cases | changes | writes | " + names.joined(separator: " | ") + " | ready before, ms | set after, ms")
        for (name, profile) in profiles.sorted(by: { $0.key < $1.key }) {
            func words(_ times: Times?) -> String { times.map { "\($0.median) (\($0.least) to \($0.most))" } ?? "–" }
            lines.append(
                "\(name) | \(profile.cases) | \(profile.changes) | \(profile.writes) | "
                    + names.map { String(profile.outcomes[$0] ?? 0) }.joined(separator: " | ")
                    + " | \(words(profile.readyBefore)) | \(words(profile.setAfter))"
            )
        }
        lines += [
            "", "Where nothing may be written: \(changesWhereNoneMayBeWritten) changes, \(writesWhereNoneMayBe) writes",
            "The same format written once more: \(repeats) times",
            "Different the second time: \(differentTheSecondTime.isEmpty ? "none" : differentTheSecondTime.joined(separator: ", "))",
            "Cases with something wrong: \(failedCases)" + (failed.isEmpty ? "" : ": \(failed.joined(separator: "; "))")
        ]
        for failure in failures {
            lines += ["", "\(failure.name):"] + failure.problems.prefix(4).map { "  \($0)" }
            lines += ["  The smallest case with it:"] + failure.problemsOfTheSmallest.prefix(2).map { "  \($0)" }
            lines.append("  " + ((try? failure.smallest.line) ?? ""))
        }
        lines += ["", isGood ? "All that must hold held." : "SOMETHING THAT MUST HOLD DID NOT."]
        return lines.joined(separator: "\n") + "\n"
    }
}

extension Encodable {
    /// One JSON object on a line, the keys in order.
    var line: String {
        get throws {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(decoding: try encoder.encode(self), as: UTF8.self)
        }
    }
}

@MainActor
enum VirtualSweep {
    /// Runs each case twice, and makes the first few that go wrong as small as they can be.
    /// `took` is given what RateCue showed in each case. `isStrict` is that of `VirtualRun.run`.
    static func report(
        of scenarios: some Sequence<VirtualScenario>, source: String, isStrict: Bool = false, enough: (Int) -> Bool = { _ in false },
        took: ([VirtualState]) throws -> Void = { _ in }
    ) rethrows -> VirtualReport {
        var report = VirtualReport(source: source)
        var ready: [String: [Int]] = [:], set: [String: [Int]] = [:]
        for scenario in scenarios {
            if enough(report.changes) { break }
            let result = VirtualRun.run(scenario, isStrict: isStrict)
            if VirtualRun.run(scenario, isStrict: isStrict) != result { report.differentTheSecondTime.append(scenario.name) }
            try took(result.states.enumerated().map { index, state in
                var state = state
                state.name = "\(scenario.name) on \(scenario.profile), \(index + 1)"
                return state
            })
            report.cases += 1
            report.changes += result.changes.count
            report.quiet += result.quiet
            report.changesWhereNoneMayBeWritten += result.changesWhereNoneMayBeWritten
            report.writesWhereNoneMayBe += result.writesWhereNoneMayBe
            var profile = report.profiles[scenario.profile] ?? .init()
            profile.cases += 1
            profile.changes += result.changes.count
            for change in result.changes {
                profile.outcomes[change.outcome.rawValue, default: 0] += 1
                profile.writes += change.writes
                report.repeats += change.repeats
                if let after = change.after {
                    if change.outcome == .ready { ready[scenario.profile, default: []].append(after) }
                    if change.outcome == .set { set[scenario.profile, default: []].append(after) }
                }
            }
            report.profiles[scenario.profile] = profile
            guard !result.problems.isEmpty else { continue }
            report.failedCases += 1
            report.failed.append(scenario.name)
            guard report.failures.count < 3 else { continue }
            let smallest = smallest(scenario, with: result.problems[0], isStrict: isStrict)
            report.failures.append(.init(
                name: scenario.name, problems: result.problems, smallest: smallest,
                problemsOfTheSmallest: VirtualRun.run(smallest, isStrict: isStrict).problems
            ))
        }
        for name in report.profiles.keys {
            report.profiles[name]?.readyBefore = .init(ready[name] ?? [])
            report.profiles[name]?.setAfter = .init(set[name] ?? [])
        }
        return report
    }

    /// The kind of a problem: its words without the numbers.
    private static func kind(_ problem: String) -> String {
        let words = problem.drop { $0 != ":" }.prefix { $0 != "." }
        return String(words.filter { !$0.isNumber })
    }

    /// Takes one thing after another out of a case for as long as the same kind of thing goes wrong.
    static func smallest(_ scenario: VirtualScenario, with problem: String, isStrict: Bool = false) -> VirtualScenario {
        let kind = kind(problem)
        var best = scenario
        search: while true {
            for next in smaller(best) where VirtualRun.run(next, isStrict: isStrict).problems.contains(where: { Self.kind($0) == kind }) {
                best = next
                continue search
            }
            best.name = scenario.name + ", smaller"
            best.seed = nil
            return best
        }
    }

    private static let figures: [WritableKeyPath<VirtualScenario.Timing, Double?>] = [
        \.logDelay, \.answerTakes, \.queuesNextAfter, \.buffersBeforeEnd, \.nextAfterEnd, \.skipToBuffering, \.bufferingToReport,
        \.backToQueueing, \.queueingToBuffering, \.namesAfter, \.positionAfter, \.answersAfter, \.startsAfterDevice, \.musicIsOffFor
    ]

    private static func smaller(_ scenario: VirtualScenario) -> [VirtualScenario] {
        var all: [VirtualScenario] = []
        func add(_ change: (inout VirtualScenario) -> Void) {
            var next = scenario
            change(&next)
            if next != scenario { all.append(next) }
        }
        if scenario.tracks.count > 1 {
            // Half of the queue first, then one track.
            add { $0.tracks.removeLast($0.tracks.count / 2) }
            add { $0.tracks.removeLast() }
        }
        for index in scenario.acts.indices.reversed() { add { $0.acts.remove(at: index) } }
        add { $0.timing = .init() }
        // Where not all of Music's figures can go, one after another.
        for figure in figures { add { $0.timing[keyPath: figure] = nil } }
        add { $0.timing.answersMeanwhile = nil }
        add { $0.timing.isToldOfEachStart = nil }
        add { $0.timing.reportsAsItLetsGo = nil }
        add { $0.timing.musicIsOffThroughout = nil }
        add { $0.options.hold = false }
        add { $0.options.atLeast24Bits = false }
        add { $0.options.matchBitDepth = true }
        add { $0.options.lead = nil }
        for index in scenario.tracks.indices {
            add { $0.tracks[index].level = nil }
            add { $0.tracks[index].labelled = nil }
            add { $0.tracks[index].changes = nil }
        }
        add { $0.profile = DeviceProfile.a.name }
        return all
    }
}
