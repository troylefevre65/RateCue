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
    /// Since when Music has answered every look: when the first of them began. Nil after one that it gave no answer to.
    public private(set) var answersSince: TimeInterval?

    public init() {}

    public mutating func retainPrevious(
        observedPlaybackAvailable: Bool, sameProcess: Bool, previousWasPlaying: Bool, lookedAt: TimeInterval
    ) -> Bool {
        guard !observedPlaybackAvailable else {
            misses = 0
            answersSince = answersSince ?? lookedAt
            return false
        }
        answersSince = nil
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
    /// When the track was last seen, playing or paused.
    private var lastSeenAt: Date?

    public init() {}

    public mutating func observe(_ playback: Playback?, at: Date, restarted: Bool = false) {
        guard let playback else { return }
        switch playback.state {
        case .playing:
            guard let trackID = playback.trackID, !trackID.isEmpty else { return }
            guard let position = playback.position, position.isFinite, position >= 0 else {
                // Another track plays, and Music gives no position with it yet. The start kept is over with that: a skip
                // taken back at once leads to the track before, which begins anew.
                if self.trackID != trackID { startedAt = nil }
                return
            }
            let resumedFromBeginning = interrupted && position < 1 && (lastPosition ?? position) >= 1
            if restarted || self.trackID != trackID || startedAt == nil || resumedFromBeginning {
                var start = at.addingTimeInterval(-position)
                // Music can show a new track before it resets the position. The new track cannot have started before
                // the moment another track was last seen, be it playing or paused.
                if !restarted, let previous = self.trackID, previous != trackID, let lastSeenAt, lastSeenAt <= at {
                    start = max(start, lastSeenAt)
                }
                self.trackID = trackID
                startedAt = start
            }
            lastPosition = position
            lastSeenAt = at
            interrupted = false
        case .paused, .stopped:
            if let trackID, playback.pausedIn == trackID { lastSeenAt = at }
            interrupted = true
        }
    }

    public func startedAt(for trackID: String) -> Date? {
        self.trackID == trackID ? startedAt : nil
    }
}

/// Tells the first record of an item starting from the records that follow it.
///
/// Music logs the start of an item in several records within a few hundredths of a second: the start
/// of buffering, the order to render, the decoder's report. The first calls for a new look at Music.
/// A look already under way that began before it may be showing the track before: it can show the
/// item's report and does not record the item as that track's (`Evidence.mayBeRecorded`). The rest
/// say nothing new: a look that began after the first is as good after them as before. Treating
/// each as a new start threw away the answer Music was giving, two or three times over, each time
/// a track was started.
public struct ItemStartWatch: Sendable {
    /// How long after the first record of an item's start its other records can follow.
    public static let window: TimeInterval = 1

    private var last: (lifecycle: String, at: Date)?
    private var began: (lifecycle: String, at: Date)?

    public init() {}

    /// True when the record is the first sign that the item is starting: no record of the same item
    /// was noted within `window` before it. A record of another item, or a later one of this item,
    /// is a start of its own.
    public mutating func isFirstRecord(of lifecycle: String, at: Date) -> Bool {
        defer { last = (lifecycle, at) }
        if let last, last.lifecycle == lifecycle, abs(at.timeIntervalSince(last.at)) <= Self.window { return false }
        began = (lifecycle, at)
        return true
    }

    /// When Music logged the first record of the item's start, if that start is the last one noted.
    public func startLogged(of lifecycle: String) -> Date? {
        began?.lifecycle == lifecycle ? began?.at : nil
    }
}

/// What RateCue saw of one change of track, for the session log: how the track before stood against
/// its end, how far into the new track Music was when it first showed it, and how long RateCue had
/// gone without looking.
public struct TrackChangeTiming: Equatable, Sendable {
    /// How near its end the track before must have stood, by its own position carried to the first
    /// sight of the next one, to have played to its end. A look takes about a tenth of a second,
    /// and Music's position can be that much out.
    public static let endTolerance: TimeInterval = 0.25
    /// The longest time since the look before for which that look still says where the track before
    /// stood. RateCue looks about every 0.4 seconds while music plays, and a look Music refuses as
    /// the track changes doubles that.
    public static let longestGap: TimeInterval = 1
    /// How near the position given with a new track must be to the position the track before had
    /// reached, for it to be that track's position and not the new one's.
    public static let carriedPositionTolerance: TimeInterval = 0.5

    public let remainingBefore: TimeInterval?
    public let positionNow: Double?
    public let sinceLastSample: TimeInterval
    /// Where the track before stood when this one was first seen: its last position and the time
    /// since. Nil when Music gave no position for it.
    public let positionBefore: Double?

    public init(
        remainingBefore: TimeInterval?, positionNow: Double?, sinceLastSample: TimeInterval,
        positionBefore: Double? = nil
    ) {
        self.remainingBefore = remainingBefore
        self.positionNow = positionNow
        self.sinceLastSample = sinceLastSample
        self.positionBefore = positionBefore
    }

    /// A track's position `sampleAge` after Music gave `position`, while it plays. Nil when Music
    /// gave none.
    public static func carried(position: Double?, sampleAge: TimeInterval) -> Double? {
        guard let position, position.isFinite, sampleAge.isFinite else { return nil }
        return position + max(0, sampleAge)
    }

