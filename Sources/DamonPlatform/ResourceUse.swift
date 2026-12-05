// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// What one process has used, read from the system's own accounting.
public struct ProcessReading: Equatable, Sendable {
    /// Processor time since the process started, user and system together, in seconds.
    public let processorSeconds: Double
    /// How long ago the process started, in seconds the Mac was awake.
    public let runningSeconds: Double
    /// The memory charged to the process: the Memory column in Activity Monitor, MEM in `top`.
    public let footprintBytes: UInt64
    /// The most that figure has been since the process started.
    public let peakFootprintBytes: UInt64
    /// Resident memory: RSS in `ps`, and what the resource criteria in the specification count.
    public let residentBytes: UInt64

    public init(
        processorSeconds: Double, runningSeconds: Double, footprintBytes: UInt64,
        peakFootprintBytes: UInt64, residentBytes: UInt64
    ) {
        self.processorSeconds = processorSeconds
        self.runningSeconds = runningSeconds
        self.footprintBytes = footprintBytes
        self.peakFootprintBytes = peakFootprintBytes
        self.residentBytes = residentBytes
    }
}

/// One look at what RateCue is using: the app itself, and the processes it started ("helpers"). The
/// helper that runs for as long as Monitor Apple Music is on is the `log` process that reads Music's
/// decoder records.
public struct ResourceSample: Equatable, Sendable {
    public let app: ProcessReading
    /// Processor time of every helper since the app started: those still running and those that have ended.
    public let helperProcessorSeconds: Double
    /// Memory charged to the helpers that are running now.
    public let helperFootprintBytes: UInt64
    /// The names of the helpers that are running now, as Activity Monitor lists them.
    public let helperNames: [String]

    public init(
        app: ProcessReading, helperProcessorSeconds: Double = 0, helperFootprintBytes: UInt64 = 0,
        helperNames: [String] = []
    ) {
        self.app = app
        self.helperProcessorSeconds = helperProcessorSeconds
        self.helperFootprintBytes = helperFootprintBytes
        self.helperNames = helperNames
    }

    /// Processor time is counted in the units of the Mac's clock, which are not nanoseconds on Apple silicon.
    static func seconds(clockUnits: UInt64, numerator: UInt32, denominator: UInt32) -> Double {
        guard denominator > 0 else { return 0 }
        return Double(clockUnits) * Double(numerator) / Double(denominator) / 1_000_000_000
    }

    private static let clock: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    private static func seconds(_ clockUnits: UInt64) -> Double {
        seconds(clockUnits: clockUnits, numerator: clock.numer, denominator: clock.denom)
    }

    /// Reads one process. Nil when it has ended or belongs to someone else.
    public static func reading(of pid: pid_t) -> ProcessReading? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        let now = mach_absolute_time()
        return ProcessReading(
            processorSeconds: seconds(info.ri_user_time + info.ri_system_time),
            runningSeconds: now > info.ri_proc_start_abstime ? seconds(now - info.ri_proc_start_abstime) : 0,
            footprintBytes: info.ri_phys_footprint,
            peakFootprintBytes: info.ri_lifetime_max_phys_footprint,
            residentBytes: info.ri_resident_size
        )
    }

    /// The processes a process started that are still running.
    public static func children(of pid: pid_t = getpid()) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 64)
        let count = proc_listchildpids(pid, &pids, Int32(MemoryLayout<pid_t>.size * pids.count))
        guard count > 0 else { return [] }
        return pids.prefix(Int(count)).filter { $0 > 0 }
    }

    /// A process's name, as Activity Monitor lists it.
    public static func name(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }

    /// Processor time of the processes this one started that have ended.
    public static func finishedChildrenProcessorSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_CHILDREN, &usage) == 0 else { return 0 }
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    /// What this process and the processes it started are using now. Nil when the system gives no reading.
    public static func current() -> ResourceSample? {
        guard let app = reading(of: getpid()) else { return nil }
        var processorSeconds = finishedChildrenProcessorSeconds()
        var footprint: UInt64 = 0
        var names: [String] = []
        for child in children() {
            guard let reading = reading(of: child) else { continue }
            processorSeconds += reading.processorSeconds
            footprint += reading.footprintBytes
            names.append(name(of: child) ?? "pid \(child)")
        }
        return ResourceSample(
            app: app, helperProcessorSeconds: processorSeconds, helperFootprintBytes: footprint,
            helperNames: names.sorted()
        )
    }
}

