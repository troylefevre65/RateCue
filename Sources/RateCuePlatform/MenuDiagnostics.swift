// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RateCuePolicy
import Darwin

public struct MenuDiagnosticsSnapshot: Codable, Equatable, Sendable {
    public struct Contribution: Codable, Equatable, Sendable {
        public let source: String
        public let candidate: Int?
        public let strength: String
        public let likelihoodRatio: Double?
        public let logOddsContribution: Double

        public init(
            source: String, candidate: Int?, strength: String,
            likelihoodRatio: Double?, logOddsContribution: Double
        ) {
            self.source = source
            self.candidate = candidate
            self.strength = strength
            self.likelihoodRatio = likelihoodRatio
            self.logOddsContribution = logOddsContribution
        }
    }

    /// What Music's decoder records say it will render next. Unverified, like every decoder record.
    public struct Upcoming: Codable, Equatable, Sendable {
        /// A better stream Music set aside when it chose the stream it starts the item in. Music is
        /// expected to switch the item to it some seconds after the item begins to play.
        public struct SetAside: Codable, Equatable, Sendable {
            public let rateHz: Int
            public let bitDepth: Int

            public init(rateHz: Int, bitDepth: Int) {
                self.rateHz = rateHz
                self.bitDepth = bitDepth
            }
        }

        public let stage: String
        public let rateHz: Int
        public let bitDepth: Int
        public let changesCurrentItem: Bool
        /// What the **Up Next** line gives after `Music set aside`. Absent when Music set no stream
        /// aside for the item, and in snapshots written by earlier builds.
        public let setAside: SetAside?

        public init(stage: String, rateHz: Int, bitDepth: Int, changesCurrentItem: Bool, setAside: SetAside? = nil) {
            self.stage = stage
            self.rateHz = rateHz
            self.bitDepth = bitDepth
            self.changesCurrentItem = changesCurrentItem
            self.setAside = setAside
        }
    }

    /// The device kept at the format of a stream Music set aside for an item, while RateCue waits for
    /// Music to switch the item to it. With Switch for the Stream Music Steps Up To, the device and the
    /// track differ on purpose for that time, and this is what says so as values.
    public struct StepUp: Codable, Equatable, Sendable {
        /// The stream Music set aside, which the device is set for.
        public let rateHz: Int
        public let bitDepth: Int
        /// The lesser stream the item begins in, which Music's decoder reports until Music steps up.
        /// `startsAtBitDepth` is absent for a stream that is not lossless.
        public let startsAtRateHz: Int
        public let startsAtBitDepth: Int?

        public init(rateHz: Int, bitDepth: Int, startsAtRateHz: Int, startsAtBitDepth: Int?) {
            self.rateHz = rateHz
            self.bitDepth = bitDepth
            self.startsAtRateHz = startsAtRateHz
            self.startsAtBitDepth = startsAtBitDepth
        }

        public init(_ wait: StepUpWait) {
            self.init(
                rateHz: wait.rate, bitDepth: wait.depth, startsAtRateHz: wait.startedRate,
                startsAtBitDepth: wait.startedDepth
            )
        }
    }

    /// The lossless stream Music dropped the current track from, to one that is not lossless.
    public struct DroppedFrom: Codable, Equatable, Sendable {
        public let rateHz: Int
        public let bitDepth: Int

        public init(rateHz: Int, bitDepth: Int) {
            self.rateHz = rateHz
            self.bitDepth = bitDepth
        }
    }

    /// The stream labels read back from the file an earlier run of RateCue wrote, that this run has not
    /// read for itself.
    public struct KeptStreamLabels: Codable, Equatable, Sendable {
        public static let uses = ["awaitingLog", "reportAndNext", "reportOnly"]

        /// How many items rest on a kept label.
        public let items: Int
        /// What the kept labels are used for. `awaitingLog`: Music's log for the time RateCue was not
        /// following it is still to be read, and until then they back a decoder report only.
        /// `reportAndNext`: that log was read, so they also say what plays next. `reportOnly`: it was
        /// not read, because the time was too long or the read failed.
        public let use: String

