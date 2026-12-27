// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Puts together the record Music logs when it chooses a stream for an item, and reads from it the
/// stream chosen and the better stream Music set aside to start the item sooner.
///
/// Music logs the record in pieces of about a kilobyte, each headed `<<HLS-FASB>> fasb_log:
/// [0x761ca3ea00:I/VZU.01]`: the address of the selector and the item's tag. The first piece holds
/// `<FigAlternateSelectionBoss:` and the last ends `LOG COMPLETE`. Between them the record lists the
/// filters Music applied, each with the streams it let through, then the streams on offer and the one
/// stream left:
///
///     Hw==      5 ->  5: |--> Leaf: [PassthroughFilter <MonitorPassThoughFilter: 0x…> priority: 601 …]
///     HQ==      5 ->  4: |--> Leaf: [FigSimpleAlternateFilter <StartupScore:0x…> priority:555 AudioOnly hasAudioScore]
///     BA==      4 ->  1: |--> Leaf: [FigSimpleAlternateFilter <FinalSelectionHighestBitRate:0x…> priority:200]
///     <FigAlternate( 1):[0x…] [Peak/Avg 3343118/3236423] [AudioOnly] [AudioGroup audio-alac-stereo-96000-24] [alac] …>
///
/// The first field of a filter line is the set of streams the filter let through: base64 of a number
/// whose bit `n` stands for `FigAlternate( n)`, least significant byte first. The record itself says
/// how to decode it.
///
/// On December 18, 2026 Music prepared an item while its own estimate of the connection was low. Its
/// `StartupScore` filter removed the 96 kHz stream, the item began to play in the 48 kHz one, and
/// 5.3 seconds in Music switched it to the 96 kHz stream, which its decoder reported 13.4 seconds in.
/// The record Music logged at that switch has no `StartupScore` line and lists only the stream it
/// went to.
///
/// On December 23, 2026 the first track after Music was told to play began in the 256 kbit/s stream,
/// which is not lossless: `StartupScore` had removed the 48 kHz and the 192 kHz stream. Music chose
/// the 48 kHz one 1.1 seconds later and the 192 kHz one 1.1 seconds after that, each with a record
/// that lists only the stream it went to. Its decoder reported 192 kHz 8.5 seconds after its first
/// report, and never the 48 kHz lossless stream. Those are the two items this reading has been
/// checked against. The record is not documented, and every field read here is one Music logs as
/// public.
public struct StreamChoiceAssembler: Sendable {
    /// What every piece of the record holds. `MusicDecoderEventParser.predicate` asks for it.
    public static let marker = "fasb_log: ["
    /// The filter that removes streams Music does not expect to start quickly enough.
    static let startupFilter = "StartupScore"
    /// A record of an item with 37 video streams came to about 20 pieces. Longer ones are dropped.
    static let maximumRecordLength = 64 * 1024
    /// Music logs the pieces of one record within a millisecond.
    static let maximumAge: TimeInterval = 5
    static let maximumOpenRecords = 8

    private struct Open: Sendable {
        let startedAt: Date
        var text: String
    }

    private var open: [String: Open] = [:]

    public init() {}

