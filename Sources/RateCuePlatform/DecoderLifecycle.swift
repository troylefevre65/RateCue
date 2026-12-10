// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// One recognized Music decoder log record. It is unverified correlation evidence: Music's own statement
/// about a queue item, never proof of the delivered source format.
public struct MusicDecoderEvent: Equatable, Sendable {
    public enum Kind: String, Sendable {
        /// The lossless variant Music selected for an item when it queued it.
        case queued
        /// Music selected a variant that is not lossless when it queued the item.
        case queuedLossy
        /// Music began buffering the item with this lossless variant. Until the next report, it is what plays next.
        case prebuffered
        /// Music began buffering the item with a variant that is not lossless.
        case prebufferedLossy
        /// Music ordered the item's rendering: buffering has begun, in a variant this record does not name.
        /// It is the only buffering record of an item Music queued again after going back a track.
        case orderedRendering
        /// The item began rendering in this format. Logged at the audible boundary.
        case reported
        /// Music was told to skip to the next item. It names no item: `lifecycle` is empty.
        case skipRequested
        /// Music was told to go back: to the start of the item playing or, early in it, to the item
        /// before. The player's record of it is logged only when Music goes to the item before. It names
        /// no item: `lifecycle` is empty.
        case backRequested
        /// Music's file player began rendering the item. It names the codec in `codec` and gives no
        /// rate. Music plays some tracks outside its streaming player, and this is that player's
        /// counterpart of `reported`.
        case fileReported
        /// Music's file player made the audio render pipeline for the item: `pipeline` is its label.
        case filePipelineCreated
        /// Music built the audio queue behind a render pipeline, for either player: `pipeline`, `codec`
        /// and `rate`. It names no item: `lifecycle` is empty.
        case audioQueueBuilt

        /// True for the records `FilePlayerTracker` follows. The lifecycle tracker sets them aside.
        public var isFilePlayerRecord: Bool {
            self == .fileReported || self == .filePipelineCreated || self == .audioQueueBuilt
        }
    }

    public let kind: Kind
    /// Music's tag for one play instance of one queue item; process-local.
    public let lifecycle: String
    public let at: Date
    public let rate: Int?
    public let depth: Int?
    /// For a transport command, which of Music's two records this is: true for the one its player logs,
    /// false for the one its window logs. A command made in the window is logged by both, within a
    /// millisecond. One that reaches Music from elsewhere, such as the iTunes Remote app on iOS, is logged
    /// by the player alone. `TransportCommandWatch` tells the two cases apart.
    public let fromPlayer: Bool
    /// The four-character code Music gives for the codec, such as `paac`, without padding. Only a
    /// file player record and an audio queue record carry it.
    public let codec: String?
    /// Music's label for an audio render pipeline, such as `RP/NC.01`. Music uses a label again over
    /// time, so it ties two records together only when they are close in time.
    public let pipeline: String?

    public init(
        kind: Kind, lifecycle: String, at: Date, rate: Int? = nil, depth: Int? = nil, fromPlayer: Bool = false,
        codec: String? = nil, pipeline: String? = nil
    ) {
        self.kind = kind
        self.lifecycle = lifecycle
        self.at = at
        self.rate = rate
        self.depth = depth
        self.fromPlayer = fromPlayer
        self.codec = codec
        self.pipeline = pipeline
    }
}

/// A versioned, bounded parser for the Music log records RateCue recognizes. Anything else is ignored.
public enum MusicDecoderEventParser {
    public static let version = 7
    /// The whole record Music's window logs for a skip to the next item, about 200 ms before that item
    /// starts.
    public static let skipCommand = "play> cmd> skipNext command"
    /// The whole record Music's window logs for a step back, before Music restarts the item or queues
    /// the one before.
    public static let backCommand = "play> cmd> goBack command"
    /// The whole record Music's player logs for a skip to the next item, wherever the command came from:
    /// within a millisecond of the window's record, or alone for a command from outside the window.
    public static let playerSkipCommand = "play> mpc> cmd> skipNext"
    /// The whole record Music's player logs when a step back goes to the item before. A step back that
    /// restarts the item playing is logged as `play> mpc> cmd> setPosition`, which is not read.
    public static let playerBackCommand = "play> mpc> cmd> skipPrevious"
    /// Every field this parser reads is one Music logs as public, so no log-privacy profile is needed.
    public static let predicate = #"process == "Music" AND (eventMessage CONTAINS "fpfs_StartTrackPlaying" OR eventMessage CONTAINS "fpfs_ReportAudioPlaybackThroughFigLog" OR eventMessage CONTAINS "fpfs_ReportVariantSwitchStart" OR eventMessage CONTAINS "itemfig_ReportAudioPlaybackThroughFigLog" OR eventMessage CONTAINS "itemfig_createRenderTriplesForAudio" OR eventMessage CONTAINS "Creating AudioQueue with format" OR eventMessage == "play> cmd> skipNext command" OR eventMessage == "play> cmd> goBack command" OR eventMessage == "play> mpc> cmd> skipNext" OR eventMessage == "play> mpc> cmd> skipPrevious")"#
    static let maximumMessageLength = 8_192
    static let losslessDepths: Set<Int> = [16, 20, 24, 32]

    private static func timestampFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSxx"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }

