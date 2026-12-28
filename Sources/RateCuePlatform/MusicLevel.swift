// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The level Music gives a track by itself: the number it multiplies every sample of the track by.
///
/// Music evens out the loudness of tracks with Sound Check. It works out a number for each track from
/// the track's own loudness, and multiplies the samples by it before the audio reaches the device. That
/// is what a digital volume control does, and Music's volume slider does not show it. Music does it to
/// every track while Sound Check is on in its settings, and to the tracks of a station while it is off
/// as well. RateCue reads the number from Music's log and never changes it.
///
/// It is shown under the same rule as Music's volume: only while RateCue is set to change the device's
/// format. See `MusicVolume`. Its mark is another one. A volume slider below full scale can be put
/// right, and has the warning mark. What Music does to a station cannot, and has an arrow.
public enum MusicLevel {
    /// The level at which Music leaves the samples alone.
    public static let unchanged = 1.0
    /// The highest level that is taken for one: 24 dB louder. The highest seen is 1.29.
    public static let maximum = 16.0

    /// What Music's log gave, when it is a number a level can be. Anything else is no reading.
    public static func reading(_ raw: Double?) -> Double? {
        raw.flatMap { $0.isFinite && $0 > 0 && $0 <= maximum ? $0 : nil }
    }

    /// The level as `menu-status`, `decoder-status` and the MCP helper give it, in the unit of
    /// `musicVolume`: 100 leaves the samples alone, 58 makes them smaller, 129 larger. Nil when it is
    /// not known.
    public static func percent(_ level: Double?) -> Int? { reading(level).map(rounded) }

    /// What such a percentage can be.
    public static let percentRange = 0...rounded(maximum)

    private static func rounded(_ level: Double) -> Int { Int((level * 100).rounded()) }

    /// True when the level is known and Music makes the samples smaller or larger by it. A level that
    /// rounds to 100% is taken for 100%: those Music gives are a quarter of a decibel apart.
    public static func isChanged(_ level: Double?) -> Bool {
        percent(level).map { $0 != 100 } ?? false
    }

    /// Whether RateCue warns of it: a changed level, and only while RateCue is set to change the
    /// device's format.
    public static func warns(_ level: Double?, rateCueSwitches: Bool) -> Bool {
        rateCueSwitches && isChanged(level)
    }

    private static func isDown(_ level: Double) -> Bool { level < unchanged }

    /// What stands after the format in the menu bar for it: an arrow down or up. Nil whenever RateCue does
    /// not warn of it.
    public static func arrow(for level: Double?, rateCueSwitches: Bool) -> MenuBarBrand.LevelArrow? {
        guard warns(level, rateCueSwitches: rateCueSwitches), let level else { return nil }
        return isDown(level) ? .down : .up
    }

    /// `4.7 dB quieter`, or `2.2 dB louder`.
    static func difference(_ level: Double) -> String {
        String(format: "%.1f dB ", locale: Locale(identifier: "en_US_POSIX"), abs(20 * log10(level)))
            + (isDown(level) ? "quieter" : "louder")
    }

    /// The line in the menu, which begins with the arrow the menu bar shows, and says what a track that is
    /// turned down loses of its bits, where it loses any. Nil at 100%, when the level is not known, and while
    /// RateCue only shows the format.
    public static func menuTitle(for level: Double?, rateCueSwitches: Bool, bits: LevelBits? = nil) -> String? {
        guard let arrow = arrow(for: level, rateCueSwitches: rateCueSwitches), let level else { return nil }
        let costs = bits.map { isDown(level) && $0.isLess ? ": \($0.text) Bits Get Through" : "" } ?? ""
        return "\(arrow.symbol) Music Turns This Track \(isDown(level) ? "Down" : "Up") to \(rounded(level))%\(costs)…"
    }

    /// What the menu line shows when the pointer rests on it.
    public static let toolTip = "Music evens out the loudness of tracks by multiplying every sample, and its "
        + "volume slider does not show it. It does so while Sound Check is on in its settings, and to the "
        + "tracks of a station also while it is off. The device is then not sent the samples Music decoded."