        public init(items: Int, use: String) {
            self.items = items
            self.use = use
        }
    }

    /// The last write made ahead of a predicted track boundary, kept until the next one replaces it.
    /// Every offset is in milliseconds after the decision to write, on one monotonic clock.
    public struct PredictedSwitch: Codable, Equatable, Sendable {
        /// When RateCue decided to write.
        public let decidedAt: Date
        /// The Switch Ahead setting in force.
        public let leadMilliseconds: Int
        /// The format written: the one Music buffered for the next track, or, for a write made with
        /// Switch for the Stream Music Steps Up To, the format of the stream Music set aside for it.
        public let predictedRateHz: Int
        public let predictedBitDepth: Int
        /// For a write made for a stream Music set aside: the format of the lesser stream the track
        /// begins in, which is what its first decoder report is expected to give. Nil for any other write.
        public var startsAtRateHz: Int?
        public var startsAtBitDepth: Int?
        public let deviceRateHzBefore: Int
        public let deviceBitDepthBefore: Int?
        /// The age of the playback sample the boundary was predicted from.
        public let sampleAgeMilliseconds: Int
        /// The predicted boundary. Negative when the decision came after it.
        public let predictedBoundaryMilliseconds: Int
        /// For a write made when Music was told to skip: when Music logged the skip, which is before the
        /// decision and so negative. Nil for a write made at a predicted track boundary.
        public var skipMilliseconds: Int?
        /// For a write made when Music went back to the item before: when Music logged the step back,
        /// likewise negative.
        public var backMilliseconds: Int?
        /// For a write made on a skip or a step back: `window` when Music's window logged the command,
        /// `elsewhere` when only its player did, as for a command from the iTunes Remote app.
        public var commandOrigin: String?
        /// With Pause Music While the Device Switches: Music paused, and playing again.
        public var pausedMilliseconds: Int?
        public var resumedMilliseconds: Int?
        /// True for a write whose pause is aimed at the track's end. Such a write is decided
        /// `TrackEndHold.decisionLead` before the predicted boundary, whatever the Switch Ahead setting.
        public var pauseAimedAtTrackEnd: Bool?
        /// For such a pause: how much of the ending track was left when Music stopped, by Music's own
        /// position. Nil when Music gave no position to go by.
        public var pausedBeforeEndMilliseconds: Int?
        /// For such a pause: `movedToEnd` when Music held the ending track near its end and was moved
        /// to the end, so that what was left was not played; `nextTrackStarted` when the pause was
        /// applied after the track had ended; `notMoved` when Music did not show the track held near
        /// its end, or when the end was not the `finish` Music gives for the track. In the last two
        /// Music was started again where it was.
        public var pauseOutcome: String?
        /// The write itself: handed to Core Audio, and returned.
        public var writeStartedMilliseconds: Int?
        public var writeReturnedMilliseconds: Int?
        /// The first read of the device that showed the written format.
        public var readbackMilliseconds: Int?
        /// The next track's first decoder report, which is the audible boundary.
        public var decoderReportMilliseconds: Int?
        /// `writing`, `awaitingDecoderReport`, `confirmed`, `differentFormat`, `notCompleted`, `superseded`,
        /// `trackChangeDidNotHappen` or `cancelled`.
        public var outcome: String

        public init(
            decidedAt: Date, leadMilliseconds: Int, predictedRateHz: Int, predictedBitDepth: Int,
            deviceRateHzBefore: Int, deviceBitDepthBefore: Int?, sampleAgeMilliseconds: Int,
            predictedBoundaryMilliseconds: Int, outcome: String = "writing"
        ) {
            self.decidedAt = decidedAt
            self.leadMilliseconds = leadMilliseconds
            self.predictedRateHz = predictedRateHz
            self.predictedBitDepth = predictedBitDepth
            self.deviceRateHzBefore = deviceRateHzBefore
            self.deviceBitDepthBefore = deviceBitDepthBefore
            self.sampleAgeMilliseconds = sampleAgeMilliseconds
            self.predictedBoundaryMilliseconds = predictedBoundaryMilliseconds
            self.outcome = outcome
        }