    /// Takes one piece, in the order Music logged them. Returns the record's event when this piece
    /// completes the record of an audio item, and nil for every other piece and every other record.
    public mutating func take(message: String, at: Date) -> MusicDecoderEvent? {
        guard message.utf8.count <= MusicDecoderEventParser.maximumMessageLength,
              let header = message.firstMatch(of: #/fasb_log: \[(0x[0-9A-Fa-f]{1,16}):(I\/[A-Z0-9.]{1,12})\]\n?/#)
        else { return nil }
        let key = "\(header.1)|\(header.2)"
        let body = message[header.range.upperBound...]
        if body.contains("<FigAlternateSelectionBoss:") {
            open[key] = Open(startedAt: at, text: String(body))
        } else if var record = open[key] {
            guard abs(at.timeIntervalSince(record.startedAt)) <= Self.maximumAge,
                  record.text.utf8.count + body.utf8.count < Self.maximumRecordLength else {
                open[key] = nil
                return nil
            }
            record.text += "\n" + body
            open[key] = record
        } else {
            // A piece of a record whose beginning was not seen.
            return nil
        }
        if open.count > Self.maximumOpenRecords, let oldest = open.min(by: { $0.value.startedAt < $1.value.startedAt }) {
            open[oldest.key] = nil
        }
        guard body.contains("LOG COMPLETE"), let record = open.removeValue(forKey: key) else { return nil }
        return Self.event(item: String(header.2), record: record.text, at: at)
    }

    private struct Alternate {
        let index: Int
        let peak: Int
        let audioOnly: Bool
        /// The rate and depth its label gives, for a lossless stereo stream.
        let lossless: (rate: Int, depth: Int)?
        /// True for a plain stereo stream that is not lossless: `audio-stereo-256`, `audio-stereo-128`
        /// or `audio-HE-stereo-64`. Its label gives no rate. Not a Dolby Atmos stream, and not the
        /// `-binaural` and `-downmix` streams that are made from the Atmos mix: Music does not start
        /// one of those to step up from it.
        let lossyStereo: Bool
    }

    private struct Filter {
        let name: String
        let offered: Int
        /// The streams the filter let through, by their numbers. Nil when the field could not be
        /// read, or does not agree with the count beside it.
        let passed: Set<Int>?
        let passedCount: Int
    }

    /// Reads a whole record. Nil for one that is not about an audio item, or that leaves anything
    /// but one stream.
    static func event(item: String, record: String, at: Date) -> MusicDecoderEvent? {
        enum Section { case other, filters, alternates, filtered }
        var section = Section.other
        var alternates: [Int: Alternate] = [:]
        var left: [Alternate] = []
        var filters: [Filter] = []
        for line in record.split(separator: "\n", omittingEmptySubsequences: true) {
            let text = line.drop(while: \.isWhitespace)
            if text.hasPrefix("Monitors:") { section = .other; continue }
            if text.hasPrefix("Filters:") { section = .filters; continue }
            if text.hasPrefix("Alternates:") { section = .alternates; continue }
            if text.hasPrefix("Filtered Alternates[") { section = .filtered; continue }
            switch section {
            case .other:
                break
            case .filters:
                if let filter = filter(line) { filters.append(filter) }
            case .alternates:
                if let alternate = alternate(text) { alternates[alternate.index] = alternate }
            case .filtered:
                if let alternate = alternate(text) { left.append(alternate) }
            }
        }
        guard left.count == 1, let chosen = left.first, chosen.audioOnly else { return nil }
        let better = setAside(chosen: chosen, alternates: alternates, filters: filters)
        return MusicDecoderEvent(
            kind: .streamChosen, lifecycle: item, at: at, rate: chosen.lossless?.rate, depth: chosen.lossless?.depth,
            setAsideRate: better?.rate, setAsideDepth: better?.depth
        )
    }

    /// The stream Music is expected to go to once its startup filter no longer applies: of the streams
    /// that filter was given, the one with the highest peak bit rate, which is what Music's last
    /// filter keeps. Nil unless the startup filter removed it, and it is a lossless stream. The stream
    /// chosen is a lossless one at no higher a rate, or a stereo stream that is not lossless.
    private static func setAside(
        chosen: Alternate, alternates: [Int: Alternate], filters: [Filter]
    ) -> (rate: Int, depth: Int)? {
        guard chosen.lossless != nil || chosen.lossyStereo,
              let index = filters.firstIndex(where: { $0.name == startupFilter }),
              let passed = filters[index].passed, filters[index].offered > filters[index].passedCount else {
            return nil
        }
        // What the filter was given is what the filter before it let through. With none before it,
        // it was given every stream.
        let offered = filters[..<index].last { $0.passedCount == filters[index].offered && $0.passed != nil }?.passed
            ?? (filters[index].offered == alternates.count ? Set(alternates.keys) : nil)
        guard let offered, offered.isSuperset(of: passed), passed.contains(chosen.index),
              offered.allSatisfy({ alternates[$0]?.audioOnly == true }),
              let best = offered.compactMap({ alternates[$0] }).max(by: { $0.peak < $1.peak }),
              !passed.contains(best.index), let better = best.lossless else { return nil }
        if let started = chosen.lossless {
            guard better.rate >= started.rate, better.rate != started.rate || better.depth > started.depth else {
                return nil
            }
        }
        return better
    }

    private static func alternate(_ text: Substring) -> Alternate? {
        guard let match = text.firstMatch(
            of: #/<FigAlternate\(\s{0,3}([0-9]{1,3})\):\[0x[0-9A-Fa-f]{1,16}\] \[Peak\/Avg ([0-9]{1,10})\/[0-9]{1,10}\]([^<>]*)>/#
        ), let index = Int(match.1), let peak = Int(match.2) else { return nil }
        let lossless = match.3.firstMatch(of: #/\[AudioGroup audio-alac-stereo-([0-9]{5,6})-(16|20|24|32)\]/#)
            .flatMap { variant -> (rate: Int, depth: Int)? in
                guard let rate = Int(variant.1), (8_000...768_000).contains(rate), let depth = Int(variant.2) else {
                    return nil
                }
                return (rate, depth)
            }
        // The label ends at the bit rate. A name after it, as in `audio-stereo-256-binaural`, is
        // another stream.
        let lossyStereo = match.3.contains(#/\[AudioGroup audio-(?:HE-)?stereo-[0-9]{1,4}\]/#)
        return Alternate(
            index: index, peak: peak, audioOnly: match.3.contains("[AudioOnly]"), lossless: lossless,
            lossyStereo: lossyStereo
        )
    }

    private static func filter(_ line: Substring) -> Filter? {
        guard let match = line.prefixMatch(
            of: #/\s+([A-Za-z0-9+\/]{1,24}={0,2})\s+([0-9]{1,3}) ->\s{0,3}([0-9]{1,3}): [^<]*<([A-Za-z0-9]{1,64}):/#
        ), let offered = Int(match.2), let passedCount = Int(match.3) else { return nil }
        let passed = streams(String(match.1)).flatMap { $0.count == passedCount ? $0 : nil }
        return Filter(name: String(match.4), offered: offered, passed: passed, passedCount: passedCount)
    }

    /// The numbers of the streams a filter let through: bit `n` of the number, least significant
    /// byte first.
    static func streams(_ mask: String) -> Set<Int>? {
        guard let data = Data(base64Encoded: mask), data.count <= 16 else { return nil }
        var streams: Set<Int> = []
        for (offset, byte) in data.enumerated() {
            for bit in 0..<8 where byte & (1 << UInt8(bit)) != 0 { streams.insert(offset * 8 + bit) }
        }
        return streams
    }
}

/// The wait for Music to take up a stream it set aside when it started an item.
///
/// With Switch for the Stream Music Steps Up To on, the device is given the format of that stream when
/// the item begins, and not that of the lesser stream the item begins in, so that the device does not
/// change format inside the track when Music steps up. Until Music does, the device and the track
/// differ. This says when that ends.
public struct StepUpWait: Equatable, Sendable {
    /// How long after an item begins the device is kept at the stream Music set aside. Music's decoder
    /// reported the higher rate 8.0 to 35.4 seconds into the ten tracks counted on one Mac between
    /// November 27 and December 18, 2026, and within 18.5 seconds in nine of them.
    public static let maximumWait: TimeInterval = 45

    public enum State: Equatable, Sendable {
        /// The item plays in the stream it began in, or has yet to report.
        case waiting
        /// Music's decoder reports the stream that was set aside.
        case arrived
        /// The item went to a stream that is neither.
        case overtaken
        /// Music has not stepped up within `maximumWait`: the device follows the decoder.
        case expired
    }

    public let lifecycle: String
    /// The stream Music set aside, which the device is given.
    public let rate: Int
    public let depth: Int
    /// The stream the item begins in. `startedDepth` is nil for one that is not lossless.
    public let startedRate: Int
    public let startedDepth: Int?
    /// When the item began to play, or is expected to, as uptime.
    public let since: TimeInterval
    /// The track the item was confirmed for, once it has been.
    public var trackID: String?

    public init(
        lifecycle: String, rate: Int, depth: Int, startedRate: Int, startedDepth: Int?, since: TimeInterval,
        trackID: String? = nil
    ) {
        self.lifecycle = lifecycle
        self.rate = rate
        self.depth = depth
        self.startedRate = startedRate
        self.startedDepth = startedDepth
        self.since = since
        self.trackID = trackID
    }

    /// Whether the item began in the stream of `rate` and `depth`.
    public func began(rate: Int, depth: Int?) -> Bool {
        rate == startedRate && depth == startedDepth
    }

    /// Whether a stream of `rate` and `depth` lies between the one the item began in and the one set
    /// aside: a lossless stream better than the first and lesser than the second. Music can take an
    /// item through such a stream on its way up, and the wait goes on through it.
    public func isOnTheWay(rate: Int, depth: Int?) -> Bool {
        guard let depth else { return false }
        let belowTarget = rate < self.rate || (rate == self.rate && depth < self.depth)
        let aboveStart = startedDepth.map { rate > startedRate || (rate == startedRate && depth > $0) } ?? true
        return belowTarget && aboveStart
    }

    /// Whether a format read from Music's panel for the track `trackID` is of the item waited for. Until
    /// the item is known to be a track's, only a stream the wait goes on through says so.
    public func explains(rate: Int, depth: Int?, trackID: String) -> Bool {
        if let confirmed = self.trackID { return confirmed == trackID }
        return began(rate: rate, depth: depth) || isOnTheWay(rate: rate, depth: depth)
    }

    /// Where the wait stands, given the item's latest decoder report.
    public func state(reportedRate: Int?, reportedDepth: Int?, now: TimeInterval) -> State {
        if let reportedRate {
            if reportedRate == rate, reportedDepth == depth { return .arrived }
            if !began(rate: reportedRate, depth: reportedDepth),
               !isOnTheWay(rate: reportedRate, depth: reportedDepth) { return .overtaken }
        }
        return now - since > Self.maximumWait ? .expired : .waiting
    }
}
