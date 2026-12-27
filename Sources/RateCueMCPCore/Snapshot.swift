// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import RateCuePlatform

public enum SnapshotError: Error { case invalid, unsupportedModel }

public enum SnapshotOutput {
    private static let sources = Set(["correlation", "localHeader", "musicPanel", "musicLog", "decoderLog"])
    private static let strengths = Set(["weak", "moderate", "strong", "direct"])
    private static let null = NSNull()

    public static func make(_ s: MenuDiagnosticsSnapshot) throws -> [String: Any] {
        guard s.schemaVersion == 2,
              s.playbackState.map({ ["playing", "paused", "stopped"].contains($0) }) ?? true,
              s.rateDetectionMilliseconds.map({ $0 >= 0 }) ?? true,
              s.depthDetectionMilliseconds.map({ $0 >= 0 }) ?? true,
              ["noContext", "published", "withheldForConflict", "priorOnly",
               "belowNinetyPercentThreshold"].contains(s.publicationStatus),
              s.contributions.count <= 16, s.correlationProvenance.count <= 5,
              Set(s.correlationProvenance).count == s.correlationProvenance.count,
              s.correlationProvenance.allSatisfy({ sources.contains($0) })
        else { throw SnapshotError.invalid }

        let context = s.publicationStatus != "noContext"
        if context && s.correlationModelVersion != 2 { throw SnapshotError.unsupportedModel }
        guard (0...100).contains(s.prior16), (0...100).contains(s.prior24),
              s.prior16 + s.prior24 == 100,
              (0...100).contains(s.posterior16), (0...100).contains(s.posterior24),
              s.posterior16 + s.posterior24 == 100,
              s.unroundedProbability24.isFinite, (0...1).contains(s.unroundedProbability24),
              s.posterior24 == Int((s.unroundedProbability24 * 100).rounded()),
              s.correlatedDepth.map({ [16, 24].contains($0) }) ?? true else { throw SnapshotError.invalid }
        for c in s.contributions {
            guard c.logOddsContribution.isFinite,
                  c.likelihoodRatio.map({ $0.isFinite && $0 > 0 }) ?? true,
                  c.candidate.map({ [16, 24].contains($0) }) ?? true,
                  (c.source == "ratePrior" && c.strength == "prior")
                    || (sources.contains(c.source) && strengths.contains(c.strength) && c.candidate != nil)
            else { throw SnapshotError.invalid }
        }
        switch s.publicationStatus {
        case "noContext":
            guard s.correlatedDepth == nil, !s.evidenceAvailable, !s.correlationConflict,
                  !s.usedHighRatePrior, s.contributions.isEmpty, s.correlationProvenance.isEmpty
            else { throw SnapshotError.invalid }
        case "published":
            guard let depth = s.correlatedDepth, s.evidenceAvailable, !s.correlationConflict,
                  (depth == 24 ? s.unroundedProbability24 : 1 - s.unroundedProbability24) >= 0.9
            else { throw SnapshotError.invalid }
        case "withheldForConflict":
            guard s.correlatedDepth == nil, s.evidenceAvailable, s.correlationConflict else { throw SnapshotError.invalid }
        case "priorOnly":
            guard s.correlatedDepth == nil, !s.evidenceAvailable, !s.correlationConflict else { throw SnapshotError.invalid }
        default:
            guard s.correlatedDepth == nil, s.evidenceAvailable, !s.correlationConflict,
                  max(s.unroundedProbability24, 1 - s.unroundedProbability24) < 0.9
            else { throw SnapshotError.invalid }
        }
        if context {
            let candidates = Set(s.contributions.dropFirst().compactMap(\.candidate))
            guard s.contributions.first?.source == "ratePrior",
                  s.contributions.filter({ $0.source == "ratePrior" }).count == 1,
                  Set(s.contributions.dropFirst().map(\.source)) == Set(s.correlationProvenance),
                  s.evidenceAvailable == !s.correlationProvenance.isEmpty,
                  s.correlationConflict == (candidates.contains(16) && candidates.contains(24)),
                  s.contributions.first?.candidate == (s.prior16 == 50 ? nil : s.prior16 > 50 ? 16 : 24),
                  s.usedHighRatePrior == (s.prior16 < 50)
            else { throw SnapshotError.invalid }
        }
        let formatter = ISO8601DateFormatter()
        let contributions: [[String: Any]] = s.contributions.map {
            ["source": $0.source, "candidate": $0.candidate as Any? ?? null,
             "strength": $0.strength, "likelihoodRatio": $0.likelihoodRatio as Any? ?? null,
             "logOddsContribution": $0.logOddsContribution]
        }
        return [
            "adapterSchemaVersion": 1, "sourceSchemaVersion": 2,
            "correlationModelVersion": context ? s.correlationModelVersion as Any : null,
            "snapshotAt": formatter.string(from: s.snapshotAt),
            "playbackState": s.playbackState as Any? ?? null,
            "publicationStatus": s.publicationStatus,
            "correlatedDepth": s.correlatedDepth as Any? ?? null,
            "estimateQualification": "unverified", "scoreQualification": "uncalibrated",
            "evidenceAvailable": s.evidenceAvailable, "correlationConflict": s.correlationConflict,
            "usedHighRatePrior": context ? s.usedHighRatePrior as Any : null,
            "prior16": context ? s.prior16 as Any : null, "prior24": context ? s.prior24 as Any : null,
            "posterior16": context ? s.posterior16 as Any : null, "posterior24": context ? s.posterior24 as Any : null,
            "unroundedProbability24": context ? s.unroundedProbability24 as Any : null,
            "contributions": contributions, "provenance": context ? s.correlationProvenance as Any : null,
            "rateDetectionMilliseconds": s.rateDetectionMilliseconds as Any? ?? null,
            "depthDetectionMilliseconds": s.depthDetectionMilliseconds as Any? ?? null,
            "transitionHistory": null, "benchmarkData": null
        ]
    }

