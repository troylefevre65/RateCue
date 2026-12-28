// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation
import RateCuePolicy
@testable import RateCuePlatform

/// One case: a made-up Mac with a device, a Music and RateCue, on one clock. It counts what must hold in every
/// case and does not. What a device is to have is worked out here from its profile, and not by RateCue's code.
@MainActor
final class Bench {
    typealias Format = VirtualHardware.Format
    static let dac = "dac"

    let clock = VirtualClock()
    let hardware: VirtualHardware
    let music: VirtualMusic
    let host: VirtualHost
    /// What must always hold and did not, with the moment.
    private(set) var problems: [String] = []
    /// The tracks as they began to be heard.
    private(set) var heard: [(at: TimeInterval, track: VirtualTrack)] = []
    /// The options as they were set, one after another, with the moment of each.
    private var options: [(at: TimeInterval, settings: RateCueSettings)] = []
    /// What the listener asked of Music, and when.
    private var commands: [TimeInterval] = []
    let startedAt: TimeInterval

    /// RateCue with MIDI Setup Switcher on, set to the device `dac`, unless `options` says otherwise.
    init(
        _ profile: DeviceProfile, at format: Format, tracks: [VirtualTrack],
        options: (inout RateCueSettings) -> Void = { _ in }
    ) {
        startedAt = clock.now
        hardware = VirtualHardware(clock: clock)
        hardware.add(profile, uid: Self.dac, format: format)
        hardware.route(to: Self.dac)
        music = VirtualMusic(clock: clock, hardware: hardware, tracks: tracks)
        var settings = RateCueSettings()
        settings.preferredOutputUID = Self.dac
        settings.monitorMusic = true
        settings.midiSetupSwitcher = true
        options(&settings)
        self.options = [(clock.now, settings)]
        host = VirtualHost(clock: clock, hardware: hardware, music: music, settings: settings)
        music.heard = { [weak self] track in
            guard let self else { return }
            heard.append((clock.now, track))
        }
        host.logged = { [weak self] in self?.weigh($0) }
    }

    // MARK: Running it

    func run(_ seconds: TimeInterval) {
        CoreAudioCalls.$current.withValue(hardware.calls()) { clock.run(until: clock.now + seconds) }
    }

    /// Begins with the first track, started by hand, and RateCue open before it.
    func start() {
        CoreAudioCalls.$current.withValue(hardware.calls()) { host.start() }
        run(1)
        music.choose(0)
        run(until: { [self] in !heard.isEmpty })
    }

    /// Runs on until something is so. False when it was not within `limit`.
    @discardableResult
    func run(until isSo: () -> Bool, within limit: TimeInterval = 90) -> Bool {
        let end = clock.now + limit
        while !isSo(), clock.now < end { run(0.005) }
        return isSo()
    }

    /// Runs on until the track is heard next, and then for `seconds`.
    @discardableResult
    func runTo(_ id: String, and seconds: TimeInterval = 0) -> Bool {
        let before = heard.count
        let came = run(until: { heard.count > before && heard.last?.track.id == id })
        run(seconds)
        return came
    }

    /// Runs on until the track that plays has `seconds` left.
    func runToLast(_ seconds: TimeInterval) {
        guard let track = music.track else { return }
        run(max(0, track.length - music.position - seconds))
    }

    /// Changes RateCue's options, as a click in its menu does.
    func change(_ edit: (inout RateCueSettings) -> Void) {
        CoreAudioCalls.$current.withValue(hardware.calls()) { host.change(edit) }
        options.append((clock.now, host.settings))
    }

    /// Has the listener do something with Music.
    func tell(_ command: (VirtualMusic) -> Void) {
        commands.append(clock.now)
        command(music)
    }

    /// Ends the case: RateCue is quit, and what it had under way is over.
    func finish() {
        CoreAudioCalls.$current.withValue(hardware.calls()) { host.stop() }
        run(until: { host.isAtRest }, within: 20)
        if !host.isAtRest { problem("something of RateCue's was still under way 20 s after it was quit") }
        if hardware.unknownQuestions.isEmpty == false {
            problem("asked of Core Audio and not known here: \(hardware.unknownQuestions.sorted().joined(separator: ", "))")
        }
        host.end()
        for write in writes { weigh(write) }
    }

    // MARK: What came of it

    var device: VirtualHardware.Device? { hardware.device(Self.dac) }
    var format: Format? { device?.format }
    /// The writes RateCue made that reached Core Audio.
    var writes: [VirtualHardware.Write] { hardware.writes.filter { $0.author == .rateCue } }
    /// The last words of the session log about the switcher.
    var lastWords: String? { host.log.last { $0.line.hasPrefix("MIDI Setup Switcher: ") }?.line }
    func said(_ words: String) -> Bool { host.log.contains { $0.line.contains(words) } }

    /// What the device is to have for a stream, from its profile and the options alone. Nil: it is left as it is.
    /// A nil depth: whatever it has at that rate.
    static func wanted(_ profile: DeviceProfile, rate: Int, depth: Int?, matchDepth: Bool = true) -> (rate: Int, depth: Int?)? {
        guard profile.transport == kAudioDeviceTransportTypeUSB || profile.transport == kAudioDeviceTransportTypeThunderbolt,
              profile.isRateSettable, profile.rates.contains(rate) else { return nil }
        guard matchDepth, let depth, profile.isFormatSettable, profile.streams.count == 1,
              let depths = profile.streams[0].depths[rate], !depths.isEmpty else { return (rate, nil) }
        return (rate, depths.filter { $0 >= depth }.min() ?? depths.max())
    }

