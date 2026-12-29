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

    /// Begins with the first track, started by hand, and RateCue open for so long before it.
    func start(after seconds: TimeInterval = 1) {
        CoreAudioCalls.$current.withValue(hardware.calls()) { host.start() }
        run(seconds)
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

    // MARK: What was, at a moment

    /// The number the device had last.
    var lastNumber: UInt32? { hardware.devices.last { $0.uid == Self.dac }?.id }

    /// What the device was at.
    func format(at moment: TimeInterval, of uid: String = Bench.dac) -> Format? {
        hardware.formats.last { $0.uid == uid && $0.at <= moment }?.format
    }

    /// Whether music was heard all the while.
    func isHeard(from start: TimeInterval, to end: TimeInterval) -> Bool {
        music.states.last { $0.at <= start }?.state == .playing
            && music.states.allSatisfy { $0.at <= start || $0.at > end || $0.state == .playing }
    }

    /// When Music began to stand still for longer than `limit`, if it did. The end of the queue is no such thing.
    func standsStill(from start: TimeInterval, to end: TimeInterval, longerThan limit: TimeInterval) -> TimeInterval? {
        for (index, now) in music.states.enumerated() where now.state == .paused {
            let next = index + 1 < music.states.count ? music.states[index + 1].at : clock.now
            if min(next, end) - max(now.at, start) > limit { return max(now.at, start) }
        }
        return nil
    }

    func changesHeard(from start: TimeInterval, to end: TimeInterval) -> [(at: TimeInterval, rate: Int, depth: Int?)] {
        music.changesHeard.filter { $0.at > start && $0.at < end }
    }

    /// All that came of the case, a line for each thing, in order of time. Two runs of one case give the same.
    var transcript: [String] {
        var lines = heard.map { (at: $0.at, line: "heard \($0.track.id)") }
        lines += hardware.writes.map {
            ($0.at, "\($0.author.rawValue) wrote \($0.uid) \($0.kind.rawValue) \($0.rate)/\($0.depth ?? 0): \($0.status)")
        }
        lines += hardware.formats.map { ($0.at, "\($0.uid) at \($0.format.map { "\($0.rate)/\($0.depth)" } ?? "nothing")") }
        lines += host.log.map { ($0.at, "said \($0.line)") }
        let ordered = lines.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
        return ordered.map { String(format: "%.6f ", $0.at - startedAt) + $0.line }
    }

    // MARK: What must hold of every write

    /// How long after something that calls for a write the write may still be made. RateCue gives up after two
    /// seconds; what is over that is for the look that finds it, and for Core Audio's own slowness.
    private static let window: TimeInterval = 2.6

    /// How long before a track begins a write for it may be made.
    static func ahead(of profile: DeviceProfile) -> TimeInterval { PredictiveSwitchTiming.maximumLead + 0.2 + profile.changeTime }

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
        // The track that was heard then and the one that was heard next, with those between the two in the queue
        // as it was, and one more to either side.
        let index = heard.lastIndex { $0.at <= write.at }
        let next = heard.indices.contains((index ?? -1) + 1) ? [heard[(index ?? -1) + 1].track] : []
        let queue = music.queues.last { $0.at <= write.at }?.tracks ?? []
        let places = (next.map(\.id) + (index.map { [heard[$0].track.id] } ?? [])).compactMap { id in queue.firstIndex { $0.id == id } }
        let around = next + queue.indices.filter { place in
            places.min().map { place >= $0 - 1 } ?? false && places.max().map { place <= $0 + 1 } ?? false
        }.map { queue[$0] }
        // What Music's log names for a track is what a write ahead of it goes by, right or wrong.
        let streams = around.flatMap { track in
            [(track.rate, track.depth)] + (track.changes + [track.labelled].compactMap(\.self)).map { ($0.rate, $0.depth) }
        }
        let depths = settings.givesDepthRoom ? [0, 24] : [0]
        let fits = streams.contains { stream in
            depths.contains { least in
                guard let wanted = Self.wanted(
                    profile, rate: stream.0, depth: stream.1.map { max($0, least) }, matchDepth: settings.midiSetupMatchBitDepth
                ) else { return false }
                return wanted.rate == write.rate && (wanted.depth == nil || write.depth == nil || wanted.depth == write.depth)
            }
        }
        if !fits, !isGivenBack(write) { problem("\(text), which no track of the moment calls for", at: write.at) }
        // What calls for a write: a track that begins, or was about to when the write was made, another stream
        // inside one, a command, an option.
        let ahead = Self.ahead(of: profile)
        let due = music.ends.last { $0.at <= write.at }?.end
        let begins = (heard.map(\.at) + [due].compactMap(\.self)).contains {
            write.at >= $0 - ahead && write.at <= $0 + Self.window
        }
        let changes = music.changesHeard.contains { write.at >= $0.at && write.at <= $0.at + Self.window }
        let clicks = options.dropFirst().map(\.at)
        // A click that nothing could be done about, as while the device was away, is carried out when something can be.
        let isLateAnswer = clicks.contains { $0 <= write.at } && host.log.contains {
            $0.at <= write.at && $0.at > write.at - 1 && $0.line.hasSuffix("as the option was changed…")
        }
        let asked = isLateAnswer || (commands + clicks).contains {
            write.at >= $0 && write.at <= $0 + PreparedChange.patience + Self.window
        }
        if !begins, !changes, !asked { problem("\(text) in the middle of a track, and nothing called for it", at: write.at) }
    }

    /// Whether a write gives the device what it had before RateCue's last one, and no track was heard between the two: one
    /// prepared for a track that did not come. What it had can be what somebody had set by hand.
    private func isGivenBack(_ write: VirtualHardware.Write) -> Bool {
        guard let last = writes.last(where: { $0.uid == write.uid && $0.at < write.at }),
              !heard.contains(where: { $0.at > last.at && $0.at <= write.at }),
              let had = hardware.formats.last(where: { $0.uid == write.uid && $0.at <= last.at })?.format else { return false }
        return had.rate == write.rate && (write.depth == nil || write.depth == had.depth)
    }

    /// RateCue says that the device chosen has a format only where it does. One that is on its way to another and still
    /// gives the format it had is taken at its word: RateCue cannot know better, and has to follow it once it is there.
    /// A write for a device that was chosen until just now can still come back, and is of that one. And what RateCue has read is
    /// said a moment later: somebody can have set the device by hand in between.
    private func weigh(_ line: String) {
        guard let claim = line.range(of: "Device set to ") ?? line.range(of: "Device already at ") ?? line.range(of: "Prepared "),
              let device = host.settings.preferredOutputUID.flatMap({ hardware.device($0) }) else { return }
        let words = line[claim.upperBound...]
        func isSo(_ format: VirtualHardware.Format) -> Bool {
            words.hasPrefix(FormatText.format(rate: format.rate, depth: format.depth)) || words.hasPrefix(FormatText.rate(format.rate))
        }
        let before = options.indices.last { options[$0].at <= clock.now - 1 } ?? 0
        let lately = options[before...].compactMap(\.settings.preferredOutputUID).compactMap { hardware.device($0) }
        guard !([device] + lately).map(\.format).contains(where: isSo) else { return }
        let isSetByHand = hardware.writes.contains { $0.author == .somebody && $0.uid == device.uid && $0.at > clock.now - 1 }
        let had = hardware.formats.filter { $0.uid == device.uid }
        let since = had.lastIndex { $0.at <= clock.now - 1 } ?? 0
        guard !isSetByHand || !had[since...].compactMap(\.format).contains(where: isSo) else { return }
        problem("it said “\(line)”, and the device was at \(FormatText.format(rate: device.format.rate, depth: device.format.depth))")
    }
}