    /// True when the track before had played to its end when this one was first seen: by its own
    /// position it was within `endTolerance` of its end or past it, and RateCue had seen it playing
    /// within `longestGap`. Such a track was not cut short by a track started by hand, unless that
    /// was done in its last moments: the one that followed it is the one Music had queued behind it.
    public var followedTheEnd: Bool {
        guard let remainingBefore, sinceLastSample.isFinite, sinceLastSample <= Self.longestGap else { return false }
        return remainingBefore <= Self.endTolerance
    }

    /// True when the position Music gave with this track is the one the track before had reached.
    /// Music can show a new track before it resets the position, and for that one look the position
    /// says nothing about the new track. Taken as the new track's, it would put that track's start
    /// before the last look at the one before, by about the whole length of that one.
    public var positionIsOfTrackBefore: Bool {
        guard let positionNow, let positionBefore, positionNow > sinceLastSample else { return false }
        return abs(positionNow - positionBefore) <= Self.carriedPositionTolerance
    }

    /// What was left of a track, in seconds, `sampleAge` after Music gave `position`: the distance to
    /// `finish`, the position at which Music stops playing it. Negative past the end. Nil when Music
    /// gave no position or no end.
    public static func remaining(position: Double?, finish: Double?, sampleAge: TimeInterval) -> TimeInterval? {
        guard let position, let finish, position.isFinite, finish.isFinite, finish > 0, sampleAge.isFinite else {
            return nil
        }
        return finish - (position + max(0, sampleAge))
    }

    public var logLine: String {
        func seconds(_ value: TimeInterval) -> String { String(format: "%.2f s", value) }
        let before = remainingBefore.map {
            $0 >= 0 ? "the track before had \(seconds($0)) left" : "the track before was \(seconds(-$0)) past its end"
        } ?? "the track before gave no position"
        let now = positionNow.map { "this one was \(seconds($0)) in" } ?? "this one gave no position"
        return "Track change seen: \(before); \(now); \(seconds(sinceLastSample)) since the last look."
    }
}

/// When the track before the one now playing began, as RateCue saw it. An item Music prepared ahead
/// began to report while that track was playing, which is what ties it to the track that followed.
public struct TrackStartHistory: Equatable, Sendable {
    private var trackID: String?
    private var startedAt: Date?
    /// When the track before the current one began. Nil until a second track has been seen.
    public private(set) var previousStart: Date?

    public init() {}

    /// Notes the track Music shows as playing and when it began.
    public mutating func note(trackID: String, startedAt: Date) {
        if self.trackID == trackID {
            // Starting a track over moves its start. When it first began is what places the item
            // Music prepared behind it.
            self.startedAt = min(self.startedAt ?? startedAt, startedAt)
        } else {
            previousStart = self.startedAt
            self.trackID = trackID
            self.startedAt = startedAt
        }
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

    /// A stretch of the log: the last so many seconds, or between two moments.
    enum Window: Equatable {
        case last(Int)
        case between(Date, Date)

        /// How `log show` is asked for it.
        var arguments: [String] {
            switch self {
            case let .last(seconds): ["--last", "\(seconds)s"]
            case let .between(start, end): MusicLogEvidenceReader.window(from: start, to: end)
            }
        }

        /// The same stretch as two moments, with the second of slack `log show` is given at each end.
        func bounds(now: Date = Date()) -> (start: Date, end: Date) {
            switch self {
            case let .last(seconds): (now.addingTimeInterval(-Double(seconds) - 1), now.addingTimeInterval(1))
            case let .between(start, end): (start.addingTimeInterval(-1), end.addingTimeInterval(1))
            }
        }
    }

    public static func collect(last seconds: Int = 6) throws -> [MusicLogEvidence] {
        try parse(records(
            .last(max(1, min(900, seconds))),
            predicate: #"process == "Music" AND (eventMessage CONTAINS "fpfs_StartTrackPlaying" OR eventMessage CONTAINS "fpfs_ReportAudioPlaybackThroughFigLog" OR eventMessage CONTAINS "AudioGroup audio-alac-stereo")"#
        ))
    }

    /// Recognized decoder records around a moment, for a tracker that was not following the live stream then.
    public static func collectEvents(around date: Date, radius: TimeInterval = 30) throws -> [MusicDecoderEvent] {
        try collectEvents(from: date.addingTimeInterval(-max(1, radius)), to: date.addingTimeInterval(max(1, radius)))
    }

    /// Recognized decoder records between two moments, for a stretch in which nothing was following
    /// the live stream: the time RateCue was not running.
    public static func collectEvents(from start: Date, to end: Date) throws -> [MusicDecoderEvent] {
        try MusicDecoderEventParser.events(jsonArray: records(
            .between(min(start, end), max(start, end)), predicate: MusicDecoderEventParser.predicate
        ))
    }

    public static func collectEvents(last seconds: Int) throws -> [MusicDecoderEvent] {
        try MusicDecoderEventParser.events(jsonArray: records(
            .last(max(1, min(3_600, seconds))), predicate: MusicDecoderEventParser.predicate
        ))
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

    /// The records of a stretch of time as one JSON array: asked of the log, or, for an account that
    /// reads through the log helper, taken from the file it keeps. That file holds only records the
    /// decoder predicate matches, which are all that either parser reads.
    private static func records(_ window: Window, predicate: String) throws -> Data {
        switch MusicLogAccess.source() {
        case .systemLog:
            return try show(arguments: window.arguments, predicate: predicate)
        case let .helper(paths):
            let bounds = window.bounds()
            return try MusicLogHelper.records(paths: paths, from: bounds.start, to: bounds.end)
        }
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