        /// True until the write fails or the next track settles it.
        public var isPending: Bool { outcome == "writing" || outcome == "awaitingDecoderReport" }

        public static func milliseconds(from start: TimeInterval, to end: TimeInterval) -> Int {
            Int(((end - start) * 1_000).rounded())
        }

        /// Records the write and its readback. `decidedUptime` is the decision on the clock the switcher uses.
        public mutating func note(_ result: MIDISetupSwitcher.Outcome, decidedUptime: TimeInterval) {
            func offset(_ at: TimeInterval?) -> Int? { at.map { Self.milliseconds(from: decidedUptime, to: $0) } }
            let completed = result.disposition == .submitted && result.warning == nil
            pausedMilliseconds = offset(result.pausedAt)
            resumedMilliseconds = offset(result.resumedAt)
            pausedBeforeEndMilliseconds = result.trackEnd?.remainder.map { Int(($0 * 1_000).rounded()) }
            pauseOutcome = result.trackEnd?.settlement.rawValue
            writeStartedMilliseconds = offset(result.writeStartedAt)
            writeReturnedMilliseconds = offset(result.writeReturnedAt)
            // An unconfirmed readback is only the last poll before the deadline, not a switch time.
            readbackMilliseconds = completed ? offset(result.readback?.at) : nil
            outcome = completed ? "awaitingDecoderReport" : "notCompleted"
        }

        /// One line for the session log and Copy Diagnostics.
        public var timingText: String {
            func after(_ value: Int?) -> String { value.map { "\($0 < 0 ? "" : "+")\($0) ms" } ?? "not recorded" }
            let decided = predictedBoundaryMilliseconds >= 0
                ? "\(predictedBoundaryMilliseconds) ms before" : "\(-predictedBoundaryMilliseconds) ms after"
            let beforeEnd = pausedBeforeEndMilliseconds.map { ", \($0) ms before the track's end," } ?? ""
            let settled = switch pauseOutcome {
            case TrackEndHold.Report.Settlement.movedToEnd.rawValue: "\(beforeEnd) and moved to the end"
            case TrackEndHold.Report.Settlement.nextTrackStarted.rawValue: ", after the next track had started"
            case TrackEndHold.Report.Settlement.notMoved.rawValue: "\(beforeEnd) and not moved to the end"
            default: ""
            }
            let paused = pausedMilliseconds.map { "Music paused \(after($0))\(settled); " } ?? ""
            let resumed = pausedMilliseconds == nil ? ""
                : resumedMilliseconds.map { "Music resumed \(after($0)); " } ?? "Music not resumed; "
            let origin = commandOrigin == TransportCommandWatch.Origin.elsewhere.rawValue
                ? " from outside Music's window" : ""
            let basis = if let skipMilliseconds {
                "on a skip\(origin); decided \(-skipMilliseconds) ms after Music logged it, "
                    + "\(decided) the expected start, "
            } else if let backMilliseconds {
                "on a step back\(origin); decided \(-backMilliseconds) ms after Music logged it, "
                    + "\(decided) the expected start, "
            } else if pauseAimedAtTrackEnd == true {
                // The Switch Ahead setting does not place such a write.
                "pause aimed at the track's end; decided \(decided) the predicted boundary "
            } else {
                "lead setting \(leadMilliseconds) ms; decided \(decided) the predicted boundary "
            }
            let stepUp = startsAtRateHz.map {
                "for the stream Music set aside, the track beginning at "
                    + "\(FormatText.format(rate: $0, depth: startsAtBitDepth)); "
            } ?? ""
            return stepUp + basis + "from a sample \(sampleAgeMilliseconds) ms old; \(paused)"
                + "write started \(after(writeStartedMilliseconds)), "
                + "returned \(after(writeReturnedMilliseconds)); readback \(after(readbackMilliseconds)); \(resumed)"
                + "decoder report \(after(decoderReportMilliseconds)); \(outcome)"
        }
    }

