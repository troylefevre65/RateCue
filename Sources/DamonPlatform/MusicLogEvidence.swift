import Foundation

public struct MusicLogEvidence: Equatable, Sendable, Encodable {
    public enum Source: String, Sendable, Encodable {
        case decoder
        case alternate
    }

    public let source: Source
    public let at: Date
    public let playbackStartAt: Date?
    public let rate: Int
    public let depth: Int
    /// Music's tag for one play instance of one queue item; process-local and never encoded.
    public let lifecycle: String?

    private enum CodingKeys: String, CodingKey { case source, at, playbackStartAt, rate, depth }

    public init(
        source: Source, at: Date, playbackStartAt: Date? = nil, rate: Int, depth: Int, lifecycle: String? = nil
    ) {
        self.source = source
        self.at = at
        self.playbackStartAt = playbackStartAt
        self.rate = rate
        self.depth = depth
        self.lifecycle = lifecycle
    }

    public func matches(
        reportedRate: Int, estimatedStart: Date, maximumStartOffset: TimeInterval = 15
    ) -> Bool {
        source == .decoder
            && [16, 24].contains(depth)
            && rate == reportedRate
            && playbackStartAt.map { abs($0.timeIntervalSince(estimatedStart)) <= maximumStartOffset } == true
    }
}

public struct MusicLogPlaybackContext: Sendable {
    private var trackID: String?
    private var lastRate: Int?
    public private(set) var previousRate: Int?
    public private(set) var trackChanged = false

    public init() {}

    public mutating func observe(trackID: String?, rate: Int?) {
        guard let trackID, !trackID.isEmpty else { return }
        if self.trackID != trackID {
            trackChanged = self.trackID != nil
            previousRate = lastRate
            self.trackID = trackID
        } else if let rate, let lastRate, rate != lastRate {
            previousRate = lastRate
        }
        if let rate {
            lastRate = rate
        }
    }
}

/// Selects an unverified decoder lifecycle using playback timing and rate.
public struct MusicLogLifecycleSelector: Sendable {
    /// Bounds early lifecycles on same-rate track changes to reduce stale attribution.
    public static let trackChangeEarlyStartLimit: TimeInterval = 5
    /// A queued lifecycle may prebuffer earlier, provided its report is fresh at the boundary.
    public static let trackChangePrebufferedStartLimit: TimeInterval = 30
    /// The nearest lifecycle must beat every competitor by this margin.
    public static let competingLifecycleMargin: TimeInterval = 3

    public let reportedRate: Int
    public let estimatedStart: Date
    public let maximumStartOffset: TimeInterval
    public let maximumEarlyStart: TimeInterval?
    public let maximumPrebufferedStartOffset: TimeInterval?
    /// Lifecycles already attributed to a different track; they cannot belong to this one.
    public var excludedLifecycles: Set<String> = []

    public init(
        reportedRate: Int, estimatedStart: Date, maximumStartOffset: TimeInterval = 15,
        maximumEarlyStart: TimeInterval? = nil,
        maximumPrebufferedStartOffset: TimeInterval? = nil
    ) {
        self.reportedRate = reportedRate
        self.estimatedStart = estimatedStart
        self.maximumStartOffset = maximumStartOffset
        self.maximumEarlyStart = maximumEarlyStart
        self.maximumPrebufferedStartOffset = maximumPrebufferedStartOffset
    }

    /// Rate changes use a normal 30-second start window. Same-rate track changes use a
    /// separate 30-second prebuffer window only when the decoder report is fresh at the boundary.
    public static func forEpoch(
        reportedRate: Int, estimatedStart: Date, previousKnownRate: Int?, trackChanged: Bool
    ) -> MusicLogLifecycleSelector {
        let rateChanged = previousKnownRate.map { $0 != reportedRate } ?? false
        return MusicLogLifecycleSelector(
            reportedRate: reportedRate, estimatedStart: estimatedStart,
            maximumStartOffset: rateChanged ? 30 : 15,
            maximumEarlyStart: trackChanged && !rateChanged ? trackChangeEarlyStartLimit : nil,
            maximumPrebufferedStartOffset: trackChanged && !rateChanged
                ? trackChangePrebufferedStartLimit : nil
        )
    }