    public static var schema: [String: Any] {
        let integer: [String: Any] = ["type": ["integer", "null"], "minimum": 0]
        let percent: [String: Any] = ["type": ["integer", "null"], "minimum": 0, "maximum": 100]
        let depth: [String: Any] = ["enum": [16, 24, null]]
        let source = ["correlation", "localHeader", "musicPanel", "musicLog", "decoderLog"]
        let contribution: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "required": ["source", "candidate", "strength", "likelihoodRatio", "logOddsContribution"],
            "properties": [
                "source": ["enum": source + ["ratePrior"]], "candidate": depth,
                "strength": ["enum": ["prior", "weak", "moderate", "strong", "direct"]],
                "likelihoodRatio": ["type": ["number", "null"], "exclusiveMinimum": 0],
                "logOddsContribution": ["type": "number"]
            ]
        ]
        let properties: [String: Any] = [
            "adapterSchemaVersion": ["const": 1], "sourceSchemaVersion": ["const": 2],
            "correlationModelVersion": ["enum": [2, null]], "snapshotAt": ["type": "string", "format": "date-time"],
            "playbackState": ["enum": ["playing", "paused", "stopped", null]],
            "publicationStatus": ["enum": ["noContext", "published", "withheldForConflict", "priorOnly", "belowNinetyPercentThreshold"]],
            "correlatedDepth": depth, "estimateQualification": ["const": "unverified"],
            "scoreQualification": ["const": "uncalibrated"],
            "evidenceAvailable": ["type": "boolean"], "correlationConflict": ["type": "boolean"],
            "usedHighRatePrior": ["type": ["boolean", "null"]],
            "prior16": percent, "prior24": percent, "posterior16": percent, "posterior24": percent,
            "unroundedProbability24": ["type": ["number", "null"], "minimum": 0, "maximum": 1],
            "contributions": ["type": "array", "maxItems": 16, "items": contribution],
            "provenance": ["type": ["array", "null"], "maxItems": 5, "uniqueItems": true, "items": ["enum": source]],
            "rateDetectionMilliseconds": integer, "depthDetectionMilliseconds": integer,
            "transitionHistory": ["type": "null"], "benchmarkData": ["type": "null"]
        ]
        return ["type": "object", "additionalProperties": false,
                "required": properties.keys.sorted(), "properties": properties]
    }
}

/// The format RateCue shows for the current track and how sure it is of it, as typed values.
///
/// It is built from the snapshot's own typed fields. The menu title, the certainty sentence, status
/// strings and Music's description of a file are never parsed or returned.
public enum FormatOutput {
    private static let null = NSNull()
    private static let levels = Dictionary(
        uniqueKeysWithValues: FormatDisplay.Certainty.allCases.map { ($0.level, $0) }
    )
    private static let states = ["playing", "paused", "stopped"]
    private static let stages = ["prebuffered", "queued"]
    private static let feeds = ["off", "live", "retrying"]
    private static let rates = 1...768_000
    private static let depths = 1...32

