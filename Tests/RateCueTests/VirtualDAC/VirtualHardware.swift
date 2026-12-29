// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation
@testable import RateCuePlatform

/// The made-up audio system: its devices, and the processes that play to them. It answers the calls RateCue
/// makes to Core Audio, `CoreAudioCalls`, one property at a time. A property it does not know is refused and
/// noted, so that a new question of RateCue's does not pass by unseen.
final class VirtualHardware: @unchecked Sendable {
    struct Format: Equatable, Sendable {
        var rate: Int
        var depth: Int
    }

    /// What goes wrong with a device, from the moment it is set.
    struct Faults: Sendable {
        /// Core Audio refuses each write with this status.
        var refuses: OSStatus?
        /// A write is taken, and the device stays as it is.
        var ignoresWrites = false
        /// A write is taken, and the device goes to this format.
        var goesTo: Format?
        /// The format is not given any more when it is asked for.
        var givesNoFormat = false
        /// The device is gone this long after a write was taken.
        var goesAfterWrite: TimeInterval?
    }

    final class Device: @unchecked Sendable {
        let profile: DeviceProfile
        let uid: String
        let name: String
        fileprivate(set) var id: AudioObjectID
        fileprivate(set) var streams: [AudioObjectID]
        fileprivate(set) var format: Format
        fileprivate(set) var isPresent = true
        /// The change under way.
        fileprivate(set) var change: (to: Format, until: TimeInterval, ticket: VirtualClock.Ticket)?
        /// When what follows the interface has locked to its format. Nothing RateCue asks gives this.
        fileprivate(set) var lockedAt: TimeInterval
        fileprivate var changesNotified = 0
        var faults = Faults()

        fileprivate init(
            _ profile: DeviceProfile, uid: String, name: String, id: AudioObjectID, format: Format, now: TimeInterval
        ) {
            self.profile = profile
            self.uid = uid
            self.name = name
            self.id = id
            self.format = format
            streams = profile.streams.indices.map { id + 1 + AudioObjectID($0) }
            lockedAt = now
        }

        /// The format the device has or is on its way to.
        var settled: Format { change?.to ?? format }
    }

    /// One write that reached Core Audio. RateCue's own checks refuse the rest before.
    struct Write: Equatable, Sendable {
        enum Kind: String, Sendable { case rate, format }
        enum Author: String, Sendable { case rateCue, somebody }
        var at: TimeInterval
        var author: Author
        var kind: Kind
        var uid: String
        var objectID: UInt32
        var rate: Int
        var depth: Int?
        var channels: Int?
        var isMixable: Bool?
        var isAdvertised: Bool
        var status: Int32
    }

    struct Process {
        var id: AudioObjectID
        var pid: pid_t
        var bundleID: String
        var isRunning: Bool
        var devices: [AudioObjectID]
    }

    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let musicProcess: AudioObjectID = 900
    static let otherProcess: AudioObjectID = 901

    private let clock: VirtualClock
    private(set) var devices: [Device] = []
    private(set) var writes: [Write] = []
    /// What each device was at, one format after another, with the moment of each. No format: it was taken away.
    private(set) var formats: [(at: TimeInterval, uid: String, format: Format?)] = []
    /// Properties that were asked for and that nothing here answers.
    private(set) var unknownQuestions: Set<String> = []
    /// Where macOS sends what a program plays, unless it says otherwise. Music follows it.
    private(set) var defaultOutput: AudioObjectID = 0
    private(set) var alertsOutput: AudioObjectID = 0
    /// Whether Music plays to a device now, asked of the made-up Music.
    var musicPlays: () -> Bool = { false }
    var musicPID: pid_t? = 4_321
    /// Another program that plays to a device, by the device's identity.
    var otherProgramPlaysTo: String?
    /// Core Audio does not say which devices a program plays to.
    var givesNoRoute = false
    /// Core Audio takes Music off the device as that begins to go to another format: its process has no device then, and
    /// both ends of it are told. This is for how long. Nil: until the format is there and 10 ms more.
    ///
    /// Seen on Dec 28, 2026, with macOS 27.3.1 and a USB DAC, at 13 changes. At all but one Music had the device back within
    /// 12 ms of the new format's being told, 0.1 to 0.7 s after it had lost it. At one, from 44.1 to 96 kHz on a skip, it had it
    /// back after 94 ms, and the new format was told after 715 ms.
    var musicIsOffFor: TimeInterval? = 0.1
    private var musicIsOffUntil = 0.0
    private var listened: Set<AudioListenerKey> = []
    /// Called when a property somebody listens to has changed.
    var notify: VirtualClock.Work = {}
    private var nextID: AudioObjectID = 40

