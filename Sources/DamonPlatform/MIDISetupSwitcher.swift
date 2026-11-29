import CoreAudio
import DamonPolicy
import Foundation

public enum MIDISetupEvidenceSource: String, Sendable, Codable {
    case decoder
    case panel

    public var maximumSwitchAge: TimeInterval {
        switch self {
        case .decoder: 2
        case .panel: 4
        }
    }
}

public struct MIDISetupSwitchCandidate: Sendable {
    public let epoch: Epoch
    public let trackID: String
    public let rate: Int
    public let source: MIDISetupEvidenceSource
    public let playbackBoundary: TimeInterval
    public let observedAt: TimeInterval
    public let endpoint: String

    public var deadline: TimeInterval {
        min(playbackBoundary + source.maximumSwitchAge, observedAt + 0.5)
    }

    public init(
        epoch: Epoch, trackID: String, rate: Int, source: MIDISetupEvidenceSource,
        playbackBoundary: TimeInterval, observedAt: TimeInterval, endpoint: String
    ) {
        self.epoch = epoch
        self.trackID = trackID
        self.rate = rate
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
    public let requestedAt: TimeInterval
    public let deadline: TimeInterval
    public let endpoint: String
}

public struct MIDISetupSwitchDecision: Equatable, Sendable {
    public let reason: MIDISetupSwitchReason
    public let request: MIDISetupSwitchRequest?

    public var shouldWrite: Bool { request != nil }
}

public enum MIDISetupSwitcher {
    public static func decide(
        candidate: MIDISetupSwitchCandidate,
        enabled: Bool,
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
        if currentRate == candidate.rate {
            return .init(reason: .alreadyAligned, request: nil)
        }
        guard now < candidate.deadline else { return .init(reason: .tooLate, request: nil) }
        return .init(
            reason: .ready,
            request: MIDISetupSwitchRequest(
                epoch: candidate.epoch,
                rate: candidate.rate,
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
            observe: observe, write: AudioHardware.setRate, read: AudioHardware.readRate,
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
        write: (Int, OutputDevice, pid_t, TimeInterval) -> OSStatus,
        read: (OutputDevice) -> Int?,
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
        write: (Int, OutputDevice, pid_t, TimeInterval) -> OSStatus,
        read: (OutputDevice) -> Int?,
        now: () -> TimeInterval,
        sleep: (TimeInterval) -> Void,
        stillEnabled: () -> Bool
    ) -> Outcome {
        func valid(_ sample: PlaybackSample) -> Bool {
            guard let playback = sample.playback, playback.state == .playing,
                  playback.trackID == candidate.trackID,
                  playback.reportedRate == candidate.rate,
                  sample.route == [device.objectID],
                  sample.preferredOutput(uid: settings.preferredOutputUID)?.uid == device.uid else {
                return false
            }
            return true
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
        let disposition = AudioHardware.writeDisposition(write(request.rate, device, musicPID, request.deadline))
        guard disposition == .submitted else {
            return Outcome(disposition: disposition, readback: nil,
                           warning: disposition == .failed ? "Core Audio rejected the rate write." : nil,
                           verifiedSample: nil)
        }
        var readback = RateReadback(rate: nil, at: now())
        while true {
            let rate = read(device)
            let at = now()
            readback = RateReadback(rate: rate, at: at)
            let remaining = request.deadline - at
            if rate == request.rate || remaining <= 0 { break }
            sleep(min(0.01, remaining))
        }
        guard readback.rate == request.rate, readback.at <= request.deadline else {
            return Outcome(disposition: disposition, readback: readback,
                           warning: "Device rate was not confirmed within the MIDI switch deadline.",
                           verifiedSample: nil)
        }
        let continuityDeadline = readback.at + 2
        while enabled() {
            let sample = observe()
            let completedAt = now()
            guard enabled() else { break }
            guard valid(sample), sample.preferredOutput(uid: device.uid)?.nominalRate == request.rate else {
                return Outcome(disposition: disposition, readback: readback,
                               warning: "Playback, route or device rate changed after readback.",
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
