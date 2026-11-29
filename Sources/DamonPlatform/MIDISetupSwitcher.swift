// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import DamonPolicy
import Foundation

public enum MIDISetupEvidenceSource: String, Sendable, Codable {
    case decoder
    case panel
    /// The format Music prebuffered for the next queue item, applied around the predicted track boundary.
    case prebuffer

    public var maximumSwitchAge: TimeInterval {
        switch self {
        case .decoder, .prebuffer: 2
        case .panel: 4
        }
    }

    /// A prediction is written before Music shows the track it describes.
    public var precedesPlayback: Bool { self == .prebuffer }
}

public struct MIDISetupSwitchCandidate: Sendable {
    public let epoch: Epoch
    /// The track the evidence describes; for a prediction, the track that is ending.
    public let trackID: String
    public let rate: Int
    /// The source bit depth, when the evidence reports one.
    public let depth: Int?
    public let source: MIDISetupEvidenceSource
    /// When this format began: the track boundary, or the decoder report for a later change of rendition.
    public let playbackBoundary: TimeInterval
    public let observedAt: TimeInterval
    public let endpoint: String

    public var deadline: TimeInterval {
        min(playbackBoundary + source.maximumSwitchAge, observedAt + 0.5)
    }

    public init(
        epoch: Epoch, trackID: String, rate: Int, depth: Int? = nil, source: MIDISetupEvidenceSource,
        playbackBoundary: TimeInterval, observedAt: TimeInterval, endpoint: String
    ) {
        self.epoch = epoch
        self.trackID = trackID
        self.rate = rate
        self.depth = depth
        self.source = source
        self.playbackBoundary = playbackBoundary
        self.observedAt = observedAt
        self.endpoint = endpoint
    }
}

public enum MIDISetupSwitchReason: String, Sendable, Codable {
    case disabled
    case unavailable
    case wrongTrack
    case wrongRate
    case routeUnconfirmed
    case unsupportedDevice
    case unsupportedRate
    case tooLate
    case alreadyAligned
    case ready
}

public struct MIDISetupSwitchRequest: Equatable, Sendable {
    public let epoch: Epoch
    public let rate: Int
    /// The advertised physical format to write. Nil writes the nominal rate only and leaves bit depth alone.
    public let format: PhysicalFormatPlan?
    public let requestedAt: TimeInterval
    public let deadline: TimeInterval
    public let endpoint: String

    /// The device bit depth this request sets, when it sets one.
    public var depth: Int? { format?.bitDepth }

    public var summary: String { FormatText.format(rate: rate, depth: depth) }
}

public struct MIDISetupSwitchDecision: Equatable, Sendable {
    public let reason: MIDISetupSwitchReason
    public let request: MIDISetupSwitchRequest?

    public var shouldWrite: Bool { request != nil }
}

/// When to write a predicted format relative to a dead-reckoned track boundary.
public enum PredictiveSwitchTiming: Equatable, Sendable {
    /// The evidence cannot place the boundary; do nothing.
    case implausible
    case wait(until: TimeInterval)
    case fire(boundary: TimeInterval)
    /// The predicted boundary has passed; the decoder report takes over.
    case missed

    /// A prebuffer younger than this belongs to a skip, whose decoder report arrives with it.
    public static let minimumPrebufferAge: TimeInterval = 1
    public static let maximumSampleAge: TimeInterval = 0.5
    public static let maximumLead: TimeInterval = 1
    /// How long after the predicted boundary a prediction may still be written.
    public static let grace: TimeInterval = 0.25
    /// One polling interval: firing this early keeps the write from landing a whole tick late.
    static let tolerance: TimeInterval = 0.04

    /// Music plays a track from `position` to `finish`, so the boundary is the sample time plus what remains.
    public static func evaluate(
        sampleAt: TimeInterval, position: Double, finish: Double, prebufferAge: TimeInterval,
        lead: TimeInterval, now: TimeInterval
    ) -> PredictiveSwitchTiming {
        let remaining = finish - position
        guard sampleAt.isFinite, now.isFinite, position.isFinite, finish.isFinite, position >= 0, finish > 0,
              remaining > -1, remaining < 3_600, prebufferAge.isFinite, prebufferAge >= minimumPrebufferAge,
              lead.isFinite, (0...maximumLead).contains(lead),
              now >= sampleAt, now - sampleAt <= maximumSampleAge else { return .implausible }
        let boundary = sampleAt + remaining
        if now > boundary + grace { return .missed }
        let fireAt = boundary - lead
        return now >= fireAt - tolerance ? .fire(boundary: boundary) : .wait(until: fireAt - tolerance / 2)
    }
}