    public let schemaVersion: Int
    public let correlationModelVersion: Int
    public let snapshotAt: Date
    public let processIdentifier: Int32
    public let menuTitle: String
    public let certainty: String
    public let correlationScore: Int
    public let posterior16: Int
    public let posterior24: Int
    public let evidenceAvailable: Bool
    public let prior16: Int
    public let prior24: Int
    public let unroundedProbability24: Double
    public let contributions: [Contribution]
    public let correlatedDepth: Int?
    public let mostLikelyDepth: Int
    public let publicationStatus: String
    public let correlationConflict: Bool
    public let usedHighRatePrior: Bool
    public let correlationProvenance: [String]
    public let playbackState: String?
    public let automaticPanelStatus: String?
    public let logEvidenceStatus: String
    public let rateDetectionMilliseconds: Int?
    public let depthDetectionMilliseconds: Int?
    // Additive fields; absent in snapshots written by earlier builds.
    public let decoderFeed: String?
    public let upcoming: Upcoming?
    public let deviceRateHz: Int?
    public let deviceBitDepth: Int?
    public let midiSetupStatus: String?
    /// The displayed format as numbers, so no reader has to parse `menuTitle`.
    public let displayRateHz: Int?
    public let displayBitDepth: Int?
    public let displayLossy: Bool?
    /// `verified`, `decoderConfirmed`, `decoderReported`, `panelSnapshot`, `correlated`, `trackKind`,
    /// `filePlayer`, `estimated` or `unknown`.
    public let certaintyLevel: String?
    public let predictedSwitch: PredictedSwitch?
    /// True while Presentation Mode is keeping the display awake.
    public let displayKeptAwake: Bool?
    /// Other apps running that change the device's sample rate, by name. Empty when there is none.
    public let otherRateSwitchers: [String]?
    /// What RateCue and the processes it started are using of the processor and of memory.
    public let resourceUse: ResourceReport?
    /// Music's description of the current track's file, such as "AAC audio file", when RateCue read it
    /// because the track had no decoder report. Absent otherwise.
    public let trackKind: String?
    /// Music's code for the codec of the current track, such as `paac`, when Music's file player
    /// reported the track and its scripting interface gave no rate for it. Absent otherwise.
    public let filePlayerCodec: String?
    /// The version of a newer release, when a check for updates found one: the menu's
    /// "RateCue 0.3.1 Is Available…" line. Absent when no check has found a newer release.
    public let availableUpdateVersion: String?
    /// True when macOS plays alerts and sound effects through the device chosen under Select Output
    /// Device, false when it plays them through another. Absent when no chosen device is connected or
    /// macOS did not say which device plays them.
    public let alertsOnOutputDevice: Bool?
    /// Music's own volume, 0 to 100, as RateCue last read it. Below 100 Music turns the audio down
    /// before it reaches the device. Absent when Music is not being read or has not answered.
    public let musicVolume: Int?
    /// What Music multiplies every sample of the current track by to even out its loudness, which it
    /// calls Sound Check, in percent: 100 leaves the samples alone, 58 makes the track 4.7 dB quieter,
    /// and a level over 100 makes it louder. In a pause it is the one Music has for the track it is paused
    /// in, though the menu shows no level then. Absent when Music is stopped, or its log did not say.
    /// `musicVolume` does not show it.
    public let soundCheckLevel: Int?
    /// How many of the current track's bits get through to the device, as `soundCheckLevel` leaves them, with
    /// one decimal: 14.3 of the 16 in `displayBitDepth` for a track turned down to 32%, and 16 for one that is
    /// left alone. It is arithmetic (`LevelBits`). The menu line for the level gives it where it is not all of
    /// them. Absent only where RateCue does not know it, as for a lossy track or with Music's volume below 100.
    public let bitsKept: Double?
    /// How the current track was mastered, as Music holds it (`TrackMaster`): how loud it is on average and
    /// in its loudest three seconds, in LUFS, and its highest peak in dB from full scale: -6, -2.5 and
    /// 0.84375. The peak less the average is how far the peaks stand above it. Absent when nothing plays, or
    /// Music's log did not say.
    public let masterLoudness: Double?
    public let masterLoudestPassage: Double?
    public let masterTruePeak: Double?
    /// True while RateCue is set to change the device's format itself: MIDI Setup Switcher is on, or
    /// Auto Switch in a build that offers it. The warnings about another rate switcher, about Music's
    /// volume and about the track's level are shown only then, so with `otherRateSwitchers`,
    /// `musicVolume` and `soundCheckLevel` this says which of them are on display. The one about the level
    /// is there only while a track plays.
    public let switchesDevice: Bool?
    /// True when the format on display is confirmed by Music's decoder and the stream's label for it
    /// was kept from an earlier run of RateCue. False for every other display.
    public let labelFromEarlierRun: Bool?
    /// The kept stream labels this run still rests on. Absent when there is none.
    public let keptStreamLabels: KeptStreamLabels?
    /// `running` or `notRunning`: the log helper's service, while RateCue reads Music's records through
    /// the helper. Absent while it reads the system log itself, as an administrator account does.
    public let logHelper: String?
    /// True when the lossy rendition on display is a Dolby Atmos stream, by Music's decoder records:
    /// the display reads `Dolby Atmos` where it would read `lossy`. `displayLossy` is true with it.
    public let displayDolbyAtmos: Bool?
    /// `prebuffered` or `queued` when what Music is expected to render next is a Dolby Atmos stream.
    /// `upcoming` is then absent: such a stream's label gives no rate, and it has no bit depth.
    public let upcomingDolbyAtmos: String?
    /// Present while Switch for the Stream Music Steps Up To keeps the device at the format of a stream
    /// Music set aside, and RateCue waits for Music to step up to it: from the write made for the item
    /// until Music steps up, the item goes elsewhere, or the wait runs out. `deviceRateHz` and
    /// `displayRateHz` can differ for that time without anything being wrong. Absent otherwise.
    public let stepUpWait: StepUp?
    /// Present while Music plays the current track in a stream that is not lossless, to which it dropped
    /// the track from this lossless one. MIDI Setup Switcher leaves the device as it is for that time, so
    /// `deviceRateHz` and `displayRateHz` can differ without anything being wrong. `displayLossy` is true
    /// with it, and `displayDolbyAtmos` is not. Absent otherwise.
    public let droppedFrom: DroppedFrom?
    /// True while the device is kept at more bits than the track on display, for what Music does to the
    /// level of its tracks: the option At Least 24 Bits When Music Changes the Level. `deviceBitDepth` is
    /// above `displayBitDepth` for that time without anything being wrong. Absent otherwise.
    public let depthRoom: Bool?
    /// Whether the device has the format of the track on display, by RateCue's own account
    /// (`DeviceMatch.Answer`): `matches`, `onPurpose` while RateCue holds or leaves it at another one, or
    /// `differs`. A reader has no need to compare the two formats, and cannot tell the second from the third
    /// by them. Absent where RateCue does not say: with nothing playing, for a format that is not confirmed,
    /// and while Music is not known to play to the chosen device.
    public let deviceMatch: String?
    /// The same in words, as the menu's Status line has them: "Device matches the track format".
    public let deviceMatchText: String?
    /// When Music paused by itself because it could not play the item it went to, from its own log
    /// (`MusicErrorPause`), for as long as it stands there. `playbackState` is `paused` then, as it is for a
    /// pause somebody asked for: this tells the two apart. Absent otherwise.
    public let pausedForErrorAt: Date?

