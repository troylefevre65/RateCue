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
/// A fourth record gives the position at which the file player stops playing the item: it logs the
/// end it scheduled when it reports the item, and again after a seek. That can lie to either side of
/// the `finish` Music's scripting interface gives for the track. On December 24, 2026 the file player
/// scheduled 244.000 s for an item and played to there, and Music gave 242.200 s. For another it
/// scheduled 388.800 s and played to there, and Music's `finish` lay about 3 s further on.
///
/// When one file player item follows another, the report and the scheduled end of the second are
/// logged while the first still plays: 9.56 s before it ended, the one time this was seen. So the
/// report of such an item does not coincide with the start of its track.
///
/// This is unverified evidence: Music's own statement about a queue item. It is kept apart from
/// `DecoderLifecycleTracker`, and nothing here says what format the device is given. One thing
/// reaches the switcher: the end scheduled for the item playing, which says when a write made ahead
/// of the next track is due. See `PredictedTrackEnd`.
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

    struct ScheduledEnd: Equatable, Sendable {
        /// The item's tag alone, such as `I/DQV.01`.
        let item: String
        let at: Date
        let mediaEnd: Double
    }

    public struct Evidence: Equatable, Sendable {
        public let lifecycle: String
        /// When the file player reported the item: as it began to render, or ahead of that for an
        /// item that follows another of the file player's.
        public let at: Date
        public let codec: String
        /// Nil when the audio queue of the item's pipeline was not seen, or names another codec.
        public let rate: Int?
        /// False when reports too close to tell apart agree on the format: none can be recorded as the track's.
        public let attributable: Bool
        /// The position at which the file player stops playing the item, in seconds: the end it last
        /// scheduled for it. Nil when that record was not seen.
        public let mediaEnd: Double?

        init(
            lifecycle: String, at: Date, codec: String, rate: Int?, attributable: Bool, mediaEnd: Double? = nil
        ) {
            self.lifecycle = lifecycle
            self.at = at
            self.codec = codec
            self.rate = rate
            self.attributable = attributable
            self.mediaEnd = mediaEnd
        }
    }

    public static let capacity = 16
    /// The streaming player builds an audio queue for each of its items too, and those records are
    /// read with the rest.
    static let queueCapacity = 32
    /// Music logs the audio queue about 10 ms before the pipeline that wraps it. Music uses a pipeline
    /// label again over time, so a queue further from the pipeline than this is another pipeline's.
    static let queueWindow: TimeInterval = 1
    /// Music logged the end it scheduled for an item within 20 ms of the item's report, on December
    /// 24, 2026. An end logged longer than this before the first report of an item belongs to an
    /// earlier item with the same tag: Music uses a tag again over time.
    static let scheduledEndLead: TimeInterval = 3
    /// How long before the estimated start of a track a report can be logged and still be the track's.
    /// The file player decides how it will go on to the next item before the one playing ends: 9.58,
    /// 10.18 and 11.90 s before it went on, the three times this was seen on December 24, 2026. The
    /// one time there was a file player item to go on to, it reported that item 20 ms after deciding.
    public static let reportAheadWindow: TimeInterval = 15

    private var reports: [Report] = []
    private var pipelines: [Pipeline] = []
    private var queues: [Queue] = []
    /// The end last scheduled for each item, in time order.
    private var scheduledEnds: [ScheduledEnd] = []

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
        case .fileEndScheduled:
            guard !event.lifecycle.isEmpty, let mediaEnd = event.mediaEnd else { return false }
            // The file player schedules the end again after a seek: the latest for the item stands.
            if let held = scheduledEnds.firstIndex(where: { $0.item == event.lifecycle }) {
                guard scheduledEnds[held].at < event.at else { return false }
                scheduledEnds.remove(at: held)
            }
            scheduledEnds.insert(
                ScheduledEnd(item: event.lifecycle, at: event.at, mediaEnd: mediaEnd),
                at: scheduledEnds.firstIndex { $0.at > event.at } ?? scheduledEnds.count
            )
            if scheduledEnds.count > Self.capacity { scheduledEnds.removeFirst(scheduledEnds.count - Self.capacity) }
            return false
        case .queued, .queuedLossy, .prebuffered, .prebufferedLossy, .orderedRendering, .reported,
             .skipRequested, .backRequested, .streamChosen, .levelSet, .loudnessInfo, .pausedForError:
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

    /// The end the file player last scheduled for the report's item. The record names the item by its
    /// tag alone, so it is the item's only when it was logged from a few seconds before the item's
    /// first report on, and before any later item with the same tag began.
    private func mediaEnd(of report: Report) -> Double? {
        guard let name = DecoderLifecycleTracker.itemName(of: report.lifecycle) else { return nil }
        // A report logged again for the item, as on a resume, is later than the end scheduled at its start.
        let began = reports.first { $0.lifecycle == report.lifecycle }?.at ?? report.at
        let next = reports.first {
            $0.at > began && $0.lifecycle != report.lifecycle
                && DecoderLifecycleTracker.itemName(of: $0.lifecycle) == name
        }?.at
        guard let end = scheduledEnds.first(where: { $0.item == name }),
              end.at >= began.addingTimeInterval(-Self.scheduledEndLead),
              next.map({ end.at < $0.addingTimeInterval(-Self.scheduledEndLead) }) ?? true else { return nil }
        return end.mediaEnd
    }

    /// Records that an item belongs to a track, so its report stays the track's across a pause, a seek
    /// and a restart, and cannot be claimed by another track.
    public mutating func attribute(_ lifecycle: String, to trackID: String) {
        guard !trackID.isEmpty else { return }
        for index in reports.indices where reports[index].lifecycle == lifecycle {
            reports[index].trackID = trackID
        }
    }

    /// The report the file player made ahead for the track that began at `estimatedStart`: the newest
    /// that no track has claimed, logged before that start by more than `tolerance` and by no more
    /// than `reportAheadWindow`. The newest, because a report made ahead for an item Music then did
    /// not go on to is older than the report of the item it played.
    ///
    /// A report made next after this track's own is of the item that follows this track. That is
    /// what such a report is when the track is started again close to its end, so it is not taken.
    private func reportMadeAhead(for trackID: String, estimatedStart: Date, tolerance: TimeInterval) -> Report? {
        guard let index = reports.lastIndex(where: {
            let ahead = estimatedStart.timeIntervalSince($0.at)
            return $0.trackID == nil && ahead > tolerance && ahead <= Self.reportAheadWindow
        }) else { return nil }
        let report = reports[index]
        guard reports[..<index].last(where: { $0.lifecycle != report.lifecycle })?.trackID != trackID else {
            return nil
        }
        return report
    }

    /// The file player's report for the track Music shows as current.
    ///
    /// A report no track has claimed qualifies when it coincides with the estimated start of the track.
    /// The nearest one is taken. Reports too close to tell apart that differ in format are withheld.
    /// Failing that, a report made ahead of that start is taken: see `reportMadeAhead`. Failing that,
    /// the most recent report already recorded as this track's stands.
    public func evidence(
        trackID: String, estimatedStart: Date, tolerance: TimeInterval = DecoderLifecycleTracker.startTolerance
    ) -> Evidence? {
        func evidence(_ report: Report, attributable: Bool) -> Evidence {
            Evidence(
                lifecycle: report.lifecycle, at: report.at, codec: report.codec, rate: rate(of: report),
                attributable: attributable, mediaEnd: mediaEnd(of: report)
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
        if let ahead = reportMadeAhead(for: trackID, estimatedStart: estimatedStart, tolerance: tolerance) {
            return evidence(ahead, attributable: true)
        }
        return reports.last { $0.trackID == trackID }.map { evidence($0, attributable: true) }
    }

    /// The most recent report with its rate and its scheduled end, for `decoder-status`. Not
    /// attributed to a track.
    public var latest: Evidence? {
        reports.last.map {
            Evidence(
                lifecycle: $0.lifecycle, at: $0.at, codec: $0.codec, rate: rate(of: $0), attributable: false,
                mediaEnd: mediaEnd(of: $0)
            )
        }
    }
}
