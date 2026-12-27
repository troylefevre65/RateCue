// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import AppKit
import CoreAudio
import RateCuePolicy
import Foundation
import CoreServices
import Testing

private final class StreamWatchTestRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []

    var commands: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func run(_ arguments: [String]) -> StreamWatchDeveloper.CommandResult {
        lock.lock()
        recorded.append(arguments)
        lock.unlock()
        if arguments.first == "/bin/launchctl", arguments.dropFirst().first == "print" {
            if arguments.last?.contains("collector") == true {
                return .init(status: 0, stdout: "state = running\npid = 41\n", stderr: "")
            }
            return .init(status: 3, stdout: "", stderr: "not loaded")
        }
        if arguments.first == "/usr/bin/curl" {
            return .init(
                status: 0,
                stdout: #"{"data":[{"id":"streamwatch-test-model"}]}"# + "\n200",
                stderr: ""
            )
        }
        if arguments.first == "/usr/bin/sqlite3" {
            let sql = arguments.last ?? ""
            let value = sql.contains("playback_events") ? "12"
                : sql.contains("cycles") ? "4"
                : "3"
            return .init(status: 0, stdout: value + "\n", stderr: "")
        }
        return .init(status: 0, stdout: "", stderr: "")
    }
}

struct RateCueTests {
    private let epoch = Epoch(playback: 4, route: 8)
    private let next = Epoch(playback: 5, route: 8)

    @Test func ranksOnlyQualifiedSourceEvidence() {
        let evidence = [
            Evidence(epoch: epoch, source: .musicMetadata, at: 5, format: Format(rate: 44_100, depth: 16)),
            Evidence(epoch: epoch, source: .sourceStream, at: 5, format: Format(rate: 96_000)),
            Evidence(epoch: next, source: .sourceStream, at: 5, format: Format(rate: 192_000)),
            Evidence(epoch: epoch, source: .sourceStream, at: 3, format: Format(rate: 192_000))
        ]
        let result = Confidence.resolve(evidence, epoch: epoch, since: 4, now: 6)
        #expect(result.format == Format(rate: 96_000))
        #expect(result.lowerTierDisagrees)
        #expect(result == Confidence.resolve(evidence.reversed(), epoch: epoch, since: 4, now: 6))
    }