    public static func event(message: String, at: Date) -> MusicDecoderEvent? {
        guard message.utf8.count <= maximumMessageLength else { return nil }
        if message == skipCommand { return MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: at) }
        if message == backCommand { return MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: at) }
        if message == playerSkipCommand {
            return MusicDecoderEvent(kind: .skipRequested, lifecycle: "", at: at, fromPlayer: true)
        }
        if message == playerBackCommand {
            return MusicDecoderEvent(kind: .backRequested, lifecycle: "", at: at, fromPlayer: true)
        }
        if message.contains("itemfig_ReportAudioPlaybackThroughFigLog") { return fileReport(message: message, at: at) }
        if message.contains("itemfig_createRenderTriplesForAudio") { return filePipeline(message: message, at: at) }
        if message.contains("Creating AudioQueue with format") { return audioQueue(message: message, at: at) }
        let isReport = message.contains("fpfs_ReportAudioPlaybackThroughFigLog")
        let isStart = message.contains("fpfs_StartTrackPlaying") && message.contains("playback switches")
        let isOrdering = !isStart && message.contains("fpfs_StartTrackPlaying")
            && message.contains("ordered rendering for track")
        if message.contains("fpfs_ReportVariantSwitchStart") { return selection(message: message, at: at) }
        guard isReport || isStart || isOrdering,
              let lifecycle = message.firstMatch(of: #/(<[^<>]*\|I\/[A-Z0-9.]+>)/#).map({ String($0.1) }) else {
            return nil
        }
        if isOrdering { return MusicDecoderEvent(kind: .orderedRendering, lifecycle: lifecycle, at: at) }
        if isReport {
            guard let match = message.firstMatch(of: #/\[SampleRate ([0-9]{4,6})\] \[BitDepth ([0-9]{1,2})\]/#),
                  let rate = Int(match.1), (8_000...768_000).contains(rate), let depth = Int(match.2) else {
                return nil
            }
            // Music reports a zero depth for a lossy rendition: the rate stands, the depth is unknown.
            return MusicDecoderEvent(
                kind: .reported, lifecycle: lifecycle, at: at, rate: rate,
                depth: losslessDepths.contains(depth) ? depth : nil
            )
        }
        let variant = message.firstMatch(of: #/AudioGroup audio-alac-stereo-([0-9]{5,6})-(16|20|24|32)\]/#)
        if let variant, let rate = Int(variant.1), (8_000...768_000).contains(rate), let depth = Int(variant.2) {
            return MusicDecoderEvent(kind: .prebuffered, lifecycle: lifecycle, at: at, rate: rate, depth: depth)
        }
        // Video items carry no audio group, and a lossless group this parser does not recognize is unknown,
        // not lossy.
        return isStart && isLossyGroup(message[...])
            ? MusicDecoderEvent(kind: .prebufferedLossy, lifecycle: lifecycle, at: at)
            : nil
    }

    private static func isLossyGroup(_ text: Substring) -> Bool {
        text.contains("AudioGroup audio-") && !text.contains("AudioGroup audio-alac-")
    }

    /// Music's record of the variant it is switching an item to, logged when it queues the item. It names
    /// the item as `<pointer> I/XXX.NN`, and the variant that matters is the one after "to".
    ///
    /// The neighbouring "highest eligible alternate" record carries the same information on most items,
    /// but Music logs its variant as a private field, which reads `<private>` unless a log-privacy profile
    /// is installed. This record is logged as public.
    private static func selection(message: String, at: Date) -> MusicDecoderEvent? {
        guard let item = message.firstMatch(of: #/<(0x[0-9A-Fa-f]+)> (I\/[A-Z0-9.]+):/#),
              let target = message.range(of: "] to [") else { return nil }
        let lifecycle = "<\(item.1)|\(item.2)>"
        let chosen = message[target.upperBound...]
        if let variant = chosen.firstMatch(of: #/AudioGroup audio-alac-stereo-([0-9]{5,6})-(16|20|24|32)\]/#),
           let rate = Int(variant.1), (8_000...768_000).contains(rate), let depth = Int(variant.2) {
            return MusicDecoderEvent(kind: .queued, lifecycle: lifecycle, at: at, rate: rate, depth: depth)
        }
        return isLossyGroup(chosen)
            ? MusicDecoderEvent(kind: .queuedLossy, lifecycle: lifecycle, at: at)
            : nil
    }

    /// The file player's record of an item that began to render: the item and `[AudioFormat paac]`.
    /// Unlike the streaming player's report it gives no rate and no depth.
    private static func fileReport(message: String, at: Date) -> MusicDecoderEvent? {
        guard let lifecycle = message.firstMatch(of: #/(<[^<>]*\|I\/[A-Z0-9.]+>)/#).map({ String($0.1) }),
              let format = message.firstMatch(of: #/\[AudioFormat ([A-Za-z0-9.\- ]{3,4})(?: is +decodable)?\]/#),
              let codec = codecCode(format.1) else { return nil }
        return MusicDecoderEvent(kind: .fileReported, lifecycle: lifecycle, at: at, codec: codec)
    }

    /// The file player's record of the audio render pipeline it made for an item.
    private static func filePipeline(message: String, at: Date) -> MusicDecoderEvent? {
        guard let lifecycle = message.firstMatch(of: #/(<[^<>]*\|I\/[A-Z0-9.]+>)/#).map({ String($0.1) }),
              let pipeline = message.firstMatch(
                  of: #/created new audio render pipeline 0x[0-9A-Fa-f]+ (RP\/[A-Z0-9]+\.[0-9]+)\b/#
              ) else { return nil }
        return MusicDecoderEvent(
            kind: .filePipelineCreated, lifecycle: lifecycle, at: at, pipeline: String(pipeline.1)
        )
    }

    /// Music's record of the audio queue it is about to build for a render pipeline: the pipeline's
    /// label, the codec and the rate of what the queue is given to play.
    private static func audioQueue(message: String, at: Date) -> MusicDecoderEvent? {
        guard let match = message.firstMatch(
            of: #/\] (RP\/[A-Z0-9]+\.[0-9]+) Creating AudioQueue with format:'([^']{3,4})', framesPerPacket:[0-9]+, sampleRate:([0-9]{4,6})\b/#
        ), let codec = codecCode(match.2), let rate = Int(match.3), (8_000...768_000).contains(rate) else {
            return nil
        }
        return MusicDecoderEvent(
            kind: .audioQueueBuilt, lifecycle: "", at: at, rate: rate, codec: codec, pipeline: String(match.1)
        )
    }

    /// A four-character code with its padding removed: `aac ` is `aac`.
    private static func codecCode(_ text: Substring) -> String? {
        let code = text.trimmingCharacters(in: .whitespaces)
        return code.isEmpty ? nil : code
    }

    private struct Record: Decodable {
        let timestamp: String
        let eventMessage: String
    }

    /// `log show --style json`: one array of records.
    public static func events(jsonArray data: Data) throws -> [MusicDecoderEvent] {
        let formatter = timestampFormatter()
        return try JSONDecoder().decode([Record].self, from: data).compactMap { record in
            formatter.date(from: record.timestamp).flatMap { event(message: record.eventMessage, at: $0) }
        }.sorted { $0.at < $1.at }
    }

    /// `log stream --style ndjson`: one record per line, after a plain-text header line.
    public struct LineParser {
        private let formatter = MusicDecoderEventParser.timestampFormatter()
        private let decoder = JSONDecoder()

        public init() {}

        public func event(line: Data) -> MusicDecoderEvent? {
            guard line.first == UInt8(ascii: "{"), let record = try? decoder.decode(Record.self, from: line),
                  let at = formatter.date(from: record.timestamp) else { return nil }
            return MusicDecoderEventParser.event(message: record.eventMessage, at: at)
        }
    }
}

/// Follows Music's decoder lifecycles: which queue item is rendering, in what format, and what is buffered next.
///
/// Three records matter for each item. Music logs the best lossless variant when it queues the item, the
/// variant it actually chose when it starts buffering (several seconds before a natural track change), and
/// the rendered rate and depth at the audible boundary. The tracker relates those to the track Music's
/// scripting interface shows by the time of the first report, so a lifecycle that started buffering early
/// is not mistaken for an older or newer track.
public struct DecoderLifecycleTracker: Sendable {
    public struct Stamp: Equatable, Sendable {
        public let at: Date
        public let rate: Int
        /// Nil when the rendition is not lossless.
        public let depth: Int?

        func sameFormat(as other: Stamp) -> Bool { rate == other.rate && depth == other.depth }
    }

    /// One buffering start: the variant Music chose, or a lossy one when `format` is nil.
    struct Buffering: Equatable, Sendable {
        let at: Date
        let format: Stamp?
        /// True when Music's record of this start named no variant, and `format` is the one it had
        /// chosen for the item before.
        var standIn = false
        /// When Music made the selection this one rests on, if an earlier run of RateCue kept that
        /// selection and Music's log has not given it to this run: its own time for a selection read
        /// back, and the time of the one it repeats for a stand-in made from one. Nil for what this
        /// run read for itself. A selection with a time here backs a report. Whether it also says
        /// what plays next is `earlierLabelsCurrentSince`.
        var keptLabelAt: Date?

        var fromEarlierRun: Bool { keptLabelAt != nil }

        /// True for the same record of Music's, whichever run read it.
        func isSameRecord(as other: Buffering) -> Bool {
            abs(at.timeIntervalSince(other.at)) < 0.0005 && standIn == other.standIn
                && format?.rate == other.format?.rate && format?.depth == other.format?.depth
        }
    }

    public struct Lifecycle: Equatable, Sendable {
        public let tag: String
        /// Queueing records in time order, most recent last. A lossy selection has no format.
        fileprivate var queueings: [Buffering] = []
        /// Buffering starts in time order, most recent last.
        fileprivate var bufferings: [Buffering] = []
        /// Reports in time order; the first and the most recent ones are always kept.
        fileprivate var reports: [Stamp] = []
        public fileprivate(set) var trackID: String?
        /// True once a report of this item, shown as confirmed for its track, agreed with Music's track rate.
        public fileprivate(set) var rateAgreed = false
        fileprivate var lastEventAt: Date
        /// When the item first reported, as an earlier run of RateCue saw it. Reports are not kept
        /// between runs, so this is all that says an item read back had begun to play.
        fileprivate var earlierStart: Date?

        /// When the item began to render, by this run's reading of Music's log or an earlier run's.
        fileprivate var startedAt: Date? {
            [earlierStart, reports.first?.at].compactMap { $0 }.min()
        }

        /// The item without the kept selections that cannot say what plays next: those Music made
        /// before `since`, and all of them when `since` is nil.
        fileprivate func withoutStaleLabels(currentSince since: Date?) -> Lifecycle {
            func stale(_ selection: Buffering) -> Bool {
                guard let kept = selection.keptLabelAt else { return false }
                return since.map { kept < $0 } ?? true
            }
            var copy = self
            copy.queueings.removeAll(where: stale)
            copy.bufferings.removeAll(where: stale)
            return copy
        }

        public var firstReport: Stamp? { reports.first }
        public var lastReport: Stamp? { reports.last }

        /// The lossless variant Music selected when it last queued the item.
        public var queued: Stamp? { queueings.last?.format }

        /// The lossless variant most recently chosen for buffering.
        public var prebuffer: Stamp? { bufferings.last { $0.format != nil }?.format }
        fileprivate var lossyPrebufferAt: Date? { bufferings.last { $0.format == nil }?.at }

        /// Whether the variant Music selected for the item agrees with the format it then reported.
        ///
        /// Stream selection and rendering are separate parts of Music, so their agreement is the
        /// corroboration that lets a report be shown as confirmed. The variant chosen at buffering is the
        /// one that counts. Music names no variant when it buffers about one item in six; the variant it
        /// logged when it queued the item then stands in. Nil when neither was seen.
        public var variantAgreesWithReport: Bool? {
            guard let last = reports.last, let selection = comparedSelection else { return nil }
            guard let variant = selection.format else { return last.depth == nil }
            return variant.rate == last.rate && variant.depth == last.depth
        }

        /// The selection the report now rendering is held against. Nil when Music's record of it was not seen.
        fileprivate var comparedSelection: Buffering? {
            guard let since = formatSince else { return nil }
            let limit = since.addingTimeInterval(0.25)
            return bufferings.last(where: { $0.at <= limit }) ?? queueings.last(where: { $0.at <= limit })
        }

        /// When the format now rendering began: the first report of the latest run of identical reports.
        public var formatSince: Date? {
            guard let last = reports.last else { return nil }
            return reports.reversed().prefix { $0.sameFormat(as: last) }.last?.at
        }

        /// The buffered lossless variant that has not started rendering yet.
        fileprivate var armed: Stamp? {
            guard let prebuffer, lossyPrebufferAt.map({ $0 < prebuffer.at }) ?? true,
                  lastReport.map({ prebuffer.at > $0.at }) ?? true else { return nil }
            return prebuffer
        }
    }

    public struct Evidence: Equatable, Sendable {
        /// The variant Music selected for the item, which a report is held against.
        public enum Selection: Equatable, Sendable {
            /// A lossless variant, by the rate and depth in its label.
            case variant(rate: Int, depth: Int?)
            /// A variant that is not lossless.
            case lossy
            /// Music's record of the selection was not seen.
            case unseen
        }

        public let lifecycle: String
        /// The most recent report: the format rendering now.
        public let report: Stamp
        /// When that format began rendering. A later change of rendition within one track moves it.
        public let since: Date
        /// False when lifecycles too close to tell apart agree on the format; none can be recorded as the track's.
        public let attributable: Bool
        /// True when the variant Music selected for the item agrees with this report.
        public let corroborated: Bool
        /// What the report was held against. It says why a report is not corroborated.
        public let selection: Selection
        /// True when the selection the report was held against was kept by an earlier run of RateCue.
        /// The report itself is always one this run read.
        public let labelFromEarlierRun: Bool
        /// True when an earlier report of this item was confirmed for this track with Music's track rate in
        /// agreement. Music's track rate does not always follow a later change of format inside the item.
        public let rateAgreed: Bool

        /// Whether Music's track rate stands behind this report: it gives the same rate now, or it did when
        /// the item was confirmed and the item has since changed to the variant Music switched it to.
        public func agrees(withTrackRate trackRate: Int) -> Bool {
            report.rate == trackRate || (rateAgreed && corroborated)
        }
    }

    public struct Upcoming: Equatable, Sendable {
        public enum Stage: String, Sendable {
            /// Music is buffering this variant; it plays at the next boundary.
            case prebuffered
            /// Music queued the item; this is its best eligible variant and may not be the one chosen.
            case queued
        }

        public let stage: Stage
        public let lifecycle: String
        public let rate: Int
        public let depth: Int
        public let since: Date
        /// The item is already rendering another format: a change of rendition inside the current track.
        public let changesCurrentItem: Bool
    }

    public static let capacity = 48
    static let reportCapacity = 12
    static let bufferingCapacity = 8
    /// How far a lifecycle's first report may sit from the estimated track start.
    public static let startTolerance: TimeInterval = 3
    /// The nearest lifecycle must beat a differing competitor by this much.
    public static let competingMargin: TimeInterval = 0.75
    /// How long a track must have been showing before a gapless successor may be told from an item that
    /// reported just before it. Until then Music's scripting interface can still be showing the track before.
    public static let settledAge: TimeInterval = 5
    /// The next track of a gapless change is buffered well before it reports. An item buffered within
    /// this of its report was started, or started again, on the spot.
    public static let gaplessLead: TimeInterval = 1
    /// Music logs the two records of one buffering start within a few milliseconds of each other.
    static let pairedRecordWindow: TimeInterval = 0.25
    /// Music queues the item after a new one within a second of that one's start. Once this long has
    /// passed with nothing queued, the next item is one it had queued already.
    public static let queueingSettleTime: TimeInterval = 2

    public private(set) var lifecycles: [Lifecycle] = []
    /// From when the labels read back from an earlier run may also say what plays next: the start of
    /// the stretch of Music's log that RateCue has followed without a break, the time it was not
    /// running included once that has been read. Nothing Music selected since then is missing. A label
    /// made before it, and every label read back while this is nil, backs a report and nothing more.
    public private(set) var earlierLabelsCurrentSince: Date?

    public init() {}

    public mutating func ingest(_ events: [MusicDecoderEvent]) {
        for event in events { ingest(event) }
    }

    /// Returns false when the record was set aside without touching any item.
    @discardableResult
    public mutating func ingest(_ event: MusicDecoderEvent) -> Bool {
        // The file player's records belong to `FilePlayerTracker`: its items are not followed here.
        guard !event.lifecycle.isEmpty, !event.kind.isFilePlayerRecord else { return false }
        let index: Int
        if let existing = lifecycles.firstIndex(where: { $0.tag == event.lifecycle }) {
            index = existing
        } else {
            // Video items order rendering every few seconds. Only an item already followed is of interest.
            guard event.kind != .orderedRendering else { return false }
            lifecycles.append(Lifecycle(tag: event.lifecycle, lastEventAt: event.at))
            index = lifecycles.count - 1
        }
        if event.kind == .orderedRendering {
            // Before the item first plays, this is the start of its buffering. Music does not always log
            // the record that names the variant with it: the variant it last chose for the item stands in.
            // Once the item plays, the same record marks a seek, a pause or a restart, and says nothing new.
            let lifecycle = lifecycles[index]
            guard lifecycle.startedAt.map({ event.at < $0 }) ?? true,
                  !lifecycle.bufferings.contains(where: {
                      !$0.standIn && abs($0.at.timeIntervalSince(event.at)) < Self.pairedRecordWindow
                  }),
                  let source = lifecycle.bufferings.last(where: { $0.at <= event.at })
                      ?? lifecycle.queueings.last(where: { $0.at <= event.at }),
                  let chosen = source.format else { return false }
            // A stand-in is no better than the selection it repeats: one made from a label an earlier
            // run kept rests on that label.
            let buffering = Buffering(
                at: event.at, format: Stamp(at: event.at, rate: chosen.rate, depth: chosen.depth), standIn: true,
                keptLabelAt: source.keptLabelAt
            )
            guard !lifecycle.bufferings.contains(where: { $0.isSameRecord(as: buffering) }) else { return false }
            lifecycles[index].lastEventAt = max(lifecycle.lastEventAt, event.at)
            insert(buffering, at: index)
            return true
        }
        lifecycles[index].lastEventAt = max(lifecycles[index].lastEventAt, event.at)
        switch event.kind {
        case .queued, .queuedLossy:
            let format = event.kind == .queued
                ? event.rate.flatMap { rate in event.depth.map { Stamp(at: event.at, rate: rate, depth: $0) } }
                : nil
            guard event.kind == .queuedLossy || format != nil else { break }
            let stamp = Buffering(at: event.at, format: format)
            var queueings = lifecycles[index].queueings
            // A record this run reads for itself replaces the copy an earlier run kept.
            queueings.removeAll { $0.fromEarlierRun && $0.isSameRecord(as: stamp) }
            guard !queueings.contains(stamp) else { break }
            queueings.insert(stamp, at: queueings.firstIndex { $0.at > stamp.at } ?? queueings.count)
            if queueings.count > Self.bufferingCapacity {
                queueings.removeFirst(queueings.count - Self.bufferingCapacity)
            }
            lifecycles[index].queueings = queueings
        case .prebuffered, .prebufferedLossy:
            let format = event.kind == .prebuffered
                ? event.rate.flatMap { rate in event.depth.map { Stamp(at: event.at, rate: rate, depth: $0) } }
                : nil
            guard event.kind == .prebufferedLossy || format != nil else { break }
            let buffering = Buffering(at: event.at, format: format)
            lifecycles[index].bufferings.removeAll { $0.fromEarlierRun && $0.isSameRecord(as: buffering) }
            guard !lifecycles[index].bufferings.contains(buffering) else { break }
            // The record that names the variant replaces a stand-in made from its companion.
            lifecycles[index].bufferings.removeAll {
                $0.standIn && abs($0.at.timeIntervalSince(buffering.at)) < Self.pairedRecordWindow
            }
            insert(buffering, at: index)
        case .orderedRendering, .skipRequested, .backRequested, .fileReported, .filePipelineCreated,
             .audioQueueBuilt:
            break
        case .reported:
            guard let rate = event.rate else { break }
            let stamp = Stamp(at: event.at, rate: rate, depth: event.depth)
            var reports = lifecycles[index].reports
            // The live stream and a backfill can both deliver one record.
            guard !reports.contains(where: { abs($0.at.timeIntervalSince(stamp.at)) < 0.0005 && $0.sameFormat(as: stamp) })
            else { break }
            reports.insert(stamp, at: reports.firstIndex { $0.at > stamp.at } ?? reports.count)
            if reports.count > Self.reportCapacity {
                reports.removeSubrange(1...(reports.count - Self.reportCapacity))
            }
            lifecycles[index].reports = reports
        }
        if lifecycles.count > Self.capacity {
            let oldest = lifecycles.indices.min { lifecycles[$0].lastEventAt < lifecycles[$1].lastEventAt }
            if let oldest { lifecycles.remove(at: oldest) }
        }
        return true
    }

    private mutating func insert(_ buffering: Buffering, at index: Int) {
        var bufferings = lifecycles[index].bufferings
        bufferings.insert(buffering, at: bufferings.firstIndex { $0.at > buffering.at } ?? bufferings.count)
        if bufferings.count > Self.bufferingCapacity {
            bufferings.removeFirst(bufferings.count - Self.bufferingCapacity)
        }
        lifecycles[index].bufferings = bufferings
    }

    /// Records that a lifecycle belongs to a track, so it cannot be claimed by another.
    public mutating func attribute(_ lifecycle: String, to trackID: String) {
        guard !trackID.isEmpty, let index = lifecycles.firstIndex(where: { $0.tag == lifecycle }) else { return }
        lifecycles[index].trackID = trackID
    }

    /// Records that Music's track rate agreed with a confirmed report of a lifecycle recorded as `trackID`'s.
    /// From then on the item's own reports are followed; see `Evidence.agrees(withTrackRate:)`.
    public mutating func noteRateAgreement(_ lifecycle: String, trackID: String) {
        guard let index = lifecycles.firstIndex(where: { $0.tag == lifecycle }),
              lifecycles[index].trackID == trackID else { return }
        lifecycles[index].rateAgreed = true
    }

    /// The decoder evidence for the track Music shows as current.
    ///
    /// A lifecycle already recorded as this track's stays its evidence across pauses, seeks and route changes.
    /// Otherwise a lifecycle qualifies when its first report coincides with the estimated start of the track,
    /// or when it reported just as this track resumed. One recorded for a different track never qualifies.
    /// When the track has a recorded lifecycle and an unclaimed one also qualifies, the report nearer the
    /// estimated start decides: a replay brings a new lifecycle, a restart reports the recorded one again.
    ///
    /// Lifecycles that began too close together to tell apart, in different formats, are withheld, with
    /// one exception. Pausing Music just before a track change makes the ending track report again a
    /// quarter of a second before the next one, and a tracker that did not see the ending track begin,
    /// after RateCue restarts for example, cannot set it aside. So once the track has been showing for
    /// `settledAge` before `now`, a gapless successor is recognised: it was buffered `gaplessLead` or
    /// more before it reported, in the variant it then reported, and its first report follows every
    /// report of the others. An item reports when it starts to render, so nothing else rendered after it.
    public func evidence(
        trackID: String, estimatedStart: Date, resumedAt: Date? = nil,
        tolerance: TimeInterval = startTolerance, now: Date? = nil
    ) -> Evidence? {
        func distance(_ lifecycle: Lifecycle) -> TimeInterval? {
            guard lifecycle.trackID == nil, let first = lifecycle.firstReport, let last = lifecycle.lastReport else {
                return nil
            }
            let fromStart = abs(first.at.timeIntervalSince(estimatedStart))
            let fromResume = resumedAt.map { abs(last.at.timeIntervalSince($0)) } ?? .infinity
            let nearest = min(fromStart, fromResume)
            return nearest <= tolerance ? nearest : nil
        }
        let fresh = lifecycles.compactMap { lifecycle in distance(lifecycle).map { (lifecycle, $0) } }
            .sorted { $0.1 < $1.1 }
        var selected: (lifecycle: Lifecycle, attributable: Bool)?
        var selectedDistance = TimeInterval.infinity
        if let nearest = fresh.first {
            let competing = fresh.prefix { $0.1 - nearest.1 < Self.competingMargin }.map(\.0)
            let formats = competing.compactMap(\.lastReport)
            if formats.allSatisfy({ $0.sameFormat(as: formats[0]) }) {
                selected = (nearest.0, competing.count == 1)
                selectedDistance = nearest.1
            } else if let now, now.timeIntervalSince(estimatedStart) >= Self.settledAge,
                      let latest = competing.max(by: { $0.lastReport!.at < $1.lastReport!.at }),
                      let began = latest.firstReport?.at,
                      latest.variantAgreesWithReport == true,
                      latest.bufferings.contains(where: { began.timeIntervalSince($0.at) >= Self.gaplessLead }),
                      competing.allSatisfy({ $0.tag == latest.tag || $0.lastReport!.at < began }) {
                // Not recorded as the track's: this is weaker evidence than a start that stands alone.
                selected = (latest, false)
                selectedDistance = fresh.first { $0.0.tag == latest.tag }?.1 ?? nearest.1
            }
        }
        let own = lifecycles.filter { $0.trackID == trackID && $0.lastReport != nil }
            .max { $0.lastReport!.at < $1.lastReport!.at }
        if let own, abs(own.lastReport!.at.timeIntervalSince(estimatedStart)) <= selectedDistance {
            selected = (own, true)
        }
        guard let selected, let report = selected.lifecycle.lastReport, let since = selected.lifecycle.formatSince else {
            return nil
        }
        return Evidence(
            lifecycle: selected.lifecycle.tag, report: report, since: since, attributable: selected.attributable,
            corroborated: selected.lifecycle.variantAgreesWithReport == true,
            selection: selected.lifecycle.comparedSelection.map {
                $0.format.map { .variant(rate: $0.rate, depth: $0.depth) } ?? .lossy
            } ?? .unseen,
            labelFromEarlierRun: selected.lifecycle.comparedSelection?.fromEarlierRun ?? false,
            rateAgreed: selected.lifecycle.rateAgreed && selected.lifecycle.trackID == trackID
        )
    }

    /// True when an item no track has claimed began rendering after `date`: Music moved on, even if its
    /// scripting interface still shows the previous track.
    public func hasUnclaimedStart(since date: Date) -> Bool {
        lifecycles.contains { $0.trackID == nil && ($0.firstReport.map { $0.at >= date } ?? false) }
    }

    /// True when Music has only just made the item: queued once, and neither buffered nor played.
    public func isNewlyQueued(_ lifecycle: String) -> Bool {
        lifecycles.first { $0.tag == lifecycle }.map {
            $0.queueings.count == 1 && $0.bufferings.isEmpty && $0.startedAt == nil
        } ?? false
    }

    /// The first report of a lifecycle, for confirming a prediction once its item starts.
    public func firstReport(of lifecycle: String) -> Stamp? {
        lifecycles.first { $0.tag == lifecycle }?.firstReport
    }

    /// What Music is expected to render next.
    ///
    /// A buffered variant counts while nothing has overtaken it: for an item that has not played, no other
    /// item began after it started buffering; for the item playing now, it is still the latest to report.
    ///
    /// A queued item counts when Music queued it after the item playing now began. Music queues one item
    /// ahead, except after going back, when it selects a variant for two within a few milliseconds, in
    /// either order: the item it has just made for the track it left, which is next, and the item after
    /// that, which it had queued before. So an item made since the item playing now began comes before
    /// one that was only selected again. And when Music has queued nothing since the item playing now
    /// began, the next item is one it queued while the item before that was playing.
    public func upcoming(
        now: Date, maximumPrebufferAge: TimeInterval = 900, maximumQueuedAge: TimeInterval = 3_600
    ) -> Upcoming? {
        // A label an earlier run kept says what plays next only when Music's log has been followed
        // without a break since Music made it. The rest are left out here.
        let lifecycles = self.lifecycles.map { $0.withoutStaleLabels(currentSince: earlierLabelsCurrentSince) }
        let latestReport = lifecycles.compactMap { $0.lastReport?.at }.max()
        func newestOtherStart(_ lifecycle: Lifecycle) -> Date {
            lifecycles.filter { $0.tag != lifecycle.tag }.compactMap { $0.startedAt }.max() ?? .distantPast
        }
        let armed = lifecycles.compactMap { lifecycle -> (Lifecycle, Stamp)? in
            guard let variant = lifecycle.armed, variant.at <= now,
                  now.timeIntervalSince(variant.at) <= maximumPrebufferAge else { return nil }
            if let last = lifecycle.lastReport {
                // Music logs a buffering start again when the item is paused or restarted. Only a variant
                // that differs from what is rendering announces a change.
                return last.at == latestReport && !variant.sameFormat(as: last) ? (lifecycle, variant) : nil
            }
            // An item that began to play before this run started has no report here to hold the
            // variant against: nothing says it is about to change.
            guard lifecycle.earlierStart == nil else { return nil }
            return variant.at > newestOtherStart(lifecycle) ? (lifecycle, variant) : nil
        }.max { $0.1.at < $1.1.at }
        if let (lifecycle, variant) = armed, let depth = variant.depth {
            return Upcoming(
                stage: .prebuffered, lifecycle: lifecycle.tag, rate: variant.rate, depth: depth, since: variant.at,
                changesCurrentItem: lifecycle.lastReport != nil
            )
        }
        let unplayed = lifecycles.compactMap { lifecycle -> (Lifecycle, Stamp)? in
            guard lifecycle.startedAt == nil, lifecycle.bufferings.isEmpty,
                  let variant = lifecycle.queued, variant.at <= now,
                  now.timeIntervalSince(variant.at) <= maximumQueuedAge else { return nil }
            return (lifecycle, variant)
        }
        let starts = lifecycles.compactMap { $0.startedAt }.sorted(by: >)
        let current = starts.first ?? .distantPast
        let since = unplayed.filter { $0.1.at > current }
        let made = since.filter { ($0.0.queueings.first?.at ?? .distantPast) > current }
        var queued = (made.isEmpty ? since : made).max { $0.1.at < $1.1.at }
        if queued == nil, starts.count > 1, now.timeIntervalSince(current) >= Self.queueingSettleTime {
            queued = unplayed.filter { $0.1.at > starts[1] }.max { $0.1.at < $1.1.at }
        }
        if let (lifecycle, variant) = queued, let depth = variant.depth {
            return Upcoming(
                stage: .queued, lifecycle: lifecycle.tag, rate: variant.rate, depth: depth, since: variant.at,
                changesCurrentItem: false
            )
        }
        return nil
    }
}

/// What Music said about the streams of its items, as RateCue keeps it from one run to the next: for
/// each item, the variants Music selected and when the item began to play. It holds no decoder report,
/// no track and no title. An item's tag is Music's own, and means nothing outside the Music process
/// that made it.
public struct DecoderLabels: Codable, Equatable, Sendable {
    public struct Selection: Codable, Equatable, Sendable {
        public let at: Date
        /// Nil for a variant that is not lossless.
        public let rate: Int?
        public let depth: Int?

        public init(at: Date, rate: Int?, depth: Int?) {
            self.at = at
            self.rate = rate
            self.depth = depth
        }
    }

    public struct Item: Codable, Equatable, Sendable {
        public let tag: String
        /// The variants Music selected when it queued the item, in time order.
        public let queued: [Selection]
        /// The variants Music named when it started buffering the item, in time order.
        public let buffered: [Selection]
        /// When the item began to render, if it had.
        public let startedAt: Date?
        public let lastEventAt: Date

        public init(tag: String, queued: [Selection], buffered: [Selection], startedAt: Date?, lastEventAt: Date) {
            self.tag = tag
            self.queued = queued
            self.buffered = buffered
            self.startedAt = startedAt
            self.lastEventAt = lastEventAt
        }
    }

    public var items: [Item]

    public init(items: [Item] = []) { self.items = items }

    public var isEmpty: Bool { items.isEmpty }
}

extension DecoderLifecycleTracker {
    static let maximumTagLength = 64

    /// The labels to keep: every item Music named a variant for, with the labels read back from an
    /// earlier run among them, so that they last through any number of restarts. A stand-in is not
    /// kept: it repeats a selection that is.
    public var labels: DecoderLabels {
        func kept(_ selections: [Buffering]) -> [DecoderLabels.Selection] {
            selections.filter { !$0.standIn }.map {
                DecoderLabels.Selection(at: $0.at, rate: $0.format?.rate, depth: $0.format?.depth)
            }
        }
        return DecoderLabels(items: lifecycles.compactMap { lifecycle in
            let queued = kept(lifecycle.queueings), buffered = kept(lifecycle.bufferings)
            guard !queued.isEmpty || !buffered.isEmpty else { return nil }
            return DecoderLabels.Item(
                tag: lifecycle.tag, queued: queued, buffered: buffered,
                startedAt: lifecycle.startedAt, lastEventAt: lifecycle.lastEventAt
            )
        })
    }

    /// How many items hold a label an earlier run kept that this run has not read for itself.
    public var earlierLabelCount: Int {
        lifecycles.count { lifecycle in
            lifecycle.queueings.contains { $0.fromEarlierRun } || lifecycle.bufferings.contains { $0.fromEarlierRun }
        }
    }

    /// Reads back the labels an earlier run of RateCue kept. The caller has made sure they are from the
    /// Music process this tracker follows: a tag means nothing in another.
    ///
    /// A label read back is what Music said about the item, and Music says it once. It backs a decoder
    /// report this run reads, exactly as it would have had RateCue not been restarted. No report is
    /// read back, so nothing here can show a format as confirmed until Music reports the item again.
    /// What plays next is another matter: see `earlierLabelsCurrentSince`.
    public mutating func restore(_ labels: DecoderLabels) {
        func selections(_ kept: [DecoderLabels.Selection]) -> [Buffering] {
            kept.compactMap { selection -> Buffering? in
                guard let rate = selection.rate else {
                    // A variant that is not lossless has no rate and no depth.
                    return selection.depth == nil
                        ? Buffering(at: selection.at, format: nil, keptLabelAt: selection.at) : nil
                }
                guard (8_000...768_000).contains(rate), let depth = selection.depth,
                      MusicDecoderEventParser.losslessDepths.contains(depth) else { return nil }
                return Buffering(
                    at: selection.at, format: Stamp(at: selection.at, rate: rate, depth: depth),
                    keptLabelAt: selection.at
                )
            }.sorted { $0.at < $1.at }.suffix(Self.bufferingCapacity)
        }
        // The items that hold a label, and of those the most recent the tracker has room for.
        typealias Kept = (item: DecoderLabels.Item, queueings: [Buffering], bufferings: [Buffering])
        let items = labels.items.compactMap { item -> Kept? in
            guard !item.tag.isEmpty, item.tag.utf8.count <= Self.maximumTagLength else { return nil }
            let queueings = selections(item.queued), bufferings = selections(item.buffered)
            return queueings.isEmpty && bufferings.isEmpty ? nil : (item, queueings, bufferings)
        }.sorted { $0.item.lastEventAt < $1.item.lastEventAt }.suffix(Self.capacity)
        for (item, queueings, bufferings) in items {
            let index: Int
            if let existing = lifecycles.firstIndex(where: { $0.tag == item.tag }) {
                index = existing
            } else {
                lifecycles.append(Lifecycle(tag: item.tag, lastEventAt: item.lastEventAt))
                index = lifecycles.count - 1
            }
            // What this run has already read for itself stands; the kept copy of it is not added.
            func merged(_ own: [Buffering], _ kept: [Buffering]) -> [Buffering] {
                (own + kept.filter { candidate in !own.contains { $0.isSameRecord(as: candidate) } })
                    .sorted { $0.at < $1.at }.suffix(Self.bufferingCapacity)
            }
            lifecycles[index].queueings = merged(lifecycles[index].queueings, queueings)
            lifecycles[index].bufferings = merged(lifecycles[index].bufferings, bufferings)
            lifecycles[index].earlierStart = [lifecycles[index].earlierStart, item.startedAt].compactMap { $0 }.min()
            lifecycles[index].lastEventAt = max(lifecycles[index].lastEventAt, item.lastEventAt)
        }
        while lifecycles.count > Self.capacity,
              let oldest = lifecycles.indices.min(by: { lifecycles[$0].lastEventAt < lifecycles[$1].lastEventAt }) {
            lifecycles.remove(at: oldest)
        }
    }

    /// Lets the labels read back say what plays next as well, those Music made at or after `since`.
    /// Call it once Music's log for the time RateCue was not following it has been read into this
    /// tracker, with the start of the stretch the earlier run had followed without a break: only then
    /// is it known that Music selected nothing else in between.
    public mutating func confirmEarlierLabelsAreCurrent(since: Date) {
        earlierLabelsCurrentSince = since
    }
}

/// A long-running `log stream` child that delivers recognized decoder records as Music writes them.
/// Polling `log show` after each track change costs about a second; the stream delivers within milliseconds.
public final class MusicDecoderFeed: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case stopped
        case running(since: Date)
        case retrying(String)

        public var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    static let maximumLineLength = 256 * 1024
    private let queue = DispatchQueue(label: "RateCue.decoder-feed", qos: .userInitiated)
    private let executable: URL
    private let arguments: [String]
    private let onEvents: @Sendable ([MusicDecoderEvent]) -> Void
    private let onState: @Sendable (State) -> Void
    private var wanted = false
    private var process: Process?
    private var generation = 0
    private var failures = 0
    private var startedAt: Date?
    private var buffer = Data()
    private let parser = MusicDecoderEventParser.LineParser()
    private var errorOutput = ErrorOutput()

    public init(
        executable: URL = URL(fileURLWithPath: "/usr/bin/log"),
        arguments: [String] = ["stream", "--style", "ndjson", "--predicate", MusicDecoderEventParser.predicate],
        onEvents: @escaping @Sendable ([MusicDecoderEvent]) -> Void,
        onState: @escaping @Sendable (State) -> Void
    ) {
        self.executable = executable
        self.arguments = arguments
        self.onEvents = onEvents
        self.onState = onState
    }

    deinit {
        if let process, process.isRunning { process.terminate() }
    }

    public func start() {
        queue.async {
            guard !self.wanted else { return }
            self.wanted = true
            self.failures = 0
            self.launch()
        }
    }

    public func stop() {
        queue.async {
            guard self.wanted else { return }
            self.wanted = false
            self.generation += 1
            self.terminate()
            self.onState(.stopped)
        }
    }

    /// Stops the child synchronously. For application termination only.
    public func stopAndWait() {
        queue.sync {
            self.wanted = false
            self.generation += 1
            self.terminate()
        }
    }

    private func terminate() {
        if let process {
            (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
        }
        process = nil
        buffer.removeAll()
    }

    /// The start of what a child wrote to standard error, which is where `log` says why it will not run.
    /// The pipe is read as the child writes, so a child that writes a great deal is never held up.
    private final class ErrorOutput: @unchecked Sendable {
        private static let limit = 4096
        private let lock = NSLock()
        private var data = Data()

        /// Reads and keeps under one lock: what one reader has taken from the pipe is kept before
        /// another reader looks. False at the end of the pipe.
        @discardableResult
        func take(_ read: () -> Data) -> Bool {
            lock.withLock {
                let more = read()
                data.append(more.prefix(max(0, Self.limit - data.count)))
                return !more.isEmpty
            }
        }

        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }

    /// Everything the ended child said, including what the handler had not yet been given.
    private func finishErrorOutput(of child: Process?) -> String {
        guard let handle = (child?.standardError as? Pipe)?.fileHandleForReading else { return "" }
        handle.readabilityHandler = nil
        errorOutput.take { handle.readDataToEndOfFile() }
        return errorOutput.text
    }

    private func launch() {
        guard wanted, process == nil else { return }
        generation += 1
        let current = generation
        let child = Process()
        let output = Pipe()
        child.executableURL = executable
        child.arguments = arguments
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = output
        let errors = Pipe()
        let said = ErrorOutput()
        errorOutput = said
        child.standardError = errors
        errors.fileHandleForReading.readabilityHandler = { handle in
            // End of file would call this again and again: stop listening.
            if !said.take({ handle.availableData }) { handle.readabilityHandler = nil }
        }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            self.queue.async { self.receive(data, generation: current) }
        }
        do {
            try child.run()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            retry("The log stream could not start: \(error.localizedDescription)", generation: current)
            return
        }
        process = child
        startedAt = Date()
        onState(.running(since: startedAt!))
    }

    private func receive(_ data: Data, generation current: Int) {
        guard current == generation, wanted else { return }
        guard !data.isEmpty else {
            // End of file can be delivered more than once; only the first ends this run.
            guard process != nil else { return }
            let ended = process
            terminate()
            retry(
                MusicLogAccess.reason(errorOutput: finishErrorOutput(of: ended)) ?? "The log stream ended.",
                generation: current
            )
            return
        }
        buffer.append(data)
        var events: [MusicDecoderEvent] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            if let event = parser.event(line: Data(line)) { events.append(event) }
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        // A record without a line end inside the limit is not one this parser recognizes.
        if buffer.count > Self.maximumLineLength { buffer.removeAll() }
        if !events.isEmpty { onEvents(events) }
    }

    private func retry(_ reason: String, generation current: Int) {
        guard current == generation, wanted else { return }
        // A stream that ran for a while failed for a new reason; one that dies at once backs off.
        if let startedAt, Date().timeIntervalSince(startedAt) > 30 { failures = 0 }
        startedAt = nil
        failures += 1
        let delay = min(60, 2 * pow(2, Double(min(failures, 5) - 1)))
        onState(.retrying(reason))
        queue.asyncAfter(deadline: .now() + delay) {
            guard current == self.generation, self.wanted else { return }
            self.launch()
        }
    }
}