    /// What the menu line explains. Nil whenever that line is not shown.
    public static func warning(
        for level: Double?, rateCueSwitches: Bool, bits: LevelBits? = nil
    ) -> (title: String, detail: String)? {
        guard warns(level, rateCueSwitches: rateCueSwitches), let level else { return nil }
        let down = isDown(level)
        let costs = bits.map { down ? " " + $0.sentence : "" } ?? ""
        return ("Music turns this track \(down ? "down" : "up") to \(rounded(level))%", """
            Music evens out the loudness of tracks. It multiplies every sample of this one by \(factor(level)), which makes it \(difference(level)), before the audio reaches your output device. Music's volume slider does not show it. The rate and bit depth RateCue shows are still the track's, but the device is not sent the samples Music decoded. RateCue read the number in Music's log. The rest is worked out from it, and nothing was measured at the device.

            Why it can matter: the changed samples may need more precision than the recording's bit depth.\(down ? " On a device set to that depth the quietest detail can be lost, and the music sits closer to the DAC's own noise." : "")\(costs) \(DepthRoom.explanation)

            Music calls this Sound Check, and does it to every track while Sound Check is on in its settings, under Playback. To the tracks of a station it does the same while Sound Check is off, and RateCue knows of no setting that stops that. So the menu bar shows an arrow for it. A \(MenuBarBrand.warning) stands for something you can put right, such as Music's volume slider below 100%. Played from its album or from a playlist, with Sound Check off, the track is left alone. RateCue changes nothing in Music.
            """)
    }

    private static func factor(_ level: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), level)
    }

    /// A line for the session log when Music begins to change the level of what is playing, and when it
    /// stops. The next track of a station has another level, and that has no line: the menu, the
    /// snapshot and Copy Diagnostics give the value.
    public static func logLine(from previous: Double?, to current: Double?) -> String? {
        guard let current = reading(current) else { return nil }
        switch (isChanged(previous), isChanged(current)) {
        case (false, true):
            return "Music turns the track \(isDown(current) ? "down" : "up") to \(rounded(current))%, "
                + "\(difference(current)), by Sound Check. Its volume slider does not show it."
        case (true, false):
            return "Music no longer changes the level of what it plays."
        default:
            return nil
        }
    }

    /// The value for the line in Copy Diagnostics.
    public static func diagnosticsText(_ level: Double?) -> String {
        guard let level = reading(level) else { return "not read" }
        return isChanged(level) ? "\(rounded(level))%, \(difference(level))" : "100%, the samples are left alone"
    }
}

/// Follows the level Music gives each item it plays, from its log.
///
/// Music logs a level for an audio channel and names no item: `ionc@0x7744ba5400 … scalar 0.613`. Which
/// item a channel plays follows from the records around it:
///
/// - **An item with an audio queue of its own.** Music's streaming player logs the channel's level and,
///   within a millisecond and from the same thread, that it starts the item. Its file player logs the
///   two the other way round.
/// - **An item that follows on the queue that is playing.** Music starts it with no level beside it. It
///   plays on the channel of the item before, whose level becomes the new item's 1.4 to 1.6 seconds
///   before that item is reported.
///
/// The newest level is not always the one that is heard. When the next item needs another sample rate,
/// Music makes its queue 15 to 21 seconds ahead, and just before the change a short last one for the
/// end of the item playing.
///
/// A level can change in the middle of an item. Music sets Sound Check along with the item it prepares
/// next, and the channel that is playing takes it at once.
///
/// Just before each level, from the same thread, Music logs what it holds of the track's loudness, and works
/// the level out from that. So the two belong to one item, and it says how the track was mastered
/// (`TrackMaster`). An item has the one that its first level came with. A level that changes in the middle
/// of an item can come with that of the item Music prepares next.
///
/// This is unverified evidence, as every record of Music's log is. It reaches the arrow in the menu bar
/// and, with an option that is off by default, the bit depth that a device is given (`DepthRoom`). No format
/// is shown by it. With that option, a device is changed for it ahead of a track or in a track's first moment. A
/// wrong level can cost a device bits it did not need, or the room for one track.
public struct MusicLevelTracker: Sendable {
    struct Level: Equatable, Sendable {
        let channel: String
        let at: Date
        let thread: UInt64?
        let scale: Double
    }

    /// What Music held of a track when it worked out the level that follows from the same thread.
    struct Loudness: Equatable, Sendable {
        let at: Date
        let thread: UInt64?
        let master: TrackMaster
    }

    /// An item was given an audio queue of its own, which plays on this channel.
    struct OwnQueue: Equatable, Sendable {
        let lifecycle: String
        let at: Date
        let channel: String
    }

    /// An item of the file player whose queue is made and whose level is still to come.
    struct Pipeline: Equatable, Sendable {
        let lifecycle: String
        let at: Date
        let thread: UInt64?
    }

