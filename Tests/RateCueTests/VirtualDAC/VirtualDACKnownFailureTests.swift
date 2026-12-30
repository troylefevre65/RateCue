// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Testing
@testable import RateCuePlatform

/// What RateCue is known to get wrong with the made-up device. Each case was found by made-up cases, with deeds within moments of each
/// other, with a Music that is slower than a seed makes it or with one that gives no answer for longer, and none with the real Music.
/// No release waits for them, and they are recorded as failures all the same: here, and in the engineer's guide under "Known failures".
///
/// The cases are in `Tests/virtual-dac-known-failures.jsonl`, each as small as it could be made, and `Scripts/virtual-dac.sh replay`
/// takes that file too, with `strict`. A line says as well what goes wrong in its case, under `wrong`, in the judge's own words. Where a
/// case comes right, `withKnownIssue` fails: then its line goes, and its row in the guide. Where it goes wrong in another way than its
/// line says, or no longer in one of those ways, the test fails as well: then the line and the row are to say what is so now.
@Suite(.serialized) @MainActor
struct VirtualDACKnownFailureTests {
    /// The judge's words for what is known to go wrong. A line names the ones of its case by these.
    nonisolated private static let kinds = [
        // The device is left at another format: at the change, and once nothing has happened for some seconds. For the second the
        // session log gives no reason, or the one that the track is too old by now, which only the strict judge holds against RateCue.
        "the device is not at",
        "the device does not have the format, and RateCue said nothing",
        "the device does not have the format, and RateCue said that it was too late",
        // The device is set for a track that was left.
        "which no track of the moment calls for",
        // What RateCue shows of the track: a rate without its bit depth, or a format that is right and not called confirmed.
        "RateCue shows", "the format is not confirmed",
    ]

    /// What a line says besides its case.
    private struct Known: Decodable {
        let name: String
        let wrong: [String]
    }

    nonisolated private static let lines: [Substring] = {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = tests.appendingPathComponent("virtual-dac-known-failures.jsonl")
        return ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").filter { $0.hasPrefix("{") }
    }()

    nonisolated static let all = lines.compactMap { try? JSONDecoder().decode(VirtualScenario.self, from: Data($0.utf8)) }

    nonisolated private static let wrong: [String: [String]] = {
        let known = lines.compactMap { try? JSONDecoder().decode(Known.self, from: Data($0.utf8)) }
        return Dictionary(known.map { ($0.name, $0.wrong) }, uniquingKeysWith: { first, _ in first })
    }()

    /// Every line of the file is a case with a name of its own, by which the guide's table knows it, and says what goes wrong in it.
    @Test func theFileIsRead() {
        #expect(!Self.lines.isEmpty)
        #expect(Self.all.count == Self.lines.count)
        #expect(Set(Self.all.map(\.name)).count == Self.all.count)
        for known in Self.all {
            let wrong = Self.wrong[known.name] ?? []
            #expect(!wrong.isEmpty, "\(known.name) does not say what goes wrong")
            #expect(wrong.allSatisfy(Self.kinds.contains), "\(known.name) names a kind that the judge does not have")
        }
    }

    @Test(arguments: all)
    func isStillThere(_ known: VirtualScenario) {
        let problems = VirtualRun.run(known, isStrict: true).problems
        let wrong = Self.wrong[known.name] ?? []
        if !problems.isEmpty {
            let others = problems.filter { problem in !wrong.contains { problem.contains($0) } }
            #expect(others == [], "it goes wrong in another way than its line says")
            let gone = wrong.filter { kind in !problems.contains { $0.contains(kind) } }
            #expect(gone == [], "a part of it has come right")
        }
        withKnownIssue("\(known.name)") { #expect(problems == []) }
    }
}

/// A case is told by its name where a test is given one.
extension VirtualScenario: CustomTestStringConvertible {
    var testDescription: String { name }
}