    public init(
        snapshotAt: Date, processIdentifier: Int32, menuTitle: String, certainty: String,
        correlationScore: Int, correlatedDepth: Int?, correlationConflict: Bool,
        usedHighRatePrior: Bool, correlationProvenance: [String], playbackState: String?,
        automaticPanelStatus: String?, logEvidenceStatus: String = "Not attempted", mostLikelyDepth: Int = 16,
        publicationStatus: String = "priorOnly", posterior16: Int = 50, posterior24: Int = 50,
        evidenceAvailable: Bool = false, correlationModelVersion: Int = 1,
        prior16: Int = 50, prior24: Int = 50, unroundedProbability24: Double = 0.5,
        contributions: [Contribution] = [], rateDetectionMilliseconds: Int? = nil,
        depthDetectionMilliseconds: Int? = nil, decoderFeed: String? = nil, upcoming: Upcoming? = nil,
        deviceRateHz: Int? = nil, deviceBitDepth: Int? = nil, midiSetupStatus: String? = nil,
        displayRateHz: Int? = nil, displayBitDepth: Int? = nil, displayLossy: Bool? = nil,
        certaintyLevel: String? = nil, predictedSwitch: PredictedSwitch? = nil,
        displayKeptAwake: Bool? = nil, otherRateSwitchers: [String]? = nil, resourceUse: ResourceReport? = nil,
        trackKind: String? = nil, availableUpdateVersion: String? = nil, alertsOnOutputDevice: Bool? = nil,
        filePlayerCodec: String? = nil, musicVolume: Int? = nil, soundCheckLevel: Int? = nil,
        bitsKept: Double? = nil, master: TrackMaster? = nil, switchesDevice: Bool? = nil,
        labelFromEarlierRun: Bool? = nil, keptStreamLabels: KeptStreamLabels? = nil, logHelper: String? = nil,
        displayDolbyAtmos: Bool? = nil, upcomingDolbyAtmos: String? = nil, stepUpWait: StepUp? = nil,
        droppedFrom: DroppedFrom? = nil, depthRoom: Bool? = nil, deviceMatch: DeviceMatch? = nil,
        pausedForErrorAt: Date? = nil
    ) {
        self.schemaVersion = 2
        self.correlationModelVersion = correlationModelVersion
        self.snapshotAt = snapshotAt
        self.processIdentifier = processIdentifier
        self.menuTitle = menuTitle
        self.certainty = certainty
        self.correlationScore = correlationScore
        self.posterior16 = posterior16
        self.posterior24 = posterior24
        self.evidenceAvailable = evidenceAvailable
        self.prior16 = prior16
        self.prior24 = prior24
        self.unroundedProbability24 = unroundedProbability24
        self.contributions = contributions
        self.correlatedDepth = correlatedDepth
        self.mostLikelyDepth = mostLikelyDepth
        self.publicationStatus = publicationStatus
        self.correlationConflict = correlationConflict
        self.usedHighRatePrior = usedHighRatePrior
        self.correlationProvenance = correlationProvenance
        self.playbackState = playbackState
        self.automaticPanelStatus = automaticPanelStatus
        self.logEvidenceStatus = logEvidenceStatus
        self.rateDetectionMilliseconds = rateDetectionMilliseconds
        self.depthDetectionMilliseconds = depthDetectionMilliseconds
        self.decoderFeed = decoderFeed
        self.upcoming = upcoming
        self.deviceRateHz = deviceRateHz
        self.deviceBitDepth = deviceBitDepth
        self.midiSetupStatus = midiSetupStatus
        self.displayRateHz = displayRateHz
        self.displayBitDepth = displayBitDepth
        self.displayLossy = displayLossy
        self.certaintyLevel = certaintyLevel
        self.predictedSwitch = predictedSwitch
        self.displayKeptAwake = displayKeptAwake
        self.otherRateSwitchers = otherRateSwitchers
        self.resourceUse = resourceUse
        self.trackKind = trackKind
        self.filePlayerCodec = filePlayerCodec
        self.availableUpdateVersion = availableUpdateVersion
        self.alertsOnOutputDevice = alertsOnOutputDevice
        self.musicVolume = musicVolume
        self.soundCheckLevel = soundCheckLevel
        self.bitsKept = bitsKept
        self.masterLoudness = master?.loudness
        self.masterLoudestPassage = master?.loudestPassage
        self.masterTruePeak = master?.truePeak
        self.switchesDevice = switchesDevice
        self.labelFromEarlierRun = labelFromEarlierRun
        self.keptStreamLabels = keptStreamLabels
        self.logHelper = logHelper
        self.displayDolbyAtmos = displayDolbyAtmos
        self.upcomingDolbyAtmos = upcomingDolbyAtmos
        self.stepUpWait = stepUpWait
        self.droppedFrom = droppedFrom
        self.depthRoom = depthRoom
        self.deviceMatch = deviceMatch?.answer.rawValue
        self.deviceMatchText = deviceMatch?.text
        self.pausedForErrorAt = pausedForErrorAt
    }
}