    public static func make(_ s: MenuDiagnosticsSnapshot) throws -> [String: Any] {
        // A snapshot from a build that did not write the typed fields is not guessed at.
        guard s.schemaVersion == 2, let level = s.certaintyLevel, let certainty = levels[level],
              let lossy = s.displayLossy,
              s.playbackState.map(states.contains) ?? true,
              s.displayRateHz.map(rates.contains) ?? true, s.displayBitDepth.map(depths.contains) ?? true,
              s.deviceRateHz.map(rates.contains) ?? true, s.deviceBitDepth.map(depths.contains) ?? true,
              s.decoderFeed.map(feeds.contains) ?? true,
              s.logHelper.map(["running", "notRunning"].contains) ?? true,
              s.upcomingDolbyAtmos.map(stages.contains) ?? true,
              s.upcoming.map({ next in
                  stages.contains(next.stage) && rates.contains(next.rateHz) && depths.contains(next.bitDepth)
                      && (next.setAside.map {
                          better($0.rateHz, $0.bitDepth, than: next.rateHz, next.bitDepth)
                      } ?? true)
              }) ?? true,
              s.stepUpWait.map({
                  better($0.rateHz, $0.bitDepth, than: $0.startsAtRateHz, $0.startsAtBitDepth)
              }) ?? true,
              s.droppedFrom.map({ rates.contains($0.rateHz) && depths.contains($0.bitDepth) }) ?? true,
              (s.otherRateSwitchers ?? []).count <= 8,
              (s.otherRateSwitchers ?? []).allSatisfy(OtherRateSwitchers.knownNames.contains),
              s.musicVolume.map({ MusicVolume.reading($0) != nil }) ?? true,
              s.soundCheckLevel.map({ MusicLevel.percentRange.contains($0) }) ?? true,
              // Bits that get through are fewer than the track has.
              s.bitsKept.map({ kept in s.displayBitDepth.map { (0..<Double($0)).contains(kept) } ?? false }) ?? true,
              s.masterLoudness.map(TrackMaster.loudnessRange.contains)
                  ?? (s.masterTruePeak == nil && s.masterLoudestPassage == nil),
              s.masterLoudestPassage.map(TrackMaster.passageRange.contains) ?? true,
              s.masterTruePeak.map(TrackMaster.truePeakRange.contains) ?? true,
              s.keptStreamLabels.map({
                  (1...DecoderLifecycleTracker.capacity).contains($0.items)
                      && MenuDiagnosticsSnapshot.KeptStreamLabels.uses.contains($0.use)
              }) ?? true,
              s.resourceUse?.processorPercent.map({ $0.isFinite && $0 >= 0 }) ?? true,
              s.resourceUse.map({ $0.memoryBytes <= UInt64(Int.max) }) ?? true
        else { throw SnapshotError.invalid }
        // A lossy rendition has a rate and no source bit depth; an unknown format has no field at all.
        guard !lossy || (s.displayRateHz != nil && s.displayBitDepth == nil),
              certainty != .unknown || (s.displayRateHz == nil && s.displayBitDepth == nil && !lossy)
        else { throw SnapshotError.invalid }
        // Dolby Atmos names a lossy rendition that Music's decoder reported. What plays next is one
        // thing: a lossless variant or a Dolby Atmos stream.
        let dolbyAtmos = s.displayDolbyAtmos ?? false
        guard !dolbyAtmos || (lossy && (certainty == .decoderConfirmed || certainty == .decoderReported)),
              s.upcomingDolbyAtmos == nil || s.upcoming == nil
        else { throw SnapshotError.invalid }
        // Music dropped the track to the stream on display, which is then lossy and not Dolby Atmos.
        guard s.droppedFrom == nil || (lossy && !dolbyAtmos) else { throw SnapshotError.invalid }
        // The device has more bits than the track for what Music does to its level, and so it has more.
        let room = s.depthRoom ?? false
        guard !room || ((s.deviceBitDepth ?? 0) > (s.displayBitDepth ?? .max) && s.deviceRateHz == s.displayRateHz)
        else { throw SnapshotError.invalid }
        // Whether the device has the track's format is said of a confirmed one. A device that matches is at
        // the track's rate and needs no reason, and one with a reason does not differ without one.
        if let answer = s.deviceMatch {
            guard let match = DeviceMatch.Answer(rawValue: answer), certainty.isConfirmed, s.deviceRateHz != nil,
                  match != .matches || s.deviceRateHz == s.displayRateHz, !room || match == .onPurpose
            else { throw SnapshotError.invalid }
        }
        // Only a format Music's decoder confirmed can rest on a kept label, and only while one is held.
        guard s.labelFromEarlierRun != true || (certainty == .decoderConfirmed && s.keptStreamLabels != nil)
        else { throw SnapshotError.invalid }

        let upcoming: Any = s.upcoming.map {
            ["stage": $0.stage, "rateHz": $0.rateHz, "bitDepth": $0.bitDepth,
             "changesCurrentItem": $0.changesCurrentItem,
             "setAside": $0.setAside.map {
                 ["rateHz": $0.rateHz, "bitDepth": $0.bitDepth] as [String: Any]
             } ?? null] as [String: Any]
        } ?? null
        return [
            "snapshotAt": ISO8601DateFormatter().string(from: s.snapshotAt),
            "playbackState": s.playbackState as Any? ?? null,
            "sourceRateHz": s.displayRateHz as Any? ?? null,
            "sourceBitDepth": s.displayBitDepth as Any? ?? null,
            "lossy": lossy,
            "dolbyAtmos": dolbyAtmos,
            "certainty": level, "confirmed": certainty.isConfirmed, "estimate": certainty.isEstimate,
            "upcoming": upcoming,
            "upcomingDolbyAtmos": s.upcomingDolbyAtmos as Any? ?? null,
            "deviceRateHz": s.deviceRateHz as Any? ?? null,
            "deviceBitDepth": s.deviceBitDepth as Any? ?? null,
            // While this is given, the device is ahead of the track on purpose.
            "stepUpWait": s.stepUpWait.map {
                ["rateHz": $0.rateHz, "bitDepth": $0.bitDepth, "startsAtRateHz": $0.startsAtRateHz,
                 "startsAtBitDepth": $0.startsAtBitDepth as Any? ?? null] as [String: Any]
            } ?? null,
            // While this is given, the device was left as it is on purpose.
            "droppedFrom": s.droppedFrom.map {
                ["rateHz": $0.rateHz, "bitDepth": $0.bitDepth] as [String: Any]
            } ?? null,
            // While this is true, the device has more bits than the track on purpose.
            "depthRoom": room,
            // RateCue's own answer to whether the device has the track's format.
            "deviceMatch": s.deviceMatch as Any? ?? null,
            "decoderFeed": s.decoderFeed as Any? ?? null,
            "displayKeptAwake": s.displayKeptAwake as Any? ?? null,
            "otherRateSwitchers": s.otherRateSwitchers ?? [],
            "alertsOnOutputDevice": s.alertsOnOutputDevice as Any? ?? null,
            "musicVolume": s.musicVolume as Any? ?? null,
            "soundCheckLevel": s.soundCheckLevel as Any? ?? null,
            "bitsKept": s.bitsKept as Any? ?? null,
            "masterLoudness": s.masterLoudness as Any? ?? null,
            "masterLoudestPassage": s.masterLoudestPassage as Any? ?? null,
            "masterTruePeak": s.masterTruePeak as Any? ?? null,
            "switchesDevice": s.switchesDevice as Any? ?? null,
            "labelFromEarlierRun": s.labelFromEarlierRun as Any? ?? null,
            "keptStreamLabels": s.keptStreamLabels.map {
                ["items": $0.items, "use": $0.use] as [String: Any]
            } ?? null,
            "logHelper": s.logHelper as Any? ?? null,
            // Music's own text for the file is free-form, so only what it was taken to mean is returned.
            "fileKindSaysLossy": s.trackKind.flatMap(TrackKind.isLossy) as Any? ?? null,
            "processorPercent": s.resourceUse?.processorPercent as Any? ?? null,
            "memoryBytes": s.resourceUse.map { Int($0.memoryBytes) } as Any? ?? null
        ]
    }