    public func eligible(_ events: [MusicLogEvidence]) -> [MusicLogEvidence] {
        events.filter { event in
            guard event.playbackStartAt != nil else { return false }
            let normallyTimed = event.matches(
                reportedRate: reportedRate, estimatedStart: estimatedStart,
                maximumStartOffset: maximumStartOffset
            )
            let boundaryFreshPrebuffer = maximumPrebufferedStartOffset.flatMap { startLimit in
                maximumEarlyStart.map { reportLimit in
                    event.matches(
                        reportedRate: reportedRate, estimatedStart: estimatedStart,
                        maximumStartOffset: startLimit
                    )
                        && abs(event.at.timeIntervalSince(estimatedStart)) <= reportLimit
                }
            } ?? false
            guard normallyTimed || boundaryFreshPrebuffer else { return false }
            if let lifecycle = event.lifecycle, excludedLifecycles.contains(lifecycle) { return false }
            // Music can start a queued item early but reports its format when it begins rendering,
            // so the report time, not the start time, bounds how stale a lifecycle may be.
            if boundaryFreshPrebuffer { return true }
            return normallyTimed
                && (maximumEarlyStart.map { event.at >= estimatedStart.addingTimeInterval(-$0) } ?? true)
        }
    }

    private func nearestLifecycles(_ events: [MusicLogEvidence]) -> [[MusicLogEvidence]] {
        let lifecycles = Dictionary(grouping: eligible(events)) { $0.playbackStartAt! }
            .map { (offset: abs($0.key.timeIntervalSince(estimatedStart)), reports: $0.value) }
            .sorted { $0.offset < $1.offset }
        guard let nearest = lifecycles.first else { return [] }
        return lifecycles.prefix { $0.offset - nearest.offset < Self.competingLifecycleMargin }.map(\.reports)
    }

    /// Lifecycles too close to tell apart are ambiguous only when they disagree about the depth.
    public func select(from events: [MusicLogEvidence]) -> MusicLogEvidence? {
        let competing = nearestLifecycles(events)
        guard let nearest = competing.first,
              Set(competing.joined().map(\.depth)).count == 1 else { return nil }
        return nearest.max { $0.at < $1.at }
    }

    /// The lifecycle that can be recorded as this track's: only when no competitor was near it.
    public func attributableLifecycle(from events: [MusicLogEvidence]) -> String? {
        let competing = nearestLifecycles(events)
        guard competing.count == 1, Set(competing[0].map(\.depth)).count == 1 else { return nil }
        return competing[0].compactMap(\.lifecycle).first
    }
}

/// Remembers which track each recently selected lifecycle belonged to, so that a restart of one
/// track is not mistaken for the start of the next. An incorrect attribution may exclude valid evidence.
public struct MusicLogLifecycleLedger: Sendable {
    public static let capacity = 32
    private var tracks: [(lifecycle: String, trackID: String)] = []

    public init() {}

    public mutating func attribute(_ lifecycle: String, to trackID: String) {
        tracks.removeAll { $0.lifecycle == lifecycle }
        tracks.append((lifecycle, trackID))
        if tracks.count > Self.capacity { tracks.removeFirst(tracks.count - Self.capacity) }
    }

    public func lifecycles(notBelongingTo trackID: String) -> Set<String> {
        Set(tracks.filter { $0.trackID != trackID }.map(\.lifecycle))
    }
}

public enum MusicLogProbeTiming {
    public static let firstProbeDelay: TimeInterval = 0.1
    public static let retryDelays: [TimeInterval] = [0, 0.25, 0.75, 1.5, 3, 6, 12]
    public static let maximumAttempts = retryDelays.count + 1

    public static func nextProbe(after completionAt: TimeInterval, attempts: Int) -> TimeInterval? {
        guard attempts > 0, attempts <= retryDelays.count else { return nil }
        return completionAt + retryDelays[attempts - 1]
    }
}

public struct TransientPlaybackObservationHold: Sendable {
    public static let limit = 2
    private var misses = 0

    public init() {}

    public mutating func retainPrevious(
        observedPlaybackAvailable: Bool, sameProcess: Bool, previousWasPlaying: Bool
    ) -> Bool {
        guard !observedPlaybackAvailable else {
            misses = 0
            return false
        }
        guard sameProcess, previousWasPlaying, misses < Self.limit else { return false }
        misses += 1
        return true
    }
}

public enum PlaybackObservationRecovery {
    public static let maximumGapSeconds: TimeInterval = 300
    public static let positionToleranceSeconds: TimeInterval = 15

    public static func canRestore(
        previous: PlaybackSample, current: PlaybackSample, sameProcess: Bool
    ) -> Bool {
        guard sameProcess,
              let old = previous.playback, old.state == .playing,
              let currentPlayback = current.playback, currentPlayback.state == .playing,
              let oldTrackID = old.trackID, !oldTrackID.isEmpty,
              oldTrackID == currentPlayback.trackID,
              let oldRate = old.reportedRate, oldRate > 0,
              oldRate == currentPlayback.reportedRate,
              let oldPosition = old.position, oldPosition.isFinite,
              let currentPosition = currentPlayback.position, currentPosition.isFinite else {
            return false
        }
        let gap = current.at - previous.at
        guard (0...Self.maximumGapSeconds).contains(gap) else { return false }
        return abs(currentPosition - (oldPosition + gap)) <= Self.positionToleranceSeconds
    }
}

