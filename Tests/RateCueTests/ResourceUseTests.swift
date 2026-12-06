// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import Darwin
import Foundation
import Testing

/// The Processor and Memory lines in Advanced Diagnostics.
struct ResourceUseTests {
    // MARK: - Reading the system

    @Test func processorTimeIsConvertedFromTheClocksUnits() {
        // Apple silicon: a unit is 125/3 nanoseconds, so 24,000,000 of them are a second.
        #expect(ResourceSample.seconds(clockUnits: 24_000_000, numerator: 125, denominator: 3) == 1)
        // Intel: a unit is a nanosecond.
        #expect(ResourceSample.seconds(clockUnits: 2_500_000_000, numerator: 1, denominator: 1) == 2.5)
        #expect(ResourceSample.seconds(clockUnits: 1, numerator: 1, denominator: 0) == 0)
    }

    private static func ownProcessorSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    @Test func readingOfThisProcessAgreesWithGetrusage() throws {
        // Use a quarter of a second of processor time first, so a reading in the wrong unit could not pass:
        // taken for nanoseconds on Apple silicon it would come out some forty times too small.
        let start = Self.ownProcessorSeconds()
        let deadline = Date().addingTimeInterval(10)
        var value = 0.0
        while Self.ownProcessorSeconds() - start < 0.25, Date() < deadline {
            for _ in 0..<20_000 { value += sin(value + 1) }
        }
        let before = Self.ownProcessorSeconds()
        let reading = try #require(ResourceSample.reading(of: getpid()))
        let after = Self.ownProcessorSeconds()
        #expect(before >= 0.25)
        #expect(reading.processorSeconds >= before - 0.05, "\(reading.processorSeconds) against \(before)")
        #expect(reading.processorSeconds <= after + 0.05, "\(reading.processorSeconds) against \(after)")
        #expect(reading.footprintBytes > 1_000_000)
        #expect(reading.peakFootprintBytes > 1_000_000)
        #expect(reading.residentBytes > 1_000_000)
        #expect(reading.runningSeconds > 0)
        #expect(reading.runningSeconds <= ProcessInfo.processInfo.systemUptime)
        // The whole sample reads this process as the app.
        let sample = try #require(ResourceSample.current())
        #expect(sample.app.processorSeconds >= reading.processorSeconds)
        #expect(sample.app.runningSeconds >= reading.runningSeconds)
    }

    @Test func helperIsFoundAndReadAndStillCountedOnceItHasEnded() throws {
        let endedBefore = ResourceSample.finishedChildrenProcessorSeconds()
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/usr/bin/yes")
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
        defer { if helper.isRunning { helper.terminate() } }
        let pid = helper.processIdentifier

        // `yes` keeps the processor busy writing to nowhere. Wait until it has used a measurable amount.
        var used = 0.0
        let deadline = Date().addingTimeInterval(10)
        while used < 0.15, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
            used = ResourceSample.reading(of: pid)?.processorSeconds ?? 0
        }
        #expect(used >= 0.15)
        #expect(ResourceSample.children().contains(pid))
        #expect(ResourceSample.name(of: pid) == "yes")
        let running = try #require(ResourceSample.current())
        #expect(running.helperNames.contains("yes"))
        #expect(running.helperProcessorSeconds >= endedBefore + 0.14)
        #expect(running.helperFootprintBytes > 0)