public enum MIDISetupSwitcher {
    public static func decide(
        candidate: MIDISetupSwitchCandidate,
        enabled: Bool,
        matchBitDepth: Bool = true,
        playing: Bool,
        routeConfirmed: Bool,
        device: OutputDevice?,
        now: TimeInterval
    ) -> MIDISetupSwitchDecision {
        guard enabled else { return .init(reason: .disabled, request: nil) }
        guard playing, device != nil else { return .init(reason: .unavailable, request: nil) }
        guard routeConfirmed else { return .init(reason: .routeUnconfirmed, request: nil) }
        guard let device, device.endpoint == candidate.endpoint else {
            return .init(reason: .wrongTrack, request: nil)
        }
        guard device.isWiredExternal else { return .init(reason: .unsupportedDevice, request: nil) }
        guard device.supports(candidate.rate) else { return .init(reason: .unsupportedRate, request: nil) }
        guard let currentRate = device.nominalRate else { return .init(reason: .unavailable, request: nil) }
        // Without a source depth, or a stream that can take one, only the nominal rate is managed.
        let format = matchBitDepth
            ? candidate.depth.flatMap { device.physicalFormatPlan(rate: candidate.rate, sourceDepth: $0) }
            : nil
        let depthAligned = format.map {
            device.physicalFormat?.bitDepth == $0.bitDepth && device.physicalFormat?.rate == candidate.rate
        } ?? true
        if currentRate == candidate.rate, depthAligned {
            return .init(reason: .alreadyAligned, request: nil)
        }
        guard now < candidate.deadline else { return .init(reason: .tooLate, request: nil) }
        return .init(
            reason: .ready,
            request: MIDISetupSwitchRequest(
                epoch: candidate.epoch,
                rate: candidate.rate,
                format: format,
                requestedAt: now,
                deadline: candidate.deadline,
                endpoint: candidate.endpoint
            )
        )
    }

    public struct Outcome: Sendable {
        public let disposition: WriteDisposition
        public let readback: RateReadback?
        public let warning: String?
        public let verifiedSample: PlaybackSample?
    }

    static func write(_ request: MIDISetupSwitchRequest, device: OutputDevice, musicPID: pid_t) -> OSStatus {
        if let format = request.format {
            return AudioHardware.setPhysicalFormat(format, device: device, musicPID: musicPID, deadline: request.deadline)
        }
        return AudioHardware.setRate(request.rate, device: device, musicPID: musicPID, deadline: request.deadline)
    }

    public static func apply(
        _ request: MIDISetupSwitchRequest,
        candidate: MIDISetupSwitchCandidate,
        device: OutputDevice,
        musicPID: pid_t,
        settings: DamonSettings,
        observe: () -> PlaybackSample,
        stillEnabled: () -> Bool = { true }
    ) -> Outcome {
        apply(
            request, candidate: candidate, device: device, musicPID: musicPID, settings: settings,
            observe: observe, write: write, read: AudioHardware.readFormat,
            now: { ProcessInfo.processInfo.systemUptime }, sleep: Thread.sleep(forTimeInterval:),
            stillEnabled: stillEnabled
        )
    }

    static func applyForTesting(
        _ request: MIDISetupSwitchRequest,
        candidate: MIDISetupSwitchCandidate,
        device: OutputDevice,
        musicPID: pid_t,
        settings: DamonSettings,
        observe: () -> PlaybackSample,
        write: (MIDISetupSwitchRequest, OutputDevice, pid_t) -> OSStatus,
        read: (OutputDevice) -> RateReadback,
        now: () -> TimeInterval,
        sleep: (TimeInterval) -> Void,
        stillEnabled: () -> Bool
    ) -> Outcome {
        apply(
            request, candidate: candidate, device: device, musicPID: musicPID, settings: settings,
            observe: observe, write: write, read: read, now: now, sleep: sleep, stillEnabled: stillEnabled
        )
    }

