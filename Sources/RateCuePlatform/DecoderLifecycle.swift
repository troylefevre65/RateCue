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
        /// Music's file player scheduled the end of the item: `mediaEnd` is the position at which it
        /// stops playing it. Logged when it reports the item, and again after a seek. `lifecycle` is the
        /// item's tag alone, such as `I/DQV.01`: the address in the record is not the one the file
        /// player's other records give for the item.
        case fileEndScheduled
        /// Music's record of how it chose a stream for an item, put together by
        /// `StreamChoiceAssembler`: `rate` and `depth` are the stream chosen, when that is lossless,
        /// and `setAsideRate` and `setAsideDepth` the better lossless stream Music set aside to start
        /// the item sooner, when it set one aside. With a stream set aside and no `rate`, Music chose
        /// a stereo stream that is not lossless. `lifecycle` is the item's tag alone, such as
        /// `I/VZU.01`: the record does not give the item's address.
        case streamChosen
        /// Music set the level of one of its audio channels: `channel`, and `scale`, the number it
        /// multiplies every sample by. It names no item: `lifecycle` is empty. `MusicLevelTracker` ties
        /// it to one.
        case levelSet
        /// What Music holds of a track's loudness and of its highest peak: `master`. It is logged just before
        /// the level that Music gives the track. It names no item and no channel: `lifecycle` is empty.
        /// `MusicLevelTracker` ties it to one.
        case loudnessInfo
        /// Music paused by itself, because of an error: it could not play the item it went to. It names no
        /// item: `lifecycle` is empty. See `MusicErrorPause`.
        case pausedForError

        /// True for the records `FilePlayerTracker` follows. The lifecycle tracker sets them aside.
        public var isFilePlayerRecord: Bool {
            self == .fileReported || self == .filePipelineCreated || self == .audioQueueBuilt
                || self == .fileEndScheduled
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
    /// True when the record names a Dolby Atmos stream, which is not lossless. A selection names it in
    /// the stream's label, and a report in its codec. See `MusicDecoderEventParser.atmosCodec`.
    public let atmos: Bool
    /// Music's tag for the player the record is about, such as `P/DN.2`, from a report or a buffering
    /// start. Music can run two players at once: one plays the current item and the other holds the
    /// item it has prepared to play next. Nil for a record that names no player.
    public let player: String?
    /// For a buffering start, whether Music means the item to play now: its `desiredRate`, which is
    /// 1 for an item it starts to play and 0 for one it prepares behind the item playing. Nil for
    /// any other record, and for a buffering start that does not give it.
    public let plays: Bool?
    /// For `streamChosen`, the lossless stream Music set aside when it chose a lesser one to start
    /// the item sooner. Nil when it set none aside, and for every other record.
    public let setAsideRate: Int?
    public let setAsideDepth: Int?
    /// For `fileEndScheduled`, where the file player stops playing the item: a position in the item,
    /// in seconds. Nil for every other record.
    public let mediaEnd: Double?
    /// For `levelSet`, the address Music gives for the audio channel, and the number it multiplies
    /// every sample of the channel by. Music uses an address again for a later channel.
    public let channel: String?
    public let scale: Double?
    /// For `loudnessInfo`, how the track was mastered. Nil for every other record.
    public let master: TrackMaster?
    /// The thread that logged the record. Two records from one thread a moment apart belong together
    /// where the time alone would not say so. Nil when the record was not read from a log.
    public private(set) var thread: UInt64?

    public init(
        kind: Kind, lifecycle: String, at: Date, rate: Int? = nil, depth: Int? = nil, fromPlayer: Bool = false,
        codec: String? = nil, pipeline: String? = nil, atmos: Bool = false, player: String? = nil,
        plays: Bool? = nil, setAsideRate: Int? = nil, setAsideDepth: Int? = nil, mediaEnd: Double? = nil,
        channel: String? = nil, scale: Double? = nil, master: TrackMaster? = nil, thread: UInt64? = nil
    ) {
        self.kind = kind
        self.lifecycle = lifecycle
        self.at = at
        self.rate = rate
        self.depth = depth
        self.fromPlayer = fromPlayer
        self.codec = codec
        self.pipeline = pipeline
        self.atmos = atmos
        self.player = player
        self.plays = plays
        self.setAsideRate = setAsideRate
        self.setAsideDepth = setAsideDepth
        self.mediaEnd = mediaEnd
        self.channel = channel
        self.scale = scale
        self.master = master
        self.thread = thread
    }

    func logged(on thread: UInt64?) -> MusicDecoderEvent {
        var event = self
        event.thread = thread
        return event
    }
}

/// A versioned, bounded parser for the Music log records RateCue recognizes. Anything else is ignored.
public enum MusicDecoderEventParser {
    public static let version = 16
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
    /// What the records have that Music's player logs when it pauses for an error of its own. A pause that
    /// somebody asked for has `reason: user` there, and an identifier without the name before it.
    static let errorPause = "reason: error - identifier:PlaybackStopForError_"
    /// Every field this parser reads is one Music logs as public, so no log-privacy profile is needed.
    public static let predicate = #"process == "Music" AND (eventMessage CONTAINS "fpfs_StartTrackPlaying" OR eventMessage CONTAINS "fpfs_ReportAudioPlaybackThroughFigLog" OR eventMessage CONTAINS "fpfs_ReportVariantSwitchStart" OR eventMessage CONTAINS "itemfig_ReportAudioPlaybackThroughFigLog" OR eventMessage CONTAINS "itemfig_createRenderTriplesForAudio" OR eventMessage CONTAINS "Creating AudioQueue with format" OR eventMessage CONTAINS "bossScheduleReachedEndCallbackForTime" OR eventMessage CONTAINS "fasb_log: [" OR eventMessage CONTAINS ", Sound Check o" OR eventMessage CONTAINS "Loudness Info Dictionary" OR eventMessage CONTAINS "reason: error - identifier:PlaybackStopForError_" OR eventMessage == "play> cmd> skipNext command" OR eventMessage == "play> cmd> goBack command" OR eventMessage == "play> mpc> cmd> skipNext" OR eventMessage == "play> mpc> cmd> skipPrevious")"#
    static let maximumMessageLength = 8_192
    static let losslessDepths: Set<Int> = [16, 20, 24, 32]
    /// The latest end of an item that is read, in seconds: a day.
    static let maximumMediaEnd: Double = 86_400
    /// The codec Music's streaming player reports for a Dolby Atmos stream, in the report's
    /// `[AudioFormat qc+3 is  decodable]`. It was logged with `[AudioChannels 16]`, `[Rendition
    /// Multichannel]` and a zero bit depth for every item whose label read `AudioGroup audio-atmos-2768]
    /// [ec-3]`, on a MacBook Air playing through its own speakers. The rendition says how Music plays the
    /// stream on the output in use, and has not been seen for headphones, so it is not read.
    public static let atmosCodec = "qc+3"