/// Processor use over the last minute, worked out from samples taken every few seconds.
public struct ResourceMeter: Sendable {
    /// How far back the recent figure looks.
    public static let window: TimeInterval = 60
    /// How often the app takes a sample.
    public static let interval: TimeInterval = 5
    /// Two samples closer together than this say too little to make a percentage of.
    public static let shortestSpan: TimeInterval = 3

    private struct Point: Sendable {
        let at: Double
        let app: Double
        let helpers: Double
    }

    private var points: [Point] = []
    public private(set) var latest: ResourceSample?

    public init() {}

    public mutating func note(_ sample: ResourceSample) {
        latest = sample
        let point = Point(
            at: sample.app.runningSeconds, app: sample.app.processorSeconds, helpers: sample.helperProcessorSeconds
        )
        if let last = points.last {
            // Time that has not moved on adds nothing. Processor time that went down is a helper caught
            // between ending and being counted among the ended: the next sample has it again.
            guard point.at > last.at, point.app >= last.app, point.helpers >= last.helpers else { return }
        }
        points.append(point)
        points.removeAll { $0.at < point.at - Self.window }
    }

    /// The figures to show. Nil until a sample has been taken.
    public var report: ResourceReport? {
        guard let latest else { return nil }
        func percent(_ seconds: Double, over span: Double) -> Double? {
            span > 0 ? Self.rounded(max(0, seconds) / span * 100) : nil
        }
        var recent: (app: Double, helpers: Double, span: Double)?
        if let first = points.first, let last = points.last, last.at - first.at >= Self.shortestSpan {
            recent = (last.app - first.app, last.helpers - first.helpers, last.at - first.at)
        }
        let running = latest.app.runningSeconds
        return ResourceReport(
            processorPercent: recent.flatMap { percent($0.app + $0.helpers, over: $0.span) },
            processorWindowSeconds: recent.map { Int($0.span.rounded()) },
            appProcessorPercent: recent.flatMap { percent($0.app, over: $0.span) },
            helperProcessorPercent: recent.flatMap { percent($0.helpers, over: $0.span) },
            processorPercentSinceLaunch: running >= Self.shortestSpan
                ? percent(latest.app.processorSeconds + latest.helperProcessorSeconds, over: running) : nil,
            memoryBytes: latest.app.footprintBytes + latest.helperFootprintBytes,
            appMemoryBytes: latest.app.footprintBytes,
            appPeakMemoryBytes: latest.app.peakFootprintBytes,
            appResidentBytes: latest.app.residentBytes,
            helperMemoryBytes: latest.helperFootprintBytes,
            helperProcesses: latest.helperNames
        )
    }

    private static func rounded(_ percent: Double) -> Double { (percent * 100).rounded() / 100 }
}

/// What RateCue is using, as the menu shows it and `menu-status` carries it. Percentages are of one
/// processor core: 100 is one core kept busy. Memory is in bytes.
public struct ResourceReport: Codable, Equatable, Sendable {
    /// The app and its helpers together, over the last `processorWindowSeconds`. Nil until measured.
    public let processorPercent: Double?
    public let processorWindowSeconds: Int?
    public let appProcessorPercent: Double?
    public let helperProcessorPercent: Double?
    /// The app and its helpers together, over the time the Mac has been awake since the app started.
    public let processorPercentSinceLaunch: Double?
    /// The app and its running helpers together.
    public let memoryBytes: UInt64
    public let appMemoryBytes: UInt64
    public let appPeakMemoryBytes: UInt64
    public let appResidentBytes: UInt64
    public let helperMemoryBytes: UInt64
    public let helperProcesses: [String]