    /// A stream Music set aside is a better one than the stream it chose in its place: a higher rate,
    /// or the same rate at a greater depth.
    /// `lesserDepth` is nil for a stream that is not lossless: any lossless stream is better than it.
    private static func better(_ rate: Int, _ depth: Int, than lesserRate: Int, _ lesserDepth: Int?) -> Bool {
        guard rates.contains(rate), depths.contains(depth), rates.contains(lesserRate) else { return false }
        guard let lesserDepth else { return true }
        return depths.contains(lesserDepth) && (rate > lesserRate || (rate == lesserRate && depth > lesserDepth))
    }

    public static var schema: [String: Any] {
        let rate: [String: Any] = ["type": ["integer", "null"], "minimum": 1, "maximum": 768_000]
        let depth: [String: Any] = ["type": ["integer", "null"], "minimum": 1, "maximum": 32]
        let boolean: [String: Any] = ["type": "boolean"]
        let streamRate: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 768_000]
        let streamDepth: [String: Any] = ["type": "integer", "minimum": 1, "maximum": 32]
        // A lossless stream or null: one Music set aside, or the one it dropped the track from.
        let losslessStream: [String: Any] = [
            "type": ["object", "null"], "additionalProperties": false, "required": ["bitDepth", "rateHz"],
            "properties": ["rateHz": streamRate, "bitDepth": streamDepth]
        ]
        let upcoming: [String: Any] = [
            "type": ["object", "null"], "additionalProperties": false,
            "required": ["bitDepth", "changesCurrentItem", "rateHz", "setAside", "stage"],
            "properties": [
                "stage": ["enum": stages], "rateHz": streamRate, "bitDepth": streamDepth,
                "changesCurrentItem": boolean, "setAside": losslessStream
            ]
        ]
        let stepUpWait: [String: Any] = [
            "type": ["object", "null"], "additionalProperties": false,
            "required": ["bitDepth", "rateHz", "startsAtBitDepth", "startsAtRateHz"],
            "properties": [
                "rateHz": streamRate, "bitDepth": streamDepth,
                "startsAtRateHz": streamRate, "startsAtBitDepth": depth
            ]
        ]
        let keptStreamLabels: [String: Any] = [
            "type": ["object", "null"], "additionalProperties": false, "required": ["items", "use"],
            "properties": [
                "items": ["type": "integer", "minimum": 1, "maximum": DecoderLifecycleTracker.capacity],
                "use": ["enum": MenuDiagnosticsSnapshot.KeptStreamLabels.uses]
            ]
        ]
        let properties: [String: Any] = [
            "snapshotAt": ["type": "string", "format": "date-time"],
            "playbackState": ["enum": states + [null] as [Any]],
            "sourceRateHz": rate, "sourceBitDepth": depth, "lossy": boolean, "dolbyAtmos": boolean,
            "upcomingDolbyAtmos": ["enum": stages + [null] as [Any]],
            "certainty": ["enum": FormatDisplay.Certainty.allCases.map(\.level)],
            "confirmed": boolean, "estimate": boolean, "upcoming": upcoming,
            "deviceRateHz": rate, "deviceBitDepth": depth, "stepUpWait": stepUpWait,
            "droppedFrom": losslessStream, "depthRoom": boolean,
            "deviceMatch": ["enum": DeviceMatch.Answer.allCases.map(\.rawValue) + [null]],
            "decoderFeed": ["enum": feeds + [null] as [Any]],
            "displayKeptAwake": ["type": ["boolean", "null"]],
            "otherRateSwitchers": [
                "type": "array", "maxItems": 8, "items": ["enum": OtherRateSwitchers.knownNames]
            ],
            "alertsOnOutputDevice": ["type": ["boolean", "null"]],
            "musicVolume": ["type": ["integer", "null"], "minimum": 0, "maximum": MusicVolume.full],
            "soundCheckLevel": [
                "type": ["integer", "null"], "minimum": MusicLevel.percentRange.lowerBound,
                "maximum": MusicLevel.percentRange.upperBound
            ],
            "bitsKept": ["type": ["number", "null"], "minimum": 0],
            "masterLoudness": [
                "type": ["number", "null"], "minimum": TrackMaster.loudnessRange.lowerBound,
                "exclusiveMaximum": TrackMaster.loudnessRange.upperBound
            ],
            "masterLoudestPassage": [
                "type": ["number", "null"], "minimum": TrackMaster.passageRange.lowerBound,
                "maximum": TrackMaster.passageRange.upperBound
            ],
            "masterTruePeak": [
                "type": ["number", "null"], "minimum": TrackMaster.truePeakRange.lowerBound,
                "maximum": TrackMaster.truePeakRange.upperBound
            ],
            "switchesDevice": ["type": ["boolean", "null"]],
            "labelFromEarlierRun": ["type": ["boolean", "null"]],
            "keptStreamLabels": keptStreamLabels,
            "logHelper": ["enum": ["running", "notRunning", NSNull()] as [Any]],
            "fileKindSaysLossy": ["type": ["boolean", "null"]],
            "processorPercent": ["type": ["number", "null"], "minimum": 0],
            "memoryBytes": ["type": ["integer", "null"], "minimum": 0]
        ]
        return ["type": "object", "additionalProperties": false,
                "required": properties.keys.sorted(), "properties": properties]
    }
}