    struct Report: Equatable, Sendable {
        let lifecycle: String
        let at: Date
        let player: String?
        /// The channel the item played on when it was reported. Nil while that is not known.
        var channel: String?
    }

    static let levelCapacity = 128
    static let capacity = 48
    /// How far apart a level and the start of its item can be logged, and a level and what Music worked it
    /// out from. A millisecond was the most seen for the first, and 1.7 for the second.
    static let pairWindow: TimeInterval = 0.05
    /// How long before the report of an item that follows on the same queue its level is looked for,
    /// when RateCue does not know what played before it. Seen: 1.4 to 1.6 seconds.
    static let followLead: TimeInterval = 3
    /// How long before the end of a track a level on its queue is taken for that of the item that follows.
    static let setBeforeEnd: TimeInterval = 2
    /// The live stream and a read of the log can both deliver one record.
    private static let sameRecord: TimeInterval = 0.0005

    private var levels: [Level] = []
    private var loudnesses: [Loudness] = []
    private var ownQueues: [OwnQueue] = []
    private var pipelines: [Pipeline] = []
    private var reports: [Report] = []

    public init() {}

    public mutating func ingest(_ events: [MusicDecoderEvent]) {
        for event in events { ingest(event) }
    }

    /// Returns true when the record can change the level of an item.
    @discardableResult
    public mutating func ingest(_ event: MusicDecoderEvent) -> Bool {
        switch event.kind {
        case .levelSet:
            guard let channel = event.channel, let scale = event.scale,
                  !levels.contains(where: {
                      $0.channel == channel && $0.scale == scale && isSameRecord($0.at, event.at)
                  }) else { return false }
            let level = Level(channel: channel, at: event.at, thread: event.thread, scale: scale)
            Self.insert(level, into: &levels, limit: Self.levelCapacity, at: \.at)
            if let index = pipelines.firstIndex(where: { Self.belongs(level, after: $0.at, on: $0.thread) }) {
                let pipeline = pipelines.remove(at: index)
                note(OwnQueue(lifecycle: pipeline.lifecycle, at: pipeline.at, channel: channel))
            }
        case .loudnessInfo:
            guard let master = event.master else { return false }
            let loudness = Loudness(at: event.at, thread: event.thread, master: master)
            guard !loudnesses.contains(where: {
                $0.thread == loudness.thread && $0.master == master && isSameRecord($0.at, event.at)
            }) else { return false }
            Self.insert(loudness, into: &loudnesses, limit: Self.levelCapacity, at: \.at)
            return true
        case .prebuffered, .prebufferedLossy, .orderedRendering:
            // Music logs such a record for each animated cover its window shows, too. Those have no level.
            guard !event.lifecycle.isEmpty,
                  let level = levels.last(where: { Self.belongs($0, before: event.at, on: event.thread) })
            else { return false }
            note(OwnQueue(lifecycle: event.lifecycle, at: event.at, channel: level.channel))
        case .filePipelineCreated:
            guard !event.lifecycle.isEmpty else { return false }
            if let level = levels.first(where: { Self.belongs($0, after: event.at, on: event.thread) }) {
                note(OwnQueue(lifecycle: event.lifecycle, at: event.at, channel: level.channel))
            } else {
                let pipeline = Pipeline(lifecycle: event.lifecycle, at: event.at, thread: event.thread)
                Self.insert(pipeline, into: &pipelines, limit: Self.capacity, at: \.at)
                return false
            }
        case .reported, .fileReported:
            guard !event.lifecycle.isEmpty,
                  !reports.contains(where: { $0.lifecycle == event.lifecycle && isSameRecord($0.at, event.at) })
            else { return false }
            let report = Report(lifecycle: event.lifecycle, at: event.at, player: event.player, channel: nil)
            Self.insert(report, into: &reports, limit: Self.capacity, at: \.at)
        case .queued, .queuedLossy, .skipRequested, .backRequested, .audioQueueBuilt, .fileEndScheduled, .streamChosen,
             .pausedForError:
            return false
        }
        settle()
        return true
    }

    private func isSameRecord(_ one: Date, _ other: Date) -> Bool {
        abs(one.timeIntervalSince(other)) < Self.sameRecord
    }

    private static func belongs(_ level: Level, before at: Date, on thread: UInt64?) -> Bool {
        level.thread == thread && (0...pairWindow).contains(at.timeIntervalSince(level.at))
    }