        helper.terminate()
        helper.waitUntilExit()
        // The process is gone, and what it used has moved to the count of ended processes.
        #expect(ResourceSample.reading(of: pid) == nil)
        #expect(!ResourceSample.children().contains(pid))
        #expect(ResourceSample.finishedChildrenProcessorSeconds() >= endedBefore + 0.14)
    }

    // MARK: - The last minute

    private static let megabyte: UInt64 = 1_048_576

    private static func sample(
        at running: Double, app: Double, helpers: Double = 0, memory: UInt64 = 26 * megabyte,
        helperMemory: UInt64 = 0, names: [String] = []
    ) -> ResourceSample {
        ResourceSample(
            app: ProcessReading(
                processorSeconds: app, runningSeconds: running, footprintBytes: memory,
                peakFootprintBytes: 28 * megabyte, residentBytes: 30 * megabyte
            ),
            helperProcessorSeconds: helpers, helperFootprintBytes: helperMemory, helperNames: names
        )
    }

    @Test func nothingIsReportedBeforeASampleAndNoPercentageBeforeTwo() throws {
        var meter = ResourceMeter()
        #expect(meter.report == nil)

        // Two seconds after launch there is memory to show and no percentage worth the name.
        meter.note(Self.sample(at: 2, app: 0.4))
        var report = try #require(meter.report)
        #expect(report.processorPercent == nil)
        #expect(report.processorPercentSinceLaunch == nil)
        #expect(report.memoryBytes == 26 * Self.megabyte)
        #expect(report.processorLine == "Processor: measuring")

        // A second sample a moment later is still too close to the first.
        meter.note(Self.sample(at: 4, app: 0.5))
        report = try #require(meter.report)
        #expect(report.processorPercent == nil)
        #expect(report.processorPercentSinceLaunch == 12.5)
        #expect(report.processorLine == "Processor: measuring; 12.5% since launch")

        // Three seconds apart is enough.
        meter.note(Self.sample(at: 5, app: 0.53))
        report = try #require(meter.report)
        #expect(report.processorPercent == 4.33)
        #expect(report.processorWindowSeconds == 3)
    }

    @Test func processorUseIsTakenOverTheLastMinuteAndSplitBetweenAppAndHelpers() throws {
        var meter = ResourceMeter()
        // Launch costs half a second of processor time. After it the app uses 2% of a core and its
        // helper 0.4%.
        for step in 0...40 {
            let running = 10 + Double(step) * ResourceMeter.interval
            meter.note(Self.sample(
                at: running, app: 0.5 + 0.1 * Double(step), helpers: 0.02 * Double(step),
                helperMemory: 3 * Self.megabyte, names: ["log"]
            ))
            let report = try #require(meter.report)
            guard step > 0 else {
                #expect(report.processorPercent == nil)
                continue
            }
            #expect(report.appProcessorPercent == 2)
            #expect(report.helperProcessorPercent == 0.4)
            #expect(report.processorPercent == 2.4)
            // The window grows to a minute and stays there.
            #expect(report.processorWindowSeconds == min(step * 5, 60))
        }
        let report = try #require(meter.report)
        // 4.5 + 0.8 seconds of processor time in 210 seconds: launch still shows in the average.
        #expect(report.processorPercentSinceLaunch == 2.52)
        #expect(report.memoryBytes == 29 * Self.megabyte)
        #expect(report.appMemoryBytes == 26 * Self.megabyte)
        #expect(report.helperMemoryBytes == 3 * Self.megabyte)
        #expect(report.helperProcesses == ["log"])
        #expect(report.processorLine
            == "Processor: 2.4% of one core over the last minute (app 2.0%, helpers 0.4%); 2.5% since launch")
        #expect(report.memoryLine == "Memory: 29 MB (app 26 MB, helpers 3.0 MB)")
    }

    @Test func aBurstLeavesTheRecentFigureAfterAMinute() throws {
        var meter = ResourceMeter()
        meter.note(Self.sample(at: 10, app: 1))
        // A second of processor time inside five seconds, then nothing.
        meter.note(Self.sample(at: 15, app: 2))
        #expect(try #require(meter.report).processorPercent == 20)
        for running in stride(from: 20.0, through: 70, by: 5) {
            meter.note(Self.sample(at: running, app: 2))
        }
        // At 70 s the window reaches back to 10 s, so the burst is still inside it.
        #expect(try #require(meter.report).processorPercent == 1.67)
        meter.note(Self.sample(at: 75, app: 2))
        let report = try #require(meter.report)
        #expect(report.processorPercent == 0)
        #expect(report.processorWindowSeconds == 60)
        #expect(report.processorLine == "Processor: under 0.1% of one core over the last minute; 2.7% since launch")
        #expect(report.memoryLine == "Memory: 26 MB")
    }

    @Test func aSampleThatLostAHelpersTimeOrStoodStillIsNotUsed() throws {
        var meter = ResourceMeter()
        meter.note(Self.sample(at: 10, app: 1, helpers: 2, helperMemory: 3 * Self.megabyte, names: ["log"]))
        meter.note(Self.sample(at: 15, app: 1.1, helpers: 2.02, helperMemory: 3 * Self.megabyte, names: ["log"]))
        #expect(try #require(meter.report).processorPercent == 2.4)

        // The helper has ended and the system has not yet counted it among the ended: two seconds of
        // processor time seem to vanish. The memory is believed. The processor time is not.
        meter.note(Self.sample(at: 20, app: 1.2, helpers: 0, memory: 27 * Self.megabyte))
        var report = try #require(meter.report)
        #expect(report.processorPercent == 2.4)
        #expect(report.processorWindowSeconds == 5)
        #expect(report.memoryBytes == 27 * Self.megabyte)
        #expect(report.helperProcesses.isEmpty)
        // No helper is running, and the one that ran in the window is still in the split.
        #expect(report.processorLine.contains("(app 2.0%, helpers 0.4%)"))
        #expect(report.memoryLine == "Memory: 27 MB")

        // The next sample has it back, and nothing was counted twice or lost.
        meter.note(Self.sample(at: 25, app: 1.3, helpers: 2.06))
        report = try #require(meter.report)
        #expect(report.appProcessorPercent == 2)
        #expect(report.helperProcessorPercent == 0.4)
        #expect(report.processorWindowSeconds == 15)

        // A sample at a time already seen changes nothing.
        meter.note(Self.sample(at: 25, app: 9, helpers: 9))
        #expect(try #require(meter.report).processorPercent == 2.4)
    }

    // MARK: - Wording

    @Test func figuresAreWrittenTheWayActivityMonitorAndTopShowThem() {
        #expect(ResourceReport.percentText(0) == "under 0.1%")
        #expect(ResourceReport.percentText(0.04) == "under 0.1%")
        #expect(ResourceReport.percentText(0.06) == "0.1%")
        #expect(ResourceReport.percentText(2.69) == "2.7%")
        #expect(ResourceReport.percentText(12) == "12.0%")
        #expect(ResourceReport.percentText(104.2) == "104.2%")
        // 3,250,586 bytes is the 3.1 MB that `top` shows as 3174K; 27,577,549 is its 26M.
        #expect(ResourceReport.memoryText(3_250_586) == "3.1 MB")
        #expect(ResourceReport.memoryText(27_577_549) == "26 MB")
        #expect(ResourceReport.memoryText(10_450_000) == "10 MB")
        #expect(ResourceReport.memoryText(0) == "0.0 MB")
    }

    private static func report(
        percent: Double? = 2.94, window: Int? = 60, app: Double? = 2.69, helper: Double? = 0.25,
        sinceLaunch: Double? = 3.12, helpers: [String] = ["log"]
    ) -> ResourceReport {
        ResourceReport(
            processorPercent: percent, processorWindowSeconds: window, appProcessorPercent: app,
            helperProcessorPercent: helper, processorPercentSinceLaunch: sinceLaunch,
            memoryBytes: 30_303_846, appMemoryBytes: 27_053_260, appPeakMemoryBytes: 28_835_840,
            appResidentBytes: 31_562_137, helperMemoryBytes: helpers.isEmpty ? 0 : 3_250_586, helperProcesses: helpers
        )
    }

    @Test func linesSayWhatWasMeasuredAndOverHowLong() {
        // The running app on 2026-12-04, Music playing: `top` showed RateCue at 2.6% and 26M, `log` at 0.2% and 3136K.
        let playing = Self.report()
        #expect(playing.processorLine
            == "Processor: 2.9% of one core over the last minute (app 2.7%, helpers 0.2%); 3.1% since launch")
        #expect(playing.memoryLine == "Memory: 29 MB (app 26 MB, helpers 3.1 MB)")
        #expect(playing.diagnosticsLines == [
            "Processor: 2.9% of one core over the last minute (app 2.7%, helpers 0.2%); 3.1% since launch",
            "Memory: 29 MB (app 26 MB, helpers 3.1 MB); app resident 30 MB, app peak 28 MB",
            "Helper processes: log"
        ])
        #expect(playing.explanation.contains("listed there under their own names: log."))
        #expect(playing.explanation.contains("the app has held 28 MB at most and has 30 MB resident"))
        #expect(playing.explanation.hasSuffix("Not counted: what Music and the system do to answer RateCue."))

        // Soon after launch the window is shorter than a minute, and the line says how short.
        #expect(Self.report(window: 25).processorLine.hasPrefix("Processor: 2.9% of one core over the last 25 seconds ("))
        #expect(Self.report(window: 55).processorLine.hasPrefix("Processor: 2.9% of one core over the last minute ("))

        // Monitor Apple Music off: no helper, and no split to show.
        let alone = Self.report(percent: 0.31, app: 0.31, helper: 0, sinceLaunch: 0.4, helpers: [])
        #expect(alone.processorLine == "Processor: 0.3% of one core over the last minute; 0.4% since launch")
        #expect(alone.diagnosticsLines.last == "Helper processes: none")
        #expect(alone.explanation.contains("RateCue has no helper process running."))
    }

    // MARK: - menu-status

    @Test func menuStatusCarriesTheFiguresAndReadsSnapshotsWrittenBeforeThem() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func snapshot(_ resources: ResourceReport?) -> MenuDiagnosticsSnapshot {
            MenuDiagnosticsSnapshot(
                snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
                menuTitle: "44.1 kHz / 16-bit", certainty: "Decoder confirmed", correlationScore: 0,
                correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
                correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
                resourceUse: resources
            )
        }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(Self.report()))
        #expect(try store.read().resourceUse == Self.report())
        let json = try #require(String(data: Data(contentsOf: store.url), encoding: .utf8))
        #expect(json.contains("\"processorPercent\" : 2.94"))
        #expect(json.contains("\"memoryBytes\" : 30303846"))
        #expect(json.contains("\"helperProcesses\" : ["))

        // Before two samples there are no percentages, and the keys are left out.
        try store.write(snapshot(Self.report(percent: nil, window: nil, app: nil, helper: nil, sinceLaunch: nil)))
        let early = try #require(try store.read().resourceUse)
        #expect(early.processorPercent == nil)
        #expect(early.memoryBytes == 30_303_846)
        #expect(try !#require(String(data: Data(contentsOf: store.url), encoding: .utf8)).contains("processorPercent"))

        // A snapshot from a build without the field still reads.
        try store.write(snapshot(nil))
        #expect(try store.read().resourceUse == nil)
        #expect(try !#require(String(data: Data(contentsOf: store.url), encoding: .utf8)).contains("resourceUse"))
    }
}