    init(clock: VirtualClock) {
        self.clock = clock
        let speakers = add(DeviceProfile(
            name: "Speakers", transport: kAudioDeviceTransportTypeBuiltIn, streams: [.init(depths: [48_000: [32]])],
            changeTime: 0.01
        ), uid: "speakers", format: Format(rate: 48_000, depth: 32))
        defaultOutput = speakers.id
        alertsOutput = speakers.id
    }

    // MARK: What happens to the devices

    /// Connects a device. `objectID` is given to use a number again that another device had.
    @discardableResult
    func add(_ profile: DeviceProfile, uid: String, format: Format, objectID: AudioObjectID? = nil) -> Device {
        let id = objectID ?? nextID
        if objectID == nil { nextID += 10 }
        let device = Device(profile, uid: uid, name: "DAC \(profile.name)", id: id, format: format, now: clock.now)
        devices.append(device)
        formats.append((clock.now, uid, format))
        changed(Self.system, kAudioHardwarePropertyDevices)
        return device
    }

    func device(_ uid: String) -> Device? { devices.last { $0.uid == uid && $0.isPresent } }

    /// Takes a device away. macOS then plays to the speakers, if it played to that one.
    func disconnect(_ uid: String) {
        guard let device = device(uid) else { return }
        clock.cancel(device.change?.ticket)
        device.change = nil
        device.isPresent = false
        formats.append((clock.now, uid, nil))
        if defaultOutput == device.id { route(to: "speakers") }
        changed(Self.system, kAudioHardwarePropertyDevices)
        changed(device.id, kAudioDevicePropertyDeviceIsAlive)
    }

    /// Makes a device the one macOS plays to. Music goes along at once.
    func route(to uid: String) {
        guard let device = device(uid), defaultOutput != device.id else { return }
        defaultOutput = device.id
        musicIsOffUntil = 0
        changed(Self.system, kAudioHardwarePropertyDefaultOutputDevice)
        musicDevicesChanged()
    }

    /// Music has begun to play, or has stopped. The real Core Audio told of it as of the devices Music has, one or none:
    /// `kAudioProcessPropertyIsRunningOutput`, which RateCue listens to as well, it did not tell of on Dec 28, 2026.
    func musicOutputChanged() { musicDevicesChanged() }

    /// Somebody sets the device in Audio MIDI Setup.
    func setByHand(_ uid: String, _ format: Format) {
        guard let device = device(uid) else { return }
        writes.append(Write(
            at: clock.now, author: .somebody, kind: .format, uid: uid, objectID: device.id, rate: format.rate,
            depth: format.depth, channels: 2, isMixable: true, isAdvertised: true, status: noErr
        ))
        begin(format, on: device)
    }

    private func begin(_ format: Format, on device: Device) {
        clock.cancel(device.change?.ticket)
        let until = clock.now + device.profile.changeTime
        let ticket = clock.at(until) { [weak self, weak device] in
            guard let self, let device, device.isPresent else { return }
            let before = device.format
            device.format = format
            device.change = nil
            formats.append((clock.now, device.uid, format))
            device.lockedAt = clock.now + device.profile.relockTime
            guard before != format else { return }
            let delays = device.profile.notificationDelays
            let delay = delays.isEmpty ? nil : delays[device.changesNotified % delays.count]
            device.changesNotified += 1
            guard let delay else { return }
            let id = device.id
            clock.after(delay) { [weak self] in
                guard let self else { return }
                if before.rate != format.rate { changed(id, kAudioDevicePropertyNominalSampleRate) }
                if before.depth != format.depth, let stream = device.streams.first {
                    changed(stream, kAudioStreamPropertyPhysicalFormat)
                }
            }
        }
        device.change = (format, until, ticket)
        guard format != device.format, device.id == defaultOutput, musicPlays() else { return }
        musicIsOffUntil = musicIsOffFor.map { clock.now + $0 } ?? until + 0.01
        musicDevicesChanged()
        clock.at(musicIsOffUntil) { [weak self] in self?.musicDevicesChanged() }
    }