    /// Whether the device has what the stream that plays is to be given.
    var isAligned: Bool {
        guard let device, let stream = music.stream else { return false }
        guard let wanted = Self.wanted(
            device.profile, rate: stream.rate, depth: stream.depth, matchDepth: host.settings.midiSetupMatchBitDepth
        ) else { return true }
        return device.change == nil && device.format.rate == wanted.rate
            && (wanted.depth.map { $0 == device.format.depth } ?? true)
    }

    private func problem(_ text: String, at moment: TimeInterval? = nil) {
        problems.append("\(String(format: "%.3f", (moment ?? clock.now) - startedAt)) s: \(text)")
    }

    // MARK: What must hold of every write

    /// How long after something that calls for a write the write may still be made. RateCue gives up after two
    /// seconds; what is over that is for the look that finds it, and for Core Audio's own slowness.
    private static let window: TimeInterval = 2.6

    /// Holds one write against the case: that the switcher was on and the device the one chosen and wired, that
    /// what was written is advertised, in the channels and the mixing mode the device has, that it is what a track
    /// of the moment is to be given, and that something called for it then.
    private func weigh(_ write: VirtualHardware.Write) {
        let text = "\(write.uid) was set to \(write.rate) Hz\(write.depth.map { " at \($0) bits" } ?? "")"
        guard let settings = options.last(where: { $0.at <= write.at })?.settings else { return }
        if !settings.midiSetupSwitcher || !settings.monitorMusic {
            problem("\(text) with the switcher or monitoring off", at: write.at)
        }
        if settings.preferredOutputUID != write.uid { problem("\(text) and is not the device chosen", at: write.at) }
        guard let device = hardware.devices.last(where: { $0.uid == write.uid }) else { return }
        let profile = device.profile
        let own = profile.streams[0]
        if Self.wanted(profile, rate: profile.rates.first ?? 0, depth: nil) == nil {
            problem("\(text) and is not one to be set", at: write.at)
        }
        if !write.isAdvertised { problem("\(text), which it does not advertise", at: write.at) }
        if let channels = write.channels, channels != own.channels || write.isMixable != own.isMixable {
            problem("\(text) in other channels or another mode", at: write.at)
        }
        // The track that was heard then with its neighbours in the queue, and the one that was heard next.
        let index = heard.lastIndex { $0.at <= write.at }
        let next = heard.indices.contains((index ?? -1) + 1) ? [heard[(index ?? -1) + 1].track] : []
        let place = index.flatMap { index in music.tracks.firstIndex { $0.id == heard[index].track.id } }
        let neighbours = place.map { ($0 - 1...$0 + 1).filter(music.tracks.indices.contains) } ?? []
        let around = next + neighbours.map { music.tracks[$0] }
        let streams = around.flatMap { track in [(track.rate, track.depth)] + track.changes.map { ($0.rate, $0.depth) } }
        let depths = settings.givesDepthRoom ? [0, 24] : [0]
        let fits = streams.contains { stream in
            depths.contains { least in
                guard let wanted = Self.wanted(
                    profile, rate: stream.0, depth: stream.1.map { max($0, least) }, matchDepth: settings.midiSetupMatchBitDepth
                ) else { return false }
                return wanted.rate == write.rate && (wanted.depth == nil || write.depth == nil || wanted.depth == write.depth)
            }
        }
        if !fits { problem("\(text), which no track of the moment calls for", at: write.at) }
        // What calls for a write: a track that begins or is about to, another stream inside one, a command, an option.
        let ahead = PredictiveSwitchTiming.maximumLead + 0.2
        let begins = heard.contains { write.at >= $0.at - ahead - profile.changeTime && write.at <= $0.at + Self.window }
        let changes = heard.contains { track in
            track.track.changes.contains { write.at >= track.at + $0.after && write.at <= track.at + $0.after + Self.window }
        }
        let asked = (commands + options.dropFirst().map(\.at)).contains {
            write.at >= $0 && write.at <= $0 + PreparedChange.patience + Self.window
        }
        if !begins, !changes, !asked { problem("\(text) in the middle of a track, and nothing called for it", at: write.at) }
    }

    /// RateCue says that the device chosen has a format only where it does.
    private func weigh(_ line: String) {
        guard let claim = line.range(of: "Device set to ") ?? line.range(of: "Device already at ") ?? line.range(of: "Prepared "),
              let device = host.settings.preferredOutputUID.flatMap({ hardware.device($0) }) else { return }
        let words = line[claim.upperBound...]
        let has = device.format, text = FormatText.format(rate: has.rate, depth: has.depth)
        guard device.change != nil || !(words.hasPrefix(text) || words.hasPrefix(FormatText.rate(has.rate))) else { return }
        let going = device.change == nil ? "" : ", on its way to another format"
        problem("it said “\(line)”, and the device was at \(text)\(going)")
    }
}
