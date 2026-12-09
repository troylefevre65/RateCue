// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The file in which RateCue keeps Music's stream labels from one run to the next.
///
/// RateCue shows a format as confirmed only when it has read two of Music's records for an item: the
/// label of the stream Music selected and the decoder's report. Music logs the label when it queues
/// the item and when it starts buffering it, and does not log it again when the item is resumed or
/// started over. Its log holds the record for hours. So a RateCue that was restarted had lost the
/// labels of the item playing and the item queued, and had nowhere to read them from.
///
/// The file holds what `DecoderLabels` holds and nothing about a track. Its tags belong to one Music
/// process, so it names that process, and it is read back only for the same one.
public struct DecoderLabelStore: Sendable {
    public struct File: Codable, Equatable, Sendable {
        public static let currentVersion = 1

        public let version: Int
        public let music: MusicProcessIdentity
        /// When the file was written. RateCue writes it when a label changes and when it stops
        /// following Music's log, so Music's log from here on is what the next run has to read.
        public let savedAt: Date
        /// The start of the stretch of Music's log that RateCue had followed without a break when it
        /// wrote the file. A label made before it may have been overtaken by something not read.
        public let followedSince: Date
        public let labels: DecoderLabels

        public init(
            version: Int = File.currentVersion, music: MusicProcessIdentity, savedAt: Date, followedSince: Date,
            labels: DecoderLabels
        ) {
            self.version = version
            self.music = music
            self.savedAt = savedAt
            self.followedSince = followedSince
            self.labels = labels
        }
    }

    public enum Outcome: Equatable, Sendable {
        /// There is no file, or it is not one this version of RateCue reads.
        case nothingKept
        /// The file is from another run of Music. Its tags mean nothing now, and it has been removed.
        case otherMusicProcess
        case kept(File)
    }

    /// The longest time RateCue may have been away for it to read Music's log of that time. It is the
    /// age past which a variant Music buffered no longer says what plays next, and reading a quarter
    /// of an hour of the log takes a second or two.
    public static let maximumGap: TimeInterval = 900
    /// How long the live stream must have been running before the log of the time before it is read:
    /// Music's records reach the stored log a moment after they reach the stream.
    public static let settleTime: TimeInterval = 3
    static let maximumFileSize = 1 << 20

    private let directory: URL

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else if let override = ProcessInfo.processInfo.environment["RATECUE_DIAGNOSTICS_DIR"], !override.isEmpty {
            self.directory = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            self.directory = MenuDiagnosticsStore.standardDirectory
        }
    }

    public var url: URL { directory.appendingPathComponent("stream-labels.json") }

    public func write(
        _ labels: DecoderLabels, music: MusicProcessIdentity, followedSince: Date, at savedAt: Date = Date()
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let file = File(music: music, savedAt: savedAt, followedSince: min(followedSince, savedAt), labels: labels)
        // Dates are written as the numbers they are: a label is matched to Music's record by its time
        // to well under a millisecond.
        try encoder.encode(file).write(to: url, options: .atomic)
    }

    /// The labels kept for `music`. A file kept for another run of Music is removed.
    public func read(for music: MusicProcessIdentity) -> Outcome {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= Self.maximumFileSize,
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data), file.version == File.currentVersion else {
            return .nothingKept
        }
        guard file.music == music else {
            remove()
            return .otherMusicProcess
        }
        return .kept(file)
    }

    public func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    /// A length of time as the session log gives it: "4 s", "12 min", "8 h 23 min".
    public static func durationText(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds.rounded()))
        if whole < 60 { return "\(whole) s" }
        let minutes = whole / 60
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// The stretch of Music's log to read so that nothing is missing between the file and the live
    /// stream, which has been running since `feedSince`. Nil when RateCue was away longer than
    /// `maximumGap`: the labels then back a report and do not say what plays next.
    public static func gapWindow(savedAt: Date, feedSince: Date) -> ClosedRange<Date>? {
        guard feedSince.timeIntervalSince(savedAt) <= maximumGap else { return nil }
        // A margin on either side: the file's time and the stream's are not Music's own clock.
        let start = min(savedAt, feedSince).addingTimeInterval(-2)
        return start...max(savedAt, feedSince).addingTimeInterval(2)
    }
}