public struct MenuDiagnosticsStore: Sendable {
    private let directory: URL

    public init(
        directory: URL? = nil
    ) {
        if let directory {
            self.directory = directory
        } else if let override = ProcessInfo.processInfo.environment["RATECUE_DIAGNOSTICS_DIR"],
                  !override.isEmpty {
            self.directory = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            self.directory = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first!.appendingPathComponent("RateCue", isDirectory: true)
        }
    }

    public var url: URL { directory.appendingPathComponent("menu-status.json") }

    public static var standardDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!.appendingPathComponent("RateCue", isDirectory: true)
    }

    public static func isCurrent(
        _ snapshot: MenuDiagnosticsSnapshot, now: Date, maximumAge: TimeInterval = 5,
        isCurrentMenuProcess: (pid_t) -> Bool = { AppIdentity.isMenuApp($0) }
    ) -> Bool {
        let age = now.timeIntervalSince(snapshot.snapshotAt)
        return (0...maximumAge).contains(age) && snapshot.processIdentifier > 0
            && isCurrentMenuProcess(snapshot.processIdentifier)
    }

    public enum ReadError: Error {
        case missing, unsafeFile, oversized, unreadable, malformed, unsupportedSchema, stale, appUnavailable, cancelled
    }

    /// Reads a bounded regular file through a no-follow descriptor; never uses the environment override.
    public static func readValidated(
        directory: URL = standardDirectory, now: Date? = nil,
        isCancelled: () -> Bool = { false },
        isCurrentMenuProcess: (pid_t) -> Bool = { AppIdentity.isMenuApp($0) }
    ) throws -> MenuDiagnosticsSnapshot {
        guard !isCancelled() else { throw ReadError.cancelled }
        let directoryFD = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directoryFD >= 0 else {
            if errno == ENOENT { throw ReadError.missing }
            if errno == ELOOP || errno == ENOTDIR { throw ReadError.unsafeFile }
            throw ReadError.unreadable
        }
        defer { close(directoryFD) }
        let fd = openat(directoryFD, "menu-status.json", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { throw ReadError.missing }
            if errno == ELOOP { throw ReadError.unsafeFile }
            throw ReadError.unreadable
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw ReadError.unreadable }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == geteuid() else {
            throw ReadError.unsafeFile
        }
        let limit = 64 * 1024
        guard info.st_size <= limit else { throw ReadError.oversized }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count <= limit {
            guard !isCancelled() else { throw ReadError.cancelled }
            let count = Darwin.read(fd, &buffer, min(buffer.count, limit + 1 - data.count))
            if count == 0 { break }
            if count < 0 {
                if errno == EINTR { continue }
                throw ReadError.unreadable
            }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard data.count <= limit else { throw ReadError.oversized }
        guard !isCancelled() else { throw ReadError.cancelled }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        struct Version: Decodable { let schemaVersion: Int }
        let version: Version
        do { version = try decoder.decode(Version.self, from: data) }
        catch { throw ReadError.malformed }
        guard version.schemaVersion == 2 else { throw ReadError.unsupportedSchema }
        let snapshot: MenuDiagnosticsSnapshot
        do { snapshot = try decoder.decode(MenuDiagnosticsSnapshot.self, from: data) }
        catch { throw ReadError.malformed }
        let age = (now ?? Date()).timeIntervalSince(snapshot.snapshotAt)
        guard (0...5).contains(age) else { throw ReadError.stale }
        guard !isCancelled() else { throw ReadError.cancelled }
        guard snapshot.processIdentifier > 0, isCurrentMenuProcess(snapshot.processIdentifier) else {
            throw ReadError.appUnavailable
        }
        return snapshot
    }

    public func write(_ snapshot: MenuDiagnosticsSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snapshot).write(to: url, options: .atomic)
    }

    public func read() throws -> MenuDiagnosticsSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MenuDiagnosticsSnapshot.self, from: Data(contentsOf: url))
    }
}
