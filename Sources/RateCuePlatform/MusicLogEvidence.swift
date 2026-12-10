// SPDX-License-Identifier: GPL-3.0-only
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

public struct MusicPlaybackLogAnchor: Sendable {
    private var trackID: String?
    private var startedAt: Date?
    private var interrupted = false
    private var lastPosition: Double?
    private var lastPlayingAt: Date?

    public init() {}

    public mutating func observe(_ playback: Playback?, at: Date, restarted: Bool = false) {
        guard let playback else { return }
        switch playback.state {
        case .playing:
            guard let trackID = playback.trackID, !trackID.isEmpty,
                  let position = playback.position, position.isFinite, position >= 0 else { return }
            let resumedFromBeginning = interrupted && position < 1 && (lastPosition ?? position) >= 1
            if restarted || self.trackID != trackID || startedAt == nil || resumedFromBeginning {
                var start = at.addingTimeInterval(-position)
                // Music can show a new track before it resets the position. The new track cannot have
                // started before the moment another track was last seen playing without interruption.
                if !restarted, !interrupted, let previous = self.trackID, previous != trackID,
                   let lastPlayingAt, lastPlayingAt <= at {
                    start = max(start, lastPlayingAt)
                }
                self.trackID = trackID
                startedAt = start
            }
            lastPosition = position
            lastPlayingAt = at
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

    /// Recognized decoder records around a moment, for a tracker that was not following the live stream then.
    public static func collectEvents(around date: Date, radius: TimeInterval = 30) throws -> [MusicDecoderEvent] {
        try MusicDecoderEventParser.events(jsonArray: show(
            arguments: window(around: date, radius: radius), predicate: MusicDecoderEventParser.predicate
        ))
    }

    /// Recognized decoder records between two moments, for a stretch in which nothing was following
    /// the live stream: the time RateCue was not running.
    public static func collectEvents(from start: Date, to end: Date) throws -> [MusicDecoderEvent] {
        try MusicDecoderEventParser.events(jsonArray: show(
            arguments: window(from: min(start, end), to: max(start, end)),
            predicate: MusicDecoderEventParser.predicate
        ))
    }

    public static func collectEvents(last seconds: Int) throws -> [MusicDecoderEvent] {
        try MusicDecoderEventParser.events(jsonArray: show(
            arguments: ["--last", "\(max(1, min(3_600, seconds)))s"], predicate: MusicDecoderEventParser.predicate
        ))
    }

    private static func window(around date: Date, radius: TimeInterval) -> [String] {
        window(from: date.addingTimeInterval(-max(1, radius)), to: date.addingTimeInterval(max(1, radius)))
    }

    static func window(from start: Date, to end: Date) -> [String] {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ssxx"
        format.timeZone = TimeZone(secondsFromGMT: 0)
        // Whole-second bounds: widen by one so the edges are not truncated away.
        return [
            "--start", format.string(from: start.addingTimeInterval(-1)),
            "--end", format.string(from: end.addingTimeInterval(1))
        ]
    }

    private static func collect(arguments: [String]) throws -> [MusicLogEvidence] {
        try parse(show(
            arguments: arguments,
            predicate: #"process == "Music" AND (eventMessage CONTAINS "fpfs_StartTrackPlaying" OR eventMessage CONTAINS "fpfs_ReportAudioPlaybackThroughFigLog" OR eventMessage CONTAINS "AudioGroup audio-alac-stereo")"#
        ))
    }

    private static func show(arguments: [String], predicate: String) throws -> Data {
        try run(
            executable: URL(fileURLWithPath: "/usr/bin/log"),
            arguments: ["show"] + arguments + ["--style", "json", "--predicate", predicate]
        )
    }

    static func run(executable: URL, arguments: [String], deadline seconds: TimeInterval = 20) throws -> Data {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let deadline = ProcessDeadline(process)
        deadline.schedule(seconds: seconds)
        // Read both at once: a child that fills one pipe while the other is being read would stop.
        let errorText = ErrorText()
        let reading = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: reading) {
            errorText.set(errors.fileHandleForReading.readDataToEndOfFile())
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        reading.wait()
        guard process.terminationStatus == 0 else {
            // What the tool said is why it failed. One that said nothing was stopped at the deadline
            // or failed without a word.
            let reason = MusicLogAccess.reason(errorOutput: errorText.value)
                ?? "The system log query failed or timed out."
            throw NSError(domain: "MusicLogEvidenceReader", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: reason])
        }
        return data
    }

    private final class ErrorText: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func set(_ data: Data) { lock.withLock { self.data = data } }
        var value: String { lock.withLock { String(decoding: data.prefix(4096), as: UTF8.self) } }
    }
}
