// SPDX-License-Identifier: GPL-3.0-only
import RateCuePolicy
import Foundation

public struct PlaybackSample: Sendable {
    public static let musicBundleID = "com.apple.Music"

    public let outputs: [OutputDevice]?
    public let playback: Playback?
    public let format: Format?
    public let route: [UInt32]?
    public let message: String
    public let at: TimeInterval
    /// Music left the track's sample rate unanswered in this look, and `playback` has the rate it gave
    /// for the same track in the look before.
    public var rateKept = false
    /// macOS did not let RateCue ask Music: its Automation permission is missing or was taken back.
    public var refused = false

    public var activeOutputs: [OutputDevice] {
        outputs?.filter { route?.contains($0.objectID) == true } ?? []
    }

    public func preferredOutput(uid: String?) -> OutputDevice? {
        let matches = outputs?.filter { $0.uid == uid } ?? []
        return matches.count == 1 ? matches.first : nil
    }

    /// The same look, with the route given.
    func with(route: [UInt32]?) -> PlaybackSample {
        PlaybackSample(
            outputs: outputs, playback: playback, format: format, route: route, message: message, at: at, rateKept: rateKept,
            refused: refused
        )
    }

    /// The same look, with the devices as a later one found them. When that one could not read them they stay.
    func with(outputs later: [OutputDevice]?) -> PlaybackSample {
        PlaybackSample(
            outputs: later ?? outputs, playback: playback, format: format, route: route, message: message, at: at,
            rateKept: rateKept, refused: refused
        )
    }

    public static func collect(
        pid: pid_t?, automation: Bool, folder: URL?, checkPermission: Bool = false, includeRateEstimate: Bool = false,
        keepingRateOf before: Playback? = nil
    ) -> PlaybackSample {
        let at = ProcessInfo.processInfo.systemUptime
        func unavailable(_ message: String, refused: Bool = false) -> PlaybackSample {
            PlaybackSample(
                outputs: AudioHardware.outputs(), playback: nil, format: nil, route: nil, message: message, at: at, refused: refused
            )
        }
        guard automation else { return unavailable("Music monitoring is off") }
        guard let pid else { return unavailable("Waiting for Music") }
        if checkPermission {
            let status = MusicObserver.requestPermission(pid: pid, askIfNeeded: false)
            guard status == 0 else {
                return unavailable("Music Automation unavailable (\(status)). Run authorize-music to request access for this launcher.")
            }
        }
        do {
            let observed = try MusicObserver.observe(pid: pid, readLocation: folder != nil, includeRateEstimate: includeRateEstimate)
            // Before the file is weighed: a local file's format is checked against Music's rate.
            let playback = observed.keepingRate(of: before)
            var format: Format?
            let message: String
            switch playback.state {
            case .playing:
                if let folder, let file = playback.file {
                    switch LocalRendition.inspect(url: file, in: folder, reportedRate: playback.reportedRate) {
                    case let .success(rendition):
                        format = rendition
                        message = "Music track rate and authorized local file header agree"
                    case let .failure(failure):
                        message = failure.rawValue
                    }
                } else if folder == nil {
                    message = "No qualified catalog format; authorize a test file or fixture folder to test local playback"
                } else {
                    message = "Music did not report a location for the current file track"
                }
            case .paused: message = "Music paused"
            case .stopped: message = "Music stopped"
            }
            let route = playback.state == .playing ? AudioHardware.confirmedMusicOutputs(pid: pid) : nil
            return PlaybackSample(
                outputs: AudioHardware.outputs(), playback: playback, format: format, route: route, message: message, at: at,
                rateKept: observed.reportedRate == nil && playback.reportedRate != nil
            )
        } catch {
            let code = (error as NSError).code
            let message = code == -1743
                ? "Music Automation denied. Review System Settings > Privacy & Security > Automation."
                : (error as? MusicObservationError)?.errorDescription ?? "Music observation failed (error \(code))"
            return unavailable(message, refused: isRefusal(error))
        }
    }

    /// Whether an answer to a question put to Music is macOS's refusal to let RateCue ask it, `errAEEventNotPermitted`.
    static func isRefusal(_ error: any Error) -> Bool {
        if case .rejected(-1743)? = error as? MusicObservationError { return true }
        return (error as NSError).domain == NSOSStatusErrorDomain && (error as NSError).code == -1743
    }

    /// What the check before a write made ahead of a track change needs, and no more: whether Music is
    /// playing, which track, and to which device. `collect` reads Music at more length than that check
    /// has time for.
    public static func collectForPredictedWrite(pid: pid_t, endingTrackID: String) -> PlaybackSample {
        let at = ProcessInfo.processInfo.systemUptime
        let playback = try? MusicObserver.observeForPredictedWrite(pid: pid, endingTrackID: endingTrackID)
        let route = playback?.state == .playing ? AudioHardware.confirmedMusicOutputs(pid: pid) : nil
        return PlaybackSample(
            outputs: AudioHardware.outputs(), playback: playback, format: nil, route: route,
            message: playback == nil ? "Music could not be read before the predicted write" : "", at: at
        )
    }

    /// The check before a write made when Music is told to skip. Music answers no question until the
    /// item skipped to has started, so what it last reported stands in for asking it again. The devices
    /// and the route are read from Core Audio as they are now.
    public static func collectForSkipWrite(pid: pid_t, lastPlayback: Playback) -> PlaybackSample {
        let at = CoreAudioCalls.current.uptime()
        let route = lastPlayback.state == .playing ? AudioHardware.confirmedMusicOutputs(pid: pid) : nil
        return PlaybackSample(
            outputs: AudioHardware.outputs(), playback: lastPlayback, format: nil, route: route, message: "", at: at
        )
    }
}
