// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// What a four-character codec code says about the codec.
public enum AudioCodecCode {
    /// True for a lossy codec, false for a lossless one, and nil for a code that is not listed here.
    ///
    /// `paac` is what Music's file player logged for a catalog track delivered as a protected AAC file.
    /// `qaac` and `qlac` are the streaming player's codes, and its own reports bear them out: a `qaac`
    /// item reports no bit depth, a `qlac` item reports 16 or 24 bits. The others are Core Audio's codes
    /// for the same codecs, listed so that a plain file reads the same way. They have not been seen in a
    /// file player record.
    public static func isLossy(_ code: String) -> Bool? {
        switch code {
        case "paac", "qaac", "aac", "aach", "aacp", ".mp3": true
        case "alac", "qlac", "lpcm", "flac": false
        default: nil
        }
    }
}

/// Music's file player report for the track now playing: the one cue about the format of a track for
/// which Music's scripting interface gives no rate. When cues are few, the best information is shown as
/// an estimate.
public struct FilePlayerCue: Equatable, Sendable {
    public let trackID: String
    /// Music's code for the codec, such as `paac`.
    public let codec: String
    /// The rate of the audio queue Music built for the item. Nil when that record was not seen.
    public let rate: Int?

    public init(trackID: String, codec: String, rate: Int?) {
        self.trackID = trackID
        self.codec = codec
        self.rate = rate
    }

    public var isLossy: Bool? { AudioCodecCode.isLossy(codec) }

    /// Whether the report leaves nothing for a read of Music's Lossless panel to find. Music shows
    /// that panel for a lossless rendition, so a lossy code rules it out, with or without a rate. A
    /// lossless code leaves the bit depth to be read, and an unknown code rules nothing out.
    public var rulesOutLosslessPanel: Bool { isLossy == true }

    /// What the diagnostics give as the automatic panel read's result for such a track.
    public var panelNotReadText: String {
        "Not read: Music plays this track as a lossy file (\(codec)), which has no Lossless panel."
    }

    /// The diagnostics line.
    public var statusText: String {
        guard let rate else {
            return "\(codec); the audio queue that gives its rate was not seen, so nothing is shown from it"
        }
        return switch isLossy {
        case true?: "\(codec) at \(rate) Hz; shown as lossy, an estimate from Music's file player report"
        case false?: "\(codec) at \(rate) Hz; a lossless file, and its bit depth is not in the report"
        case nil: "\(codec) at \(rate) Hz; the code is not one RateCue knows, so only the rate is shown"
        }
    }
}

/// Follows the items Music plays with its file player.
///
/// Music plays some tracks outside its streaming player. Seen for a catalog track that reached the Mac
/// as a protected AAC file: Music's scripting interface gave no sample rate, kind or location for it,
/// and the streaming player logged nothing. The file player logs three records of its own. When it
/// makes the item's audio render pipeline it names the item and the pipeline, about 10 ms after the
/// audio queue behind that pipeline is logged with its codec and rate. When the item begins to render,
/// it reports the item and the codec. The report ties the item to a track by its time, as the streaming
/// player's report does, and the other two give the rate.
///
/// This is unverified evidence: Music's own statement about a queue item. It is kept apart from
/// `DecoderLifecycleTracker`, so nothing here reaches the switcher.
public struct FilePlayerTracker: Sendable {
    struct Report: Equatable, Sendable {
        let lifecycle: String
        let at: Date
        let codec: String
        var trackID: String?
    }

    struct Pipeline: Equatable, Sendable {
        let lifecycle: String
        let label: String
        let at: Date
    }

    struct Queue: Equatable, Sendable {
        let label: String
        let at: Date
        let codec: String
        let rate: Int
    }

    public struct Evidence: Equatable, Sendable {
        public let lifecycle: String
        /// When the item began to render.
        public let at: Date
        public let codec: String
        /// Nil when the audio queue of the item's pipeline was not seen, or names another codec.
        public let rate: Int?
        /// False when reports too close to tell apart agree on the format: none can be recorded as the track's.
        public let attributable: Bool
    }

    public static let capacity = 16
    /// The streaming player builds an audio queue for each of its items too, and those records are
    /// read with the rest.
    static let queueCapacity = 32
    /// Music logs the audio queue about 10 ms before the pipeline that wraps it. Music uses a pipeline
    /// label again over time, so a queue further from the pipeline than this is another pipeline's.
    static let queueWindow: TimeInterval = 1

    private var reports: [Report] = []
    private var pipelines: [Pipeline] = []
    private var queues: [Queue] = []

    public init() {}

    public var reportCount: Int { reports.count }

    public mutating func ingest(_ events: [MusicDecoderEvent]) {
        for event in events { ingest(event) }
    }