    private func musicDevicesChanged() {
        changed(Self.musicProcess, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
    }

    /// How long the device leaves a question about its format unanswered from now, for one that lets it wait.
    var answersIn: TimeInterval {
        devices.compactMap { device in
            device.profile.whileChanging == .waits ? device.change.map { $0.until - clock.now } : nil
        }.max().map { max(0, $0) } ?? 0
    }

    /// How long until the device Music plays to has its format. Nothing, when it is not changing.
    var changesFor: TimeInterval { present(defaultOutput)?.change.map { max(0, $0.until - clock.now) } ?? 0 }

    // MARK: Notifications

    /// What `AudioChangeMonitor` listens with. It decides what it listens to, as in the app.
    @MainActor func driver() -> AudioChangeMonitor.Driver {
        .init(
            musicProcesses: { AudioHardware.musicProcessObjects(pid: $0) },
            add: { key, _ in
                self.listened.insert(key)
                return noErr
            },
            remove: { key, _ in
                self.listened.remove(key)
                return noErr
            }
        )
    }

    private func changed(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) {
        guard listened.contains(AudioListenerKey(object, selector, scope: scope)) else { return }
        clock.after(0) { [weak self] in self?.notify() }
    }

    // MARK: Core Audio's side

    /// The calls as RateCue makes them. `wait` lets a question last, for one asked on a write's own thread.
    func calls(waiting wait: (@Sendable (TimeInterval) -> Void)? = nil) -> CoreAudioCalls {
        CoreAudioCalls(
            getData: { [self] id, address, size, pointer in
                if let wait, asksForFormat(address), answersIn > 0 { wait(answersIn) }
                switch value(of: id, address) {
                case let .success(value):
                    guard value.size <= Int(size) else { return kAudioHardwareBadPropertySizeError }
                    value.write(pointer)
                    size = UInt32(value.size)
                    return noErr
                case let .failure(status): return status.code
                }
            },
            getDataSize: { [self] id, address, size in
                switch value(of: id, address) {
                case let .success(value):
                    size = UInt32(value.size)
                    return noErr
                case let .failure(status): return status.code
                }
            },
            isSettable: { [self] id, address, writable in
                if let device = present(id), address.mSelector == kAudioDevicePropertyNominalSampleRate {
                    writable = DarwinBoolean(device.profile.isRateSettable)
                    return noErr
                }
                if let (device, _) = stream(id), address.mSelector == kAudioStreamPropertyPhysicalFormat {
                    writable = DarwinBoolean(device.profile.isFormatSettable)
                    return noErr
                }
                return noted(id, address)
            },
            setData: { [self] id, address, size, pointer in set(id, address, size, pointer) },
            uptime: { [clock] in clock.now }
        )
    }

    private struct Status: Error { let code: OSStatus }

    /// An answer: how large it is, and how it is put where the caller wants it. A string is handed over
    /// retained once, as Core Audio does it, and only when it is asked for and not for its size alone.
    private struct Value {
        let size: Int
        let write: (UnsafeMutableRawPointer) -> Void

        static func one<T>(_ value: T) -> Value {
            Value(size: MemoryLayout<T>.size) { $0.storeBytes(of: value, as: T.self) }
        }

        static func many<T>(_ values: [T]) -> Value {
            Value(size: MemoryLayout<T>.stride * values.count) { pointer in
                values.withUnsafeBytes { bytes in
                    if let base = bytes.baseAddress { pointer.copyMemory(from: base, byteCount: bytes.count) }
                }
            }
        }

        static func text(_ value: String) -> Value {
            Value(size: MemoryLayout<UnsafeRawPointer>.size) {
                let text = Unmanaged.passRetained(value as CFString)
                $0.storeBytes(of: UnsafeRawPointer(text.toOpaque()), as: UnsafeRawPointer.self)
            }
        }
    }

    private func present(_ id: AudioObjectID) -> Device? { devices.last { $0.id == id && $0.isPresent } }

    private func stream(_ id: AudioObjectID) -> (device: Device, index: Int)? {
        for device in devices.reversed() where device.isPresent {
            if let index = device.streams.firstIndex(of: id) { return (device, index) }
        }
        return nil
    }

    private func asksForFormat(_ address: AudioObjectPropertyAddress) -> Bool {
        address.mSelector == kAudioDevicePropertyNominalSampleRate || address.mSelector == kAudioStreamPropertyPhysicalFormat
    }

    @discardableResult
    private func noted(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> OSStatus {
        let code = address.mSelector.bigEndian
        let name = withUnsafeBytes(of: code) { String(decoding: $0, as: UTF8.self) }
        unknownQuestions.insert("\(name) of \(id)")
        return kAudioHardwareUnknownPropertyError
    }

    private var processes: [Process] {
        var all: [Process] = []
        if let musicPID {
            let plays = musicPlays()
            all.append(Process(
                id: Self.musicProcess, pid: musicPID, bundleID: "com.apple.Music", isRunning: plays,
                devices: plays && clock.now >= musicIsOffUntil ? [defaultOutput] : []
            ))
        }
        if let uid = otherProgramPlaysTo, let device = device(uid) {
            all.append(Process(
                id: Self.otherProcess, pid: 77, bundleID: "org.example.player", isRunning: true, devices: [device.id]
            ))
        }
        return all
    }

    private func value(of id: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Result<Value, Status> {
        let bad = Result<Value, Status>.failure(Status(code: kAudioHardwareBadObjectError))
        if id == Self.system {
            switch address.mSelector {
            case kAudioHardwarePropertyDevices: return .success(.many(devices.filter(\.isPresent).map(\.id)))
            case kAudioHardwarePropertyProcessObjectList: return .success(.many(processes.map(\.id)))
            case kAudioHardwarePropertyDefaultSystemOutputDevice: return .success(.one(alertsOutput))
            default: return .failure(Status(code: noted(id, address)))
            }
        }
        if id == Self.musicProcess || id == Self.otherProcess {
            guard let process = processes.first(where: { $0.id == id }) else { return bad }
            switch address.mSelector {
            case kAudioProcessPropertyPID: return .success(.one(process.pid))
            case kAudioProcessPropertyBundleID: return .success(.text(process.bundleID))
            case kAudioProcessPropertyIsRunningOutput: return .success(.one(UInt32(process.isRunning ? 1 : 0)))
            case kAudioProcessPropertyDevices where address.mScope == kAudioObjectPropertyScopeOutput:
                return givesNoRoute ? .failure(Status(code: kAudioHardwareUnspecifiedError)) : .success(.many(process.devices))
            default: return .failure(Status(code: noted(id, address)))
            }
        }
        if let device = present(id) {
            switch address.mSelector {
            case kAudioDevicePropertyStreams where address.mScope == kAudioDevicePropertyScopeOutput:
                return .success(.many(device.streams))
            case kAudioDevicePropertyDeviceUID: return .success(.text(device.uid))
            case kAudioObjectPropertyName: return .success(.text(device.name))
            case kAudioDevicePropertyDeviceIsAlive: return .success(.one(UInt32(1)))
            case kAudioDevicePropertyTransportType: return .success(.one(device.profile.transport))
            case kAudioDevicePropertyNominalSampleRate:
                guard let format = given(device) else { return .failure(Status(code: kAudioHardwareUnspecifiedError)) }
                return .success(.one(Double(format.rate)))
            case kAudioDevicePropertyAvailableNominalSampleRates:
                return .success(.many(device.profile.rates.map { AudioValueRange(mMinimum: Double($0), mMaximum: Double($0)) }))
            default: return .failure(Status(code: noted(id, address)))
            }
        }
        if let (device, index) = stream(id) {
            let own = device.profile.streams[index]
            switch address.mSelector {
            case kAudioStreamPropertyPhysicalFormat:
                guard let format = given(device) else { return .failure(Status(code: kAudioHardwareUnspecifiedError)) }
                return .success(.one(Self.description(
                    .init(rate: format.rate, depth: format.depth, channels: own.channels, isMixable: own.isMixable)
                )))
            case kAudioStreamPropertyAvailablePhysicalFormats:
                return .success(.many(Self.offered(own).map { entry in
                    AudioStreamRangedDescription(
                        mFormat: Self.description(entry),
                        mSampleRateRange: AudioValueRange(mMinimum: Double(entry.rate), mMaximum: Double(entry.rate))
                    )
                }))
            default: return .failure(Status(code: noted(id, address)))
            }
        }
        return bad
    }

    /// The format the device gives when it is asked now, or nil when it gives none.
    private func given(_ device: Device) -> Format? {
        if device.faults.givesNoFormat { return nil }
        return device.change != nil && device.profile.whileChanging == .nothing ? nil : device.format
    }

    static func offered(_ stream: DeviceProfile.Stream) -> [DeviceProfile.Offered] {
        // The entries RateCue has to leave alone come first, so that taking the first would show.
        stream.others + stream.depths.sorted { $0.key < $1.key }.flatMap { rate, depths in
            depths.map { .init(rate: rate, depth: $0, channels: stream.channels, isMixable: stream.isMixable) }
        }
    }

    static func description(_ entry: DeviceProfile.Offered) -> AudioStreamBasicDescription {
        let bytes = UInt32((entry.depth + 7) / 8 * entry.channels)
        var flags = entry.isFloat ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger
        flags |= kAudioFormatFlagIsPacked
        if !entry.isMixable { flags |= kAudioFormatFlagIsNonMixable }
        return AudioStreamBasicDescription(
            mSampleRate: Double(entry.rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: flags,
            mBytesPerPacket: bytes, mFramesPerPacket: 1, mBytesPerFrame: bytes,
            mChannelsPerFrame: UInt32(entry.channels), mBitsPerChannel: UInt32(entry.depth), mReserved: 0
        )
    }

    private func set(
        _ id: AudioObjectID, _ address: AudioObjectPropertyAddress, _ size: UInt32, _ pointer: UnsafeRawPointer
    ) -> OSStatus {
        let device: Device, format: Format
        var write: Write
        if let found = present(id), address.mSelector == kAudioDevicePropertyNominalSampleRate,
           size == UInt32(MemoryLayout<Double>.size) {
            device = found
            let rate = Int(pointer.loadUnaligned(as: Double.self))
            let depths = device.profile.streams.first?.depths[rate] ?? []
            // The rate alone was asked for. The device keeps its depth where it has it at that rate.
            let depth = device.format.depth
            format = Format(rate: rate, depth: depths.contains(depth) ? depth : depths.max() ?? depth)
            write = Write(
                at: clock.now, author: .rateCue, kind: .rate, uid: device.uid, objectID: id, rate: rate, depth: nil,
                channels: nil, isMixable: nil, isAdvertised: device.profile.rates.contains(rate), status: noErr
            )
        } else if let (found, index) = stream(id), address.mSelector == kAudioStreamPropertyPhysicalFormat,
                  size == UInt32(MemoryLayout<AudioStreamBasicDescription>.size) {
            device = found
            let asked = pointer.loadUnaligned(as: AudioStreamBasicDescription.self)
            format = Format(rate: Int(asked.mSampleRate), depth: Int(asked.mBitsPerChannel))
            write = Write(
                at: clock.now, author: .rateCue, kind: .format, uid: device.uid, objectID: device.id, rate: format.rate,
                depth: format.depth, channels: Int(asked.mChannelsPerFrame),
                isMixable: asked.mFormatFlags & kAudioFormatFlagIsNonMixable == 0,
                isAdvertised: Self.offered(device.profile.streams[index]).contains { Self.isSame(Self.description($0), asked) },
                status: noErr
            )
        } else {
            return present(id) == nil && stream(id) == nil ? kAudioHardwareBadObjectError : noted(id, address)
        }
        let settable = write.kind == .rate ? device.profile.isRateSettable : device.profile.isFormatSettable
        write.status = device.faults.refuses ?? (settable && write.isAdvertised ? noErr : kAudioHardwareIllegalOperationError)
        writes.append(write)
        guard write.status == noErr else { return write.status }
        if let after = device.faults.goesAfterWrite {
            let uid = device.uid
            clock.after(after) { [weak self] in self?.disconnect(uid) }
        }
        if !device.faults.ignoresWrites { begin(device.faults.goesTo ?? format, on: device) }
        return noErr
    }

    private static func isSame(_ one: AudioStreamBasicDescription, _ other: AudioStreamBasicDescription) -> Bool {
        one.mSampleRate == other.mSampleRate && one.mFormatID == other.mFormatID && one.mFormatFlags == other.mFormatFlags
            && one.mBytesPerPacket == other.mBytesPerPacket && one.mFramesPerPacket == other.mFramesPerPacket
            && one.mBytesPerFrame == other.mBytesPerFrame && one.mChannelsPerFrame == other.mChannelsPerFrame
            && one.mBitsPerChannel == other.mBitsPerChannel
    }
}