    private static func belongs(_ level: Level, after at: Date, on thread: UInt64?) -> Bool {
        level.thread == thread && (0...pairWindow).contains(level.at.timeIntervalSince(at))
    }

    /// Puts a record in its place by time, and drops the oldest over the limit.
    private static func insert<T>(_ record: T, into records: inout [T], limit: Int, at: (T) -> Date) {
        records.insert(record, at: records.firstIndex { at($0) > at(record) } ?? records.count)
        if records.count > limit { records.removeFirst(records.count - limit) }
    }

    private mutating func note(_ queue: OwnQueue) {
        // Music logs two records of one start in the same millisecond.
        guard !ownQueues.contains(where: {
            $0.lifecycle == queue.lifecycle && $0.channel == queue.channel
                && abs($0.at.timeIntervalSince(queue.at)) < Self.pairWindow
        }) else { return }
        Self.insert(queue, into: &ownQueues, limit: Self.capacity, at: \.at)
    }

    /// The one channel whose level was set shortly before the time given. Nil when there are several.
    private func onlyChannelSet(before at: Date) -> String? {
        let channels = Set(levels.filter { (0...Self.followLead).contains(at.timeIntervalSince($0.at)) }.map(\.channel))
        return channels.count == 1 ? channels.first : nil
    }

    /// Works out the channel of each report, in the order Music logged them. A read of the log can
    /// deliver a record after later ones, so this is done over for every new record.
    private mutating func settle() {
        var playing: [String: String] = [:]
        for index in reports.indices {
            let report = reports[index]
            // An item the file player plays always has a queue of its own, and its report names no player.
            let own = ownQueues.last { $0.lifecycle == report.lifecycle && $0.at <= report.at }?.channel
            let channel = own ?? report.player.flatMap { playing[$0] } ?? report.channel
                ?? (report.player == nil ? nil : onlyChannelSet(before: report.at))
            reports[index].channel = channel
            if let player = report.player { playing[player] = channel }
        }
    }

    /// The level Music plays the item at now. Nil when it was not seen.
    public func level(of lifecycle: String) -> Double? {
        guard let channel = reports.last(where: { $0.lifecycle == lifecycle })?.channel else { return nil }
        return levels.last { $0.channel == channel }?.scale
    }

    /// The level of an item that Music is paused in, and goes on with. When somebody pauses, Music gives the
    /// item another audio queue, with a level beside it, and plays on from that one: in each of four pauses on
    /// Dec 27, 2026, 0.2 to 0.4 seconds after it was told to pause. In two of them its channel was a new one.
    /// The item is reported on it only when it plays again, so until then `level(of:)` goes by the queue before.
    public func level(paused lifecycle: String) -> Double? {
        level(prepared: lifecycle) ?? level(of: lifecycle)
    }

    /// How the item was mastered, by what Music held of it when it gave the item its first level. Nil when
    /// that was not seen.
    public func master(of lifecycle: String) -> TrackMaster? {
        for report in reports where report.lifecycle == lifecycle {
            guard let channel = report.channel,
                  let level = levels.last(where: { $0.channel == channel && $0.at <= report.at }),
                  let loudness = loudnesses.last(where: {
                      $0.thread == level.thread && (0...Self.pairWindow).contains(level.at.timeIntervalSince($0.at))
                  }) else { continue }
            return loudness.master
        }
        return nil
    }

    /// The level of an item that Music has prepared and not yet played, on an audio queue of its own. Nil for
    /// one that will follow on the queue that is playing: see `level(following:endingAt:)`.
    public func level(prepared lifecycle: String) -> Double? {
        guard let queue = ownQueues.last(where: { $0.lifecycle == lifecycle }) else { return nil }
        return levels.last { $0.channel == queue.channel }?.scale
    }

    /// The level of the item that will follow on the queue that is playing `lifecycle`, when Music has set it
    /// already. It sets it on that queue shortly before the track ends, and logs it also when it is the one
    /// the queue has: 20 times out of 20 on Dec 26 and 27, 2026, 1.4 to 1.6 seconds before the item was
    /// reported, which is some 0.15 seconds more than before the predicted `end`.
    public func level(following lifecycle: String, endingAt end: Date) -> Double? {
        guard let channel = reports.last(where: { $0.lifecycle == lifecycle })?.channel,
              let level = levels.last(where: { $0.channel == channel }),
              end.timeIntervalSince(level.at) <= Self.setBeforeEnd else { return nil }
        return level.scale
    }
}