    /// Returns true when the record is a file player report that was not already held.
    @discardableResult
    public mutating func ingest(_ event: MusicDecoderEvent) -> Bool {
        switch event.kind {
        case .fileReported:
            guard !event.lifecycle.isEmpty, let codec = event.codec else { return false }
            // The live stream and a read of the log can both deliver one record.
            guard !reports.contains(where: {
                $0.lifecycle == event.lifecycle && abs($0.at.timeIntervalSince(event.at)) < 0.0005
            }) else { return false }
            reports.insert(
                Report(lifecycle: event.lifecycle, at: event.at, codec: codec),
                at: reports.firstIndex { $0.at > event.at } ?? reports.count
            )
            if reports.count > Self.capacity { reports.removeFirst(reports.count - Self.capacity) }
            return true
        case .filePipelineCreated:
            guard !event.lifecycle.isEmpty, let label = event.pipeline else { return false }
            let pipeline = Pipeline(lifecycle: event.lifecycle, label: label, at: event.at)
            guard !pipelines.contains(pipeline) else { return false }
            pipelines.insert(pipeline, at: pipelines.firstIndex { $0.at > event.at } ?? pipelines.count)
            if pipelines.count > Self.capacity { pipelines.removeFirst(pipelines.count - Self.capacity) }
            return false
        case .audioQueueBuilt:
            guard let label = event.pipeline, let codec = event.codec, let rate = event.rate else { return false }
            let queue = Queue(label: label, at: event.at, codec: codec, rate: rate)
            guard !queues.contains(queue) else { return false }
            queues.insert(queue, at: queues.firstIndex { $0.at > event.at } ?? queues.count)
            if queues.count > Self.queueCapacity { queues.removeFirst(queues.count - Self.queueCapacity) }
            return false
        case .queued, .queuedLossy, .prebuffered, .prebufferedLossy, .orderedRendering, .reported,
             .skipRequested, .backRequested, .streamChosen:
            return false
        }
    }

    /// The rate of the audio queue behind the pipeline Music last made for the item. Nil when either
    /// record was not seen, or when the queue is for a codec other than the one the item reported.
    private func rate(of report: Report) -> Int? {
        guard let pipeline = pipelines.last(where: { $0.lifecycle == report.lifecycle }) else { return nil }
        let queue = queues
            .filter { $0.label == pipeline.label && abs($0.at.timeIntervalSince(pipeline.at)) <= Self.queueWindow }
            .min { abs($0.at.timeIntervalSince(pipeline.at)) < abs($1.at.timeIntervalSince(pipeline.at)) }
        guard let queue, queue.codec == report.codec else { return nil }
        return queue.rate
    }

    /// Records that an item belongs to a track, so its report stays the track's across a pause, a seek
    /// and a restart, and cannot be claimed by another track.
    public mutating func attribute(_ lifecycle: String, to trackID: String) {
        guard !trackID.isEmpty else { return }
        for index in reports.indices where reports[index].lifecycle == lifecycle {
            reports[index].trackID = trackID
        }
    }

    /// The file player's report for the track Music shows as current.
    ///
    /// A report no track has claimed qualifies when it coincides with the estimated start of the track.
    /// The nearest one is taken. Reports too close to tell apart that differ in format are withheld.
    /// Failing that, the most recent report already recorded as this track's stands.
    public func evidence(
        trackID: String, estimatedStart: Date, tolerance: TimeInterval = DecoderLifecycleTracker.startTolerance
    ) -> Evidence? {
        func evidence(_ report: Report, attributable: Bool) -> Evidence {
            Evidence(
                lifecycle: report.lifecycle, at: report.at, codec: report.codec, rate: rate(of: report),
                attributable: attributable
            )
        }
        let fresh = reports
            .filter { $0.trackID == nil }
            .map { ($0, abs($0.at.timeIntervalSince(estimatedStart))) }
            .filter { $0.1 <= tolerance }
            .sorted { $0.1 < $1.1 }
        if let nearest = fresh.first {
            let competing = fresh.prefix { $0.1 - nearest.1 < DecoderLifecycleTracker.competingMargin }.map(\.0)
            let rate = rate(of: nearest.0)
            guard competing.allSatisfy({ $0.codec == nearest.0.codec && self.rate(of: $0) == rate }) else {
                return nil
            }
            return evidence(nearest.0, attributable: competing.count == 1)
        }
        return reports.last { $0.trackID == trackID }.map { evidence($0, attributable: true) }
    }

    /// The most recent report and its rate, for `decoder-status`. Not attributed to a track.
    public var latest: Evidence? {
        reports.last.map {
            Evidence(lifecycle: $0.lifecycle, at: $0.at, codec: $0.codec, rate: rate(of: $0), attributable: false)
        }
    }
}