    private static func apply(
        _ request: MIDISetupSwitchRequest,
        candidate: MIDISetupSwitchCandidate,
        device: OutputDevice,
        musicPID: pid_t,
        settings: DamonSettings,
        observe: () -> PlaybackSample,
        write: (MIDISetupSwitchRequest, OutputDevice, pid_t) -> OSStatus,
        read: (OutputDevice) -> RateReadback,
        now: () -> TimeInterval,
        sleep: (TimeInterval) -> Void,
        stillEnabled: () -> Bool
    ) -> Outcome {
        func valid(_ sample: PlaybackSample) -> Bool {
            guard let playback = sample.playback, playback.state == .playing,
                  sample.route == [device.objectID],
                  sample.preferredOutput(uid: settings.preferredOutputUID)?.uid == device.uid else {
                return false
            }
            if candidate.source.precedesPlayback {
                // Either the ending track is still current, or Music already moved to a track at the predicted rate.
                return playback.trackID == candidate.trackID
                    || (playback.trackID != nil && playback.reportedRate == candidate.rate)
            }
            return playback.trackID == candidate.trackID && playback.reportedRate == candidate.rate
        }

        func matches(_ rate: Int?, _ depth: Int?) -> Bool {
            rate == request.rate && (request.depth == nil || depth == request.depth)
        }

        func enabled() -> Bool {
            !Task.isCancelled && stillEnabled()
        }

        guard enabled() else {
            return Outcome(disposition: .failed, readback: nil,
                           warning: "MIDI Setup Switcher settings changed before the write.", verifiedSample: nil)
        }
        guard now() < request.deadline, valid(observe()), enabled(), now() < request.deadline else {
            return Outcome(disposition: .failed, readback: nil,
                           warning: "Playback changed or the switch deadline expired.", verifiedSample: nil)
        }
        let disposition = AudioHardware.writeDisposition(write(request, device, musicPID))
        guard disposition == .submitted else {
            return Outcome(disposition: disposition, readback: nil,
                           warning: disposition == .failed ? "Core Audio rejected the format write." : nil,
                           verifiedSample: nil)
        }
        var readback = RateReadback(rate: nil, at: now())
        while true {
            let observed = read(device)
            let at = now()
            readback = RateReadback(rate: observed.rate, at: at, depth: observed.depth)
            let remaining = request.deadline - at
            if matches(observed.rate, observed.depth) || remaining <= 0 { break }
            sleep(min(0.01, remaining))
        }
        guard matches(readback.rate, readback.depth), readback.at <= request.deadline else {
            return Outcome(disposition: disposition, readback: readback,
                           warning: "Device format was not confirmed within the MIDI switch deadline.",
                           verifiedSample: nil)
        }
        // A prediction is confirmed later by the decoder report for the track it described, not here.
        if candidate.source.precedesPlayback {
            return Outcome(disposition: disposition, readback: readback, warning: nil, verifiedSample: nil)
        }
        let continuityDeadline = readback.at + 2
        while enabled() {
            let sample = observe()
            let completedAt = now()
            guard enabled() else { break }
            let current = sample.preferredOutput(uid: device.uid)
            guard valid(sample), matches(current?.nominalRate, current?.physicalFormat?.bitDepth) else {
                return Outcome(disposition: disposition, readback: readback,
                               warning: "Playback, route or device format changed after readback.",
                               verifiedSample: nil)
            }
            if sample.at >= readback.at, sample.at <= continuityDeadline, completedAt <= continuityDeadline {
                return Outcome(disposition: disposition, readback: readback, warning: nil, verifiedSample: sample)
            }
            let remaining = continuityDeadline - completedAt
            guard remaining > 0 else {
                return Outcome(disposition: disposition, readback: readback,
                               warning: "Playback continuity was not confirmed after readback.",
                               verifiedSample: nil)
            }
            sleep(min(0.02, remaining))
        }
        return Outcome(disposition: disposition, readback: readback,
                       warning: "MIDI Setup Switcher was disabled or cancelled before continuity confirmation.",
                       verifiedSample: nil)
    }
}
