// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCueMCPCore
@testable import RateCuePlatform
import CoreAudio
import Foundation
import RateCuePolicy
import Testing

/// The bit depth a device is given for a track whose level Music changes: that it takes an option, which is
/// off by default, when it is given, when it is kept, and that RateCue by itself breaks into no track for it.
/// The listener's own click on the option, which acts at once, is in `ListenersChoiceTests`.
struct DepthRoomTests {
    private static let rates = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000]

    private static func dac(
        _ rate: Int = 44_100, _ depth: Int = 16, offers depths: [Int] = [16, 24, 32], uid: String = "dac"
    ) -> OutputDevice {
        OutputDevice(
            objectID: 17, uid: uid, name: "DAC", transport: kAudioDeviceTransportTypeUSB, nominalRate: rate,
            availableRates: rates.map { Double($0)...Double($0) }, isRateSettable: true, outputStream: 18,
            physicalFormat: PhysicalFormat(rate: rate, bitDepth: depth, isMixable: true),
            physicalFormats: rates.flatMap { rate in
                depths.map { PhysicalFormatOption(rate: rate, bitDepth: $0, isMixable: true) }
            },
            isPhysicalFormatSettable: true
        )
    }

    private static func decide(
        _ rate: Int, _ depth: Int?, on device: OutputDevice, _ room: DepthRoom,
        from source: MIDISetupEvidenceSource = .prebuffer, matchBitDepth: Bool = true, dropped: Bool = false,
        now: TimeInterval = 100.2
    ) -> MIDISetupSwitchDecision {
        MIDISetupSwitcher.decide(
            candidate: MIDISetupSwitchCandidate(
                epoch: Epoch(playback: 1, route: 1), trackID: "track", rate: rate, depth: depth, source: source,
                playbackBoundary: 100, observedAt: 100.1, endpoint: device.endpoint, streamDropped: dropped
            ),
            enabled: true, matchBitDepth: matchBitDepth, playing: true, routeConfirmed: true, device: device,
            now: now, room: room
        )
    }

    private static func room(needed: Bool = true) -> DepthRoom {
        var room = DepthRoom()
        room.isNeeded = needed
        return room
    }

    /// A device that follows what is decided for it, as the app has it: the level is weighed, the device
    /// decided on and written to, and what was decided is remembered.
    private struct Player {
        var device: OutputDevice
        /// The option, on but where a test is about what happens without it.
        var isOn: Bool
        var room = DepthRoom()
        /// Every format the device was set to, with whether a track was playing then.
        var written: [(format: String, insideATrack: Bool)] = []
        private var tracks = 0
        /// The level of the track that played last.
        private var before: Double?

        init(device: OutputDevice, isOn: Bool = true) {
            self.device = device
            self.isOn = isOn
        }

        private static func level(_ changed: Bool) -> Double { changed ? 0.531 : 1 }

        /// A track that follows the one before. `ahead` is whether Music's log has it as one that Music
        /// changes before it begins, and `begun` whether it has it so then. Without Switch Ahead, which is
        /// `ahead` nil, nothing is weighed before it begins.
        mutating func play(_ rate: Int, _ depth: Int?, ahead: Bool?, begun: Bool) {
            tracks += 1
            if let ahead { weigh(rate, depth, level: Self.level(ahead), from: .prebuffer) }
            start(rate, depth, begun)
        }

        /// A track that was skipped to: at the command Music has yet to set its level.
        mutating func skip(to rate: Int, _ depth: Int?, begun: Bool) {
            tracks += 1
            weigh(rate, depth, level: nil, from: .prebuffer)
            start(rate, depth, begun)
        }

        private mutating func start(_ rate: Int, _ depth: Int?, _ changed: Bool) {
            weigh(rate, depth, level: Self.level(changed), from: .decoder)
            before = Self.level(changed)
        }

        private mutating func weigh(_ rate: Int, _ depth: Int?, level: Double?, from source: MIDISetupEvidenceSource) {
            room.weigh(item: "track \(tracks)", level: level, before: before, volume: 100, isOn: isOn)
            let decision = decide(rate, depth, on: device, room, from: source)
            room.note(decision, on: device)
            guard let request = decision.request else { return }
            written.append((request.summary, !source.precedesPlayback))
            device = dac(request.rate, request.depth ?? device.physicalFormat?.bitDepth ?? 0)
        }
    }

    // MARK: - The option

    @Test func withTheOptionOffTheDeviceHasEachTracksOwnDepth() {
        // It is for the listener to turn on.
        #expect(!RateCueSettings().midiSetupDepthRoom)
        // A station plays, and Music turns every track of it down.
        var player = Player(device: Self.dac(), isOn: false)
        for depth in [16, 24, 16, 16, 24, 16] {
            player.play(44_100, depth, ahead: true, begun: true)
            #expect(player.device.physicalFormat?.bitDepth == depth)
            #expect(!player.room.isGiven(to: player.device))
        }
        #expect(player.written.map(\.format) == ["44.1 kHz / 24-bit", "44.1 kHz / 16-bit", "44.1 kHz / 24-bit", "44.1 kHz / 16-bit"])
        #expect(!player.written.contains { $0.insideATrack })
        // The same without Switch Ahead: a track that begins is given its own depth then.
        player = Player(device: Self.dac(), isOn: false)
        for depth in [24, 16] { player.play(44_100, depth, ahead: nil, begun: true) }
        #expect(player.written.map(\.format) == ["44.1 kHz / 24-bit", "44.1 kHz / 16-bit"])
    }

    @Test func turnedOffItGivesTheDeviceBackToTheTracks() {
        var player = Player(device: Self.dac())
        player.play(44_100, 16, ahead: true, begun: true)
        #expect(player.device.physicalFormat?.bitDepth == 24)
        #expect(player.room.isGiven(to: player.device))
        player.isOn = false
        // The device has the room no more, and the next track gives it its own depth at the latest.
        player.room.weigh(item: "track 1", level: 0.531, volume: 100, isOn: false)
        #expect(!player.room.isGiven(to: player.device))
        player.play(44_100, 16, ahead: true, begun: true)
        #expect(player.written.map(\.format) == ["44.1 kHz / 24-bit", "44.1 kHz / 16-bit"])
        #expect(!player.written.contains { $0.insideATrack })
        // A device that an earlier run, or 0.11.0, left at 24 bits is not what the listener has just asked
        // to be changed. The track that plays began a minute ago, and it is the next one that does it.
        #expect(Self.decide(44_100, 16, on: Self.dac(44_100, 24), DepthRoom(), from: .decoder, now: 160).reason == .tooLate)
        #expect(Self.decide(44_100, 16, on: Self.dac(44_100, 24), DepthRoom()).request?.summary == "44.1 kHz / 16-bit")
    }

    @Test func theOptionPersistsAndHasACommand() throws {
        let domain = try TestDomain()
        defer { domain.remove() }
        let store = SettingsStore(domain: domain.name)
        #expect(try !store.read().midiSetupDepthRoom)
        try store.apply(try RateCueCLI.configurationEdits(["--midi-depth-room", "on"], devices: { [] }))
        #expect(try store.read().midiSetupDepthRoom)
        // It is its own option: Match Bit Depth is as it was, on or off.
        #expect(try store.read().midiSetupMatchBitDepth)
        try store.apply([.midiSetupMatchBitDepth(false)])
        #expect(try store.read().midiSetupDepthRoom)
        try store.apply(try RateCueCLI.configurationEdits(["--midi-depth-room", "off"], devices: { [] }))
        #expect(try !store.read().midiSetupDepthRoom)
        #expect(try !store.read().midiSetupMatchBitDepth)
        #expect(throws: (any Error).self) {
            try RateCueCLI.configurationEdits(["--midi-depth-room", "24"], devices: { [] })
        }
        // The menu names it as the explanations do.
        #expect(DepthRoom.optionTitle == "At Least 24 Bits When Music Changes the Level")
        #expect(DepthRoom.explanation.hasPrefix(DepthRoom.optionTitle))
        // The other two options that say what the device is given have it in their texts that a click acts at
        // once: the listener hears it.
        for action in ["toggleMIDISetupSwitcher", "toggleMIDIMatchBitDepth"] {
            let text = try #require(MenuToolTips.actions[action])
            #expect(text.hasSuffix("Turned on while a track plays, it acts at once, with a moment of silence."))
        }
    }

    /// Nobody has measured what the option does for the sound. So its texts say what it does and why it may
    /// help, and claim nothing as seen. The first four sentences are the listener's own, of Dec 27, 2026.
    @Test func itsTextsGiveAReasonAndClaimNoResult() throws {
        let toolTip = try #require(MenuToolTips.actions["toggleMIDIDepthRoom"])
        #expect(toolTip == "When Music adjusts playback level, the resulting samples may require more precision than the "
            + "original recording's bit depth. With this option enabled, RateCue selects at least 24-bit output when "
            + "available to reduce the risk of losing precision during output conversion. Tracks without level adjustment "
            + "retain their native bit depth. Changing the device format may briefly interrupt playback. It needs Match "
            + "Bit Depth.")
        #expect(DepthRoom.explanation == "At Least 24 Bits When Music Changes the Level, an option under MIDI Setup "
            + "Switcher that is off by default, selects at least 24-bit output for such a track when available, to "
            + "reduce the risk of losing precision. The device is then not at the track's own bit depth.")
        let help = RateCueCLI.usage.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(help.contains("give the device at least 24 bits when available for a track Music turns down or up, to reduce the risk of losing precision."))
        for text in [toolTip, DepthRoom.explanation, help] { #expect(!text.contains("rounded away")) }
    }

    // MARK: - What it does when it is on

    @Test func musicChangesTheSamplesByItsLevelOrByItsVolume() {
        for (level, volume, needed) in [
            (0.355, 100, true), (0.579, nil, true), (1.286, 100, true), (1, 70, true), (nil, 99, true),
            (1, 100, false), (1, nil, false), (nil, nil, false), (nil, 100, false),
            // Within a rounding of 100%, and what is no level or volume at all.
            (0.9999, 100, false), (-0.5, 100, false), (.nan, nil, false), (1, 140, false)
        ] as [(Double?, Int?, Bool)] {
            var room = DepthRoom()
            room.weigh(item: "A", level: level, volume: volume, isOn: true)
            #expect(room.isNeeded == needed)
            // With the option off it asks for nothing, whatever Music does.
            room.weigh(item: "A", level: level, volume: volume, isOn: false)
            #expect(!room.isNeeded)
            #expect(!room.isLeftAlone)
        }
        // What is not known yet goes on as it was with the track before.
        for (level, before, needed) in [(nil, 0.531, true), (.nan, 0.531, true), (nil, 1, false), (1, 0.531, false)] as [(Double?, Double?, Bool)] {
            var room = DepthRoom()
            room.weigh(item: "A", level: level, before: before, volume: 100, isOn: true)
            #expect(room.isNeeded == needed)
        }
    }

    @Test func aTrackMusicTurnsDownGivesTheDeviceNoFewerThan24Bits() {
        for (depth, given) in [(16, 24), (20, 24), (24, 24), (32, 32)] {
            let decision = Self.decide(96_000, depth, on: Self.dac(), Self.room())
            #expect(decision.reason == .ready)
            #expect(decision.request?.rate == 96_000)
            #expect(decision.request?.depth == given)
        }
        // By itself the track gives the device its own depth, as ever.
        #expect(Self.decide(96_000, 16, on: Self.dac(), DepthRoom()).request?.depth == 16)
    }

    @Test func aDeviceTakesTheRoomItOffers() {
        // With no 24 bits to offer it takes the next wider depth.
        #expect(Self.decide(96_000, 16, on: Self.dac(offers: [16, 32]), Self.room()).request?.depth == 32)
        // One with nothing wider is set as before, and is not asked for more with each track.
        let narrow = Self.dac(offers: [16])
        #expect(Self.decide(96_000, 16, on: narrow, Self.room()).request?.depth == 16)
        #expect(Self.decide(44_100, 16, on: narrow, Self.room()).reason == .alreadyAligned)
        #expect(Self.decide(44_100, 16, on: narrow, Self.room(), from: .decoder).reason == .alreadyAligned)
        // One that is wider already is left alone.
        #expect(Self.decide(44_100, 16, on: Self.dac(44_100, 24), Self.room()).reason == .alreadyAligned)
        #expect(Self.decide(44_100, 16, on: Self.dac(44_100, 32), Self.room()).reason == .alreadyAligned)
        #expect(Self.decide(44_100, 24, on: Self.dac(44_100, 32), Self.room()).reason == .alreadyAligned)
    }

    @Test func noTrackIsBrokenIntoForIt() {
        // The device has the track's own format. To change it now would silence it for most of a second.
        for source in [MIDISetupEvidenceSource.decoder, .panel] {
            let decision = Self.decide(44_100, 16, on: Self.dac(), Self.room(), from: source)
            #expect(decision.reason == .roomLater)
            #expect(!decision.shouldWrite)
        }
        // Ahead of the next track nothing of that track sounds yet.
        let ahead = Self.decide(44_100, 16, on: Self.dac(), Self.room())
        #expect(ahead.reason == .ready)
        #expect(ahead.request?.summary == "44.1 kHz / 24-bit")
        // Where the track needs a change by itself, the room comes with it.
        #expect(Self.decide(48_000, 16, on: Self.dac(), Self.room(), from: .decoder).request?.summary == "48 kHz / 24-bit")
        #expect(Self.decide(44_100, 24, on: Self.dac(), Self.room(), from: .decoder).request?.summary == "44.1 kHz / 24-bit")
        // A device of that depth at another rate is not where the track needs it.
        #expect(Self.decide(44_100, 16, on: Self.dac(96_000, 24), Self.room(), from: .decoder).request?.summary == "44.1 kHz / 24-bit")
    }

    @Test func theDeviceKeepsTheRoomForTheTracksThatFollow() {
        var player = Player(device: Self.dac())
        // A station's first track plays with the device as it found it.
        player.play(44_100, 16, ahead: false, begun: true)
        #expect(player.written.isEmpty)
        // Ahead of the second it is given the room, once.
        for depth in [16, 24, 16, 16, 24, 16] { player.play(44_100, depth, ahead: true, begun: true) }
        #expect(player.written.map(\.format) == ["44.1 kHz / 24-bit"])
        // Other rates are followed as ever, each with room.
        player.play(192_000, 24, ahead: true, begun: true)
        player.play(44_100, 16, ahead: true, begun: true)
        #expect(player.written.map(\.format) == ["44.1 kHz / 24-bit", "192 kHz / 24-bit", "44.1 kHz / 24-bit"])
        #expect(!player.written.contains { $0.insideATrack })
    }

    @Test func withSwitchAheadOffTheRoomComesWithTheNextChange() {
        var player = Player(device: Self.dac())
        for _ in 0..<3 { player.play(44_100, 16, ahead: nil, begun: true) }
        #expect(player.written.isEmpty)
        player.play(44_100, 24, ahead: nil, begun: true)
        for depth in [16, 24, 16] { player.play(44_100, depth, ahead: nil, begun: true) }
        #expect(player.written.map(\.format) == ["44.1 kHz / 24-bit"])
    }

    /// The listener asked for this on Dec 27, 2026. Of the 38 tracks of a station in the two hours before,
    /// six were at the level they were recorded at.
    @Test func aTrackThatIsLeftAloneHasItsOwnDepth() {
        var player = Player(device: Self.dac(44_100, 24))
        for changed in [true, false, true, true, false] { player.play(44_100, 16, ahead: changed, begun: changed) }
        #expect(player.written.map(\.format) == ["44.1 kHz / 16-bit", "44.1 kHz / 24-bit", "44.1 kHz / 16-bit"])
        #expect(!player.room.isGiven(to: player.device))
        // An album after the station has each track's own depth, at the rate the station had too.
        for depth in [16, 16, 24, 16] {
            player.play(44_100, depth, ahead: false, begun: false)
            #expect(player.device.physicalFormat?.bitDepth == depth)
            #expect(!player.room.isGiven(to: player.device))
        }
        // Each time the device was set before the track began.
        #expect(player.written.count == 5)
        #expect(!player.written.contains { $0.insideATrack })
        // Without Switch Ahead, and only then, it is set as the track begins.
        player = Player(device: Self.dac())
        for changed in [true, false] { player.play(44_100, changed ? 24 : 16, ahead: nil, begun: changed) }
        #expect(player.written.map(\.format) == ["44.1 kHz / 24-bit", "44.1 kHz / 16-bit"])
        #expect(player.written.last?.insideATrack == true)
    }

    @Test func afterASkipItHasItsOwnDepthInItsFirstMoment() {
        var player = Player(device: Self.dac())
        player.play(44_100, 16, ahead: true, begun: true)
        // Music has yet to set the level of the track skipped to, and until it has the device stays.
        player.skip(to: 44_100, 16, begun: true)
        #expect(player.written.count == 1)
        player.skip(to: 44_100, 16, begun: false)
        #expect(player.written.map(\.format) == ["44.1 kHz / 24-bit", "44.1 kHz / 16-bit"])
        #expect(player.written.last?.insideATrack == true)
        // One skipped to from there, that Music does change, is not broken into for the room.
        player.skip(to: 44_100, 16, begun: true)
        #expect(player.written.count == 2)
        // With another rate the device is changed in any case, and the room comes along with that.
        player.skip(to: 48_000, 16, begun: true)
        #expect(player.written.map(\.format).suffix(1) == ["48 kHz / 24-bit"])
        #expect(player.written.count == 3)
    }

    @Test func whileItsLevelIsNotKnownTheDeviceKeepsTheRoom() {
        var room = DepthRoom()
        let device = Self.dac(44_100, 24)
        room.weigh(item: "A", level: 0.531, volume: 100, isOn: true)
        room.note(Self.decide(44_100, 16, on: device, room), on: device)
        let unknown: [(Double?, Double?, Int?)] = [(nil, nil, 100), (nil, 1, 100), (.nan, 1, 100), (1, nil, nil), (1, nil, 140)]
        for (level, before, volume) in unknown {
            room.weigh(item: "B", level: level, before: before, volume: volume, isOn: true)
            #expect(!room.isLeftAlone)
            for source in [MIDISetupEvidenceSource.prebuffer, .decoder] {
                #expect(Self.decide(44_100, 16, on: device, room, from: source).reason == .alreadyAligned)
            }
        }
        room.weigh(item: "B", level: 1, before: 0.531, volume: 100, isOn: true)
        for source in [MIDISetupEvidenceSource.prebuffer, .decoder] {
            #expect(Self.decide(44_100, 16, on: device, room, from: source).request?.summary == "44.1 kHz / 16-bit")
        }
        // A track that is under way when it comes to be known is not broken into for it.
        #expect(Self.decide(44_100, 16, on: device, room, from: .decoder, now: 103).reason == .tooLate)
    }

    /// Once another track is put next, Music leaves the level of the playing one alone. The stream of that
    /// one can be reported anew later on, which weighs it again.
    @Test func aTrackMusicChangedKeepsTheRoomToItsEnd() {
        var room = DepthRoom()
        let device = Self.dac(44_100, 24)
        room.weigh(item: "A", level: 0.531, volume: 100, isOn: true)
        room.note(Self.decide(44_100, 16, on: device, room), on: device)
        room.weigh(item: "A", level: 1, volume: 100, isOn: true)
        #expect(Self.decide(44_100, 16, on: device, room, from: .decoder).reason == .alreadyAligned)
        // A reading of Music's panel names no item. It takes no room, and does not make A one left alone.
        for level in [0.531, 1] {
            room.weigh(item: nil, level: level, volume: 100, isOn: true)
            #expect(!room.isLeftAlone)
            #expect(Self.decide(44_100, 16, on: device, room, from: .panel).reason == .alreadyAligned)
            room.weigh(item: "A", level: 1, volume: 100, isOn: true)
            #expect(!room.isLeftAlone)
        }
        // The one that was put next has its own depth.
        room.weigh(item: "B", level: 1, volume: 100, isOn: true)
        #expect(Self.decide(44_100, 16, on: device, room).request?.depth == 16)
        // The same with Music's volume slider, which the listener moves back to full.
        room.weigh(item: "C", level: 1, volume: 70, isOn: true)
        #expect(room.isNeeded)
        room.weigh(item: "C", level: 1, volume: 100, isOn: true)
        #expect(!room.isLeftAlone)
        // A track that was only taken to go on like the one before is not one that Music was known to change.
        room.weigh(item: "D", level: nil, before: 0.531, volume: 100, isOn: true)
        #expect(room.isNeeded)
        room.weigh(item: "D", level: 1, before: 0.531, volume: 100, isOn: true)
        #expect(room.isLeftAlone)
    }

    @Test func withNoLevelChangedTheDeviceFollowsEachTracksDepth() {
        for depth in [16, 24] {
            for other in [16, 24] {
                for source in [MIDISetupEvidenceSource.decoder, .panel, .prebuffer] {
                    let decision = Self.decide(44_100, depth, on: Self.dac(44_100, other), DepthRoom(), from: source)
                    #expect(decision.reason == (depth == other ? .alreadyAligned : .ready))
                    #expect(decision.request?.depth == (depth == other ? nil : depth))
                }
            }
        }
    }

    @Test func theRoomIsForgottenWhenSomethingElseSetsTheDevice() {
        var room = Self.room()
        let device = Self.dac(44_100, 24)
        #expect(!room.isGiven(to: device))
        room.note(Self.decide(44_100, 16, on: device, room), on: device)
        #expect(room.isGiven(to: device))
        // At another depth or rate, or on another device, it is not the format RateCue left.
        for other in [Self.dac(44_100, 32), Self.dac(48_000, 24), Self.dac(44_100, 24, uid: "other")] {
            #expect(!room.isGiven(to: other))
        }
        room.isNeeded = false
        #expect(Self.decide(44_100, 16, on: device, room).reason == .alreadyAligned)
        #expect(Self.decide(44_100, 16, on: Self.dac(44_100, 32), room).request?.depth == 16)
        // A write that was asked for and not made leaves nothing behind that counts.
        var asked = Self.room()
        asked.note(Self.decide(96_000, 16, on: Self.dac(), asked), on: Self.dac())
        #expect(!asked.isGiven(to: Self.dac()))
        #expect(asked.isGiven(to: Self.dac(96_000, 24)))
        // A decision that leaves the device where it is changes nothing.
        let late = MIDISetupSwitchDecision(reason: .tooLate, request: nil)
        asked.note(late, on: Self.dac(96_000, 24))
        #expect(asked.isGiven(to: Self.dac(96_000, 24)))
    }

    @Test func aDeviceWithoutTheRoomIsNotTakenToHaveIt() {
        // A stream with no depth of its own plays on whatever depth the device has. The menu says of a
        // device that has the room why it is at more bits than the track, and of 16 bits that is not so.
        var room = Self.room()
        for (depth, hasRoom) in [(16, false), (24, true), (32, true)] {
            let device = Self.dac(44_100, depth)
            let decision = Self.decide(44_100, nil, on: device, room, from: .decoder)
            #expect(decision.reason == .alreadyAligned)
            room.note(decision, on: device)
            #expect(room.isGiven(to: device) == hasRoom)
        }
        // Nor has a device that offers no more than 16 bits, once it was set for such a track.
        let narrow = Self.dac(offers: [16])
        let decision = Self.decide(96_000, 16, on: narrow, room, from: .decoder)
        #expect(decision.request?.depth == 16)
        room.note(decision, on: narrow)
        #expect(!room.isGiven(to: Self.dac(96_000, 16, offers: [16])))
    }

    @Test func aTrackChangeThatDidNotHappenTakesNoRoomBack() {
        // The device was given room ahead of a track, and the one before it goes on. To take the room back
        // would break into it for nothing.
        var room = Self.room()
        room.note(Self.decide(44_100, 16, on: Self.dac(), room), on: Self.dac())
        room.isNeeded = false
        #expect(Self.decide(44_100, 16, on: Self.dac(44_100, 24), room).reason == .alreadyAligned)
        // A device that was set to another rate goes back to what it was.
        room = Self.room()
        room.note(Self.decide(96_000, 24, on: Self.dac(), room), on: Self.dac())
        room.isNeeded = false
        #expect(Self.decide(44_100, 16, on: Self.dac(96_000, 24), room).request?.summary == "44.1 kHz / 16-bit")
    }

    @Test func theRoomExplainsOnlyADeviceThatHasMoreBitsThanTheTrack() {
        var room = Self.room()
        let device = Self.dac(44_100, 24)
        func track(_ rate: Int?, _ depth: Int?) -> Format { Format(rate: rate, depth: depth) }
        #expect(!room.explains(device, for: track(44_100, 16)))
        room.note(Self.decide(44_100, 16, on: device, room), on: device)
        // A 20-bit track is given 24 bits with the option or without it.
        for (depth, explained) in [(16, true), (20, false), (24, false), (32, false), (nil, false)] as [(Int?, Bool)] {
            #expect(room.explains(device, for: track(44_100, depth)) == explained)
        }
        // Not where the rate differs as well: the bits are not what is wrong then.
        #expect(!room.explains(device, for: track(48_000, 16)))
        #expect(!room.explains(device, for: track(nil, 16)))
        #expect(!room.explains(nil, for: track(44_100, 16)))
        #expect(!room.explains(Self.dac(48_000, 24), for: track(48_000, 16)))
        // Nor on a device that has no 16 bits to offer: it would be at 24 without the option too.
        let wide = Self.dac(44_100, 24, offers: [24, 32])
        #expect(room.isGiven(to: wide))
        #expect(!room.explains(wide, for: track(44_100, 16)))
        // It stays so while the level of the next track is not known, and ends with the option.
        room.weigh(item: "B", level: nil, volume: 100, isOn: true)
        #expect(room.explains(device, for: track(44_100, 16)))
        room.weigh(item: "B", level: 0.531, volume: 100, isOn: false)
        #expect(!room.explains(device, for: track(44_100, 16)))
    }

    /// The option is Match Bit Depth's: its line in the menu cannot be chosen without it.
    @Test func withoutMatchBitDepthTheOptionCountsAsOff() {
        var settings = RateCueSettings()
        #expect(!settings.givesDepthRoom)
        settings.midiSetupDepthRoom = true
        #expect(settings.midiSetupMatchBitDepth && settings.givesDepthRoom)
        settings.midiSetupMatchBitDepth = false
        #expect(!settings.givesDepthRoom)
    }

    // MARK: - menu-status and the MCP helper

    private func snapshot(
        room: Bool?, device: Int? = 24, track: Int? = 16, trackRate: Int = 44_100
    ) -> MenuDiagnosticsSnapshot {
        MenuDiagnosticsSnapshot(
            snapshotAt: Date(timeIntervalSince1970: 1_800_000_000), processIdentifier: 123,
            menuTitle: "44.1 kHz / 16-bit ↓", certainty: "Decoder confirmed", correlationScore: 0,
            correlatedDepth: nil, correlationConflict: false, usedHighRatePrior: false,
            correlationProvenance: [], playbackState: "playing", automaticPanelStatus: nil,
            deviceRateHz: 44_100, deviceBitDepth: device,
            displayRateHz: trackRate, displayBitDepth: track, displayLossy: false, certaintyLevel: "decoderConfirmed",
            depthRoom: room
        )
    }

    @Test func menuStatusSaysThatTheBitsAreMeant() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = MenuDiagnosticsStore(directory: directory)
        try store.write(snapshot(room: true))
        #expect(try store.read().depthRoom == true)
        #expect(try String(contentsOf: store.url, encoding: .utf8).contains("\"depthRoom\" : true"))
        // Absent at every other time, and from a build without the option.
        try store.write(snapshot(room: nil))
        #expect(try store.read().depthRoom == nil)
        #expect(try !String(contentsOf: store.url, encoding: .utf8).contains("depthRoom"))
    }

    @Test func theFormatToolSaysThatTheBitsAreMeantAndBelievesItOnlyWhereThereAreMore() throws {
        #expect(try FormatOutput.make(snapshot(room: true))["depthRoom"] as? Bool == true)
        #expect(try FormatOutput.make(snapshot(room: nil))["depthRoom"] as? Bool == false)
        // The two differ then with nothing to explain it, which is not the tool's to judge.
        #expect(try FormatOutput.make(snapshot(room: false))["depthRoom"] as? Bool == false)
        for (device, track) in [(16, 16), (24, 24), (nil, 16), (24, nil)] as [(Int?, Int?)] {
            #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(snapshot(room: true, device: device, track: track)) }
        }
        // Nor where the device is at another rate as well.
        #expect(throws: SnapshotError.self) { _ = try FormatOutput.make(snapshot(room: true, trackRate: 48_000)) }
        #expect((FormatOutput.schema["required"] as? [String])?.contains("depthRoom") == true)
    }

    @Test func whereTheDepthIsNotSetNothingChanges() {
        // With Match Bit Depth off, and for a stream with no depth of its own.
        let rateOnly = Self.decide(96_000, 16, on: Self.dac(), Self.room(), matchBitDepth: false)
        #expect(rateOnly.reason == .ready)
        #expect(rateOnly.request?.format == nil)
        #expect(Self.decide(44_100, 16, on: Self.dac(), Self.room(), matchBitDepth: false).reason == .alreadyAligned)
        #expect(Self.decide(48_000, nil, on: Self.dac(), Self.room()).request?.format == nil)
        #expect(Self.decide(44_100, nil, on: Self.dac(), Self.room()).reason == .alreadyAligned)
        // A lossy stream Music dropped the track to still moves nothing.
        #expect(Self.decide(48_000, nil, on: Self.dac(), Self.room(), from: .decoder, dropped: true).reason == .streamDropped)
    }

    @Test func theSessionLogSaysWhatTheBitsAreFor() {
        func note(_ track: Int?, set: Int?, on device: OutputDevice = Self.dac(), match: Bool = true) -> String {
            DepthRoom.logNote(trackDepth: track, rate: 44_100, device: device, deviceDepth: set, matchBitDepth: match)
        }
        #expect(note(16, set: 24) == " (the track is 16-bit; the rest is room for Music's changes of level)")
        for (track, set) in [(16, 16), (24, 24), (nil, 24), (16, nil)] as [(Int?, Int?)] {
            #expect(note(track, set: set).isEmpty)
        }
        // A device that has no 16 bits to offer is at 24 for another reason, and so is one whose depth
        // RateCue does not set.
        #expect(note(16, set: 24, on: Self.dac(44_100, 24, offers: [24, 32])).isEmpty)
        #expect(note(16, set: 24, match: false).isEmpty)
    }
}