public struct MusicPlaybackLogAnchor: Sendable {
    private var trackID: String?
    private var startedAt: Date?
    private var interrupted = false
    private var lastPosition: Double?

    public init() {}

    public mutating func observe(_ playback: Playback?, at: Date, restarted: Bool = false) {
        guard let playback else { return }
        switch playback.state {
        case .playing:
            guard let trackID = playback.trackID, !trackID.isEmpty,
                  let position = playback.position, position.isFinite, position >= 0 else { return }
            let resumedFromBeginning = interrupted && position < 1 && (lastPosition ?? position) >= 1
            if restarted || self.trackID != trackID || startedAt == nil || resumedFromBeginning {
                self.trackID = trackID
                startedAt = at.addingTimeInterval(-position)
            }
            lastPosition = position
            interrupted = false
        case .paused, .stopped:
            interrupted = true
        }
    }

    public func startedAt(for trackID: String) -> Date? {
        self.trackID == trackID ? startedAt : nil
    }
}

public enum MusicLogEvidenceReader {
    private final class ProcessDeadline: @unchecked Sendable {
        private let process: Process
        private let lock = NSLock()
        private var cancelled = false

        init(_ process: Process) {
            self.process = process
        }

        func schedule(seconds: TimeInterval) {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
                self.lock.lock()
                let shouldTerminate = !self.cancelled
                self.lock.unlock()
                if shouldTerminate, self.process.isRunning { self.process.terminate() }
            }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }

    private struct Event: Decodable {
        let timestamp: String
        let eventMessage: String
    }

    public static func parse(_ data: Data) throws -> [MusicLogEvidence] {
        let events = try JSONDecoder().decode([Event].self, from: data)
        let reportPattern = #/\[SampleRate ([0-9]{5,6})\] \[BitDepth (8|16|20|24|32)\]/#
        let alternatePattern = #/AudioGroup audio-alac-stereo-([0-9]{5,6})-(8|16|20|24|32)/#
        let lifecyclePattern = #/(<[^>]*\|I\/[A-Z0-9.]+>)/#
        let timestampFormat = DateFormatter()
        timestampFormat.locale = Locale(identifier: "en_US_POSIX")
        timestampFormat.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSxx"
        timestampFormat.timeZone = TimeZone(secondsFromGMT: 0)
        let datedEvents = events.compactMap { event -> (Event, Date)? in
            timestampFormat.date(from: event.timestamp).map { (event, $0) }
        }.sorted { $0.1 < $1.1 }
        var starts: [String: Date] = [:]
        return datedEvents.compactMap { event, at in
            let lifecycleID = event.eventMessage.firstMatch(of: lifecyclePattern).map { String($0.1) }
            if event.eventMessage.contains("fpfs_StartTrackPlaying"), let lifecycleID {
                starts[lifecycleID] = at
                return nil
            }
            if let match = event.eventMessage.firstMatch(of: reportPattern),
               let rate = Int(match.1), let depth = Int(match.2),
               let lifecycleID, let start = starts[lifecycleID],
               at.timeIntervalSince(start) >= 0, at.timeIntervalSince(start) <= 90 {
                return MusicLogEvidence(
                    source: .decoder, at: at, playbackStartAt: start, rate: rate, depth: depth, lifecycle: lifecycleID
                )
            }
            if let match = event.eventMessage.firstMatch(of: alternatePattern),
               let rate = Int(match.1), let depth = Int(match.2) {
                return MusicLogEvidence(
                    source: .alternate, at: at, playbackStartAt: nil, rate: rate, depth: depth
                )
            }
            return nil
        }
    }

    public static func collect(last seconds: Int = 6) throws -> [MusicLogEvidence] {
        try collect(arguments: ["--last", "\(max(1, min(900, seconds)))s"])
    }

    public static func collect(around date: Date, radius: TimeInterval = 30) throws -> [MusicLogEvidence] {
        let start = date.addingTimeInterval(-max(1, radius))
        let end = date.addingTimeInterval(max(1, radius))
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ssxx"
        format.timeZone = TimeZone(secondsFromGMT: 0)
        return try collect(arguments: ["--start", format.string(from: start), "--end", format.string(from: end)])
    }

    private static func collect(arguments: [String]) throws -> [MusicLogEvidence] {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = ["show"] + arguments + [
            "--style", "json",
            "--predicate",
            #"process == "Music" AND (eventMessage CONTAINS "fpfs_StartTrackPlaying" OR eventMessage CONTAINS "fpfs_ReportAudioPlaybackThroughFigLog" OR eventMessage CONTAINS "AudioGroup audio-alac-stereo")"#
        ]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = ProcessDeadline(process)
        deadline.schedule(seconds: 20)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "MusicLogEvidenceReader", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "The system log query failed or timed out."])
        }
        return try parse(data)
    }
}