    static func timestampFormatter() -> DateFormatter {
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
        if message.contains("bossScheduleReachedEndCallbackForTime") { return fileEnd(message: message, at: at) }
        if message.contains(", Sound Check o") { return level(message: message, at: at) }
        if message.contains("Loudness Info Dictionary") { return loudness(message: message, at: at) }
        if message.contains(errorPause) { return pauseForError(message: message, at: at) }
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
        // A report and a buffering start name the player before the item: `[0x7c44444000|P/DN.2]`.
        let player = message.firstMatch(of: #/\[0x[0-9A-Fa-f]+\|(P\/[A-Z0-9.]{1,12})\]/#).map { String($0.1) }
        if isReport {
            guard let match = message.firstMatch(of: #/\[SampleRate ([0-9]{4,6})\] \[BitDepth ([0-9]{1,2})\]/#),
                  let rate = Int(match.1), (8_000...768_000).contains(rate), let depth = Int(match.2) else {
                return nil
            }
            // Music reports a zero depth for a lossy rendition: the rate stands, the depth is unknown.
            // Only such a rendition can be a Dolby Atmos stream.
            let lossless = losslessDepths.contains(depth)
            return MusicDecoderEvent(
                kind: .reported, lifecycle: lifecycle, at: at, rate: rate, depth: lossless ? depth : nil,
                atmos: !lossless && reportedCodec(message) == atmosCodec, player: player
            )
        }
        // A buffering start says whether the item is to play: `desiredRate is 1.000000` for the item
        // Music starts, `desiredRate is 0.000000` for the one it prepares behind it.
        let plays = message.firstMatch(of: #/desiredRate is ([0-9]{1,3}(?:\.[0-9]{1,6})?) /#)
            .flatMap { Double($0.1) }.map { $0 > 0 }
        let variant = message.firstMatch(of: #/AudioGroup audio-alac-stereo-([0-9]{5,6})-(16|20|24|32)\]/#)
        if let variant, let rate = Int(variant.1), (8_000...768_000).contains(rate), let depth = Int(variant.2) {
            return MusicDecoderEvent(
                kind: .prebuffered, lifecycle: lifecycle, at: at, rate: rate, depth: depth, player: player,
                plays: plays
            )
        }
        // Video items carry no audio group, and a lossless group this parser does not recognize is unknown,
        // not lossy.
        return isStart && isLossyGroup(message[...])
            ? MusicDecoderEvent(
                kind: .prebufferedLossy, lifecycle: lifecycle, at: at, atmos: isAtmosGroup(message[...]),
                player: player, plays: plays
            )
            : nil
    }

    private static func isLossyGroup(_ text: Substring) -> Bool {
        text.contains("AudioGroup audio-") && !text.contains("AudioGroup audio-alac-")
    }

    /// The label of a Dolby Atmos stream: `[AudioGroup audio-atmos-2768] [ec-3]`. It gives no sample
    /// rate, and the number has been 2768 in every label seen. Any other group that is not lossless
    /// stays a lossy selection with no name.
    private static func isAtmosGroup(_ text: Substring) -> Bool {
        text.contains(#/AudioGroup audio-atmos-[0-9]{1,6}\] \[ec-3\]/#)
    }

    /// The codec in the streaming player's report: `qlac` for Apple Lossless, `qaac` for AAC.
    private static func reportedCodec(_ message: String) -> String? {
        message.firstMatch(of: #/\[AudioFormat ([A-Za-z0-9.+\- ]{3,4}) is +decodable\]/#).flatMap { codecCode($0.1) }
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
            ? MusicDecoderEvent(kind: .queuedLossy, lifecycle: lifecycle, at: at, atmos: isAtmosGroup(chosen))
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

    /// The file player's record of the end it scheduled for an item: the item and `endTime = 244.000`,
    /// a position in the item in seconds. Music logs `endTime = nan` when it has no end to schedule,
    /// before it gives the end and when the item ends: that is no record of an end.
    /// The neighbouring `bossScheduleReachedEndCallbackForRate` record gives the same time, and the
    /// predicate does not ask for it.
    private static func fileEnd(message: String, at: Date) -> MusicDecoderEvent? {
        guard let match = message.firstMatch(
            of: #/bossScheduleReachedEndCallbackForTime: <0x[0-9A-Fa-f]+\|(I\/[A-Z0-9.]{1,12})> called, endTime = ([0-9]{1,6}(?:\.[0-9]{1,6})?)$/#
        ), let end = Double(match.2), end > 0, end <= maximumMediaEnd else { return nil }
        return MusicDecoderEvent(kind: .fileEndScheduled, lifecycle: String(match.1), at: at, mediaEnd: end)
    }

    /// The record of a level set for an audio channel. Core Audio logs it inside Music's own process:
    ///
    ///     MEMixerChannel.cpp:4988  ionc@0x7744ba5400 offline false, Sound Check on, flags 0x0, err 0, scalar 0.613
    ///
    /// `scalar` is what the samples are multiplied by, and is 1.000 with Sound Check off. A channel that
    /// renders offline is not heard, and with an error the level was not set.
    private static func level(message: String, at: Date) -> MusicDecoderEvent? {
        guard let match = message.firstMatch(
            of: #/ionc@(0x[0-9A-Fa-f]{1,16}) offline false, Sound Check o(?:n|ff)[^,]{0,40}, flags 0x[0-9A-Fa-f]+, err 0, scalar ([0-9]{1,3}\.[0-9]{1,6})$/#
        ), let scale = MusicLevel.reading(Double(match.2)) else { return nil }
        return MusicDecoderEvent(kind: .levelSet, lifecycle: "", at: at, channel: String(match.1), scale: scale)
    }

    /// What Music holds of a track's loudness. Core Audio logs it inside Music's own process, less than two
    /// milliseconds before the level that Music gives the track by it, and from the same thread:
    ///
    ///     AudioFormatCommon.cpp:308   Loudness Info Dictionary {
    ///         …
    ///         "main loudness parameters" =     {
    ///             "aa ebu max short-term loudness" = "-7.25";
    ///             …
    ///             "aa itu loudness" = "-10.25";
    ///             "aa itu sample peak" = 0;
    ///             "aa itu true peak" = "0.09375";
    ///         };
    ///         "media kind" = Music;
    ///     }
    ///
    /// `main` is the track itself. A part named `album` has the same of its album, and is not read.
    private static func loudness(message: String, at: Date) -> MusicDecoderEvent? {
        guard let track = message.firstMatch(of: #/"main loudness parameters" = +\{([^{}]*)\}/#) else { return nil }
        var values: [String: Double] = [:]
        let number = #/"aa (itu loudness|itu true peak|ebu max short-term loudness)" = "?(-?[0-9]{1,3}(?:\.[0-9]{1,6})?)"?;/#
        for match in track.1.matches(of: number) { values[String(match.1)] = Double(match.2) }
        let master = TrackMaster(
            loudness: values["itu loudness"], truePeak: values["itu true peak"],
            loudestPassage: values["ebu max short-term loudness"]
        )
        return master.map { MusicDecoderEvent(kind: .loudnessInfo, lifecycle: "", at: at, master: $0) }
    }

    /// The record of a pause that Music makes by itself, because it could not play the item it went to:
    ///
    ///     [PL:9ScXom7rY] STATE MACHINE: Received user event: UserEvent.pause - fadeOut:0.0s - reason: error - identifier:PlaybackStopForError_<a UUID> in state: NaturalTransitionState
    ///
    /// "User event" is what Music calls every order to its player. It logs four more records of the same
    /// one, as it carries it out and watches it. This is the first that stands for it.
    private static func pauseForError(message: String, at: Date) -> MusicDecoderEvent? {
        message.contains("STATE MACHINE: Received user event: UserEvent.pause ")
            ? MusicDecoderEvent(kind: .pausedForError, lifecycle: "", at: at) : nil
    }

    /// A four-character code with its padding removed: `aac ` is `aac`.
    private static func codecCode(_ text: Substring) -> String? {
        let code = text.trimmingCharacters(in: .whitespaces)
        return code.isEmpty ? nil : code
    }

    private struct Record: Decodable {
        let timestamp: String
        let eventMessage: String
        let threadID: UInt64?
    }

    /// `log show --style json`: one array of records, in the order Music logged them.
    public static func events(jsonArray data: Data) throws -> [MusicDecoderEvent] {
        let formatter = timestampFormatter()
        var choices = StreamChoiceAssembler()
        return try JSONDecoder().decode([Record].self, from: data).compactMap { record in
            formatter.date(from: record.timestamp).flatMap {
                event(message: record.eventMessage, at: $0, choices: &choices)?.logged(on: record.threadID)
            }
        }.sorted { $0.at < $1.at }
    }

    /// One record of either kind: a record that stands alone, or a piece of the record Music logs
    /// when it chooses a stream, which `choices` puts together.
    static func event(message: String, at: Date, choices: inout StreamChoiceAssembler) -> MusicDecoderEvent? {
        message.contains(StreamChoiceAssembler.marker)
            ? choices.take(message: message, at: at)
            : event(message: message, at: at)
    }

    /// `log stream --style ndjson`: one record per line, after a plain-text header line.
    ///
    /// It keeps the pieces of a stream choice record until the record is complete, so one parser
    /// follows one stream, and its lines are given to it one at a time.
    public struct LineParser {
        /// The pieces held so far. A reference, so that reading a line does not change the parser's value.
        private final class Pieces {
            var choices = StreamChoiceAssembler()
        }

        private let formatter = MusicDecoderEventParser.timestampFormatter()
        private let decoder = JSONDecoder()
        private let pieces = Pieces()

        public init() {}

        public func event(line: Data) -> MusicDecoderEvent? {
            guard line.first == UInt8(ascii: "{"), let record = try? decoder.decode(Record.self, from: line),
                  let at = formatter.date(from: record.timestamp) else { return nil }
            return MusicDecoderEventParser.event(message: record.eventMessage, at: at, choices: &pieces.choices)?
                .logged(on: record.threadID)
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
        /// True for a report whose codec is the one Music reports for a Dolby Atmos stream.
        public let atmos: Bool

        init(at: Date, rate: Int, depth: Int?, atmos: Bool = false) {
            self.at = at
            self.rate = rate
            self.depth = depth
            self.atmos = atmos
        }

        func sameFormat(as other: Stamp) -> Bool {
            rate == other.rate && depth == other.depth && atmos == other.atmos
        }

        /// Whether a lossless stream is better than another: a higher rate, or the same rate at a
        /// greater depth.
        func isBetter(than other: Stamp) -> Bool {
            rate > other.rate || (rate == other.rate && (depth ?? 0) > (other.depth ?? 0))
        }
    }

    /// One buffering start: the variant Music chose, or a lossy one when `format` is nil.
    struct Buffering: Equatable, Sendable {
        let at: Date
        let format: Stamp?
        /// True when the label names a Dolby Atmos stream. Such a stream is not lossless, so `format`
        /// is nil.
        var atmos = false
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
                && atmos == other.atmos
        }

        /// Whether the selection names a stream to show: a lossless variant or a Dolby Atmos stream. The
        /// label of any other stream that is not lossless names nothing.
        var namesAStream: Bool { format != nil || atmos }

        /// Whether the selection names something other than `report`, the format now rendering. A
        /// stream that is not lossless has no rate to compare: it differs from a lossless rendition.
        func differs(from report: Stamp) -> Bool {
            format.map { !$0.sameFormat(as: report) } ?? (report.depth != nil)
        }

        /// Whether `report` is of the stream this selection names: the same rate and depth for a
        /// lossless variant, and for a stream that is not lossless, a report with no depth that
        /// agrees on whether it is Dolby Atmos.
        func names(_ report: Stamp) -> Bool {
            if let format { return format.rate == report.rate && format.depth == report.depth }
            return report.depth == nil && report.atmos == atmos
        }

        /// What a report is held against, as the evidence gives it.
        var selection: Evidence.Selection {
            format.map { .variant(rate: $0.rate, depth: $0.depth) } ?? (atmos ? .dolbyAtmos : .lossy)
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
        /// Music's tag for the player the item reported on, such as `P/DN.2`. Nil until a report of
        /// this run names one. See `DecoderLifecycleTracker.preparedItem`.
        public fileprivate(set) var player: String?
        /// When the item began to be heard, for an item Music prepared ahead: the start of the track
        /// it was recorded for, which is later than its report. Nil for an item that reported as it began.
        fileprivate var heardSince: Date?

        /// When Music last started the item to play, by its own word: a buffering start with
        /// `desiredRate` 1. Nil for an item it has only prepared, and when the record did not say.
        fileprivate var playStartedAt: Date?

        /// When Music last ordered the rendering of the item, before the item first reported. It is the
        /// companion of a buffering start, and is logged for the starts that Music leaves out as well.
        /// See `DecoderLifecycleTracker.itemStartedToPlay`.
        fileprivate var orderedAt: Date?

        /// When Music first selected a stream for the item, as far as this tracker holds it.
        fileprivate var firstSelectionAt: Date? {
            [queueings.first?.at, bufferings.first?.at].compactMap { $0 }.min()
        }

        /// The time of the first record this tracker holds of the item: about when Music made it.
        fileprivate var madeAt: Date? {
            [firstSelectionAt, reports.first?.at].compactMap { $0 }.min()
        }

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

        /// True when the item's latest report is of a Dolby Atmos stream, by the rule of
        /// `Evidence.dolbyAtmos`.
        public var reportsDolbyAtmos: Bool {
            lastReport.map {
                Evidence.namesDolbyAtmos(report: $0, selection: comparedSelection?.selection ?? .unseen)
            } ?? false
        }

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

        /// Whether the item has played at `rate`, now or before, in the variant Music had selected for it then. Music
        /// can buffer the next variant within moments of a report, so each report is held against the selection before
        /// it, and against any that came with it.
        fileprivate func hasPlayed(at rate: Int) -> Bool {
            reports.indices.contains { index in
                let report = reports[index]
                guard report.rate == rate, index == 0 || !reports[index - 1].sameFormat(as: report) else { return false }
                func isBehindIt(_ selection: Buffering) -> Bool { selection.at <= report.at.addingTimeInterval(0.25) }
                func agrees(_ selection: Buffering) -> Bool {
                    guard let variant = selection.format else { return report.depth == nil }
                    return variant.rate == report.rate && variant.depth == report.depth
                }
                let buffered = bufferings.filter(isBehindIt)
                let selections = buffered.isEmpty ? queueings.filter(isBehindIt) : buffered
                return selections.last { $0.at <= report.at }.map(agrees) ?? false
                    || selections.contains { $0.at > report.at && agrees($0) }
            }
        }

        /// When the format now rendering began: the first report of the latest run of identical reports.
        public var formatSince: Date? {
            guard let last = reports.last else { return nil }
            return reports.reversed().prefix { $0.sameFormat(as: last) }.last?.at
        }

        /// The lossless stream the item was last heard in, when the stream it plays now is neither
        /// lossless nor Dolby Atmos: Music dropped the item to it. Nil for an item that has played no
        /// lossless stream. Of what an item Music prepared ahead reported before `start`, when its
        /// track began, only the last was heard.
        fileprivate func droppedFrom(heardSince start: Date?) -> Stamp? {
            guard let last = reports.last, last.depth == nil, !last.atmos else { return nil }
            let first = start.flatMap { start in reports.lastIndex { $0.at <= start } } ?? reports.startIndex
            return reports[first...].last { $0.depth != nil }
        }

        /// The buffered selection that has not started rendering yet: the latest one. For an item that
        /// plays it is one that names a stream: a later selection of any other cancels it.
        fileprivate var armed: Buffering? {
            guard let latest = bufferings.last else { return nil }
            guard let report = lastReport else { return latest }
            return latest.namesAStream && latest.at > report.at ? latest : nil
        }
    }

    public struct Evidence: Equatable, Sendable {
        /// The variant Music selected for the item, which a report is held against.
        public enum Selection: Equatable, Sendable {
            /// A lossless variant, by the rate and depth in its label.
            case variant(rate: Int, depth: Int?)
            /// A variant that is not lossless, and that the label does not name as Dolby Atmos.
            case lossy
            /// A Dolby Atmos stream, which is not lossless.
            case dolbyAtmos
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
        /// True when Music reported the item before the track began and has not reported it since: Music
        /// had prepared it on its other player while the track before was playing. `since` is then the
        /// start of the track, when the format began to be heard. See `DecoderLifecycleTracker.preparedItem`.
        public let preparedAhead: Bool
        /// The lossless stream the track was playing before Music dropped it to the one in `report`, which
        /// is neither lossless nor Dolby Atmos. Music does that when the data does not come fast enough,
        /// and goes back when it can. Nil for a track that began in such a stream and has played no
        /// other, and for a report of any other kind.
        public let droppedFrom: Stamp?

        /// Whether Music's track rate stands behind this report: it gives the same rate now, or it did when
        /// the item was confirmed and the item has since changed to the variant Music switched it to.
        public func agrees(withTrackRate trackRate: Int) -> Bool {
            report.rate == trackRate || (rateAgreed && corroborated)
        }

        /// True when a look at Music that began at `lookBegan` may record the item as the track it
        /// showed: Music had begun to log the item's start by then. `startLogged` is the first record
        /// of that start when RateCue saw it arrive, and the report stands in for it otherwise.
        ///
        /// A look takes a tenth of a second or more, and Music can start an item while one is under
        /// way. The track that look comes back with is the one Music showed as the look was made,
        /// which can be the track before: through a run of skips Music's scripting interface shows a
        /// track a moment after its item starts. Recorded as that track's, the item would be lost to
        /// the track it belongs to, which would stay an estimate for as long as it played. So the
        /// report may be shown at once, and the item is recorded by the next look, which follows it.
        public func mayBeRecorded(byLookBegunAt lookBegan: Date, startLogged: Date? = nil) -> Bool {
            min(startLogged ?? report.at, report.at) <= lookBegan
        }

        /// True when the report is of a Dolby Atmos stream, as far as Music's records say.
        ///
        /// A corroborated report is named by both of Music's records: the stream's label says Dolby
        /// Atmos and the report's codec is the one Music reports for it. When the label names another
        /// stream that is not lossless the two disagree, and the rendition stays `lossy` with no name.
        /// A report the label does not back is shown as an estimate, and is named by the report alone.
        public var dolbyAtmos: Bool { Self.namesDolbyAtmos(report: report, selection: selection) }

        static func namesDolbyAtmos(report: Stamp, selection: Selection) -> Bool {
            report.atmos && report.depth == nil && selection != .lossy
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
        /// True when the format is the one Music's decoder has already reported for the item, which
        /// Music holds ready on its other player. `since` is then when the item first reported.
        public let reported: Bool

        init(
            stage: Stage, lifecycle: String, rate: Int, depth: Int, since: Date, changesCurrentItem: Bool,
            reported: Bool = false
        ) {
            self.stage = stage
            self.lifecycle = lifecycle
            self.rate = rate
            self.depth = depth
            self.since = since
            self.changesCurrentItem = changesCurrentItem
            self.reported = reported
        }
    }

    /// A Dolby Atmos stream as what Music is expected to render next. The stream's label gives no
    /// sample rate and the stream has no bit depth, so there is neither here: the rate is known when
    /// the item reports.
    public struct UpcomingDolbyAtmos: Equatable, Sendable {
        public let stage: Upcoming.Stage
        public let lifecycle: String
        public let since: Date
        /// The item is already rendering a lossless format: a change of rendition inside the current track.
        public let changesCurrentItem: Bool
        /// True when Music's decoder has already reported the item, which Music holds ready on its
        /// other player.
        public let reported: Bool

        init(stage: Upcoming.Stage, lifecycle: String, since: Date, changesCurrentItem: Bool, reported: Bool = false) {
            self.stage = stage
            self.lifecycle = lifecycle
            self.since = since
            self.changesCurrentItem = changesCurrentItem
            self.reported = reported
        }
    }

    public static let capacity = 48
    static let reportCapacity = 12
    static let bufferingCapacity = 8
    static let itemChangeCapacity = 64
    /// How far a lifecycle's first report may sit from the estimated track start.
    public static let startTolerance: TimeInterval = 3
    /// How long before a track's start, as its position gives it, an item can have begun that is still the track's own.
    /// A look takes about a tenth of a second, and one that Music answers slowly takes longer.
    static let ownStartTolerance: TimeInterval = 0.5
    /// How long after a skip or a step back Music may take to order the item it goes to. In the 146 of them from December 4 to 29,
    /// 2026 whose order StreamWatch has on record, it took 1.35 s at the most. See `lastItemChange(asOf:)`.
    static let ordersWithin: TimeInterval = 1.5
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
    /// How far into a track Music's own position must be before an item prepared ahead is taken as the
    /// track's. A track started by hand has its own item, which reports as its audio starts.
    public static let preparedItemSettleTime: TimeInterval = 0.75
    /// How long after the item of a track started by hand Music has been seen to report the item it
    /// prepares behind it: 0.2 to 6.7 seconds. Two items that began no further apart began together.
    public static let preparedFollowTime: TimeInterval = 8
    /// How far into a track that followed the one before without a command Music may report the item
    /// it prepares next and still show by it that the track changed. It reports that item 2 to 9
    /// seconds after it shows the track, and it shows a track that is mixed into the one before only
    /// once that one has ended, with the new one already 1 to 13 seconds in by its own position. The
    /// two together came to 20.4 seconds for one track, and about twice that is allowed for.
    public static let preparedNextDelay: TimeInterval = 45

    public private(set) var lifecycles: [Lifecycle] = []
    /// Counts every change made to the tracker. What was worked out from it stands until this moves.
    public private(set) var revision: UInt64 = 0
    /// When Music last logged a skip or a step back. A track that follows one was started by hand.
    public private(set) var lastCommandAt: Date?
    /// When Music last logged a command that takes it to another item: a skip, or a step back that its
    /// player logged, which goes to the item before. A step back that only its window logged starts
    /// the item playing over.
    public var lastItemChangeAt: Date? { itemChanges.last }
    /// When Music's window last logged a step back. Where its player logs none with it, it starts the item playing over.
    private var lastWindowStepBackAt: Date?
    /// The times of those commands, in order: the latest `itemChangeCapacity` of them. Music's window and
    /// its player each log one command.
    private var itemChanges: [Date] = []
    /// From when the labels read back from an earlier run may also say what plays next: the start of
    /// the stretch of Music's log that RateCue has followed without a break, the time it was not
    /// running included once that has been read. Nothing Music selected since then is missing. A label
    /// made before it, and every label read back while this is nil, backs a report and nothing more.
    public private(set) var earlierLabelsCurrentSince: Date?
    /// What Music's log last said of the stream it chose for an item, by the item's tag alone, such
    /// as `I/VZU.01`. See `setAside(for:)`.
    private var streamChoices: [String: StreamChoice] = [:]

    /// One reading of the record Music logs when it chooses a stream for an item.
    private struct StreamChoice: Equatable, Sendable {
        let at: Date
        /// When Music last logged a choice for the item: this record, or a later one that left it
        /// standing.
        var latestAt: Date
        /// The stream chosen, when it is lossless.
        let rate: Int?
        let depth: Int?
        /// The better lossless stream Music set aside, when it set one aside.
        let setAsideRate: Int?
        let setAsideDepth: Int?
        /// True once Music has logged its choice of the stream it set aside: it is switching the item
        /// to that stream.
        var takenUp = false

        /// Whether a later record for the item leaves this one standing. Music logs a choice again each
        /// time it moves an item to another stream, and that record sets nothing aside. It is a step on
        /// the way to the stream this record set aside when it names a lossless stream no better than
        /// that one. On December 23, 2026 Music took an item from a stream that is not lossless to a
        /// 48 kHz one and then to the 192 kHz one it had set aside, 1.1 seconds apart.
        func leavesStanding(_ event: MusicDecoderEvent) -> Bool {
            guard let setAsideRate, let setAsideDepth, event.setAsideRate == nil,
                  let rate = event.rate, let depth = event.depth else { return false }
            return rate < setAsideRate || (rate == setAsideRate && depth <= setAsideDepth)
        }
    }

    /// A stream Music set aside when it chose the stream it starts an item in.
    public struct SetAside: Equatable, Sendable {
        /// The stream set aside: the best lossless one Music listed for the item, or had chosen for it.
        public let rate: Int
        public let depth: Int
        /// The lesser stream Music chose, to start the item sooner. Both are nil for a stream that is
        /// not lossless: its label gives no rate.
        public let chosenRate: Int?
        public let chosenDepth: Int?
        /// When Music logged the choice.
        public let at: Date

        /// Whether an item whose decoder reports a stream of `rate` and `depth` is on its way to the
        /// stream set aside: it plays the stream Music chose, or a lossless one between the two.
        public func leads(fromRate rate: Int, depth: Int?) -> Bool {
            // A report of a stream that is not lossless gives no depth.
            guard let depth else { return chosenRate == nil }
            let below = rate < self.rate || (rate == self.rate && depth < self.depth)
            guard let chosenRate, let chosenDepth else { return below }
            return below && (rate > chosenRate || (rate == chosenRate && depth >= chosenDepth))
        }
    }

    /// Music logs the choice a millisecond before the selection that makes the item. A choice logged
    /// longer than this before the first record of an item belongs to an earlier item with the same tag.
    static let streamChoiceLead: TimeInterval = 1

    public init() {}

    /// The better stream Music set aside when it chose the stream `lifecycle` starts in, when it set
    /// one aside. Music is then expected to switch the item to that stream some seconds after the item
    /// begins to play. Nil once Music has logged its choice of that stream, as it does when it makes
    /// the switch, or of any stream that is not a step on the way to it.
    public func setAside(for lifecycle: String) -> SetAside? {
        choice(for: lifecycle).flatMap { $0.takenUp ? nil : $0.aside }
    }

    /// The stream an item is on its way to: the one Music set aside for it, also once Music has logged
    /// its choice of that stream. Music's decoder reports the new stream some seconds after that
    /// record, and an item's first report can be weighed after it: on December 23, 2026 Music logged
    /// the choice 1.2 seconds after the item's first report.
    public func stepUpTarget(for lifecycle: String) -> SetAside? {
        choice(for: lifecycle)?.aside
    }

    private func choice(for lifecycle: String) -> (aside: SetAside, takenUp: Bool)? {
        streamRemoved(for: lifecycle) ?? streamLeft(for: lifecycle)
    }

    /// The better stream Music's startup filter removed as Music chose the item's stream, by the record
    /// of that choice.
    private func streamRemoved(for lifecycle: String) -> (aside: SetAside, takenUp: Bool)? {
        guard let name = Self.itemName(of: lifecycle), let choice = streamChoices[name],
              let rate = choice.setAsideRate, let depth = choice.setAsideDepth,
              let made = lifecycles.first(where: { $0.tag == lifecycle })?.madeAt,
              choice.at >= made.addingTimeInterval(-Self.streamChoiceLead) else { return nil }
        return (
            SetAside(rate: rate, depth: depth, chosenRate: choice.rate, chosenDepth: choice.depth, at: choice.at),
            choice.takenUp
        )
    }

    /// The better stream Music had itself chosen for the item, and then left for the lesser one the item
    /// begins in. Music chooses again for an item that waits its turn: on December 27, 2026, while it was
    /// paused, it measured a slow moment of the connection and took the next item from 96 kHz to 48 kHz.
    /// It took the item back to 96 kHz 6 seconds after it had begun to play.
    ///
    /// The selections alone say so, and those are kept when RateCue is restarted. Nil when the item
    /// begins in a Dolby Atmos stream, or has since gone to a stream that is no step on the way back.
    private func streamLeft(for lifecycle: String) -> (aside: SetAside, takenUp: Bool)? {
        guard let item = lifecycles.first(where: { $0.tag == lifecycle }) else { return nil }
        // A stand-in repeats a selection of Music's, and is not one.
        let own = item.queueings + item.bufferings.filter { !$0.standIn }
        let chosen = own.sorted { $0.at < $1.at }
        let began = item.startedAt?.addingTimeInterval(Self.pairedRecordWindow) ?? .distantFuture
        let before = chosen.prefix { $0.at <= began }
        guard let last = before.last, !last.atmos,
              let best = before.compactMap(\.format).max(by: { $1.isBetter(than: $0) }), let depth = best.depth,
              last.format.map({ best.isBetter(than: $0) }) ?? true else { return nil }
        let since = chosen.dropFirst(before.count)
        guard since.allSatisfy({ $0.format.map { !$0.isBetter(than: best) } ?? false }) else { return nil }
        return (
            SetAside(
                rate: best.rate, depth: depth, chosenRate: last.format?.rate, chosenDepth: last.format?.depth, at: last.at
            ),
            since.contains { $0.format?.rate == best.rate && $0.format?.depth == depth }
        )
    }

    /// The better stream Music set aside for what plays next, when what is next is the lesser stream
    /// Music chose in its place. It is what the **Up Next** line names after `Music set aside`, and what
    /// `menu-status` gives with `upcoming`. Nil for a change of rendition that the item now playing is
    /// buffering: that is Music taking up a stream, not setting one aside.
    public func setAside(forUpcoming upcoming: Upcoming) -> SetAside? {
        guard upcoming.stage == .queued || !upcoming.changesCurrentItem else { return nil }
        return setAside(for: upcoming.lifecycle)
            .flatMap { $0.chosenRate == upcoming.rate && $0.chosenDepth == upcoming.depth ? $0 : nil }
    }

    /// The item's own name within a tag: `I/VZU.01` of `<0x7619992000|I/VZU.01>`.
    static func itemName(of tag: String) -> String? {
        guard tag.hasSuffix(">"), let bar = tag.lastIndex(of: "|") else { return nil }
        let name = tag[tag.index(after: bar)...].dropLast()
        return name.hasPrefix("I/") ? String(name) : nil
    }

    public mutating func ingest(_ events: [MusicDecoderEvent]) {
        for event in events { ingest(event) }
    }

    /// Returns false when the record was set aside without touching any item.
    @discardableResult
    public mutating func ingest(_ event: MusicDecoderEvent) -> Bool {
        revision &+= 1
        if event.kind == .skipRequested || event.kind == .backRequested {
            lastCommandAt = max(lastCommandAt ?? event.at, event.at)
            if event.kind == .skipRequested || event.fromPlayer {
                noteItemChange(at: event.at)
            } else {
                lastWindowStepBackAt = max(lastWindowStepBackAt ?? event.at, event.at)
            }
        }
        if event.kind == .streamChosen {
            // The record names the item by its tag alone, so it is kept beside the items and not in one.
            // The live stream and a read of the log can both deliver it: the later record stands.
            guard !event.lifecycle.isEmpty, streamChoices[event.lifecycle].map({ $0.latestAt < event.at }) ?? true else {
                return false
            }
            if var held = streamChoices[event.lifecycle], held.leavesStanding(event) {
                // A step on the way to the stream set aside: what was set aside stands.
                held.latestAt = event.at
                if event.rate == held.setAsideRate, event.depth == held.setAsideDepth { held.takenUp = true }
                streamChoices[event.lifecycle] = held
                return true
            }
            streamChoices[event.lifecycle] = StreamChoice(
                at: event.at, latestAt: event.at, rate: event.rate, depth: event.depth,
                setAsideRate: event.setAsideRate, setAsideDepth: event.setAsideDepth
            )
            if streamChoices.count > Self.capacity, let oldest = streamChoices.min(by: { $0.value.at < $1.value.at }) {
                streamChoices[oldest.key] = nil
            }
            return true
        }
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
            guard lifecycles[index].startedAt.map({ event.at < $0 }) ?? true else { return false }
            lifecycles[index].orderedAt = max(lifecycles[index].orderedAt ?? event.at, event.at)
            let lifecycle = lifecycles[index]
            guard !lifecycle.bufferings.contains(where: {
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
            let stamp = Buffering(at: event.at, format: format, atmos: format == nil && event.atmos)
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
            if event.plays == true {
                lifecycles[index].playStartedAt = max(lifecycles[index].playStartedAt ?? event.at, event.at)
            }
            let format = event.kind == .prebuffered
                ? event.rate.flatMap { rate in event.depth.map { Stamp(at: event.at, rate: rate, depth: $0) } }
                : nil
            guard event.kind == .prebufferedLossy || format != nil else { break }
            if let player = event.player { lifecycles[index].player = player }
            let buffering = Buffering(at: event.at, format: format, atmos: format == nil && event.atmos)
            lifecycles[index].bufferings.removeAll { $0.fromEarlierRun && $0.isSameRecord(as: buffering) }
            guard !lifecycles[index].bufferings.contains(buffering) else { break }
            // The record that names the variant replaces a stand-in made from its companion.
            lifecycles[index].bufferings.removeAll {
                $0.standIn && abs($0.at.timeIntervalSince(buffering.at)) < Self.pairedRecordWindow
            }
            insert(buffering, at: index)
        case .orderedRendering, .skipRequested, .backRequested, .fileReported, .filePipelineCreated,
             .audioQueueBuilt, .fileEndScheduled, .streamChosen, .levelSet, .loudnessInfo,
             .pausedForError:
            break
        case .reported:
            guard let rate = event.rate else { break }
            if let player = event.player { lifecycles[index].player = player }
            let stamp = Stamp(at: event.at, rate: rate, depth: event.depth, atmos: event.depth == nil && event.atmos)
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

    private mutating func noteItemChange(at: Date) {
        // The live stream and a read of the log can both deliver one record.
        guard !itemChanges.contains(at) else { return }
        itemChanges.insert(at, at: itemChanges.firstIndex { $0 > at } ?? itemChanges.count)
        if itemChanges.count > Self.itemChangeCapacity {
            itemChanges.removeFirst(itemChanges.count - Self.itemChangeCapacity)
        }
    }

    private mutating func insert(_ buffering: Buffering, at index: Int) {
        var bufferings = lifecycles[index].bufferings
        bufferings.insert(buffering, at: bufferings.firstIndex { $0.at > buffering.at } ?? bufferings.count)
        if bufferings.count > Self.bufferingCapacity {
            bufferings.removeFirst(bufferings.count - Self.bufferingCapacity)
        }
        lifecycles[index].bufferings = bufferings
    }

    /// Records that a lifecycle belongs to a track, so it cannot be claimed by another. `heardSince` is
    /// the start of the track for an item Music prepared ahead of it: `Evidence.since` of the evidence
    /// that said so.
    public mutating func attribute(_ lifecycle: String, to trackID: String, heardSince: Date? = nil) {
        guard !trackID.isEmpty, let index = lifecycles.firstIndex(where: { $0.tag == lifecycle }) else { return }
        // Asked on every pass for an item already recorded: nothing changes then.
        guard lifecycles[index].trackID != trackID
            || (heardSince != nil && lifecycles[index].heardSince != heardSince) else { return }
        revision &+= 1
        lifecycles[index].trackID = trackID
        if let heardSince { lifecycles[index].heardSince = heardSince }
    }

    /// Records the item that began last as `trackID`'s, where it is of the same entry of Music's queue as one recorded for that
    /// track: Music has started the track over, with another item, as it does for a skip that is taken back at once. An entry is
    /// one track for as long as it lasts.
    ///
    /// The looks need not have shown the track that came between. And the position can say nothing of when the item began: the
    /// listener can have moved along the track since. `lookBegan` is when a look began that shows the track playing.
    public mutating func recordItemStartedAnew(for trackID: String, byLookBegunAt lookBegan: Date) {
        guard let latest = begunLast, latest.trackID == nil, latest.firstReport!.at <= lookBegan,
              beganAnew(trackID) else { return }
        attribute(latest.tag, to: trackID)
    }

    /// Lets go of the item that Music's latest command led to, when it was recorded for `trackID`, the track before,
    /// and began when the track did that is shown now. `start` is when that one began: by the position Music gives
    /// with it, as of `now`, or no earlier than the last look that showed the track before.
    ///
    /// Through quick skips Music can show a track a moment after it has started its item. A look between the two has
    /// the track before, and the item is recorded for that one. The next look has the right track. An item that began
    /// longer before `start` is the earlier track's own. So is any when a start by position is long past: Music can
    /// give the position of the track before for one look after it shows the new one.
    ///
    /// Neither start does for the other. When Music shows the new track late, the looks still show the one before when
    /// the item has long begun, and the position tells. When the listener has moved in the new track, or skipped to it
    /// in a pause, its position says nothing of when it began, and the looks tell.
    public mutating func releaseItemGoneTo(at start: Date, recordedFor trackID: String, now: Date? = nil) {
        guard now.map({ $0.timeIntervalSince(start) <= Self.startTolerance }) ?? true,
              // However long Music took to go there: on a slow connection the track can come many seconds after the skip.
              let item = itemGoneTo(at: start, tolerance: .infinity), item.trackID == trackID,
              let began = item.startedAt, began >= start.addingTimeInterval(-Self.ownStartTolerance),
              let index = lifecycles.firstIndex(where: { $0.tag == item.tag }) else { return }
        revision &+= 1
        lifecycles[index].trackID = nil
        lifecycles[index].rateAgreed = false
        lifecycles[index].heardSince = nil
    }

    /// Records that Music's track rate, `trackRate`, agreed with a confirmed report of a lifecycle recorded as
    /// `trackID`'s. From then on the item's own reports are followed; see `Evidence.agrees(withTrackRate:)`.
    ///
    /// It need not be the report of the stream that plays now. Music can go on to a better stream within moments of
    /// starting an item, before any look has come back, and can leave its track rate at that of the first.
    ///
    /// Returns true when this was not on record before.
    @discardableResult
    public mutating func noteRateAgreement(_ lifecycle: String, trackID: String, trackRate: Int) -> Bool {
        guard let index = lifecycles.firstIndex(where: { $0.tag == lifecycle }), lifecycles[index].trackID == trackID,
              !lifecycles[index].rateAgreed, lifecycles[index].hasPlayed(at: trackRate) else { return false }
        revision &+= 1
        lifecycles[index].rateAgreed = true
        return true
    }

    /// What lets an item Music prepared ahead be taken as the current track's. See `preparedItem`.
    public struct PreparedItemContext: Equatable, Sendable {
        /// When the track before this one began, if RateCue saw it begin.
        public let previousStart: Date?
        /// True when RateCue saw the track before play to its end as this one appeared: see
        /// `TrackChangeTiming.followedTheEnd`. The track then followed it in the queue, and an item
        /// Music has made since it began is the one Music prepares next, not the track's own.
        public let followedEnd: Bool

        public init(previousStart: Date?, followedEnd: Bool = false) {
            self.previousStart = previousStart
            self.followedEnd = followedEnd
        }
    }

    /// The start to look from for the item Music prepared ahead of the track now showing, or nil
    /// while it is too early to look.
    ///
    /// A track started by hand has its own item, which reports as its audio starts, so the prepared
    /// item is taken only once Music's own position says the track is `preparedItemSettleTime` under
    /// way. The start is then the one that position gives: Music shows a track that is mixed into the
    /// one before only when that one has ended, seconds after it began to sound.
    ///
    /// A track RateCue saw follow the end of the one before was not started by hand, and is not
    /// waited for. Its start is the one its position gives. When Music gave no position of its own
    /// for it, `position` is nil and the start is `shownSince`: the last moment the track before
    /// was seen playing.
    public static func preparedItemStart(
        position: Double?, observedAt: Date, shownSince: Date, followedEnd: Bool
    ) -> Date? {
        guard let position, position.isFinite, position >= 0 else { return followedEnd ? shownSince : nil }
        guard followedEnd || position >= preparedItemSettleTime else { return nil }
        return observedAt.addingTimeInterval(-position)
    }

    /// The decoder evidence for the track Music shows as current.
    ///
    /// A lifecycle already recorded as this track's stays its evidence across pauses, seeks and route changes.
    /// Otherwise a lifecycle qualifies when its first report coincides with the estimated start of the track,
    /// or when it reported just as this track resumed. One recorded for a different track never qualifies.
    /// When the track has a recorded lifecycle and an unclaimed one also qualifies, the report nearer the
    /// estimated start decides: a replay brings a new lifecycle, a restart reports the recorded one again.
    /// A recorded lifecycle that reported as the track resumed leaves no other to qualify by the resume.
    ///
    /// Lifecycles that began too close together to tell apart, in different formats, are withheld, with
    /// one exception. Pausing Music just before a track change makes the ending track report again a
    /// quarter of a second before the next one, and a tracker that did not see the ending track begin,
    /// after RateCue restarts for example, cannot set it aside. So once the track has been showing for
    /// `settledAge` before `now`, a gapless successor is recognised: it was buffered `gaplessLead` or
    /// more before it reported, in the variant it then reported, and its first report follows every
    /// report of the others. An item reports when it starts to render, so nothing else rendered after it.
    ///
    /// Music can run two players. The item it plays reports on one, and the item it has prepared to
    /// play next reports on the other: a moment after the current one when a track is started, resumed
    /// or started over, and by itself a few seconds into a track that followed the one before without a
    /// command. An item is gone once another has reported on its player, so only the two that hold the
    /// players are weighed. Of two that qualify on different players, the one that reported first is
    /// the track's and the other is the item prepared behind it. A report that the other player's item
    /// follows within `pairedRecordWindow` is the first of such a pair, and qualifies its lifecycle at
    /// the estimated start whether or not it is the lifecycle's first: a track started over reports
    /// that way. An item that first reports more than `preparedItemSettleTime` into the track, with
    /// no report from the other player after it, is the item prepared next and is set aside. And a
    /// track for which nothing is left is given the item prepared ahead of it, when `prepared` allows:
    /// see `preparedItem`.
    public func evidence(
        trackID: String, estimatedStart: Date, resumedAt: Date? = nil,
        tolerance: TimeInterval = startTolerance, now: Date? = nil, prepared: PreparedItemContext? = nil
    ) -> Evidence? {
        // A command that Music did not act on says nothing of what plays.
        let lastItemChangeAt = lastItemChange(asOf: now)
        let lastCommandAt = [lastItemChangeAt, lastWindowStepBackAt].compactMap { $0 }.max()
        // A step back that only Music's window logged starts the item playing over, and Music reports the same item
        // again. For an item no look had recorded by then, that report is the one it begins with.
        let startedOverAt = lastCommandAt.flatMap { last in lastItemChangeAt.map { last > $0 } ?? true ? last : nil }
        /// How far the report that makes a lifecycle qualify is from where it is looked for, and its time.
        func qualifying(_ lifecycle: Lifecycle, resumedAt: Date?) -> (distance: TimeInterval, at: Date)? {
            guard lifecycle.trackID == nil, let earliest = lifecycle.firstReport, let last = lifecycle.lastReport else {
                return nil
            }
            let first = startedOverAt.flatMap { over in lifecycle.reports.first { $0.at > over } } ?? earliest
            let fromStart = abs(first.at.timeIntervalSince(estimatedStart))
            let fromResume = resumedAt.map { abs(last.at.timeIntervalSince($0)) } ?? .infinity
            var nearest = (distance: min(fromStart, fromResume), at: fromStart <= fromResume ? first.at : last.at)
            // Only a report near the start can do better, and few are: the pair is looked for last.
            for report in lifecycle.reports {
                let fromPair = abs(report.at.timeIntervalSince(estimatedStart))
                if fromPair <= tolerance, fromPair < nearest.distance, leadsPair(lifecycle, at: report.at) {
                    nearest = (fromPair, report.at)
                }
            }
            return nearest.distance <= tolerance ? nearest : nil
        }
        // A skip or a step back ends what was playing when Music logged it: Music then makes a new item,
        // or reports the same one again as it starts it over. Music's scripting interface can show the
        // track gone to before that item reports, and the item of the step before, which reported a
        // moment earlier, is not that track's.
        //
        // A command that takes Music to another item says more: the item it goes to is one Music makes
        // afterwards. An item made before it can still report a moment after it, as Music lets go of
        // the item the step before had led to, and that report is not the new track's either.
        //
        // Music also logs commands it does not act on. Through a run of quick skips it can go on to
        // start an item it had already selected. Its buffering start says which item it means to
        // play, so the one it has last started to play since the command is not set aside, whenever
        // Music made it. With one player it is the rule that a skip goes to an item made before it:
        // the one Music had selected as the next.
        //
        // What a command leaves is reported within moments of it. With one player an item is reported as it
        // is heard, so one that first reports well after the command is not left by it: Music did not act on
        // that command. The item playing can have started to play once more since, as it does when its
        // stream changes, and is then the one last started.
        let startedToPlay = lastItemChangeAt.flatMap { itemStartedToPlay(after: $0, asOf: now) }
        let onePlayer = runsOnePlayer
        func supersededByCommand(_ lifecycle: Lifecycle) -> Bool {
            guard let lastItemChangeAt, let madeAt = lifecycle.madeAt,
                  madeAt <= lastItemChangeAt, lifecycle.tag != startedToPlay?.tag else { return false }
            guard onePlayer, let startedAt = lifecycle.startedAt else { return true }
            return startedAt <= lastItemChangeAt.addingTimeInterval(Self.startTolerance)
        }
        let own = lifecycles.filter { $0.trackID == trackID && $0.lastReport != nil }
            .max { $0.lastReport!.at < $1.lastReport!.at }
        // An item recorded as the track's that Music has left by such a command, or has replaced on its
        // player, is the track's from an earlier play at best.
        let ownSuperseded = own.map(supersededByCommand) ?? false
        // The track's own item reports again as the track is resumed. When it has, no other item is the track's for
        // having reported near the resume: the next track can begin within moments of it. Which of the two lies nearer
        // does not tell them apart, since the resume is noted as a look comes back and not as Music plays on.
        let ownAnswersResume = resumedAt.map { resumed in
            !ownSuperseded && own.map { abs($0.lastReport!.at.timeIntervalSince(resumed)) <= tolerance } ?? false
        } ?? false
        let qualified = lifecycles
            .compactMap { lifecycle in
                qualifying(lifecycle, resumedAt: ownAnswersResume ? nil : resumedAt).map { (lifecycle, $0) }
            }
            .filter { candidate in
                (lastCommandAt.map { candidate.1.at > $0 } ?? true) && !supersededByCommand(candidate.0)
            }
        // With two players, an item another has since reported over on its own player is gone: Music
        // replaced it, as it replaces both items at each of several skips made one after another. Only
        // the item that holds a player can be the one playing or the one prepared behind it.
        let twoPlayers = playerHolders() != nil
        let holding = twoPlayers ? qualified.filter { $0.0.player == nil || holdsItsPlayer($0.0) } : qualified
        // The track's own item still holds its player: what reports on the other one is prepared behind it.
        let ownPlayer = own.flatMap { own in !ownSuperseded && holdsItsPlayer(own) ? own.player : nil }
        // The item playing is answered: within seconds of its report the other player's item reports
        // too, a newly prepared one or the same one again. An item that reported once the track was
        // under way and has had no answer is the one Music prepared next, a few seconds into a track
        // that followed the one before without a command.
        //
        // The item a command led to needs no answer. Music counts the position of a track from the
        // command, and can take most of a second to start the item and report it: the first item it
        // makes after the command that began this track is the track's, however late it reports.
        let underWay = estimatedStart.addingTimeInterval(Self.preparedItemSettleTime)
        let goneTo = itemGoneTo(at: estimatedStart, tolerance: tolerance)
        func isTheItemGoneTo(_ lifecycle: Lifecycle) -> Bool { goneTo?.tag == lifecycle.tag }
        let fresh = holding.filter { candidate in
            guard let player = candidate.0.player else { return true }
            if let ownPlayer, ownPlayer != player { return false }
            if holding.contains(where: { other in
                other.0.player.map { $0 != player } ?? false && other.1.at < candidate.1.at
            }) { return false }
            return !twoPlayers || candidate.1.at <= underWay || isAnswered(candidate.0, after: candidate.1.at)
                || isTheItemGoneTo(candidate.0)
        }.map { ($0.0, $0.1.distance) }.sorted { $0.1 < $1.1 }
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
        // Such an item gives way to the item that reported at the start, however the two lie to the
        // estimate of it. With nothing at the start, it stands: the same track has the same format.
        let ownReplaced = twoPlayers && (own.map { $0.player != nil && !holdsItsPlayer($0) } ?? false)
        if let own, !((ownReplaced || ownSuperseded) && selected != nil),
           abs(own.lastReport!.at.timeIntervalSince(estimatedStart)) <= selectedDistance {
            selected = (own, true)
        }
        var heardSince: Date?
        // The item a command led to has not reported yet, and Music holds another item of the same
        // queue entry on one of its two players: the one it had prepared for this track. That report
        // is of this track's stream, and it is not waited for twice. The earlier item is not recorded as the
        // track's. It stands in until the new item reports, which is then the track's alone: an item
        // Music prepared can go on holding its player for some seconds, and reports again behind the
        // one playing when the track is resumed.
        if selected == nil, let goneTo, let earlier = earlierItemOfSameEntry(as: goneTo) {
            selected = (earlier, false)
            heardSince = estimatedStart
        }
        if selected == nil, fresh.isEmpty, let prepared,
           let item = preparedItem(
               for: trackID, estimatedStart: estimatedStart, tolerance: tolerance,
               previousStart: prepared.previousStart, followedEnd: prepared.followedEnd
           ) {
            selected = (item, true)
            heardSince = estimatedStart
        }
        guard let selected, let report = selected.lifecycle.lastReport, let since = selected.lifecycle.formatSince else {
            return nil
        }
        // Music reported a prepared item while the track before was playing. Its format began to be
        // heard when its own track did, and a later change of rendition is heard when it is reported.
        // Once the item reports again, as when its track is started over, the report is of its own time.
        heardSince = heardSince ?? selected.lifecycle.heardSince
        return Evidence(
            lifecycle: selected.lifecycle.tag, report: report, since: heardSince.map { max($0, since) } ?? since,
            attributable: selected.attributable,
            corroborated: selected.lifecycle.variantAgreesWithReport == true,
            selection: selected.lifecycle.comparedSelection?.selection ?? .unseen,
            labelFromEarlierRun: selected.lifecycle.comparedSelection?.fromEarlierRun ?? false,
            rateAgreed: selected.lifecycle.rateAgreed && selected.lifecycle.trackID == trackID,
            preparedAhead: heardSince.map { report.at < $0 } ?? false,
            droppedFrom: selected.lifecycle.droppedFrom(heardSince: heardSince)
        )
    }

    /// Music's name for the queue entry an item belongs to, and the item's number within it. The tag
    /// `<0x7c3c97dc00|I/FOX.03>` is the third item Music made for the entry `FOX`. Music makes a new
    /// item for an entry when a skip or a step back leads to it, and the entry is one track for as
    /// long as it lasts. Nil for a tag that is not written that way.
    static func queueEntry(of tag: String) -> (code: String, item: Int)? {
        guard tag.hasSuffix(">"), let start = tag.range(of: "|I/") else { return nil }
        let name = tag[start.upperBound...].dropLast()
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex,
              let item = Int(name[name.index(after: dot)...]) else { return nil }
        return (String(name[..<dot]), item)
    }

    /// The item a skip or a step back led to, for the command that began the track at
    /// `estimatedStart`: the one Music has last started to play since the command, by its own word,
    /// and until it has started one, the first it made after the command. Nil when no such command
    /// is within `tolerance` of that start.
    ///
    /// The two are the same item after a skip Music acts on. They differ when Music logs a skip and
    /// goes on to start an item it had selected before: the first item it then makes is the one it
    /// prepares behind that item.
    private func itemGoneTo(at estimatedStart: Date, tolerance: TimeInterval) -> Lifecycle? {
        guard let command = lastItemChangeAt, abs(command.timeIntervalSince(estimatedStart)) <= tolerance else {
            return nil
        }
        return itemStartedToPlay(after: command)
            ?? lifecycles.filter { $0.madeAt.map { $0 > command } ?? false }.min { $0.madeAt! < $1.madeAt! }
    }

    /// The item Music has last started to play since `command`: the latest buffering start that
    /// gave a `desiredRate` of 1. Nil when Music has started none since, or its records did not say.
    ///
    /// While Music runs one player, its order to render an item that has not played says the same. That
    /// player prepares nothing behind the item playing until the end of it is near, so the item it is
    /// told to render after a command is the one it goes to. Music logs the order for nearly every item.
    /// It leaves out the record with the `desiredRate` for some, and gives 0 in it for an item it goes to
    /// while it is paused.
    ///
    /// And with one player, a skip in the last seconds of a track goes to the item Music has begun to
    /// buffer behind that track. It was started before the command, and is heard at once.
    ///
    /// With `later`, it is the item Music had started since `command` when it ordered that one.
    private func itemStartedToPlay(after command: Date, before later: Lifecycle? = nil, asOf now: Date? = nil) -> Lifecycle? {
        let onePlayer = runsOnePlayer
        let end = later?.orderedAt ?? .distantFuture
        var latest: (item: Lifecycle, at: Date)?
        for lifecycle in lifecycles where lifecycle.tag != later?.tag {
            let orderedAt = onePlayer ? lifecycle.orderedAt : nil
            let starts = [lifecycle.playStartedAt, orderedAt].compactMap { $0 }.filter { $0 < end }
            guard let at = starts.max(), at > command, latest.map({ at > $0.at }) ?? true else { continue }
            latest = (lifecycle, at)
        }
        return latest?.item ?? (onePlayer ? itemBuffered(behindTheOnePlayingAt: command, asOf: now) : nil)
    }

    /// The latest command to another item that Music has acted on by `now`, or may still act on.
    ///
    /// Music logs a skip now and then and plays on, and nothing it logs says so. With one player, though, it orders the item a
    /// command leads to within `ordersWithin`, or begins one then that it had buffered already. A command that neither has come
    /// of by then is left out here. It counts again where the order comes after all, within `startTolerance`: Music was slow.
    private func lastItemChange(asOf now: Date?) -> Date? {
        guard let now, runsOnePlayer else { return lastItemChangeAt }
        return itemChanges.last { command in
            guard now.timeIntervalSince(command) > Self.ordersWithin else { return true }
            let end = command.addingTimeInterval(Self.startTolerance)
            return lifecycles.contains { item in
                [item.orderedAt, item.playStartedAt, item.startedAt].contains { $0.map { $0 > command && $0 <= end } ?? false }
            }
        }
    }

    /// The item Music had begun to buffer behind the one playing when it logged `command`. Nil when it
    /// had begun none, or when it was still going to that item: the item the command before had led to
    /// had not begun to play by then. This command leaves it, and Music may report it once as it does.
    ///
    /// Music orders the item a command leads to within about a second. A command logged longer than
    /// `startTolerance` before the order led to the item playing, or Music did not act on it, and says
    /// nothing against the item it ordered. And that item is heard a moment after its order. One that has
    /// waited for longer than `startTolerance` was buffered behind the one playing, also when a command
    /// came shortly before its order: Music did not act on that one.
    ///
    /// Nor did it where the item has begun since `command` and Music has ordered none for `ordersWithin`, by `now`: this command
    /// led to the item, and would have led to another if the one before it had. It is asked only while none has been ordered.
    private func itemBuffered(behindTheOnePlayingAt command: Date, asOf now: Date? = nil) -> Lifecycle? {
        var waiting: (item: Lifecycle, orderedAt: Date)?
        for lifecycle in lifecycles {
            guard let orderedAt = lifecycle.orderedAt, orderedAt < command,
                  lifecycle.startedAt.map({ $0 > command }) ?? true,
                  waiting.map({ orderedAt > $0.orderedAt }) ?? true else { continue }
            waiting = (lifecycle, orderedAt)
        }
        guard let (item, orderedAt) = waiting else { return nil }
        if let now, item.startedAt != nil, now.timeIntervalSince(command) > Self.ordersWithin { return item }
        func hadBegun(_ other: Lifecycle) -> Bool { other.startedAt.map { $0 < orderedAt } ?? false }
        if command.timeIntervalSince(orderedAt) <= Self.startTolerance {
            let earliest = orderedAt.addingTimeInterval(-Self.startTolerance)
            if let earlier = itemChanges.last(where: { $0 <= orderedAt && $0 >= earliest }) {
                return itemStartedToPlay(after: earlier, before: item).map(hadBegun) ?? false ? item : nil
            }
            // That there was none can be said only while none from that time has been dropped.
            guard itemChanges.count < Self.itemChangeCapacity || itemChanges[0] < earliest else { return nil }
        }
        return lifecycles.contains { $0.tag != item.tag && hadBegun($0) } ? item : nil
    }

    /// True when every item Music has reported was on the same player. An item is then reported as it is
    /// heard, and not ahead of that: see `evidence`. False until a report names a player.
    private var runsOnePlayer: Bool {
        lifecycles.contains { $0.player != nil && $0.lastReport != nil } && playerHolders() == nil
    }

    /// True when the item is the first Music made after its latest skip or step back to another
    /// item, within `startTolerance` of that command.
    public func isItemGoneTo(_ lifecycle: String) -> Bool {
        guard let command = lastItemChangeAt,
              let item = lifecycles.filter({ $0.madeAt.map { $0 > command } ?? false }).min(by: { $0.madeAt! < $1.madeAt! }),
              let made = item.madeAt else { return false }
        return item.tag == lifecycle && made.timeIntervalSince(command) <= Self.startTolerance
    }

    /// Another item of the queue entry `goneTo` belongs to, whose report can stand for `goneTo` until
    /// that one reports.
    ///
    /// Music running two players reports the next track's item when it prepares it. A skip to that
    /// track makes a new item for the same entry, and Music shows the track at once and reports the new
    /// item up to a second later. The earlier report is of the same track: it is given when the item
    /// it belongs to has a label that backs it, no track has claimed that item, and the stream Music
    /// last named for the new item is the one the report gives. Nil once `goneTo` has reported.
    ///
    /// This is a rule for Music running two players, and for the item that still holds one of them:
    /// the item Music has prepared. With one player Music reports an item only as it plays, and the
    /// first item it makes after going back is for the track it left, not for the one it went to, so
    /// nothing there says which track an earlier report of that entry belongs to.
    ///
    /// An item a track has claimed is not looked at here. The track it belongs to already has it, by
    /// the rule for an item recorded as the track's.
    private func earlierItemOfSameEntry(as goneTo: Lifecycle) -> Lifecycle? {
        guard goneTo.reports.isEmpty, let entry = Self.queueEntry(of: goneTo.tag),
              let chosen = goneTo.bufferings.last ?? goneTo.queueings.last,
              let made = goneTo.madeAt, playerHolders() != nil else { return nil }
        let earlier = lifecycles.filter { other in
            other.tag != goneTo.tag && Self.queueEntry(of: other.tag)?.code == entry.code
                && other.trackID == nil
                && (other.lastReport.map { $0.at < made } ?? false)
                && other.variantAgreesWithReport == true
                && holdsItsPlayer(other)
        }.max { $0.lastReport!.at < $1.lastReport!.at }
        guard let earlier, let report = earlier.lastReport, chosen.names(report) else { return nil }
        return earlier
    }

    /// True when the item on another player reported within a moment after this one did at `at`: the
    /// two reports of a track being started, resumed or started over, of which this is the first.
    private func leadsPair(_ lifecycle: Lifecycle, at: Date) -> Bool {
        guard let player = lifecycle.player else { return false }
        return lifecycles.contains { other in
            guard other.tag != lifecycle.tag, let otherPlayer = other.player, otherPlayer != player else { return false }
            return other.reports.contains {
                let after = $0.at.timeIntervalSince(at)
                return after > 0 && after <= Self.pairedRecordWindow
            }
        }
    }

    /// True when an item on another player has reported since this one did at `at`: within `limit`
    /// of it, when one is given.
    private func isAnswered(_ lifecycle: Lifecycle, after at: Date, within limit: TimeInterval? = nil) -> Bool {
        guard let player = lifecycle.player else { return false }
        return lifecycles.contains { other in
            guard other.tag != lifecycle.tag, let otherPlayer = other.player, otherPlayer != player else { return false }
            return other.reports.contains { report in
                report.at > at && (limit.map { report.at.timeIntervalSince(at) <= $0 } ?? true)
            }
        }
    }

    /// True while no other item has reported on the item's player since the item last did.
    private func holdsItsPlayer(_ lifecycle: Lifecycle) -> Bool {
        guard let player = lifecycle.player, let last = lifecycle.lastReport else { return false }
        return !lifecycles.contains {
            $0.tag != lifecycle.tag && $0.player == player && ($0.lastReport.map { $0.at > last.at } ?? false)
        }
    }

    /// The items that hold Music's two players, by the reports made before `limit`: for each of the
    /// two players that reported last, the item that reported last on it. One of them is playing and
    /// the other is the item Music has prepared behind it.
    private func playerHolders(before limit: Date? = nil) -> (Lifecycle, Lifecycle)? {
        func last(_ lifecycle: Lifecycle) -> Date? {
            limit.map { limit in lifecycle.reports.last { $0.at < limit }?.at } ?? lifecycle.lastReport?.at
        }
        let reported = lifecycles.compactMap { lifecycle -> (Lifecycle, Date)? in
            guard lifecycle.player != nil, let at = last(lifecycle) else { return nil }
            return (lifecycle, at)
        }.sorted { $0.1 > $1.1 }
        guard let latest = reported.first,
              let other = reported.first(where: { $0.0.player != latest.0.player }) else { return nil }
        return (latest.0, other.0)
    }

    /// The item Music prepared ahead for the track that began at `estimatedStart`, when Music's
    /// records show one. Music running two players reports the next item while the current one plays,
    /// and logs nothing when that item is then heard: the track begins with no report at all.
    ///
    /// Of the two items that held Music's players when the track began, the prepared one is the one no
    /// track has claimed, when a track has claimed the other and the prepared one reported after that
    /// one began. When no track has claimed either, as after RateCue starts, their times decide. Two
    /// that began within `preparedFollowTime` of each other began as a track started by hand and the
    /// item prepared behind it do, and the second is the prepared one. Otherwise `previousStart` must
    /// be known: the one playing had begun to report by the time the track before began, and the
    /// prepared one began once that track was under way. Failing that, the item Music prepared next
    /// settles it: when one item alone began to report a few seconds into this track, on the player
    /// of the item that had been playing, the track changed without a command and the other item is
    /// the one playing. Nothing has reported on the prepared item's player since.
    ///
    /// Nothing is given for a track started by hand, whose own item reports as it starts: when Music
    /// logged a skip or a step back around the start, or has made an item since that has not reported.
    ///
    /// A track that `followedEnd` says followed the end of the one before was not started by hand.
    /// Music makes the item it prepares next within about a second of the old item ending, and took
    /// one to three seconds to report it, and 5.5 seconds when the stream was slow to arrive. That
    /// item is made after the track began, and is not waited for. An item made before the track began is
    /// still waited for: the queue was changed, or a track was started, in the moments before.
    func preparedItem(
        for trackID: String, estimatedStart: Date, tolerance: TimeInterval, previousStart: Date?,
        followedEnd: Bool = false
    ) -> Lifecycle? {
        let limit = estimatedStart.addingTimeInterval(-tolerance)
        if let lastCommandAt, abs(lastCommandAt.timeIntervalSince(estimatedStart)) <= tolerance { return nil }
        guard !lifecycles.contains(where: { lifecycle in
            guard lifecycle.reports.isEmpty, lifecycle.earlierStart == nil,
                  let selected = lifecycle.firstSelectionAt, selected >= limit else { return false }
            return !(followedEnd && selected > estimatedStart)
        }) else { return nil }
        guard let (first, second) = playerHolders(before: limit),
              let firstBegan = first.firstReport?.at, let secondBegan = second.firstReport?.at else { return nil }
        let item: Lifecycle, playing: Lifecycle
        switch (first.trackID, second.trackID) {
        case (nil, .some): (item, playing) = (first, second)
        case (.some, nil): (item, playing) = (second, first)
        case (nil, nil): (item, playing) = firstBegan > secondBegan ? (first, second) : (second, first)
        case (.some, .some): return nil
        }
        guard let began = item.firstReport?.at, let playingBegan = playing.firstReport?.at,
              let lastBefore = item.reports.last(where: { $0.at < limit })?.at else { return nil }
        // Another item on its player since then has taken its place.
        guard !lifecycles.contains(where: {
            $0.tag != item.tag && $0.player == item.player && ($0.lastReport.map { $0.at > lastBefore } ?? false)
        }) else { return nil }
        if let claimed = playing.trackID {
            return claimed != trackID && lastBefore > playingBegan ? item : nil
        }
        guard began > playingBegan else { return nil }
        // The two began together, the way a track started by hand and the item prepared behind it do:
        // the second is the prepared one, whenever that was.
        if began.timeIntervalSince(playingBegan) <= Self.preparedFollowTime { return item }
        if let previousStart {
            let settled = previousStart.addingTimeInterval(tolerance)
            if playingBegan <= settled, began > settled { return item }
        }
        // Music has prepared the next item since: one item, and only one, began to report once this
        // track was under way, on the other of the two players, and nothing answered it. Music does
        // that a few seconds into a track that followed the one before without a command. The item it
        // took the place of was the one that played before, and this one is what plays now.
        //
        // An answer comes within seconds: it is the item prepared behind a track started by hand, or
        // the same item reporting again a moment after the one playing. The item playing can report
        // again minutes later, when the track is resumed or Music changes its stream, and that says
        // nothing about how the track began.
        let since = lifecycles.filter { $0.player != nil && ($0.firstReport.map { $0.at >= limit } ?? false) }
        guard since.count == 1, let next = since.first, next.trackID == nil, next.player == playing.player,
              let nextBegan = next.firstReport?.at,
              nextBegan > estimatedStart.addingTimeInterval(Self.preparedItemSettleTime),
              nextBegan <= estimatedStart.addingTimeInterval(Self.preparedNextDelay),
              !isAnswered(next, after: nextBegan, within: Self.preparedFollowTime) else { return nil }
        return item
    }

    /// True when an item no track has claimed began rendering after `date`: Music moved on, even if its
    /// scripting interface still shows the previous track.
    ///
    /// The item Music has prepared behind the one playing reports while that one plays on. It is not a
    /// start, and is left out.
    public func hasUnclaimedStart(since date: Date) -> Bool {
        guard lifecycles.contains(where: { $0.trackID == nil && ($0.firstReport.map { $0.at >= date } ?? false) })
        else { return false }
        let prepared = preparedNext(now: .distantFuture)?.lifecycle
        return lifecycles.contains {
            $0.trackID == nil && $0.tag != prepared && ($0.firstReport.map { $0.at >= date } ?? false)
        }
    }

    /// True when the item that began last is recorded for `trackID`, or is of the same entry of Music's queue as one that
    /// is: Music has started that track over, with another item. An entry is one track for as long as it lasts.
    public func beganAnew(_ trackID: String) -> Bool {
        guard let latest = begunLast, let entry = Self.queueEntry(of: latest.tag)?.code else { return false }
        return lifecycles.contains { $0.trackID == trackID && Self.queueEntry(of: $0.tag)?.code == entry }
    }

    /// The item that began last, of all but the one Music holds ready behind the item playing.
    private var begunLast: Lifecycle? {
        let prepared = preparedNext(now: .distantFuture)?.lifecycle
        return lifecycles.filter { $0.tag != prepared && $0.firstReport != nil }
            .max { $0.firstReport!.at < $1.firstReport!.at }
    }

    /// True when the item is the one Music holds ready behind the item playing. Its records mark no
    /// start: nothing begins to be heard when Music prepares it.
    public func isPreparedItem(_ lifecycle: String) -> Bool {
        preparedNext(now: .distantFuture)?.lifecycle == lifecycle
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

    /// True for an item Music made after `date` and has begun to play since: its answer to what the
    /// listener asked for after that moment. An item of before can still report for a moment after it.
    public func began(_ lifecycle: String, madeAfter date: Date) -> Bool {
        lifecycles.first { $0.tag == lifecycle }.map { item in
            item.firstReport != nil && item.madeAt.map { $0 > date } ?? false
        } ?? false
    }

    /// When Music's streaming player last reported an item rendering. Nil when it has reported none.
    public var latestReportAt: Date? {
        lifecycles.compactMap { $0.lastReport?.at }.max()
    }

    /// What Music is expected to render next, when that is a lossless variant.
    ///
    /// A buffered selection counts while nothing has overtaken it: for an item that has not played, no other
    /// item began after it started buffering, and Music has made none since; for the item playing now, it is still
    /// the latest to report.
    ///
    /// Music buffers the next item towards the end of a track. An item it makes after that is one a changed queue or a
    /// skip has called for, and the buffered one is not played next. In a month of its records, up to Dec 28, 2026,
    /// that was so each of the 67 times.
    ///
    /// A queued item counts when Music queued it after the item playing now began. Music queues one item
    /// ahead, except after going back, when it selects a variant for two within a few milliseconds, in
    /// either order: the item it has just made for the track it left, which is next, and the item after
    /// that, which it had queued before. So an item made since the item playing now began comes before
    /// one that was only selected again. And when Music has queued nothing since the item playing now
    /// began, the next item is one it queued while the item before that was playing.
    ///
    /// How long ago Music queued it does not matter: the music can have been paused since, and Music
    /// then goes on to the same item.
    ///
    /// A stream that is not lossless is weighed with the lossless variants, so that one Music selected
    /// later is what plays next. This is then nil: its label has no rate to prepare a device for. One in
    /// Dolby Atmos is given by `upcomingDolbyAtmos(now:)`.
    public func upcoming(now: Date, maximumPrebufferAge: TimeInterval = 900) -> Upcoming? {
        guard let next = nextSelection(now: now, maximumPrebufferAge: maximumPrebufferAge),
              let format = next.selection.format, let depth = format.depth else { return nil }
        return Upcoming(
            stage: next.stage, lifecycle: next.lifecycle, rate: format.rate, depth: depth,
            since: next.selection.at, changesCurrentItem: next.changesCurrentItem, reported: next.reported
        )
    }

    /// What Music is expected to render next, when that is a Dolby Atmos stream. The rules are those
    /// of `upcoming(now:)`, and at most one of the two is not nil.
    public func upcomingDolbyAtmos(now: Date, maximumPrebufferAge: TimeInterval = 900) -> UpcomingDolbyAtmos? {
        guard let next = nextSelection(now: now, maximumPrebufferAge: maximumPrebufferAge),
              next.selection.format == nil, next.selection.atmos else { return nil }
        return UpcomingDolbyAtmos(
            stage: next.stage, lifecycle: next.lifecycle, since: next.selection.at,
            changesCurrentItem: next.changesCurrentItem, reported: next.reported
        )
    }

    private struct NextSelection {
        let stage: Upcoming.Stage
        let lifecycle: String
        let selection: Buffering
        let changesCurrentItem: Bool
        var reported = false
    }

    /// The item Music holds ready on its other player while a track plays: of the two items that hold
    /// its players, the one no track has claimed, when a track has claimed the other and this one has
    /// reported since that one began. Its report is the format it will play in, so that is what is
    /// given, as a selection made when it first reported.
    private func preparedNext(now: Date) -> NextSelection? {
        guard let (first, second) = playerHolders() else { return nil }
        let item: Lifecycle, playing: Lifecycle
        switch (first.trackID, second.trackID) {
        case (nil, .some): (item, playing) = (first, second)
        case (.some, nil): (item, playing) = (second, first)
        default: return nil
        }
        guard let began = item.firstReport, let report = item.lastReport, report.at <= now,
              let playingBegan = playing.firstReport?.at, report.at > playingBegan else { return nil }
        let format = report.depth.map { Stamp(at: began.at, rate: report.rate, depth: $0) }
        let selection = Buffering(at: began.at, format: format, atmos: format == nil && item.reportsDolbyAtmos)
        return NextSelection(
            stage: .prebuffered, lifecycle: item.tag, selection: selection, changesCurrentItem: false, reported: true
        )
    }

    /// The selection that says what Music renders next, whichever stream it is.
    ///
    /// With two players, the item Music has prepared and reported is what plays next, unless Music has
    /// selected something since that item last reported: a skip or a step back makes a new item.
    private func nextSelection(now: Date, maximumPrebufferAge: TimeInterval) -> NextSelection? {
        let selected = selectedNext(now: now, maximumPrebufferAge: maximumPrebufferAge)
        guard let prepared = preparedNext(now: now) else { return selected }
        let reportedAt = lifecycles.first { $0.tag == prepared.lifecycle }?.lastReport?.at ?? prepared.selection.at
        if let selected, selected.selection.at > reportedAt { return selected }
        return prepared
    }

    /// What Music selected to play next, by its queueing and buffering records.
    private func selectedNext(now: Date, maximumPrebufferAge: TimeInterval) -> NextSelection? {
        // A label an earlier run kept says what plays next only when Music's log has been followed
        // without a break since Music made it. The rest are left out here.
        let lifecycles = self.lifecycles.map { $0.withoutStaleLabels(currentSince: earlierLabelsCurrentSince) }
        let latestReport = lifecycles.compactMap { $0.lastReport?.at }.max()
        /// When Music last started another item, or made one.
        func newestOther(_ lifecycle: Lifecycle) -> Date {
            lifecycles.filter { $0.tag != lifecycle.tag }.flatMap { [$0.startedAt, $0.madeAt].compactMap { $0 } }.max()
                ?? .distantPast
        }
        let armed = lifecycles.compactMap { lifecycle -> (Lifecycle, Buffering)? in
            guard let selection = lifecycle.armed, selection.at <= now,
                  now.timeIntervalSince(selection.at) <= maximumPrebufferAge else { return nil }
            if let last = lifecycle.lastReport {
                // Music logs a buffering start again when the item is paused or restarted. Only a selection
                // that differs from what is rendering announces a change.
                return last.at == latestReport && selection.differs(from: last) ? (lifecycle, selection) : nil
            }
            // An item that began to play before this run started has no report here to hold the
            // selection against: nothing says it is about to change.
            guard lifecycle.earlierStart == nil else { return nil }
            return selection.at > newestOther(lifecycle) ? (lifecycle, selection) : nil
        }.max { $0.1.at < $1.1.at }
        if let (lifecycle, selection) = armed {
            return NextSelection(
                stage: .prebuffered, lifecycle: lifecycle.tag, selection: selection,
                changesCurrentItem: lifecycle.lastReport != nil
            )
        }
        let unplayed = lifecycles.compactMap { lifecycle -> (Lifecycle, Buffering)? in
            guard lifecycle.startedAt == nil, lifecycle.bufferings.isEmpty,
                  let selection = lifecycle.queueings.last, selection.at <= now else { return nil }
            return (lifecycle, selection)
        }
        let starts = lifecycles.compactMap { $0.startedAt }.sorted(by: >)
        let current = starts.first ?? .distantPast
        let since = unplayed.filter { $0.1.at > current }
        let made = since.filter { ($0.0.queueings.first?.at ?? .distantPast) > current }
        var queued = (made.isEmpty ? since : made).max { $0.1.at < $1.1.at }
        if queued == nil, starts.count > 1, now.timeIntervalSince(current) >= Self.queueingSettleTime {
            queued = unplayed.filter { $0.1.at > starts[1] }.max { $0.1.at < $1.1.at }
        }
        return queued.map { lifecycle, selection in
            NextSelection(stage: .queued, lifecycle: lifecycle.tag, selection: selection, changesCurrentItem: false)
        }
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
        /// True for a Dolby Atmos stream. Absent for every other selection, and in a file an earlier
        /// build wrote, which kept such a stream as one that is not lossless and no more.
        public let atmos: Bool?

        public init(at: Date, rate: Int?, depth: Int?, atmos: Bool? = nil) {
            self.at = at
            self.rate = rate
            self.depth = depth
            self.atmos = atmos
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
                DecoderLabels.Selection(
                    at: $0.at, rate: $0.format?.rate, depth: $0.format?.depth,
                    atmos: $0.format == nil && $0.atmos ? true : nil
                )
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
        revision &+= 1
        func selections(_ kept: [DecoderLabels.Selection]) -> [Buffering] {
            kept.compactMap { selection -> Buffering? in
                guard let rate = selection.rate else {
                    // A variant that is not lossless has no rate and no depth.
                    return selection.depth == nil
                        ? Buffering(
                            at: selection.at, format: nil, atmos: selection.atmos == true, keptLabelAt: selection.at
                        ) : nil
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
        revision &+= 1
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
    /// What a start runs, and what is said when it ends without a word.
    struct Command: Sendable {
        let executable: URL
        let arguments: [String]
        let source: MusicLogSource?
        let ended: String

        /// `log stream` for the system log; `tail -F` for the helper's file, from its end, which
        /// follows the file through the helper moving it aside.
        static func following(_ source: MusicLogSource) -> Command {
            switch source {
            case .systemLog:
                Command(
                    executable: URL(fileURLWithPath: "/usr/bin/log"),
                    arguments: ["stream", "--style", "ndjson", "--predicate", MusicDecoderEventParser.predicate],
                    source: source, ended: "The log stream ended."
                )
            case let .helper(paths):
                Command(
                    executable: URL(fileURLWithPath: "/usr/bin/tail"),
                    arguments: ["-n", "0", "-F", paths.feed.path],
                    source: source, ended: "The log helper's file could no longer be followed."
                )
            }
        }
    }

    private let command: @Sendable () -> Command
    private let sourceLock = NSLock()
    private var launchedSource: MusicLogSource?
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
    private var endedMessage = "The log stream ended."

    /// Follows Music's records wherever this account can read them. The place is looked up at each
    /// start, so a feed that was refused the log picks up the helper's file once the helper is installed.
    public init(
        source: @escaping @Sendable () -> MusicLogSource = { MusicLogAccess.source() },
        onEvents: @escaping @Sendable ([MusicDecoderEvent]) -> Void,
        onState: @escaping @Sendable (State) -> Void
    ) {
        command = { Command.following(source()) }
        self.onEvents = onEvents
        self.onState = onState
    }

    /// Runs one fixed command, for tests.
    init(
        executable: URL, arguments: [String],
        onEvents: @escaping @Sendable ([MusicDecoderEvent]) -> Void,
        onState: @escaping @Sendable (State) -> Void
    ) {
        command = { Command(executable: executable, arguments: arguments, source: nil, ended: "The log stream ended.") }
        self.onEvents = onEvents
        self.onState = onState
    }

    /// Where the records of the latest start come from.
    public var source: MusicLogSource? { sourceLock.withLock { launchedSource } }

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
        let command = command()
        sourceLock.withLock { launchedSource = command.source }
        endedMessage = command.ended
        child.executableURL = command.executable
        child.arguments = command.arguments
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
                MusicLogAccess.reason(errorOutput: finishErrorOutput(of: ended)) ?? endedMessage,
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