    @Test func depthCorrelationRequiresFreshSamePlaybackEvidence() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        var engine = BitDepthCorrelationEngine(capacity: 4, freshness: 2)
        engine.observe(.init(context: context, at: 10, source: .musicPanel, candidate: .bit16, strength: .strong))
        engine.observe(.init(
            context: .init(epoch: next, trackID: "track", routeID: "device"),
            at: 10, source: .decoderLog, candidate: .bit24, strength: .strong
        ))
        let resolved = engine.resolve(context: context, rateHz: 44_100, now: 10.5)
        #expect(resolved.candidate == .bit16)
        #expect(resolved.score == 95)
        #expect(resolved.posterior16 == 95)
        #expect(resolved.posterior24 == 5)
        #expect(!resolved.conflict)
        #expect(!resolved.usedHighRatePrior)
        #expect(resolved.provenance == [.musicPanel])
        #expect(engine.resolve(context: context, rateHz: 44_100, now: 12.1).candidate == nil)
    }

    @Test func depthCorrelationUsesHighRateOnlyAsATieBreaker() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        var engine = BitDepthCorrelationEngine()
        engine.observe(.init(context: context, at: 10, source: .musicPanel, candidate: .bit16, strength: .moderate))
        engine.observe(.init(context: context, at: 10, source: .correlation, candidate: .bit24, strength: .moderate))
        let lowRate = engine.resolve(context: context, rateHz: 48_000, now: 10.1)
        #expect(lowRate.candidate == nil)
        #expect(lowRate.conflict)
        let highRate = engine.resolve(context: context, rateHz: 88_200, now: 10.1)
        #expect(highRate.candidate == nil)
        #expect(highRate.usedHighRatePrior)
        #expect(highRate.conflict)
        #expect(highRate.posterior16 == 30)
        #expect(highRate.posterior24 == 70)
    }

    @Test func newerSameSourceDepthSupersedesOlderEvidence() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        var engine = BitDepthCorrelationEngine()
        engine.observe(.init(
            context: context, at: 10, source: .musicPanel, candidate: .bit24,
            strength: .strong, persistsForContext: true
        ))
        engine.observe(.init(
            context: context, at: 11, source: .musicPanel, candidate: .bit16,
            strength: .strong, persistsForContext: true
        ))
        let result = engine.resolve(context: context, rateHz: 44_100, now: 20)
        #expect(!result.conflict)
        #expect(result.posterior16 == 95)
        #expect(result.posterior24 == 5)
        #expect(result.candidate == .bit16)

        engine.observe(.init(
            context: context, at: 10.5, source: .musicPanel, candidate: .bit24,
            strength: .strong, persistsForContext: true
        ))
        let unchanged = engine.resolve(context: context, rateHz: 44_100, now: 20)
        #expect(unchanged.posterior16 == 95)
        #expect(unchanged.posterior24 == 5)
    }

    @Test func persistentPanelEvidenceSurvivesTransientCapacityPressure() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        var engine = BitDepthCorrelationEngine(capacity: 2, freshness: 1)
        engine.observe(.init(
            context: context, at: 10, source: .musicPanel, candidate: .bit24,
            strength: .strong, persistsForContext: true
        ))
        engine.observe(.init(
            context: context, at: 11, source: .musicLog, candidate: .bit24, strength: .weak
        ))
        engine.observe(.init(
            context: context, at: 12, source: .decoderLog, candidate: .bit24, strength: .weak
        ))
        let result = engine.resolve(context: context, rateHz: 44_100, now: 20)
        #expect(result.evidenceAvailable)
        #expect(result.posterior24 > 50)
        #expect(result.provenance.contains(.musicPanel))
    }

    @Test func explicitFresh16BitEvidenceBlocksTheHighRatePrior() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        var engine = BitDepthCorrelationEngine()
        engine.observe(.init(context: context, at: 10, source: .musicPanel, candidate: .bit16, strength: .moderate))
        engine.observe(.init(context: context, at: 10, source: .musicLog, candidate: .bit24, strength: .moderate))
        let result = engine.resolve(context: context, rateHz: 96_000, now: 10.1)
        #expect(result.candidate == nil)
        #expect(result.usedHighRatePrior)
        #expect(result.conflict)
        #expect(result.contributions.filter { $0.logOddsContribution != 0 && $0.source != "ratePrior" }.isEmpty)
    }

    @Test func highRatePriorNeverOverturnsA16BitEvidenceLead() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        var engine = BitDepthCorrelationEngine()
        engine.observe(.init(context: context, at: 10, source: .musicLog, candidate: .bit16, strength: .strong))
        engine.observe(.init(context: context, at: 10, source: .decoderLog, candidate: .bit16, strength: .strong))
        engine.observe(.init(context: context, at: 10, source: .localHeader, candidate: .bit16, strength: .strong))
        engine.observe(.init(context: context, at: 10, source: .musicLog, candidate: .bit24, strength: .moderate))
        let result = engine.resolve(context: context, rateHz: 96_000, now: 10.1)
        #expect(result.candidate == nil)
        #expect(result.usedHighRatePrior)
        #expect(result.posterior16 > result.posterior24)
        #expect(result.conflict)
    }

    @Test func depthCorrelationPrefersIndependentCorroborationAndBoundsCapacity() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        var engine = BitDepthCorrelationEngine(capacity: 2)
        engine.observe(.init(context: context, at: 10, source: .musicPanel, candidate: .bit16, strength: .weak))
        engine.observe(.init(context: context, at: 10.1, source: .musicLog, candidate: .bit24, strength: .strong))
        engine.observe(.init(context: context, at: 10.2, source: .decoderLog, candidate: .bit24, strength: .strong))
        let result = engine.resolve(context: context, rateHz: 44_100, now: 10.3)
        #expect(result.candidate == nil)
        #expect(result.score == 79)
        #expect(result.provenance == [.decoderLog, .musicLog])
        #expect(result.contributions.filter { $0.source != "ratePrior" && $0.logOddsContribution != 0 }.count == 1)
        #expect(result.contributions.filter { $0.source != "ratePrior" && $0.logOddsContribution == 0 }.count == 1)
    }

    @Test func depthCorrelationReturnsRatePriorsWithoutEvidence() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        let engine = BitDepthCorrelationEngine()
        let redBook = engine.resolve(context: context, rateHz: 44_100, now: 10)
        #expect(redBook.posterior16 == 70)
        #expect(redBook.posterior24 == 30)
        #expect(!redBook.evidenceAvailable)
        #expect(redBook.candidate == nil)
        let highResolution = engine.resolve(context: context, rateHz: 96_000, now: 10)
        #expect(highResolution.posterior16 == 30)
        #expect(highResolution.posterior24 == 70)
        #expect(!highResolution.evidenceAvailable)
        let extremeHighResolution = engine.resolve(context: context, rateHz: 192_000, now: 10)
        #expect(extremeHighResolution.posterior16 == 5)
        #expect(extremeHighResolution.posterior24 == 95)
        #expect(extremeHighResolution.candidate == nil)
        #expect(!extremeHighResolution.evidenceAvailable)
        let unknownRate = engine.resolve(context: context, rateHz: nil, now: 10)
        #expect(unknownRate.posterior16 == 50)
        #expect(unknownRate.posterior24 == 50)
    }

    @Test func acceptedPanelEvidencePersistsOnlyWithinItsPlaybackContext() {
        let context = DepthContext(epoch: epoch, trackID: "track", routeID: "device")
        var engine = BitDepthCorrelationEngine(freshness: 1)
        engine.observe(.init(
            context: context, at: 10, source: .musicPanel, candidate: .bit24,
            strength: .strong, persistsForContext: true
        ))
        let retained = engine.resolve(context: context, rateHz: 44_100, now: 20)
        #expect(retained.evidenceAvailable)
        #expect(retained.posterior24 == 79)
        #expect(retained.posterior16 == 21)
        let nextContext = DepthContext(epoch: next, trackID: "track", routeID: "device")
        let invalidated = engine.resolve(context: nextContext, rateHz: 44_100, now: 20)
        #expect(!invalidated.evidenceAvailable)
        #expect(invalidated.posterior16 == 70)
        #expect(invalidated.posterior24 == 30)
    }

    @Test func sameTierConflictNeverFallsBack() {
        let evidence = [
            Evidence(epoch: epoch, source: .sourceStream, at: 5, format: Format(rate: 96_000, depth: 24)),
            Evidence(epoch: epoch, source: .sourceStream, at: 5, format: Format(rate: 88_200, depth: 24)),
            Evidence(epoch: epoch, source: .musicMetadata, at: 5, format: Format(rate: 96_000))
        ]
        let result = Confidence.resolve(evidence, epoch: epoch, since: 4, now: 6)
        #expect(result.rateConflict)
        #expect(result.format == Format())
    }

    @Test func sameRateDepthAttributionIgnoresOldAndPrefetchedPlaybackInstances() {
        let earlier = Epoch(playback: 3, route: 8)
        let future = Epoch(playback: 5, route: 8)
        let evidence = [
            Evidence(epoch: earlier, source: .musicMetadata, at: 10.1, format: Format(rate: 44_100, depth: 16)),
            Evidence(epoch: epoch, source: .musicMetadata, at: 9.9, format: Format(rate: 44_100, depth: 16)),
            Evidence(epoch: epoch, source: .musicMetadata, at: 10.2, format: Format(rate: 44_100, depth: 24)),
            Evidence(epoch: future, source: .musicMetadata, at: 10.3, format: Format(rate: 44_100, depth: 16)),
            Evidence(epoch: epoch, source: .musicMetadata, at: 11.0, format: Format(rate: 44_100, depth: 16))
        ]
        let first = Confidence.resolve(evidence, epoch: epoch, since: 10, now: 10.5)
        #expect(first.format == Format(rate: 44_100, depth: 24))
        #expect(!first.depthConflict)
        #expect(first == Confidence.resolve(evidence.reversed(), epoch: epoch, since: 10, now: 10.5))
        let nextInstance = Confidence.resolve(evidence, epoch: future, since: 10, now: 10.5)
        #expect(nextInstance.format == Format(rate: 44_100, depth: 16))
    }

    @Test func conflictingCurrentDepthDoesNotFallBackOrInvalidateKnownRate() {
        let evidence = [
            Evidence(epoch: epoch, source: .sourceStream, at: 5, format: Format(rate: 44_100, depth: 16)),
            Evidence(epoch: epoch, source: .sourceStream, at: 5.1, format: Format(rate: 44_100, depth: 24)),
            Evidence(epoch: epoch, source: .musicMetadata, at: 5.2, format: Format(rate: 44_100, depth: 24))
        ]
        let result = Confidence.resolve(evidence, epoch: epoch, since: 5, now: 6)
        #expect(result.format == Format(rate: 44_100))
        #expect(result.depthConflict)
        #expect(!result.rateConflict)
    }

    private func input(
        generation: Epoch? = nil, boundary: Double = 10, playing: Bool = true, enabled: Bool = true,
        present: Bool = true, route: Bool = true, qualified: Bool = true, supported: Bool = true,
        target: Int? = 96_000, readback: Int? = 44_100
    ) -> AlignmentInput {
        AlignmentInput(epoch: generation ?? epoch, playbackBoundary: boundary, playing: playing, enabled: enabled,
                       devicePresent: present, preferredIsConfirmedRoute: route, qualified: qualified,
                       supportsTarget: supported, target: target, readback: readback,
                       endpoint: present ? "device" : nil, observedEndpoints: present ? ["device": readback] : [:])
    }

    @Test func rejectsAllUnconfirmedWriteConditions() {
        for (sample, expected) in [
            (input(playing: false), AlignmentState.idle), (input(enabled: false), .off),
            (input(present: false), .unavailable), (input(route: false), .unsupportedRoute),
            (input(qualified: false), .monitorOnly), (input(supported: false), .unsupportedRate),
            (input(target: nil), .unknown), (input(readback: nil), .unavailableReadback),
            (input(readback: 96_000), .aligned)
        ] {
            var machine = AlignmentMachine()
            #expect(machine.step(sample, now: 10.1) == nil)
            #expect(machine.state == expected)
        }
    }

    @Test func confirmsReadbackWithoutChasingDrift() throws {
        var machine = AlignmentMachine()
        let request = machine.step(input(), now: 10.1)
        let write = try #require(request)
        machine.receive(.submitted, for: write)
        #expect(machine.step(input(), now: 10.2) == nil)
        #expect(machine.state == .aligning)
        #expect(machine.confirmedWrite == nil)
        #expect(machine.step(input(readback: 96_000), now: 10.3) == nil)
        #expect(machine.confirmedWrite == write)
        #expect(machine.state == .aligned)
        #expect(machine.step(input(), now: 10.4) == nil)
        #expect(machine.state == .drift)
    }

    @Test func allowsOnlyOneTransientRetryWithinOriginalDeadline() throws {
        var machine = AlignmentMachine()
        let request = machine.step(input(), now: 11.8)
        let first = try #require(request)
        #expect(first.deadline == 12)
        machine.receive(.transientFailure, for: first)
        let secondRequest = machine.step(input(), now: 11.9)
        let retry = try #require(secondRequest)
        #expect(retry.attempt == 2)
        #expect(retry.deadline == first.deadline)
        machine.receive(.transientFailure, for: retry)
        #expect(machine.step(input(), now: 11.95) == nil)
        #expect(machine.state == .failed)
        var noTime = AlignmentMachine()
        #expect(noTime.step(input(), now: 12) == nil)
        #expect(noTime.state == .failed)
    }

    @Test func ignoresSupersededWriteConfirmation() throws {
        var machine = AlignmentMachine()
        let request = machine.step(input(), now: 10.1)
        let write = try #require(request)
        let latest = input(generation: next, boundary: 10.2, target: 48_000)
        #expect(machine.step(latest, now: 10.2) == nil)
        machine.receive(.submitted, for: write)
        #expect(machine.step(latest, now: 10.3) == nil)
        #expect(machine.step(latest, now: write.deadline) == nil)
        #expect(machine.state == .failed)
        let reread = input(generation: next, boundary: 10.2, target: 48_000, readback: 96_000)
        let latestRequest = machine.step(reread, now: 10.7)
        let nextWrite = try #require(latestRequest)
        #expect(nextWrite.epoch == next)
        #expect(nextWrite.rate == 48_000)
        #expect(machine.confirmedWrite == nil)
        machine.receive(.failed, for: write)
        #expect(machine.step(reread, now: 10.8) == nil)
        #expect(machine.state == .aligning)
    }

    @Test func menuNeverSubstitutesAnUnknownField() {
        let format = Format(rate: 44_100)
        #expect(format.label(showRate: true, showDepth: true) == "44.1 kHz / —")
        #expect(format.label(showRate: false, showDepth: true) == "—")
        #expect(format.label(showRate: true, showDepth: false) == "44.1 kHz")
        #expect(format.label(showRate: false, showDepth: false).isEmpty)
    }

    @Test func formatsAreWrittenOneWayEverywhere() {
        #expect(FormatText.rate(44_100) == "44.1 kHz")
        #expect(FormatText.rate(48_000) == "48 kHz")
        #expect(FormatText.rate(88_200) == "88.2 kHz")
        #expect(FormatText.rate(176_400) == "176.4 kHz")
        #expect(FormatText.rate(192_000) == "192 kHz")
        #expect(FormatText.depth(24) == "24-bit")
        #expect(FormatText.format(rate: 96_000, depth: 24) == "96 kHz / 24-bit")
        #expect(FormatText.format(rate: 96_000, depth: nil) == "96 kHz")
        #expect(Format(rate: 192_000, depth: 24).label(showRate: true, showDepth: true) == "192 kHz / 24-bit")
        #expect(Format(rate: 44_100).label(showRate: true, showDepth: true, lossy: true) == "44.1 kHz / lossy")
    }

    @MainActor
    @Test func decoderConfirmedFormatIsGreenWithoutTheEstimateMark() {
        let playback = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: 96_000)
        let confirmation = DecoderConfirmation(trackID: "catalog", rate: 96_000, depth: 24)
        let display = FormatDisplay(verified: Format(), playback: playback, decoder: confirmation)
        let title = display.statusBarTitle(showRate: true, showDepth: true)
        #expect(display.certainty == .decoderConfirmed)
        #expect(display.certainty.level == "decoderConfirmed")
        #expect(display.certainty.isConfirmed)
        #expect(title.string == "96 kHz / 24-bit")
        #expect(display.text() == "96 kHz / 24-bit")
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemGreen)
        #expect(display.statusBarTitle(showRate: false, showDepth: true).string == "24-bit")

        // It outranks an estimate, and yields to an authorized local file's header.
        let estimate = DepthResolution(candidate: .bit16, score: 95, conflict: false, usedHighRatePrior: false, provenance: [])
        let panel = PanelFormatSnapshot(format: Format(rate: 96_000, depth: 16), epoch: epoch, trackID: "catalog")
        let ranked = FormatDisplay(
            verified: Format(), playback: playback, panel: panel, epoch: epoch, depthEstimate: estimate,
            decoder: confirmation
        )
        #expect(ranked.format == Format(rate: 96_000, depth: 24))
        let local = FormatDisplay(verified: Format(rate: 96_000, depth: 16), playback: playback, decoder: confirmation)
        #expect(local.certainty == .verified)

        // A confirmation for another track, or one that disagrees with Music's track rate, is not shown.
        let other = FormatDisplay(
            verified: Format(), playback: playback, decoder: DecoderConfirmation(trackID: "previous", rate: 96_000, depth: 24)
        )
        #expect(other.certainty == .estimated)
        #expect(other.text() == "≈96 kHz / —")
        let buffering = FormatDisplay(
            verified: Format(), playback: playback, decoder: DecoderConfirmation(trackID: "catalog", rate: 48_000, depth: 24)
        )
        #expect(buffering.certainty == .estimated)
        let paused = Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil)
        #expect(FormatDisplay(verified: Format(), playback: paused, decoder: confirmation).certainty == .unknown)

        // An item already confirmed for the track that then changed format is shown at the format it
        // renders, whatever Music's track rate still reads. Another track's is not.
        let steppedUp = FormatDisplay(
            verified: Format(), playback: playback,
            decoder: DecoderConfirmation(trackID: "catalog", rate: 192_000, depth: 24, followsConfirmedItem: true)
        )
        #expect(steppedUp.certainty == .decoderConfirmed)
        #expect(steppedUp.text() == "192 kHz / 24-bit")
        let foreign = FormatDisplay(
            verified: Format(), playback: playback,
            decoder: DecoderConfirmation(trackID: "previous", rate: 192_000, depth: 24, followsConfirmedItem: true)
        )
        #expect(foreign.certainty == .estimated)

        // A lossy stream has a confirmed rate and no source depth.
        let lossy = FormatDisplay(
            verified: Format(),
            playback: Playback(state: .playing, trackID: "aac", position: nil, file: nil, reportedRate: 44_100),
            decoder: DecoderConfirmation(trackID: "aac", rate: 44_100, depth: nil)
        )
        #expect(lossy.lossy)
        #expect(lossy.format.depth == nil)
        let lossyTitle = lossy.statusBarTitle(showRate: true, showDepth: true)
        #expect(lossyTitle.string == "44.1 kHz / lossy")
        #expect(lossyTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemGreen)
        #expect(lossy.statusBarTitle(showRate: false, showDepth: true).string == "lossy")
    }

    @MainActor
    @Test func menuShowsUnqualifiedMusicRateInAmberWithoutGuessingDepth() {
        let playback = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: 96_000)
        let display = FormatDisplay(verified: Format(), playback: playback)
        let title = display.statusBarTitle(showRate: true, showDepth: true)
        #expect(display.certainty == .estimated)
        #expect(title.string == "≈96 kHz / —")
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemOrange)
        let depthOnly = display.statusBarTitle(showRate: false, showDepth: true)
        #expect(depthOnly.string == "—")
        #expect(depthOnly.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
    }

    @MainActor
    @Test func unconfirmedDecoderReportIsShownInAmberWithItsDepth() {
        // Music's decoder says 32-bit and the stream's label says 16-bit. The cues disagree, so nothing is
        // confirmed, and the best information is shown as an estimate.
        let playback = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: 44_100)
        let report = UnconfirmedDecoderReport(trackID: "catalog", rate: 44_100, depth: 32)
        let display = FormatDisplay(verified: Format(), playback: playback, decoderReport: report)
        let title = display.statusBarTitle(showRate: true, showDepth: true)
        #expect(display.certainty == .decoderReported)
        #expect(display.certainty.rawValue == "Music's decoder report, unconfirmed")
        #expect(display.certainty.level == "decoderReported")
        #expect(display.certainty.isEstimate)
        #expect(!display.certainty.isConfirmed)
        #expect(title.string == "≈44.1 kHz / 32-bit")
        #expect(display.text() == "≈44.1 kHz / 32-bit")
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemOrange)
        #expect(display.statusBarTitle(showRate: false, showDepth: true).string == "≈32-bit")

        // It outranks a reading of Music's panel and the model's estimate.
        let estimate = DepthResolution(candidate: .bit16, score: 95, conflict: false, usedHighRatePrior: false, provenance: [])
        let panel = PanelFormatSnapshot(format: Format(rate: 44_100, depth: 16), epoch: epoch, trackID: "catalog")
        let ranked = FormatDisplay(
            verified: Format(), playback: playback, panel: panel, epoch: epoch, depthEstimate: estimate,
            decoderReport: report
        )
        #expect(ranked.certainty == .decoderReported)
        #expect(ranked.format == Format(rate: 44_100, depth: 32))

        // A confirmed report and an authorized local file's header outrank it.
        let confirmed = FormatDisplay(
            verified: Format(), playback: playback,
            decoder: DecoderConfirmation(trackID: "catalog", rate: 44_100, depth: 16), decoderReport: report
        )
        #expect(confirmed.certainty == .decoderConfirmed)
        #expect(confirmed.text() == "44.1 kHz / 16-bit")
        let local = FormatDisplay(verified: Format(rate: 44_100, depth: 24), playback: playback, decoderReport: report)
        #expect(local.certainty == .verified)

        // A report for another track, or at a rate Music's track rate does not give, is not shown.
        let other = FormatDisplay(
            verified: Format(), playback: playback,
            decoderReport: UnconfirmedDecoderReport(trackID: "previous", rate: 44_100, depth: 32)
        )
        #expect(other.certainty == .estimated)
        #expect(other.text() == "≈44.1 kHz / —")
        let otherRate = FormatDisplay(
            verified: Format(), playback: playback,
            decoderReport: UnconfirmedDecoderReport(trackID: "catalog", rate: 48_000, depth: 32)
        )
        #expect(otherRate.certainty == .estimated)
        let paused = Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil)
        #expect(FormatDisplay(verified: Format(), playback: paused, decoderReport: report).certainty == .unknown)

        // A rendition that is not lossless, under a label that says it is.
        let lossy = FormatDisplay(
            verified: Format(), playback: playback,
            decoderReport: UnconfirmedDecoderReport(trackID: "catalog", rate: 44_100, depth: nil)
        )
        #expect(lossy.certainty == .decoderReported)
        #expect(lossy.lossy)
        let lossyTitle = lossy.statusBarTitle(showRate: true, showDepth: true)
        #expect(lossyTitle.string == "≈44.1 kHz / lossy")
        #expect(lossyTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemOrange)
    }

    @MainActor
    @Test func menuDisplaysCorrelatedDepthAsASeparateEstimate() {
        let playback = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: 96_000)
        let estimate = DepthResolution(
            candidate: .bit24, score: 70, conflict: false, usedHighRatePrior: true, provenance: []
        )
        let display = FormatDisplay(verified: Format(), playback: playback, depthEstimate: estimate)
        #expect(display.certainty == .correlated)
        #expect(display.statusBarTitle(showRate: true, showDepth: true).string == "≈96 kHz / 24-bit")
    }

    @MainActor
    @Test func menuPrefersVerifiedFormatAndClearsTheColorWhenPlaybackStops() {
        let verified = Format(rate: 44_100, depth: 16)
        let playback = Playback(state: .playing, trackID: "local", position: nil, file: nil, reportedRate: 96_000)
        let display = FormatDisplay(verified: verified, playback: playback)
        let title = display.statusBarTitle(showRate: true, showDepth: true)
        #expect(title.string == "44.1 kHz / 16-bit")
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemGreen)
        let stopped = Playback(state: .stopped, trackID: nil, position: nil, file: nil, reportedRate: nil)
        let idle = FormatDisplay(verified: verified, playback: stopped)
        let cleared = idle.statusBarTitle(showRate: true, showDepth: true)
        // Nothing is playing, so there is no format to show: the name stands beside the mark, uncolored.
        #expect(cleared.string == "RateCue")
        #expect(cleared.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
        #expect(idle.text() == "— / —")
    }

    @MainActor
    @Test func menuDisplaysExplicitPanelDepthOnlyAsAnEstimate() {
        let playback = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: 96_000)
        let snapshot = PanelFormatSnapshot(format: Format(rate: 96_000, depth: 24), epoch: epoch, trackID: "catalog")
        let display = FormatDisplay(verified: Format(), playback: playback, panel: snapshot, epoch: epoch)
        let title = display.statusBarTitle(showRate: true, showDepth: true)
        #expect(title.string == "≈96 kHz / 24-bit")
        #expect(display.certainty == .panelSnapshot)
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == .systemOrange)
        #expect(display.statusBarTitle(showRate: false, showDepth: true).string == "≈24-bit")
        let confirmed = FormatDisplay(verified: Format(rate: 96_000, depth: 16), playback: playback, panel: snapshot, epoch: epoch)
        #expect(confirmed.certainty == .verified)
        #expect(confirmed.format == Format(rate: 96_000, depth: 16))
    }

    @Test func panelSnapshotIsNotReusedForAChangedTrackRouteOrConflictingRate() {
        let snapshot = PanelFormatSnapshot(format: Format(rate: 96_000, depth: 24), epoch: epoch, trackID: "first")
        let first = Playback(state: .playing, trackID: "first", position: nil, file: nil, reportedRate: 96_000)
        let other = Playback(state: .playing, trackID: "other", position: nil, file: nil, reportedRate: 96_000)
        let conflicting = Playback(state: .playing, trackID: "first", position: nil, file: nil, reportedRate: 44_100)
        let paused = Playback(state: .paused, trackID: nil, position: nil, file: nil, reportedRate: nil)
        #expect(snapshot.matchingFormat(playback: first, epoch: epoch) == Format(rate: 96_000, depth: 24))
        #expect(snapshot.matchingFormat(playback: other, epoch: epoch) == nil)
        #expect(snapshot.matchingFormat(playback: first, epoch: next) == nil)
        #expect(snapshot.matchingFormat(playback: conflicting, epoch: epoch) == nil)
        #expect(snapshot.matchingFormat(playback: paused, epoch: epoch) == nil)
        let unknown = PanelFormatSnapshot(format: Format(rate: 96_000), epoch: epoch, trackID: "first")
        #expect(unknown.matchingFormat(playback: first, epoch: epoch) == nil)
    }

    @MainActor
    @Test func activeMusicKeepsAValidExperimentalPanelSnapshotVisible() {
        let playback = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: 44_100)
        let snapshot = PanelFormatSnapshot(format: Format(rate: 44_100, depth: 16), epoch: epoch, trackID: "catalog")
        let display = FormatDisplay(verified: Format(), playback: playback, panel: snapshot, epoch: epoch)
        #expect(display.statusBarTitle(showRate: true, showDepth: true).string == "≈44.1 kHz / 16-bit")
        let qualified = FormatDisplay(verified: Format(rate: 44_100, depth: 24), playback: playback, panel: snapshot,
                                      epoch: epoch)
        #expect(qualified.certainty == .verified)
        #expect(qualified.format.depth == 24)
    }

    @Test func automaticPanelReadingIsOptInAndPersists() throws {
        let domain = try TestDomain()
        defer { domain.remove() }
        let store = SettingsStore(domain: domain.name)
        #expect(try !store.read().autoReadMusicPanel)
        try store.apply([.autoReadMusicPanel(true)])
        #expect(try store.read().autoReadMusicPanel)
        try store.apply([.autoReadMusicPanel(false)])
        #expect(try !store.read().autoReadMusicPanel)
    }

    @Test func automaticPanelReadStartsAfterItsTrackBoundaryGracePeriod() {
        #expect(!MusicFormatPanel.automaticProbeReady(playbackBoundary: 100, now: 101.9))
        #expect(MusicFormatPanel.automaticProbeReady(playbackBoundary: 100, now: 102))
    }

    @Test func menuDiagnosticsStoreRoundTripsCorrelationState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let snapshot = MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000),
            processIdentifier: 123,
            menuTitle: "≈44.1 kHz / 16-bit",
            certainty: "Music panel snapshot, unverified",
            correlationScore: 95,
            correlatedDepth: 16,
            correlationConflict: false,
            usedHighRatePrior: false,
            correlationProvenance: ["musicPanel"],
            playbackState: "playing",
            automaticPanelStatus: "Unverified Music panel snapshot.",
            posterior16: 95,
            posterior24: 5,
            evidenceAvailable: true,
            contributions: [
                .init(
                    source: "ratePrior", candidate: 16, strength: "prior",
                    likelihoodRatio: 0.428571, logOddsContribution: -0.847297
                ),
                .init(
                    source: "musicPanel", candidate: 16, strength: "strong",
                    likelihoodRatio: 9, logOddsContribution: -2.197225
                )
            ],
            rateDetectionMilliseconds: 42,
            depthDetectionMilliseconds: 2_750
        )
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot)
        #expect(try store.read() == snapshot)
        let data = try Data(contentsOf: store.url)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"posterior16\" : 95"))
        #expect(json.contains("\"correlationProvenance\" : ["))
        #expect(json.contains("\"schemaVersion\" : 2"))
        #expect(json.contains("\"rateDetectionMilliseconds\" : 42"))
        #expect(json.contains("\"depthDetectionMilliseconds\" : 2750"))
        #expect(json.contains("\"correlationModelVersion\" : 1"))
        #expect(json.contains("\"snapshotAt\" : \"2027-"))
        #expect(!json.contains("trackID"))
    }

    @Test func menuDiagnosticsRejectStaleOrReplacedProcesses() {
        let now = Date(timeIntervalSince1970: 1_800_000_100)
        func snapshot(_ at: TimeInterval, pid: Int32 = 123) -> MenuDiagnosticsSnapshot {
            MenuDiagnosticsSnapshot(
                snapshotAt: Date(timeIntervalSince1970: at),
                processIdentifier: pid,
                menuTitle: "≈44.1 kHz / 16-bit",
                certainty: "Music panel snapshot, unverified",
                correlationScore: 100,
                correlatedDepth: 16,
                correlationConflict: false,
                usedHighRatePrior: false,
                correlationProvenance: ["musicPanel"],
                playbackState: "playing",
                automaticPanelStatus: "Unverified Music panel snapshot."
            )
        }
        #expect(RateCueCLI.validMenuSnapshot(snapshot(1_800_000_096), now: now) { $0 == 123 })
        #expect(!RateCueCLI.validMenuSnapshot(snapshot(1_800_000_090), now: now) { $0 == 123 })
        #expect(!RateCueCLI.validMenuSnapshot(snapshot(1_800_000_102), now: now) { $0 == 123 })
        #expect(!RateCueCLI.validMenuSnapshot(snapshot(1_800_000_099), now: now) { _ in false })
    }

    @Test func monitoringOrPanelSettingChangesInvalidateAutomaticReads() {
        var previous = RateCueSettings()
        previous.monitorMusic = true
        previous.autoReadMusicPanel = true
        var next = previous
        next.monitorMusic = false
        #expect(next.invalidatesAutomaticPanelRead(comparedTo: previous))
        next = previous
        next.autoReadMusicPanel = false
        #expect(next.invalidatesAutomaticPanelRead(comparedTo: previous))
        next = previous
        next.showBitDepth = false
        #expect(!next.invalidatesAutomaticPanelRead(comparedTo: previous))
    }

    @Test func constructsNestedReadOnlyMusicPropertySpecifier() throws {
        let track = try MusicObserver.property("pTrk")
        let property = try MusicObserver.property("pSRt", in: track)
        #expect(property.descriptorType == 0x6f626a20)
    }

    @Test func fixturePlaybackRequestTargetsTheFileAndPlaysOnce() {
        let fixture = URL(fileURLWithPath: "/tmp/RateCue test tone.m4a")
        let request = MusicObserver.fixturePlayEvent(fixture, pid: getpid())
        #expect(request.paramDescriptor(forKeyword: 0x2d2d2d2d)?.fileURLValue == fixture)
        #expect(request.paramDescriptor(forKeyword: 0x504f6e65)?.booleanValue == true)
    }

    @Test func parsesOnlyExplicitFormatWithoutInferringBitDepth() {
        #expect(MusicFormatPanel.parse("44.1 kHz ALAC") == .init(rate: 44_100, bitDepth: nil))
        #expect(MusicFormatPanel.parse("24-bit 96 kHz ALAC") == .init(rate: 96_000, bitDepth: 24))
        #expect(MusicFormatPanel.parse("16-bit 44.1 kHz ALAC") == .init(rate: 44_100, bitDepth: 16))
        #expect(MusicFormatPanel.parse("24-bit / 176,4 kHz ALAC") == .init(rate: 176_400, bitDepth: 24))
        #expect(MusicFormatPanel.parse("24-bit96 kHz ALAC") == nil)
        #expect(MusicFormatPanel.parse("Lossless up to 192 kHz ALAC") == nil)
        #expect(MusicFormatPanel.parse("256 kHz AAC") == nil)
        #expect(MusicFormatPanel.parse("99-bit / 44.1 kHz ALAC") == nil)
    }

    @Test func panelObservationRequiresAUniqueBadgeAndFormat() {
        let reading = MusicFormatPanel.Reading(rate: 96_000, bitDepth: 24)
        #expect(MusicFormatPanel.classify(badges: 0, panels: []) == .unavailable)
        #expect(MusicFormatPanel.classify(badges: 2, panels: []) == .unavailable)
        #expect(MusicFormatPanel.classify(badges: 1, panels: []) == .noOpenPanel)
        #expect(MusicFormatPanel.classify(badges: 1, panels: [[]]) == .unrecognizedFormat)
        #expect(MusicFormatPanel.classify(badges: 1, panels: [[reading], [reading]]) == .unrecognizedFormat)
        #expect(MusicFormatPanel.classify(badges: 1, panels: [[reading, reading]]) == .unrecognizedFormat)
        #expect(MusicFormatPanel.classify(badges: 1, panels: [[reading]]) == .reading(reading))
    }

    @Test func catalogProbeKeepsUnreportedTrackRateSeparateFromThePanel() throws {
        let result = try MusicObserver.probePlayingFormat(
            trackID: { "same-track" }, trackRate: { 0 },
            panel: { .reading(.init(rate: 44_100, bitDepth: nil)) }, stillPlaying: { true }
        )
        #expect(result.trackProperty?.status == "notReported")
        #expect(result.trackProperty?.rateHz == nil)
        #expect(result.losslessPanel?.rateHz == 44_100)
        #expect(result.losslessPanel?.bitDepth == nil)
        #expect(result.losslessPanel?.freshness == "notEstablished")
    }

    @Test func catalogProbeRejectsEvidenceTakenAcrossATrackChange() {
        var activeTrack = "first"
        #expect(throws: MusicObservationError.self) {
            _ = try MusicObserver.probePlayingFormat(
                trackID: { activeTrack },
                trackRate: { activeTrack = "second"; return 96_000 },
                panel: nil, stillPlaying: { true }
            )
        }
    }

    @Test func freshPanelProbeRequiresClosedThenOpenForTheSameTrack() throws {
        var readings: [MusicFormatPanel.Result] = [
            .noOpenPanel, .noOpenPanel, .reading(.init(rate: 96_000, bitDepth: 24))
        ]
        var time = 0.0
        var ready = false
        let result = try MusicObserver.probeFreshPanel(
            trackID: { "track" }, trackRate: { 44_100 }, panel: { readings.removeFirst() },
            stillPlaying: { true }, now: { time }, sleep: { time += $0 }, onReady: { ready = true }
        )
        #expect(ready)
        #expect(result.trackProperty?.rateHz == 44_100)
        #expect(result.losslessPanel?.rateHz == 96_000)
        #expect(result.losslessPanel?.bitDepth == 24)
        #expect(result.losslessPanel?.freshness == "openedDuringProbe")
    }

    @Test func freshPanelJSONOmitsUnreportedBitDepth() throws {
        var readings: [MusicFormatPanel.Result] = [.noOpenPanel, .reading(.init(rate: 44_100, bitDepth: nil))]
        let result = try MusicObserver.probeFreshPanel(
            trackID: { "track" }, trackRate: { 44_100 }, panel: { readings.removeFirst() },
            stillPlaying: { true }, now: { 0 }, sleep: { _ in }, onReady: {}
        )
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String: Any])
        let panel = try #require(json["losslessPanel"] as? [String: Any])
        #expect(panel["rateHz"] as? Int == 44_100)
        #expect(panel["bitDepth"] == nil)
        #expect(panel["freshness"] as? String == "openedDuringProbe")
    }

    @Test func freshPanelProbeRejectsAnExistingOrUnobservablePanel() {
        for (initial, expected) in [
            (MusicFormatPanel.Result.reading(.init(rate: 96_000, bitDepth: 24)), MusicObserver.FreshPanelError.alreadyOpen),
            (.unrecognizedFormat, .alreadyOpen), (.unavailable, .unavailable), (.accessibilityDenied, .accessibilityDenied),
            (.accessWithheld, .accessWithheld)
        ] {
            var ready = false
            do {
                _ = try MusicObserver.probeFreshPanel(
                    trackID: { "track" }, trackRate: { 96_000 }, panel: { initial },
                    stillPlaying: { true }, now: { 0 }, sleep: { _ in }, onReady: { ready = true }
                )
                Issue.record("The probe accepted an existing or unobservable panel.")
            } catch {
                #expect(error as? MusicObserver.FreshPanelError == expected)
            }
            #expect(!ready)
        }
    }

    @Test func systemSettingsIsOpenedAtThePaneTheMacOSGivesTheAccessIn() {
        func version(_ major: Int, _ minor: Int, _ patch: Int = 0) -> OperatingSystemVersion {
            OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
        }
        // One address, and not the one of the Accessibility list, which does not hold RateCue.
        #expect(MusicFormatPanel.accessSettingsURL.absoluteString
            == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
        for moved in [version(27, 3), version(27, 3, 1), version(27, 4), version(28, 0)] {
            let steps = MusicFormatPanel.accessSteps(for: moved)
            #expect(steps.contains("System & App Protection Override"))
            #expect(steps.contains("choose RateCue"))
            // macOS keeps RateCue among the apps that asked, and may offer it by that name.
            #expect(steps.contains("Recently Requested"))
            #expect(steps.contains("Choose Apps"))
            #expect(steps.contains("add Music"))
            // An entry of an earlier version is in the way, and comes out first.
            let removed = try? #require(steps.range(of: "remove it"))
            let added = try? #require(steps.range(of: "choose RateCue"))
            if let removed, let added { #expect(removed.lowerBound < added.lowerBound) }
        }
        for earlier in [version(15, 0), version(26, 4), version(27, 2, 1)] {
            #expect(!MusicFormatPanel.accessSteps(for: earlier).contains("System & App Protection Override"))
        }
        #expect(MusicFormatPanel.accessMissingMenuTitle.hasPrefix("⚠ "))
        #expect(MusicFormatPanel.accessMissingMenuTitle.hasSuffix("…"))
    }

    @Test func panelPermissionGuidanceNamesTheSettingsLocationOfTheMacOSItRunsOn() {
        func guidance(_ major: Int, _ minor: Int, _ patch: Int = 0) -> String {
            MusicFormatPanel.accessibilityGuidance(
                for: OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
            )
        }
        for earlier in [guidance(26, 4), guidance(27, 0), guidance(27, 2, 1)] {
            #expect(earlier.contains("Device Control and Data Access"))
            #expect(earlier.contains("Accessibility"))
            #expect(!earlier.contains("System & App Protection Override"))
        }
        // macOS 27.3 lists RateCue elsewhere and gives it Music to control. A later major version counts as moved too.
        for moved in [guidance(27, 3), guidance(27, 4, 1), guidance(28, 0)] {
            #expect(moved.contains("System & App Protection Override"))
            #expect(moved.contains("Choose Apps"))
            #expect(moved.contains("add Music"))
            #expect(!moved.contains("Device Control and Data Access"))
        }
        // The error a panel check gives carries the text for the Mac it runs on.
        let error = MusicObserver.FreshPanelError.accessibilityDenied.errorDescription
        #expect(error?.hasPrefix(MusicFormatPanel.accessibilityGuidance) == true)
    }

    @Test func withheldAccessTextNamesTheQuestionOnlyWhereMacOSAsksIt() throws {
        func version(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
            OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
        }
        for perApp in [version(27, 3), version(27, 4), version(28, 0)] {
            let summary = MusicFormatPanel.accessWithheldSummary(for: perApp)
            #expect(summary.contains("has not let RateCue reach Music"))
            #expect(summary.contains("waiting for your answer"))
            let guidance = MusicFormatPanel.accessWithheldGuidance(for: perApp)
            #expect(guidance.contains("reports Accessibility access as enabled"))
            #expect(guidance.contains("Allow Until Tomorrow"))
            #expect(guidance.contains("System & App Protection Override"))
            #expect(guidance.contains("from Ask First to Always"))
            #expect(!guidance.contains("Device Control and Data Access"))
            #expect(MusicFormatPanel.accessEnabledNote(for: perApp).contains("Ask First"))
        }
        // Earlier macOS asks no such question. The same error there is a refusal with no prompt to answer.
        for earlier in [version(15, 0), version(26, 4), version(27, 2)] {
            let summary = MusicFormatPanel.accessWithheldSummary(for: earlier)
            #expect(summary.contains("-25211"))
            #expect(!summary.contains("question"))
            let guidance = MusicFormatPanel.accessWithheldGuidance(for: earlier)
            #expect(guidance.contains("reports Accessibility access as enabled"))
            #expect(guidance.contains("Device Control and Data Access"))
            #expect(!guidance.contains("Ask First"))
            #expect(!guidance.contains("System & App Protection Override"))
            #expect(MusicFormatPanel.accessEnabledNote(for: earlier).isEmpty)
        }
        // The session log and the menu get the one-line text; a panel check's error gets the steps.
        #expect(MusicFormatPanel.AutomaticError.accessWithheld.errorDescription == MusicFormatPanel.accessWithheldSummary)
        let error = MusicObserver.FreshPanelError.accessWithheld.errorDescription
        #expect(error?.hasPrefix(MusicFormatPanel.accessWithheldGuidance) == true)

        // A probe names it apart from a missing permission and from a view it could not read.
        let probe = try MusicObserver.probePlayingFormat(
            trackID: { "track" }, trackRate: { 44_100 }, panel: { .accessWithheld }, stillPlaying: { true }
        )
        #expect(probe.losslessPanel?.status == "accessWithheld")
    }

    @Test func freshPanelProbeRejectsATrackChangeDuringThePanelRead() {
        var track = "before"
        var reads = 0
        #expect(throws: MusicObservationError.self) {
            _ = try MusicObserver.probeFreshPanel(
                trackID: { track }, trackRate: { 96_000 }, panel: {
                    reads += 1
                    if reads == 1 { return .noOpenPanel }
                    track = "after"
                    return .reading(.init(rate: 96_000, bitDepth: 24))
                }, stillPlaying: { true }, now: { 0 }, sleep: { _ in }, onReady: {}
            )
        }
    }

    @Test func freshPanelProbeRejectsAnUnexpectedTrackBeforeReadingThePanel() {
        var panelRead = false
        #expect(throws: MusicObservationError.self) {
            _ = try MusicObserver.probeFreshPanel(
                trackID: { "new" }, trackRate: { 96_000 }, panel: { panelRead = true; return .noOpenPanel },
                stillPlaying: { true }, now: { 0 }, sleep: { _ in }, onReady: {}, expectedTrackID: "old"
            )
        }
        #expect(!panelRead)
    }

    @Test func openPanelReadingRequiresTheSamePlayingTrackBeforeAndAfter() throws {
        let expected = MusicFormatPanel.Result.reading(.init(rate: 44_100, bitDepth: 24))
        let result = try MusicObserver.readOpenPanel(
            expectedTrackID: "track", trackID: { "track" }, stillPlaying: { true }, panel: { expected }
        )
        #expect(result == expected)
        var current = "track"
        #expect(throws: MusicObservationError.self) {
            _ = try MusicObserver.readOpenPanel(
                expectedTrackID: "track", trackID: { current }, stillPlaying: { true },
                panel: { current = "other"; return expected }
            )
        }
    }

    @Test func freshPanelProbeRejectsAnAmbiguousPanelAfterOpening() {
        var readings: [MusicFormatPanel.Result] = [.noOpenPanel, .unrecognizedFormat]
        do {
            _ = try MusicObserver.probeFreshPanel(
                trackID: { "track" }, trackRate: { 96_000 }, panel: { readings.removeFirst() },
                stillPlaying: { true }, now: { 0 }, sleep: { _ in }, onReady: {}
            )
            Issue.record("The probe accepted an ambiguous opened panel.")
        } catch {
            #expect(error as? MusicObserver.FreshPanelError == .unrecognizedFormat)
        }
    }

    @Test func freshPanelProbeTimesOutWithoutGuessingDepth() {
        var time = 0.0
        do {
            _ = try MusicObserver.probeFreshPanel(
                trackID: { "track" }, trackRate: { 96_000 }, panel: { .noOpenPanel },
                stillPlaying: { true }, now: { time }, sleep: { time += $0 }, onReady: {}, timeout: 0.4
            )
            Issue.record("The probe succeeded without an opened panel.")
        } catch {
            #expect(error as? MusicObserver.FreshPanelError == .timedOut)
        }
    }

    @Test func musicTransportWaitsForPlayAndMakesPauseIdempotent() throws {
        var states: [Playback.State] = [.paused, .paused, .playing]
        var commands = 0
        var time = 0.0
        let play = try MusicObserver.runTransport(.play, read: {
            .init(state: states.removeFirst())
        }, send: { commands += 1 }, now: { time }, sleep: { time += $0 })
        #expect(play.confirmed && play.commandSent)
        #expect(play.playbackState == "playing")
        let pause = try MusicObserver.runTransport(.pause, read: { .init(state: .paused) }, send: {
            commands += 1
        }, now: { time }, sleep: { time += $0 })
        #expect(pause.confirmed && !pause.commandSent)
        #expect(commands == 1)
    }

    @Test func musicTransportConfirmsNextOnlyWhenAnotherTrackAppears() throws {
        let before = MusicObserver.TransportSnapshot(state: .playing, trackID: "first")
        var trackIDs: [String?] = ["first", nil, "first", "second"]
        var commands = 0
        var time = 0.0
        let next = try MusicObserver.runTransport(.next, read: {
            .init(state: .playing, trackID: trackIDs.removeFirst())
        }, send: { commands += 1 }, now: { time }, sleep: { time += $0 })
        #expect(next.confirmed && next.trackChanged == true)
        #expect(trackIDs.isEmpty)

        let unchanged = try MusicObserver.runTransport(.next, read: { before }, send: {
            commands += 1
        }, now: { time }, sleep: { time += $0 })
        #expect(!unchanged.confirmed && unchanged.trackChanged == false)
        #expect(commands == 2)
    }

    @Test(arguments: [44_100, 48_000, 88_200, 96_000, 176_400, 192_000])
    func readsAuthorizedALACFixtureWithKnownRateAndDepth(rate: Int) throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ratecue-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        for depth in rate == 44_100 ? [16, 24] : [24] {
            let encoded = try QualificationFixtures.writePair(to: folder, rate: rate, depth: depth, frames: 512)
            let reference = encoded.deletingPathExtension().appendingPathExtension("wav")
            #expect(LocalRendition.inspect(url: encoded, in: folder, reportedRate: rate) == .success(Format(rate: rate, depth: depth)))
            #expect(LocalRendition.inspect(url: encoded, in: folder, reportedRate: rate + 1) == .failure(.rateMismatch))
            #expect(LocalRendition.inspect(url: encoded, in: folder, reportedRate: nil) == .failure(.missingMusicRate))
            let comparison = try PCMComparison.compare(reference: reference, candidate: encoded)
            #expect(comparison.verdict == .identical)
            #expect(comparison.referenceFrames == 512)
        }
    }

    @Test func aKitMadeBeforeTheRenameStillServesATrial() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ratecue-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        for folder in ["ALAC", "PCM"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        func trialFile() -> String {
            QualificationFixtures.trialFiles(in: root, rate: 96_000, depth: 24).alac.lastPathComponent
        }
        // A new kit's files carry the current name, and that is what an empty kit is searched for.
        let current = QualificationFixtures.fixtureName(rate: 96_000, depth: 24)
        #expect(current == "RateCue-96000Hz-24bit")
        #expect(trialFile() == current + ".m4a")
        // A kit made by an earlier build: its files are found under the earlier name.
        let earlier = QualificationFixtures.earlierFixtureName(rate: 96_000, depth: 24)
        #expect(earlier != current)
        try Data().write(to: root.appendingPathComponent("ALAC/\(earlier).m4a"))
        let found = QualificationFixtures.trialFiles(in: root, rate: 96_000, depth: 24)
        #expect(found.alac.lastPathComponent == earlier + ".m4a")
        #expect(found.reference.lastPathComponent == earlier + ".wav")
        // A kit with both: the current name is used.
        try Data().write(to: root.appendingPathComponent("ALAC/\(current).m4a"))
        #expect(trialFile() == current + ".m4a")
    }

    @Test func comparesFullReferenceWindowAndReportsFirstChangedSample() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ratecue-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let encoded = try QualificationFixtures.writePair(to: folder, rate: 44_100, depth: 16, frames: 512)
        let reference = encoded.deletingPathExtension().appendingPathExtension("wav")
        let capture = folder.appendingPathComponent("capture.wav")
        let pcm = try Data(contentsOf: reference)
        let lead = 3
        let trailer = 4
        let stereoFrameSize = 4
        let headerSize = 44
        var recording = Data(pcm.prefix(headerSize))
        recording.append(Data(repeating: 0, count: lead * stereoFrameSize))
        recording.append(contentsOf: pcm.dropFirst(headerSize))
        recording.append(Data(repeating: 0, count: trailer * stereoFrameSize))
        func writeSize(at offset: Int, _ value: Int) {
            var little = UInt32(value).littleEndian
            withUnsafeBytes(of: &little) { recording.replaceSubrange(offset..<(offset + 4), with: $0) }
        }
        writeSize(at: 4, recording.count - 8)
        writeSize(at: 40, recording.count - headerSize)
        try recording.write(to: capture)
        #expect(try PCMComparison.compare(reference: reference, candidate: capture).verdict == .differentLength)
        #expect(try PCMComparison.compare(reference: reference, candidate: capture, offset: Int64(lead)).verdict == .identical)
        #expect(try PCMComparison.compare(reference: reference, candidate: capture, offset: Int64(lead + trailer + 1)).verdict == .differentLength)
        let changedFrame = 110
        recording[headerSize + (lead + changedFrame) * stereoFrameSize + 2] ^= 1
        try recording.write(to: capture)
        let comparison = try PCMComparison.compare(reference: reference, candidate: capture, offset: Int64(lead))
        #expect(comparison.verdict == .differentSample(frame: Int64(changedFrame), channel: 2))
    }

    @Test func acceptsZeroPaddedCaptureButDoesNotAuthorizeNeighboringFiles() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ratecue-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let encoded = try QualificationFixtures.writePair(to: folder, rate: 44_100, depth: 16, frames: 512)
        let reference = encoded.deletingPathExtension().appendingPathExtension("wav")
        let padded = folder.appendingPathComponent("padded.wav")
        let conversion = Process()
        conversion.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        conversion.arguments = ["-f", "WAVE", "-d", "LEI32", reference.path, padded.path]
        try conversion.run()
        conversion.waitUntilExit()
        try #require(conversion.terminationStatus == 0)
        let comparison = try PCMComparison.compare(reference: reference, candidate: padded)
        #expect(comparison.verdict == .identical)
        #expect(comparison.candidateBitDepth == 32)
        #expect(LocalRendition.inspect(url: encoded, in: encoded, reportedRate: 44_100) == .success(Format(rate: 44_100, depth: 16)))
        #expect(LocalRendition.inspect(url: padded, in: encoded, reportedRate: 44_100) == .failure(.outsideApprovedFolder))
    }

    @Test func rejectsSymlinksThatLeaveAuthorizedFixtureFolder() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ratecue-test-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("approved", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let outside = try QualificationFixtures.writePair(to: root, rate: 44_100, depth: 16, frames: 512)
        let inside = folder.appendingPathComponent("linked.m4a")
        try fm.createSymbolicLink(at: inside, withDestinationURL: outside)
        #expect(LocalRendition.inspect(url: inside, in: folder, reportedRate: 44_100) == .failure(.outsideApprovedFolder))
    }

    @Test func cliConfigurationRejectsAmbiguousDevicesAndMalformedEdits() throws {
        let first = output(uid: "first", id: 17)
        let second = output(uid: "second", id: 19)
        #expect(throws: (any Error).self) {
            try RateCueCLI.configurationEdits(["--device", "Test DAC"], devices: { [first, second] })
        }
        #expect(try RateCueCLI.resolveDevice("second", in: [first, second]).objectID == 19)
        for options in [
            ["--show-rate", "off", "--show-rate", "on"],
            ["--auto-switch", "yes"],
            ["--developer-mode", "yes"],
            ["--midi-setup-switcher", "yes"],
            ["--local-audio", "/does-not-exist", "--clear-local-audio"]
        ] {
            #expect(throws: (any Error).self) {
                try RateCueCLI.configurationEdits(options, devices: { [] })
            }
        }
    }

    @Test func sharedPreferencesPreserveLegacyScopeAndSeeExternalChanges() throws {
        let domain = try TestDomain()
        defer { domain.remove() }
        let legacy = try #require(UserDefaults(suiteName: domain.name))
        let store = SettingsStore(domain: domain.name)
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        legacy.set(folder, forKey: "approvedFolder")
        #expect(try store.read().authorizedAudio?.path == folder.path)

        let edits = try RateCueCLI.configurationEdits(
            ["--device", "Test DAC", "--show-rate", "off", "--clear-local-audio",
             "--developer-mode", "on", "--midi-setup-switcher", "on"],
                                                   devices: { [output(uid: "first", id: 17)] })
        try store.apply(edits)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["write", domain.name, "showDepth", "-bool", "false"]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        let updated = try store.read()
        #expect(updated.preferredOutputUID == "first")
        #expect(updated.showSampleRate == false)
        #expect(updated.showBitDepth == false)
        #expect(updated.developerMode == true)
        #expect(updated.midiSetupSwitcher == true)
        #expect(updated.authorizedAudio == nil)
    }

    @Test func streamWatchDeveloperReadsTypedStatusAndControlsLaunchAgents() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("streamwatch-developer-\(UUID().uuidString)",
                                                                isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let streamwatch = home.appendingPathComponent("streamwatch")
        let launchAgents = home.appendingPathComponent("Library/LaunchAgents")
        try fm.createDirectory(at: streamwatch, withIntermediateDirectories: true)
        try fm.createDirectory(at: launchAgents, withIntermediateDirectories: true)
        try """
        LLM_BASE_URL=http://model-host.local:8080/v1
        LLM_MODEL=streamwatch-test-model
        AGENT_DB=\(streamwatch.appendingPathComponent("agent.db").path)
        REPORT_PATH=\(streamwatch.appendingPathComponent("report.md").path)
        """.write(to: streamwatch.appendingPathComponent("agent.env"), atomically: true, encoding: .utf8)
        fm.createFile(atPath: launchAgents.appendingPathComponent("com.streamwatch.collector.plist").path, contents: Data())
        fm.createFile(atPath: launchAgents.appendingPathComponent("com.streamwatch.agent.plist").path, contents: Data())
        fm.createFile(atPath: streamwatch.appendingPathComponent("streamwatch.db").path, contents: Data())
        fm.createFile(atPath: streamwatch.appendingPathComponent("agent.db").path, contents: Data())
        fm.createFile(atPath: streamwatch.appendingPathComponent("report.md").path, contents: Data())

        let runner = StreamWatchTestRunner()
        let developer = StreamWatchDeveloper(homeDirectory: home, userID: 501, runner: runner.run)
        let snapshot = developer.snapshot(checkLLM: true)
        #expect(snapshot.collector.installed)
        #expect(snapshot.collector.running)
        #expect(snapshot.collector.pid == 41)
        #expect(snapshot.agent.installed)
        #expect(!snapshot.agent.running)
        #expect(snapshot.llm.configured)
        #expect(snapshot.llm.reachable)
        #expect(snapshot.llm.modelAvailable)
        #expect(snapshot.llm.model == "streamwatch-test-model")
        #expect(snapshot.observationCount == 12)
        #expect(snapshot.cycleCount == 4)
        #expect(snapshot.findingCount == 3)
        #expect(snapshot.reportAvailable)

        _ = try developer.control(service: .agent, command: .start)
        #expect(runner.commands.contains([
            "/bin/launchctl", "bootstrap", "gui/501",
            launchAgents.appendingPathComponent("com.streamwatch.agent.plist").path
        ]))
    }

    @Test func aPanelReadingDoesNotMoveTheDeviceAwayFromTheDecoderReport() {
        // Dec 8, 2026: a stream labelled 16-bit that the decoder reported at 32-bit. The device was set to
        // 32-bit from the report and, two seconds later, to 16-bit from the panel, which shows the label.
        let report = Format(rate: 44_100, depth: 32)
        let panel = Format(rate: 44_100, depth: 16)
        #expect(!MIDISetupEvidenceSource.panel.maySwitch(to: panel, decoderReport: report))
        // A panel that agrees with the report, or a track the decoder has not reported, is as before.
        #expect(MIDISetupEvidenceSource.panel.maySwitch(to: report, decoderReport: report))
        #expect(MIDISetupEvidenceSource.panel.maySwitch(to: panel, decoderReport: nil))
        // A lossy report has no depth, and a panel that names one disagrees with it.
        #expect(!MIDISetupEvidenceSource.panel.maySwitch(to: panel, decoderReport: Format(rate: 44_100)))
        // The rule is about the panel alone.
        #expect(MIDISetupEvidenceSource.decoder.maySwitch(to: report, decoderReport: panel))
        #expect(MIDISetupEvidenceSource.prebuffer.maySwitch(to: panel, decoderReport: report))
    }

    @Test func midiSetupSwitcherUsesOnlyDeadlineBoundCurrentTrackRates() throws {
        let dac = OutputDevice(
            objectID: 17, uid: "dac", name: "DAC", transport: kAudioDeviceTransportTypeUSB,
            nominalRate: 44_100, availableRates: [44_100...192_000], isRateSettable: true
        )
        let candidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: "current", rate: 96_000, source: .decoder,
            playbackBoundary: 100, observedAt: 101, endpoint: dac.endpoint
        )
        let ready = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, playing: true, routeConfirmed: true,
            device: dac, now: 101.2
        )
        #expect(ready.reason == .ready)
        #expect(ready.request?.deadline == candidate.deadline)
        let panelCandidate = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: "current", rate: 96_000, source: .panel,
            playbackBoundary: 100, observedAt: 102, endpoint: dac.endpoint
        )
        #expect(panelCandidate.deadline == 102.5)
        #expect(MIDISetupSwitcher.decide(
            candidate: candidate, enabled: false, playing: true, routeConfirmed: true,
            device: dac, now: 101.2
        ).reason == .disabled)
        #expect(MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, playing: true, routeConfirmed: false,
            device: dac, now: 101.2
        ).reason == .routeUnconfirmed)
        let builtIn = OutputDevice(
            objectID: 18, uid: "built-in", name: "Built-in", transport: kAudioDeviceTransportTypeBuiltIn,
            nominalRate: 44_100, availableRates: [44_100...192_000], isRateSettable: true
        )
        #expect(MIDISetupSwitcher.decide(
            candidate: MIDISetupSwitchCandidate(
                epoch: epoch, trackID: "current", rate: 96_000, source: .decoder,
                playbackBoundary: 100, observedAt: 101, endpoint: builtIn.endpoint
            ),
            enabled: true, playing: true, routeConfirmed: true, device: builtIn, now: 101.2
        ).reason == .unsupportedDevice)

        let alignedDevice = OutputDevice(
            objectID: 17, uid: "dac", name: "DAC", transport: kAudioDeviceTransportTypeUSB,
            nominalRate: 96_000, availableRates: [44_100...192_000], isRateSettable: true
        )
        let aligned = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, playing: true, routeConfirmed: true,
            device: alignedDevice, now: 101.2
        )
        #expect(aligned.reason == .alreadyAligned)
        #expect(!aligned.shouldWrite)

        let late = MIDISetupSwitcher.decide(
            candidate: candidate, enabled: true, playing: true, routeConfirmed: true,
            device: dac, now: candidate.deadline + 0.01
        )
        #expect(late.reason == .tooLate)
        #expect(!late.shouldWrite)

        let request = try #require(ready.request)
        let playback = Playback(
            state: .playing, trackID: "current", position: 1, file: nil, reportedRate: 96_000
        )
        let sample = PlaybackSample(
            outputs: [alignedDevice], playback: playback, format: nil, route: [17],
            message: "catalog playback", at: 102
        )
        var writes = 0
        var clock = 101.2
        var settings = RateCueSettings()
        settings.preferredOutputUID = "dac"
        settings.midiSetupSwitcher = true
        let outcome = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate, device: dac, musicPID: 1234,
            settings: settings, observe: { sample },
            write: { _, _, _ in writes += 1; return noErr },
            read: { _ in RateReadback(rate: 96_000, at: clock) },
            now: { clock },
            sleep: { clock += $0 },
            stillEnabled: { true }
        )
        #expect(writes == 1)
        let submitted = if case .submitted = outcome.disposition { true } else { false }
        #expect(submitted)
        #expect(outcome.readback?.rate == 96_000)
        #expect(outcome.warning == nil)

        var cancelledWrites = 0
        let changedPlayback = Playback(
            state: .playing, trackID: "next", position: 0, file: nil, reportedRate: 96_000
        )
        let changedSample = PlaybackSample(
            outputs: [alignedDevice], playback: changedPlayback, format: nil, route: [17],
            message: "catalog playback changed", at: 102
        )
        let changed = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate, device: dac, musicPID: 1234,
            settings: settings, observe: { changedSample },
            write: { _, _, _ in cancelledWrites += 1; return noErr },
            read: { _ in RateReadback(rate: 96_000, at: clock) }, now: { clock }, sleep: { _ in },
            stillEnabled: { true }
        )
        #expect(cancelledWrites == 0)
        #expect(changed.disposition == .failed)

        // A change of format inside a confirmed item: Music's track rate may still read what it did. The
        // write goes ahead while it reads that or the new rate, and not when it reads anything else.
        let followed = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: "current", rate: 96_000, source: .decoder,
            playbackBoundary: 100, observedAt: 101, endpoint: dac.endpoint, trackRate: 48_000
        )
        #expect(followed.trackRate == 48_000)
        #expect(candidate.trackRate == nil)
        #expect(MIDISetupSwitchCandidate(
            epoch: epoch, trackID: "current", rate: 96_000, source: .decoder,
            playbackBoundary: 100, observedAt: 101, endpoint: dac.endpoint, trackRate: 96_000
        ).trackRate == nil)
        func followedWrites(musicRate: Int, candidate: MIDISetupSwitchCandidate) -> Int {
            var writes = 0
            let stale = PlaybackSample(
                outputs: [alignedDevice],
                playback: Playback(state: .playing, trackID: "current", position: 9, file: nil, reportedRate: musicRate),
                format: nil, route: [17], message: "catalog playback", at: 102
            )
            _ = MIDISetupSwitcher.applyForTesting(
                request, candidate: candidate, device: dac, musicPID: 1234,
                settings: settings, observe: { stale },
                write: { _, _, _ in writes += 1; return noErr },
                read: { _ in RateReadback(rate: 96_000, at: clock) }, now: { clock }, sleep: { _ in },
                stillEnabled: { true }
            )
            return writes
        }
        clock = 101.2
        #expect(followedWrites(musicRate: 48_000, candidate: followed) == 1)
        #expect(followedWrites(musicRate: 96_000, candidate: followed) == 1)
        #expect(followedWrites(musicRate: 44_100, candidate: followed) == 0)
        #expect(followedWrites(musicRate: 48_000, candidate: candidate) == 0)

        let disabled = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate, device: dac, musicPID: 1234,
            settings: settings, observe: { sample },
            write: { _, _, _ in cancelledWrites += 1; return noErr },
            read: { _ in RateReadback(rate: 96_000, at: clock) }, now: { clock }, sleep: { _ in },
            stillEnabled: { false }
        )
        #expect(cancelledWrites == 0)
        #expect(disabled.warning?.contains("settings changed") == true)

        clock = candidate.deadline
        let expired = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate, device: dac, musicPID: 1234,
            settings: settings, observe: { sample },
            write: { _, _, _ in cancelledWrites += 1; return noErr },
            read: { _ in RateReadback(rate: 96_000, at: clock) }, now: { clock }, sleep: { _ in },
            stillEnabled: { true }
        )
        #expect(cancelledWrites == 0)
        #expect(expired.warning?.contains("deadline expired") == true)

        clock = 101.2
        var observations = 0
        var continuityWrites = 0
        let continuityTooLate = PlaybackSample(
            outputs: [alignedDevice], playback: playback, format: nil, route: [17],
            message: "catalog playback", at: 104
        )
        let missedContinuity = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate, device: dac, musicPID: 1234,
            settings: settings,
            observe: {
                observations += 1
                if observations == 1 { return sample }
                clock = 104
                return continuityTooLate
            },
            write: { _, _, _ in continuityWrites += 1; return noErr },
            read: { _ in RateReadback(rate: 96_000, at: clock) }, now: { clock }, sleep: { _ in },
            stillEnabled: { true }
        )
        #expect(continuityWrites == 1)
        #expect(missedContinuity.warning?.contains("continuity") == true)
    }

    private static func dac(
        rate: Int = 44_100, depth: Int? = 16, depths: [Int] = [16, 24, 32], mixable: Bool = true,
        settable: Bool = true
    ) -> OutputDevice {
        let rates = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        return OutputDevice(
            objectID: 17, uid: "dac", name: "DAC", transport: kAudioDeviceTransportTypeUSB,
            nominalRate: rate, availableRates: rates.map { Double($0)...Double($0) }, isRateSettable: true,
            outputStream: 18,
            physicalFormat: depth.map { PhysicalFormat(rate: rate, bitDepth: $0, isMixable: mixable) },
            // A USB DAC lists every depth twice: once for shared use and once for exclusive use.
            physicalFormats: rates.flatMap { rate in
                [true, false].flatMap { mixable in
                    depths.map { PhysicalFormatOption(rate: rate, bitDepth: $0, isMixable: mixable) }
                }
            },
            isPhysicalFormatSettable: settable
        )
    }

    @Test func physicalFormatPlanKeepsSamplesIntactAndTheStreamsMixingMode() throws {
        let device = Self.dac()
        #expect(device.bitDepths(at: 96_000) == [16, 24, 32])
        let exact = try #require(device.physicalFormatPlan(rate: 96_000, sourceDepth: 24))
        #expect(exact.bitDepth == 24)
        #expect(exact.matchesSourceDepth)
        #expect(exact.option.isMixable)
        #expect(exact.option.supports(96_000))

        // A 16-bit track on a DAC without a 16-bit mode is carried unchanged in the narrowest wider one.
        let padded = try #require(Self.dac(depth: 24, depths: [24, 32]).physicalFormatPlan(rate: 44_100, sourceDepth: 16))
        #expect(padded.bitDepth == 24)
        #expect(!padded.matchesSourceDepth)

        // A 24-bit track on a 16-bit-only DAC cannot be carried intact; the widest mode is the best offered.
        let narrow = try #require(Self.dac(depths: [16]).physicalFormatPlan(rate: 44_100, sourceDepth: 24))
        #expect(narrow.bitDepth == 16)
        #expect(!narrow.matchesSourceDepth)

        // The exclusive-use entries are chosen only for a stream that is already in that mode.
        let exclusive = try #require(Self.dac(mixable: false).physicalFormatPlan(rate: 48_000, sourceDepth: 24))
        #expect(!exclusive.option.isMixable)

        #expect(Self.dac(settable: false).physicalFormatPlan(rate: 96_000, sourceDepth: 24) == nil)
        #expect(Self.dac(depth: nil).physicalFormatPlan(rate: 96_000, sourceDepth: 24) == nil)
        #expect(device.physicalFormatPlan(rate: 32_000, sourceDepth: 24) == nil)
        #expect(device.physicalFormatPlan(rate: 96_000, sourceDepth: 0) == nil)
        let legacy = OutputDevice(
            objectID: 17, uid: "dac", name: "DAC", transport: kAudioDeviceTransportTypeUSB,
            nominalRate: 44_100, availableRates: [44_100...192_000], isRateSettable: true
        )
        #expect(legacy.physicalFormatPlan(rate: 96_000, sourceDepth: 24) == nil)
        #expect(legacy.bitDepths(at: 96_000).isEmpty)
    }

    @Test func midiSetupSwitcherMatchesBitDepthThroughThePhysicalFormat() throws {
        func candidate(rate: Int, depth: Int?) -> MIDISetupSwitchCandidate {
            MIDISetupSwitchCandidate(
                epoch: epoch, trackID: "current", rate: rate, depth: depth, source: .decoder,
                playbackBoundary: 100, observedAt: 100.1, endpoint: Self.dac().endpoint
            )
        }
        func decide(
            _ candidate: MIDISetupSwitchCandidate, device: OutputDevice, matchBitDepth: Bool = true
        ) -> MIDISetupSwitchDecision {
            MIDISetupSwitcher.decide(
                candidate: candidate, enabled: true, matchBitDepth: matchBitDepth, playing: true,
                routeConfirmed: true, device: device, now: 100.2
            )
        }
        // A new rate and depth are one write of one advertised format.
        let both = decide(candidate(rate: 96_000, depth: 24), device: Self.dac())
        #expect(both.reason == .ready)
        #expect(both.request?.rate == 96_000)
        #expect(both.request?.depth == 24)
        #expect(both.request?.summary == "96 kHz / 24-bit")

        // The same rate at another depth is no longer "already aligned".
        let depthOnly = decide(candidate(rate: 44_100, depth: 24), device: Self.dac())
        #expect(depthOnly.reason == .ready)
        #expect(depthOnly.request?.depth == 24)
        #expect(decide(candidate(rate: 44_100, depth: 16), device: Self.dac()).reason == .alreadyAligned)
        #expect(decide(candidate(rate: 44_100, depth: 24), device: Self.dac(depth: 24)).reason == .alreadyAligned)

        // With depth matching off, without a source depth, or on a stream that cannot take one, only the rate is managed.
        #expect(decide(candidate(rate: 44_100, depth: 24), device: Self.dac(), matchBitDepth: false).reason == .alreadyAligned)
        let rateOnly = decide(candidate(rate: 96_000, depth: 24), device: Self.dac(), matchBitDepth: false)
        #expect(rateOnly.reason == .ready)
        #expect(rateOnly.request?.format == nil)
        #expect(rateOnly.request?.summary == "96 kHz")
        #expect(decide(candidate(rate: 44_100, depth: nil), device: Self.dac()).reason == .alreadyAligned)
        #expect(decide(candidate(rate: 96_000, depth: nil), device: Self.dac()).request?.format == nil)
        #expect(decide(candidate(rate: 44_100, depth: 24), device: Self.dac(settable: false)).reason == .alreadyAligned)

        // A 16-bit track on a 24/32-bit DAC already sitting at 24 bits needs no write.
        #expect(decide(candidate(rate: 44_100, depth: 16), device: Self.dac(depth: 24, depths: [24, 32])).reason == .alreadyAligned)

        // Readback must show the requested depth as well as the rate.
        let request = try #require(depthOnly.request)
        let playback = Playback(state: .playing, trackID: "current", position: 1, file: nil, reportedRate: 44_100)
        func sample(_ device: OutputDevice, at: TimeInterval) -> PlaybackSample {
            PlaybackSample(outputs: [device], playback: playback, format: nil, route: [17], message: "catalog", at: at)
        }
        var settings = RateCueSettings()
        settings.preferredOutputUID = "dac"
        settings.midiSetupSwitcher = true
        var clock = 100.2
        var written: [MIDISetupSwitchRequest] = []
        let confirmed = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate(rate: 44_100, depth: 24), device: Self.dac(), musicPID: 1,
            settings: settings, observe: { sample(Self.dac(depth: 24), at: clock) },
            write: { request, _, _ in written.append(request); return noErr },
            read: { _ in RateReadback(rate: 44_100, at: clock, depth: 24) },
            now: { clock }, sleep: { clock += $0 }, stillEnabled: { true }
        )
        #expect(written == [request])
        #expect(confirmed.warning == nil)
        #expect(confirmed.readback?.depth == 24)
        #expect(confirmed.verifiedSample != nil)

        clock = 100.2
        let unconfirmed = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate(rate: 44_100, depth: 24), device: Self.dac(), musicPID: 1,
            settings: settings, observe: { sample(Self.dac(), at: clock) },
            write: { _, _, _ in noErr },
            read: { _ in RateReadback(rate: 44_100, at: clock, depth: 16) },
            now: { clock }, sleep: { clock += $0 }, stillEnabled: { true }
        )
        #expect(unconfirmed.warning?.contains("not confirmed") == true)
        #expect(unconfirmed.verifiedSample == nil)

        // The device reaching the rate but falling back to another depth afterwards is not continuity.
        clock = 100.2
        let drifted = MIDISetupSwitcher.applyForTesting(
            request, candidate: candidate(rate: 44_100, depth: 24), device: Self.dac(), musicPID: 1,
            settings: settings, observe: { sample(Self.dac(depth: 16), at: clock) },
            write: { _, _, _ in noErr },
            read: { _ in RateReadback(rate: 44_100, at: clock, depth: 24) },
            now: { clock }, sleep: { clock += $0 }, stillEnabled: { true }
        )
        #expect(drifted.warning?.contains("changed after readback") == true)
    }

    @Test func predictedWriteIsDecidedOnTheSampleInHandWhenItIsDue() {
        // A sample taken at 1 000.00 s that took 140 ms to collect, as on hardware.
        func plan(wake: TimeInterval, cost: TimeInterval = 0.14) -> PredictiveSwitchApproach {
            PredictiveSwitchApproach.plan(wake: wake, sampleAt: 1_000, sampleCost: cost)
        }
        func isSample(_ approach: PredictiveSwitchApproach, by expected: TimeInterval) -> Bool {
            if case let .sample(by) = approach { return abs(by - expected) < 0.001 }
            return false
        }
        // The write is due while the sample is still fresh: decide then, without reading Music again.
        #expect(plan(wake: 1_000.2) == .decide(at: 1_000.2))
        #expect(plan(wake: 1_000.44) == .decide(at: 1_000.44))
        // The sample would be too old by then, so another is begun in time to be in hand 30 ms before
        // the write is due. That one is then fresh enough to decide on.
        #expect(isSample(plan(wake: 1_000.6), by: 1_000.43))
        #expect(PredictiveSwitchApproach.plan(wake: 1_000.6, sampleAt: 1_000.43, sampleCost: 0.14)
            == .decide(at: 1_000.6))
        // The decision itself still accepts a sample of that age.
        #expect(PredictiveSwitchApproach.maximumDecisionSampleAge < PredictiveSwitchTiming.maximumSampleAge)
        // A sample time that is wildly off does not move the next one out of reach.
        #expect(isSample(plan(wake: 1_010, cost: 5), by: 1_009.67))
        #expect(isSample(plan(wake: 1_010, cost: 0), by: 1_009.92))
    }

    @Test func predictedSwitchIsTimedFromTheRemainingTrackAndWrittenBeforeTheNextTrackShows() throws {
        // 12 s remain at the sample; with a 300 ms lead the write is due 11.7 s later.
        func timing(now: TimeInterval, lead: TimeInterval = 0.3, prebufferAge: TimeInterval = 15) -> PredictiveSwitchTiming {
            PredictiveSwitchTiming.evaluate(
                sampleAt: now - 0.05, position: 188 + (now - 0.05 - 1_000), finish: 200,
                prebufferAge: prebufferAge, lead: lead, now: now
            )
        }
        guard case let .wait(until) = timing(now: 1_000.05) else {
            Issue.record("A boundary 12 s away is not due yet")
            return
        }
        #expect(abs(until - 1_011.68) < 0.001)
        func isWait(_ timing: PredictiveSwitchTiming, until expected: TimeInterval) -> Bool {
            if case let .wait(until) = timing { return abs(until - expected) < 0.001 }
            return false
        }
        func isFire(_ timing: PredictiveSwitchTiming, boundary expected: TimeInterval) -> Bool {
            if case let .fire(boundary) = timing { return abs(boundary - expected) < 0.001 }
            return false
        }
        #expect(isWait(timing(now: 1_011.5), until: 1_011.68))
        #expect(isFire(timing(now: 1_011.67), boundary: 1_012))
        #expect(isFire(timing(now: 1_012.2), boundary: 1_012))
        #expect(timing(now: 1_012.3) == .missed)
        // Without a lead the write lands on the predicted boundary.
        #expect(isWait(timing(now: 1_011.9, lead: 0), until: 1_011.98))
        #expect(isFire(timing(now: 1_011.97, lead: 0), boundary: 1_012))
        // A prebuffer that young belongs to a skip: its decoder report arrives with it.
        #expect(timing(now: 1_011.9, prebufferAge: 0.4) == .implausible)
        #expect(timing(now: 1_011.9, lead: 1.5) == .implausible)
        #expect(PredictiveSwitchTiming.evaluate(
            sampleAt: 990, position: 199, finish: 200, prebufferAge: 15, lead: 0.3, now: 1_000
        ) == .implausible)
        #expect(PredictiveSwitchTiming.evaluate(
            sampleAt: 1_000, position: 10, finish: 0, prebufferAge: 15, lead: 0.3, now: 1_000
        ) == .implausible)

        // The write happens while the ending track still shows, and stands when Music has already moved
        // to a track at the predicted rate. It does not wait for playback continuity: the decoder report does.
        let device = Self.dac()
        let prediction = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: "ending", rate: 96_000, depth: 24, source: .prebuffer,
            playbackBoundary: 1_011.7, observedAt: 1_011.7, endpoint: device.endpoint
        )
        #expect(prediction.deadline == 1_012.2)
        let decision = MIDISetupSwitcher.decide(
            candidate: prediction, enabled: true, playing: true, routeConfirmed: true, device: device, now: 1_011.7
        )
        let request = try #require(decision.request)
        var settings = RateCueSettings()
        settings.preferredOutputUID = "dac"
        func outcome(trackID: String, reportedRate: Int) -> (MIDISetupSwitcher.Outcome, Int) {
            var writes = 0
            var clock = 1_011.7
            let playback = Playback(state: .playing, trackID: trackID, position: 199.7, file: nil, reportedRate: reportedRate)
            let result = MIDISetupSwitcher.applyForTesting(
                request, candidate: prediction, device: device, musicPID: 1, settings: settings,
                observe: {
                    PlaybackSample(outputs: [device], playback: playback, format: nil, route: [17], message: "catalog", at: clock)
                },
                write: { _, _, _ in writes += 1; return noErr },
                read: { _ in RateReadback(rate: 96_000, at: clock, depth: 24) },
                now: { clock }, sleep: { clock += $0 }, stillEnabled: { true }
            )
            return (result, writes)
        }
        let ending = outcome(trackID: "ending", reportedRate: 44_100)
        #expect(ending.1 == 1)
        #expect(ending.0.warning == nil)
        #expect(ending.0.readback?.rate == 96_000)
        #expect(ending.0.verifiedSample == nil)
        #expect(outcome(trackID: "next", reportedRate: 96_000).1 == 1)
        // A different track at a different rate is not what was predicted.
        let other = outcome(trackID: "other", reportedRate: 44_100)
        #expect(other.1 == 0)
        #expect(other.0.disposition == .failed)
    }

    @Test func predictedWriteIsTimedFromTheWriteItselfNotTheDecision() throws {
        let device = Self.dac()
        let decided = 1_011.7
        let prediction = MIDISetupSwitchCandidate(
            epoch: epoch, trackID: "ending", rate: 96_000, depth: 24, source: .prebuffer,
            playbackBoundary: decided, observedAt: decided, endpoint: device.endpoint
        )
        let request = try #require(MIDISetupSwitcher.decide(
            candidate: prediction, enabled: true, playing: true, routeConfirmed: true, device: device, now: decided
        ).request)
        var settings = RateCueSettings()
        settings.preferredOutputUID = "dac"
        // Reading Music again before the write takes 120 ms, the write call 30 ms and the readback 50 ms.
        func apply(trackID: String) -> MIDISetupSwitcher.Outcome {
            var clock = decided
            let playback = Playback(state: .playing, trackID: trackID, position: 199.7, file: nil, reportedRate: 44_100)
            return MIDISetupSwitcher.applyForTesting(
                request, candidate: prediction, device: device, musicPID: 1, settings: settings,
                observe: {
                    clock += 0.12
                    return PlaybackSample(outputs: [device], playback: playback, format: nil, route: [17],
                                          message: "catalog", at: clock)
                },
                write: { _, _, _ in clock += 0.03; return noErr },
                read: { _ in clock += 0.05; return RateReadback(rate: 96_000, at: clock, depth: 24) },
                now: { clock }, sleep: { clock += $0 }, stillEnabled: { true }
            )
        }
        func record() -> MenuDiagnosticsSnapshot.PredictedSwitch {
            .init(
                decidedAt: Date(timeIntervalSince1970: 1_800_000_000), leadMilliseconds: 150,
                predictedRateHz: 96_000, predictedBitDepth: 24, deviceRateHzBefore: 44_100, deviceBitDepthBefore: 16,
                sampleAgeMilliseconds: 210, predictedBoundaryMilliseconds: -114
            )
        }

        let written = apply(trackID: "ending")
        #expect(abs(try #require(written.writeStartedAt) - (decided + 0.12)) < 0.000_001)
        #expect(abs(try #require(written.writeReturnedAt) - (decided + 0.15)) < 0.000_001)
        var timing = record()
        #expect(timing.isPending)
        timing.note(written, decidedUptime: decided)
        #expect(timing.writeStartedMilliseconds == 120)
        #expect(timing.writeReturnedMilliseconds == 150)
        #expect(timing.readbackMilliseconds == 200)
        #expect(timing.outcome == "awaitingDecoderReport")
        #expect(timing.isPending)
        timing.decoderReportMilliseconds = -60
        #expect(timing.timingText == "lead setting 150 ms; decided 114 ms after the predicted boundary "
            + "from a sample 210 ms old; write started +120 ms, returned +150 ms; readback +200 ms; "
            + "decoder report -60 ms; awaitingDecoderReport")

        // A track that is not the predicted one stops the attempt before any write.
        let blocked = apply(trackID: "other")
        #expect(blocked.writeStartedAt == nil)
        #expect(blocked.writeReturnedAt == nil)
        var stopped = record()
        stopped.note(blocked, decidedUptime: decided)
        #expect(stopped.writeStartedMilliseconds == nil)
        #expect(stopped.readbackMilliseconds == nil)
        #expect(stopped.outcome == "notCompleted")
        #expect(!stopped.isPending)
    }

    @Test func skipIsActedOnOnlyWhileTheNextItemHasNotBegun() {
        // The log stream delivers the record within a few milliseconds, and the item starts 200 ms after it.
        #expect(SkipSwitch.isActionable(commandAge: 0.004, sampleAge: 0.25))
        #expect(SkipSwitch.isActionable(commandAge: SkipSwitch.maximumCommandAge, sampleAge: 0))
        #expect(SkipSwitch.maximumCommandAge < SkipSwitch.expectedStartDelay)
        // Delivered late, the item has all but begun: its decoder report decides.
        #expect(!SkipSwitch.isActionable(commandAge: 0.15, sampleAge: 0.25))
        #expect(!SkipSwitch.isActionable(commandAge: 3, sampleAge: 0.25))
        // The log's clock may run a little ahead of the app's, but a record from the future is not a skip.
        #expect(SkipSwitch.isActionable(commandAge: -0.02, sampleAge: 0.25))
        #expect(!SkipSwitch.isActionable(commandAge: -0.5, sampleAge: 0.25))
        // What RateCue last saw of Music has to be recent.
        #expect(SkipSwitch.isActionable(commandAge: 0.004, sampleAge: SkipSwitch.maximumSampleAge))
        #expect(!SkipSwitch.isActionable(commandAge: 0.004, sampleAge: 5))
        #expect(!SkipSwitch.isActionable(commandAge: 0.004, sampleAge: -1))
        #expect(!SkipSwitch.isActionable(commandAge: .nan, sampleAge: 0.25))
        #expect(!SkipSwitch.isActionable(commandAge: 0.004, sampleAge: .infinity))

        // Its timing record says it was a skip, and reads from the moment Music logged it.
        var timing = MenuDiagnosticsSnapshot.PredictedSwitch(
            decidedAt: Date(timeIntervalSince1970: 1_796_000_000), leadMilliseconds: 150,
            predictedRateHz: 44_100, predictedBitDepth: 16, deviceRateHzBefore: 44_100, deviceBitDepthBefore: 24,
            sampleAgeMilliseconds: 180, predictedBoundaryMilliseconds: 194
        )
        #expect(timing.timingText.hasPrefix("lead setting 150 ms; decided 194 ms before the predicted boundary "))
        timing.skipMilliseconds = -6
        #expect(timing.timingText.hasPrefix(
            "on a skip; decided 6 ms after Music logged it, 194 ms before the expected start, from a sample 180 ms old; "
        ))
        // A command Music's window logged reads as before. One that only its player logged says so.
        timing.commandOrigin = TransportCommandWatch.Origin.window.rawValue
        #expect(timing.timingText.hasPrefix("on a skip; decided 6 ms after Music logged it, "))
        timing.commandOrigin = TransportCommandWatch.Origin.elsewhere.rawValue
        #expect(timing.timingText.hasPrefix(
            "on a skip from outside Music's window; decided 6 ms after Music logged it, 194 ms before the expected start, "
        ))
        // A step back is written on the item Music queues after it, which it starts later still.
        timing.skipMilliseconds = nil
        timing.backMilliseconds = -402
        #expect(timing.timingText.hasPrefix(
            "on a step back from outside Music's window; decided 402 ms after Music logged it, "
        ))
        timing.commandOrigin = nil
        #expect(timing.timingText.hasPrefix(
            "on a step back; decided 402 ms after Music logged it, 194 ms before the expected start, "
        ))
        #expect(SkipSwitch.isFresh(0.004))
        #expect(!SkipSwitch.isFresh(0.15))
        #expect(!SkipSwitch.isFresh(.nan))
        // Music queued the item gone back to within half a second of the command on every step measured.
        #expect(SkipSwitch.maximumQueueingDelay >= 0.5)
        #expect(SkipSwitch.expectedStartDelayAfterQueueing > SkipSwitch.maximumCommandAge)
    }

    @Test func pauseDuringSwitchIsOptInAndPersists() throws {
        let domain = try TestDomain()
        defer { domain.remove() }
        let store = SettingsStore(domain: domain.name)
        #expect(try !store.read().midiSetupPauseDuringSwitch)
        try store.apply([.midiSetupPauseDuringSwitch(true)])
        #expect(try store.read().midiSetupPauseDuringSwitch)
        try store.apply([.midiSetupPauseDuringSwitch(false)])
        #expect(try !store.read().midiSetupPauseDuringSwitch)
    }

    /// As on December 26, 2026 at 11:29:35 PM: the DAC had the format 0.13 s after the write, took
    /// another 0.57 s to start at the new rate, and answered nothing meanwhile. RateCue then said that
    /// the switch did not complete, while the DAC stood as it was told to.
    @Test func anAnswerTheDeviceKeptWaitingCountsWhenItWasAskedForInTime() throws {
        let device = Self.dac()
        let decided = 1_011.7
        var settings = RateCueSettings()
        settings.preferredOutputUID = "dac"
        /// `answers` has how long each read takes and the rate it gives. The deadline is half a second off.
        func run(writeTakes: Double = 0.01, _ answers: [(takes: Double, rate: Int)]) throws -> MIDISetupSwitcher.Outcome {
            let candidate = MIDISetupSwitchCandidate(
                epoch: epoch, trackID: "ending", rate: 96_000, depth: 24, source: .prebuffer,
                playbackBoundary: decided, observedAt: decided, endpoint: device.endpoint
            )
            let request = try #require(MIDISetupSwitcher.decide(
                candidate: candidate, enabled: true, playing: true, routeConfirmed: true, device: device, now: decided
            ).request)
            #expect(abs(request.deadline - decided - 0.5) < 0.001)
            var clock = decided
            var left = answers
            let playback = Playback(state: .playing, trackID: "ending", position: 199.7, file: nil, reportedRate: 44_100)
            return MIDISetupSwitcher.applyForTesting(
                request, candidate: candidate, device: device, musicPID: 1, settings: settings,
                observe: { PlaybackSample(outputs: [device], playback: playback, format: nil, route: [17], message: "catalog", at: clock) },
                write: { _, _, _ in clock += writeTakes; return noErr },
                read: { _ in
                    let answer = left.count > 1 ? left.removeFirst() : left[0]
                    clock += answer.takes
                    return RateReadback(rate: answer.rate, at: clock, depth: 24)
                },
                now: { clock }, sleep: { clock += $0 }, stillEnabled: { true }
            )
        }

        let late = try run([(0.1, 44_100), (0.7, 96_000)])
        #expect(late.warning == nil)
        // The time is the one of the answer, so that the log goes on saying how long it took.
        #expect(abs(try #require(late.readback?.at) - decided - 0.82) < 0.001)

        // One that says otherwise is no confirmation, whenever it comes.
        #expect(try run([(0.1, 44_100), (0.7, 44_100)]).warning?.contains("not confirmed") == true)
        #expect(try run([(0.01, 44_100)]).warning?.contains("not confirmed") == true)
        // Nor is one that was asked for after the deadline.
        #expect(try run(writeTakes: 0.6, [(0.01, 96_000)]).warning?.contains("not confirmed") == true)
    }

    @Test func predictedWritePausesMusicAroundTheWriteAndAlwaysStartsItAgain() throws {
        let device = Self.dac()
        let decided = 1_011.7
        var settings = RateCueSettings()
        settings.preferredOutputUID = "dac"
        // Pausing takes 17 ms, the write call 20 ms, the readback 80 ms and starting Music again 50 ms.
        func run(
            _ source: MIDISetupEvidenceSource = .prebuffer, pauses: Bool = true, resumes: Bool = true,
            status: OSStatus = noErr, report: TrackEndHold.Report? = nil
        ) throws -> (outcome: MIDISetupSwitcher.Outcome, events: [String], held: [Bool]) {
            let candidate = MIDISetupSwitchCandidate(
                epoch: epoch, trackID: "ending", rate: 96_000, depth: 24, source: source,
                playbackBoundary: decided, observedAt: decided, endpoint: device.endpoint
            )
            let request = try #require(MIDISetupSwitcher.decide(
                candidate: candidate, enabled: true, playing: true, routeConfirmed: true, device: device, now: decided
            ).request)
            #expect(!request.musicHeld)
            var clock = decided
            var events: [String] = []
            var held: [Bool] = []
            let playback = Playback(
                state: .playing, trackID: "ending", position: 199.7, file: nil,
                reportedRate: source == .prebuffer ? 44_100 : 96_000
            )
            let outcome = MIDISetupSwitcher.applyForTesting(
                request, candidate: candidate, device: device, musicPID: 1, settings: settings,
                observe: {
                    events.append("observe")
                    return PlaybackSample(outputs: [device], playback: playback, format: nil, route: [17],
                                          message: "catalog", at: clock)
                },
                write: { request, _, _ in
                    events.append("write")
                    held.append(request.musicHeld)
                    clock += 0.02
                    return status
                },
                read: { _ in
                    events.append("read")
                    clock += 0.08
                    return RateReadback(rate: 96_000, at: clock, depth: 24)
                },
                now: { clock }, sleep: { clock += $0 }, stillEnabled: { true },
                hold: .init(
                    pause: { events.append("pause"); clock += 0.017; return pauses },
                    resume: { events.append("resume"); clock += 0.05; return resumes },
                    report: { events.append("report"); return report }
                )
            )
            return (outcome, events.filter { $0 != "report" }, held)
        }
        func record() -> MenuDiagnosticsSnapshot.PredictedSwitch {
            .init(
                decidedAt: Date(timeIntervalSince1970: 1_800_000_000), leadMilliseconds: 0,
                predictedRateHz: 96_000, predictedBitDepth: 24, deviceRateHzBefore: 44_100, deviceBitDepthBefore: 16,
                sampleAgeMilliseconds: 120, predictedBoundaryMilliseconds: 20
            )
        }

        // Music is paused after the last guard and before the write, and started again after the readback.
        let held = try run()
        #expect(held.events == ["observe", "pause", "write", "read", "resume"])
        #expect(held.held == [true])
        #expect(held.outcome.warning == nil)
        var timing = record()
        timing.note(held.outcome, decidedUptime: decided)
        #expect(timing.pausedMilliseconds == 17)
        #expect(timing.writeStartedMilliseconds == 17)
        #expect(timing.writeReturnedMilliseconds == 37)
        #expect(timing.readbackMilliseconds == 117)
        #expect(timing.resumedMilliseconds == 167)
        #expect(timing.timingText == "lead setting 0 ms; decided 20 ms before the predicted boundary "
            + "from a sample 120 ms old; Music paused +17 ms; write started +17 ms, returned +37 ms; "
            + "readback +117 ms; Music resumed +167 ms; decoder report not recorded; awaitingDecoderReport")

        // A pause aimed at the track's end says what became of it, and any other pause says nothing.
        #expect(held.outcome.trackEnd == nil)
        let aimed = try run(report: .init(remainder: 0.088, settlement: .movedToEnd))
        #expect(aimed.events == ["observe", "pause", "write", "read", "resume"])
        #expect(aimed.outcome.trackEnd == .init(remainder: 0.088, settlement: .movedToEnd))
        var moved = record()
        moved.note(aimed.outcome, decidedUptime: decided)
        #expect(moved.pausedBeforeEndMilliseconds == 88)
        #expect(moved.pauseOutcome == "movedToEnd")
        #expect(moved.timingText.contains("; Music paused +17 ms, 88 ms before the track's end, and moved to the end; "))

        // A write Core Audio refuses still lets Music go.
        let refused = try run(status: kAudioHardwareIllegalOperationError)
        #expect(refused.events == ["observe", "pause", "write", "resume"])
        #expect(refused.outcome.disposition == .failed)
        #expect(refused.outcome.pausedAt != nil)
        #expect(refused.outcome.resumedAt != nil)

        // When Music cannot be paused, the write goes ahead as it would without the option.
        let unheld = try run(pauses: false)
        #expect(unheld.events == ["observe", "pause", "write", "read"])
        #expect(unheld.held == [false])
        #expect(unheld.outcome.pausedAt == nil)
        #expect(unheld.outcome.warning == nil)
        // A pause that was not made is not asked what became of it.
        #expect(try run(pauses: false, report: .init(remainder: 0.088, settlement: .movedToEnd)).outcome.trackEnd == nil)

        // Music that does not start again is reported, not hidden.
        let stuck = try run(resumes: false)
        #expect(stuck.outcome.pausedAt != nil)
        #expect(stuck.outcome.resumedAt == nil)
        var left = record()
        left.note(stuck.outcome, decidedUptime: decided)
        #expect(left.timingText.contains("Music not resumed"))

        // A write that follows a decoder report is confirmed against playing music, so it is never held.
        let reactive = try run(.decoder)
        #expect(!reactive.events.contains("pause"))
        #expect(!reactive.events.contains("resume"))
        #expect(reactive.held == [false])
        #expect(reactive.outcome.pausedAt == nil)
    }

    @Test func musicIsStartedAgainOnceAndOnlyAfterItShowsThePause() {
        struct Unanswered: Error {}
        // A nil state is a read Music did not answer, and so is a nil `positionMoves`. The last state repeats.
        func resume(
            _ states: [Playback.State?], rejectedPlays: Int = 0, positionMoves: Bool? = true
        ) -> (resumed: Bool, plays: Int) {
            var reads = 0
            var plays = 0
            var rejections = rejectedPlays
            var position = 12.0
            let resumed = MusicObserver.resumeAfterHold(
                state: {
                    defer { reads += 1 }
                    guard let state = states[min(reads, states.count - 1)] else { throw Unanswered() }
                    return state
                },
                position: {
                    guard let positionMoves else { throw Unanswered() }
                    if positionMoves { position += 0.1 }
                    return position
                },
                play: {
                    guard rejections == 0 else {
                        rejections -= 1
                        throw Unanswered()
                    }
                    plays += 1
                },
                sleep: { _ in }
            )
            return (resumed, plays)
        }
        #expect(resume([.paused, .playing]) == (true, 1))
        // Music still answers playing after RateCue's own pause, as it did on hardware: the stale
        // answers are waited out and play is still sent.
        #expect(resume([.playing, .playing, .playing, .paused, .paused, .playing]) == (true, 1))
        // Music never shows the pause and its position moves: it is playing, and nothing is sent.
        #expect(resume([.playing]) == (true, 0))
        // Music never shows the pause and its position stands still: play is sent, and it is not
        // reported as playing on the word of a state that has already been wrong.
        #expect(resume([.playing], positionMoves: false) == (false, 1))
        // The listener stopped Music: nothing is sent.
        #expect(resume([.stopped]) == (false, 0))
        #expect(resume([.playing, .stopped]) == (false, 0))
        // Music is slow to report that it is playing: play is not sent twice.
        #expect(resume([.paused, .paused, .paused, .playing]) == (true, 1))
        // A read without an answer and a rejected command are tried again.
        #expect(resume([nil, .paused, .paused, .playing], rejectedPlays: 1) == (true, 1))
        // Music that stays paused is reported as not resumed.
        #expect(resume([.paused]) == (false, 1))
        // Music that answers nothing is still sent play once.
        #expect(resume([nil], positionMoves: nil) == (false, 1))
    }

    @Test func menuDiagnosticsCarryTheLastPredictedSwitch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func snapshot(_ predicted: MenuDiagnosticsSnapshot.PredictedSwitch?) -> MenuDiagnosticsSnapshot {
            MenuDiagnosticsSnapshot(
                snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
                menuTitle: "44.1 kHz / 16-bit", certainty: "Decoder confirmed", correlationScore: 0,
                correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
                correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
                predictedSwitch: predicted
            )
        }
        var predicted = MenuDiagnosticsSnapshot.PredictedSwitch(
            decidedAt: Date(timeIntervalSince1970: 1_799_999_990), leadMilliseconds: 150,
            predictedRateHz: 44_100, predictedBitDepth: 16, deviceRateHzBefore: 96_000, deviceBitDepthBefore: 24,
            sampleAgeMilliseconds: 210, predictedBoundaryMilliseconds: -114
        )
        predicted.writeStartedMilliseconds = 120
        predicted.outcome = "confirmed"
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(predicted))
        #expect(try store.read().predictedSwitch == predicted)
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains("\"leadMilliseconds\" : 150"))
        #expect(json.contains("\"predictedBoundaryMilliseconds\" : -114"))
        #expect(json.contains("\"writeStartedMilliseconds\" : 120"))
        #expect(!json.contains("readbackMilliseconds"))

        // A snapshot from before any predicted write, or from an earlier build, has no such field.
        try store.write(snapshot(nil))
        #expect(try store.read().predictedSwitch == nil)
        #expect(try !#require(String(data: Data(contentsOf: store.url), encoding: .utf8)).contains("predictedSwitch"))
    }

    @Test func cliCheckRequiresPlayingSourceAndAnExactRouteNotJustMatchingOutputRate() {
        let dac = output(uid: "first", id: 17)
        let playback = Playback(state: .playing, trackID: "fixture", position: nil, file: nil, reportedRate: 96_000)
        func sample(source: Format?, route: [UInt32]) -> PlaybackSample {
            PlaybackSample(outputs: [dac], playback: playback, format: source, route: route, message: "Fixture", at: 1)
        }
        let format = Format(rate: 96_000, depth: 24)
        #expect(RateCueCLI.check(sample: sample(source: format, route: [17]), rate: 96_000, depth: 24,
                              uid: "first", deviceRate: 96_000).isEmpty)
        #expect(RateCueCLI.check(sample: sample(source: nil, route: [17]), rate: 96_000, depth: 24,
                              uid: "first", deviceRate: 96_000).count == 2)
        #expect(RateCueCLI.check(sample: sample(source: format, route: [17, 19]), rate: 96_000, depth: 24,
                              uid: "first", deviceRate: 96_000) == ["Music is not confirmed on the expected single output."])
    }

    @Test func fixtureCheckRejectsAnotherFileEvenWhenItsFormatMatches() {
        let dac = output(uid: "first", id: 17)
        let expected = URL(fileURLWithPath: "/tmp/fixture.m4a").resolvingSymlinksInPath().standardizedFileURL
        func issues(for file: URL) -> [String] {
            let playback = Playback(state: .playing, trackID: "fixture", position: nil, file: file, reportedRate: 96_000)
            let sample = PlaybackSample(outputs: [dac], playback: playback, format: Format(rate: 96_000, depth: 24),
                                        route: [17], message: "Fixture", at: 1)
            return RateCueCLI.check(sample: sample, rate: 96_000, depth: 24, uid: "first", deviceRate: nil, fixture: expected)
        }
        #expect(issues(for: URL(fileURLWithPath: "/tmp/other.m4a")).count == 1)
        #expect(issues(for: expected).isEmpty)
    }

    @Test func switchTrialTimesReadbackAndDoesNotWriteForDepthOnlyChanges() {
        let (report, writes) = simulateSwitchTrial(acknowledgementDelay: 0.04, observationDelay: 0.65)
        #expect(report.passed)
        #expect(report.restored)
        #expect(report.finalRateHz == 44_100)
        #expect(writes == [96_000, 44_100])
        #expect(report.transitions.map(\.outcome) == ["switched", "switched", "alreadyMatched"])
        #expect(report.transitions.prefix(2).allSatisfy { ($0.alignmentReadbackMs ?? .infinity) < 100 })
        #expect(report.transitions.allSatisfy { ($0.requestToReadbackMs ?? .infinity) <= 2_000 })
    }

    @Test func switchTrialRejectsLateReadbackAndDoesNotRacePendingWrites() {
        let (report, writes) = simulateSwitchTrial(acknowledgementDelay: 0.55)
        #expect(!report.passed)
        #expect(!report.restored)
        #expect(writes == [96_000])
        #expect(report.transitions.first?.alignmentReadbackMs == nil)
    }

    @Test func switchTrialDoesNotWriteToAnUnconfirmedRoute() {
        let (report, writes) = simulateSwitchTrial(acknowledgementDelay: 0.04, route: [17, 19])
        #expect(!report.passed)
        #expect(report.restored)
        #expect(writes.isEmpty)
    }

    @Test func switchTrialSeparatesReadbackFromRouteReappearance() {
        let (report, writes) = simulateSwitchTrial(acknowledgementDelay: 0.04, missingRouteAfterWrite: true)
        #expect(report.passed)
        #expect(writes == [96_000, 44_100])
        #expect(report.transitions.prefix(2).allSatisfy { ($0.continuityCheckMs ?? 0) > 20 })
    }

    @Test func continuityRejectsAChangedTrackAndRouteDespiteMatchingReadback() {
        let dac = output(uid: "test", id: 17)
        let file = RateConfirmation.canonical(URL(fileURLWithPath: "/tmp/fixture.m4a"))
        let format = Format(rate: 96_000, depth: 24)
        for (trackID, route, expected) in [
            ("new track", [UInt32(17)], "changed track"),
            ("old track", [UInt32(19)], "different or multiple outputs")
        ] {
            let playback = Playback(state: .playing, trackID: trackID, position: nil, file: file, reportedRate: format.rate)
            let result = RateConfirmation.confirmContinuity(
                after: 1, device: dac, format: format, file: file, trackID: "old track",
                observe: { PlaybackSample(outputs: [dac], playback: playback, format: format, route: route, message: "Fixture", at: 1.1) },
                now: { 1.1 }, sleep: { _ in Issue.record("A definite change must not be retried.") }
            )
            guard case let .failed(message) = result else {
                Issue.record("An obsolete switch was confirmed.")
                continue
            }
            #expect(message.contains(expected))
        }
    }

    @Test func continuityDoesNotPublishMatchingSampleIfPreferencesChangedDuringObservation() {
        let dac = output(uid: "test", id: 17)
        let file = RateConfirmation.canonical(URL(fileURLWithPath: "/tmp/fixture.m4a"))
        let format = Format(rate: 96_000, depth: 24)
        var enabled = true
        let result = RateConfirmation.confirmContinuity(
            after: 1, device: dac, format: format, file: file, trackID: "track",
            observe: {
                enabled = false
                let playback = Playback(state: .playing, trackID: "track", position: nil, file: file, reportedRate: format.rate)
                return PlaybackSample(outputs: [dac], playback: playback, format: format, route: [17], message: "Fixture", at: 1.1)
            }, now: { 1.1 }, sleep: { _ in Issue.record("A preference change must end verification.") },
            stillEnabled: { enabled }
        )
        guard case let .failed(message) = result else {
            Issue.record("A switch was confirmed after its settings were invalidated.")
            return
        }
        #expect(message.contains("preferences changed"))
    }

    private func simulateSwitchTrial(
        acknowledgementDelay: TimeInterval, route: [UInt32] = [17], observationDelay: TimeInterval = 0.01,
        missingRouteAfterWrite: Bool = false
    ) -> (SwitchTrial.Report, [Int]) {
        func fixture(_ rate: Int, _ depth: Int) -> SwitchTrial.Fixture {
            SwitchTrial.Fixture(file: URL(fileURLWithPath: "/tmp/fixture-\(rate)-\(depth).m4a")
                .resolvingSymlinksInPath().standardizedFileURL, rate: rate, depth: depth)
        }
        let high = fixture(96_000, 24)
        let baseline = fixture(44_100, 16)
        let sameRate = fixture(44_100, 24)
        var time = 100.0
        var current = high
        var nominalRate = 44_100
        var pending: (rate: Int, at: TimeInterval)?
        var writes: [Int] = []
        var routeReset = false
        func device() -> OutputDevice {
            if let change = pending, time >= change.at {
                nominalRate = change.rate
                pending = nil
            }
            return OutputDevice(objectID: 17, uid: "dac", name: "Test DAC", transport: 0, nominalRate: nominalRate,
                                availableRates: [44_100...44_100, 96_000...96_000], isRateSettable: true)
        }
        let driver = SwitchTrial.Driver(
            now: { time },
            sleep: { time += $0 },
            play: { file, _ in
                current = [high, baseline, sameRate].first { $0.file == file } ?? high
                return time
            },
            observe: { _ in
                time += observationDelay
                let observedRoute = routeReset ? nil : route
                routeReset = false
                let playback = Playback(state: .playing, trackID: current.file.lastPathComponent, position: nil,
                                        file: current.file, reportedRate: current.rate)
                return PlaybackSample(outputs: [device()], playback: playback, format: Format(rate: current.rate, depth: current.depth),
                                      route: observedRoute, message: "Fixture", at: time)
            },
            write: { request, _, _ in
                writes.append(request.rate)
                pending = (request.rate, time + acknowledgementDelay)
                routeReset = missingRouteAfterWrite
                return 0
            },
            readRate: { device().nominalRate }
        )
        let report = SwitchTrial.run(device: device(), high: high, baseline: baseline, sameRate: sameRate, driver: driver)
        return (report, writes)
    }

    private func output(uid: String, id: UInt32) -> OutputDevice {
        OutputDevice(objectID: id, uid: uid, name: "Test DAC", transport: 0, nominalRate: 96_000,
                     availableRates: [96_000...96_000], isRateSettable: true)
    }
}