    public init(
        processorPercent: Double?, processorWindowSeconds: Int?, appProcessorPercent: Double?,
        helperProcessorPercent: Double?, processorPercentSinceLaunch: Double?, memoryBytes: UInt64,
        appMemoryBytes: UInt64, appPeakMemoryBytes: UInt64, appResidentBytes: UInt64,
        helperMemoryBytes: UInt64, helperProcesses: [String]
    ) {
        self.processorPercent = processorPercent
        self.processorWindowSeconds = processorWindowSeconds
        self.appProcessorPercent = appProcessorPercent
        self.helperProcessorPercent = helperProcessorPercent
        self.processorPercentSinceLaunch = processorPercentSinceLaunch
        self.memoryBytes = memoryBytes
        self.appMemoryBytes = appMemoryBytes
        self.appPeakMemoryBytes = appPeakMemoryBytes
        self.appResidentBytes = appResidentBytes
        self.helperMemoryBytes = helperMemoryBytes
        self.helperProcesses = helperProcesses
    }

    static func percentText(_ percent: Double) -> String {
        percent < 0.05 ? "under 0.1%" : String(format: "%.1f%%", percent)
    }

    /// Megabytes of 1,048,576 bytes, as `top` counts them.
    static func memoryText(_ bytes: UInt64) -> String {
        let megabytes = Double(bytes) / 1_048_576
        return megabytes < 9.95 ? String(format: "%.1f MB", megabytes) : String(format: "%.0f MB", megabytes)
    }

    private var hasHelpers: Bool { !helperProcesses.isEmpty }

    private var windowText: String {
        guard let seconds = processorWindowSeconds, seconds < 55 else { return "the last minute" }
        return "the last \(seconds) seconds"
    }

    /// The Processor line in Advanced Diagnostics and Copy Diagnostics.
    public var processorLine: String {
        let sinceLaunch = processorPercentSinceLaunch.map { "\(Self.percentText($0)) since launch" }
        guard let processorPercent else {
            return "Processor: measuring" + (sinceLaunch.map { "; \($0)" } ?? "")
        }
        var line = "Processor: \(Self.percentText(processorPercent)) of one core over \(windowText)"
        // Helpers that ended inside the window still count, so the split is shown whenever they used any.
        if let appProcessorPercent, let helperProcessorPercent, hasHelpers || helperProcessorPercent >= 0.05 {
            line += " (app \(Self.percentText(appProcessorPercent)), helpers \(Self.percentText(helperProcessorPercent)))"
        }
        return line + (sinceLaunch.map { "; \($0)" } ?? "")
    }

    /// The Memory line in Advanced Diagnostics.
    public var memoryLine: String {
        "Memory: \(Self.memoryText(memoryBytes))"
            + (hasHelpers ? " (app \(Self.memoryText(appMemoryBytes)), helpers \(Self.memoryText(helperMemoryBytes)))" : "")
    }

    /// What the two lines count, for the rows' tooltips.
    public var explanation: String {
        let helpers = hasHelpers
            ? "Helpers are the processes RateCue started, listed there under their own names: \(helperProcesses.joined(separator: ", "))."
            : "RateCue has no helper process running."
        return "The app is RateCue's row in Activity Monitor. \(helpers) "
            + "Memory is the Memory column there; the app has held \(Self.memoryText(appPeakMemoryBytes)) at most "
            + "and has \(Self.memoryText(appResidentBytes)) resident. "
            + "Not counted: what Music and the system do to answer RateCue."
    }

    /// The lines for Copy Diagnostics.
    public var diagnosticsLines: [String] {
        [
            processorLine,
            memoryLine + "; app resident \(Self.memoryText(appResidentBytes)), app peak \(Self.memoryText(appPeakMemoryBytes))",
            "Helper processes: \(hasHelpers ? helperProcesses.joined(separator: ", ") : "none")"
        ]
    }
}
