// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import RateCuePolicy
import Foundation

/// The format an output stream currently presents to the hardware.
public struct PhysicalFormat: Sendable, Equatable {
    public let rate: Int
    public let bitDepth: Int
    public let channels: Int
    public let isMixable: Bool

    public init(rate: Int, bitDepth: Int, channels: Int = 2, isMixable: Bool = true) {
        self.rate = rate
        self.bitDepth = bitDepth
        self.channels = channels
        self.isMixable = isMixable
    }
}

/// One physical format the device advertises for its output stream. Only an advertised entry is ever written back.
public struct PhysicalFormatOption: Sendable, Equatable {
    public let rates: ClosedRange<Double>
    public let bitDepth: Int
    public let channels: Int
    public let isMixable: Bool
    public let isInteger: Bool
    let formatID: UInt32
    let formatFlags: UInt32
    let bytesPerPacket: UInt32
    let framesPerPacket: UInt32
    let bytesPerFrame: UInt32

    /// A packed signed-integer linear PCM entry, as USB DACs advertise them.
    public init(rate: Int, bitDepth: Int, channels: Int = 2, isMixable: Bool = true) {
        let bytes = UInt32(((bitDepth + 7) / 8) * channels)
        self.init(
            rates: Double(rate)...Double(rate), bitDepth: bitDepth, channels: channels, isMixable: isMixable,
            isInteger: true, formatID: kAudioFormatLinearPCM,
            formatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
                | (isMixable ? 0 : kAudioFormatFlagIsNonMixable),
            bytesPerPacket: bytes, framesPerPacket: 1, bytesPerFrame: bytes
        )
    }

    init(
        rates: ClosedRange<Double>, bitDepth: Int, channels: Int, isMixable: Bool, isInteger: Bool,
        formatID: UInt32, formatFlags: UInt32, bytesPerPacket: UInt32, framesPerPacket: UInt32, bytesPerFrame: UInt32
    ) {
        self.rates = rates
        self.bitDepth = bitDepth
        self.channels = channels
        self.isMixable = isMixable
        self.isInteger = isInteger
        self.formatID = formatID
        self.formatFlags = formatFlags
        self.bytesPerPacket = bytesPerPacket
        self.framesPerPacket = framesPerPacket
        self.bytesPerFrame = bytesPerFrame
    }

    init?(_ ranged: AudioStreamRangedDescription) {
        let format = ranged.mFormat
        var low = ranged.mSampleRateRange.mMinimum
        var high = ranged.mSampleRateRange.mMaximum
        if !(low.isFinite && high.isFinite && low > 0 && low <= high) {
            low = format.mSampleRate
            high = format.mSampleRate
        }
        guard low.isFinite, high.isFinite, low > 0, low <= high, format.mBitsPerChannel > 0,
              format.mChannelsPerFrame > 0 else { return nil }
        self.init(
            rates: low...high, bitDepth: Int(format.mBitsPerChannel), channels: Int(format.mChannelsPerFrame),
            isMixable: format.mFormatFlags & kAudioFormatFlagIsNonMixable == 0,
            isInteger: format.mFormatID == kAudioFormatLinearPCM
                && format.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0
                && format.mFormatFlags & kAudioFormatFlagIsFloat == 0,
            formatID: format.mFormatID, formatFlags: format.mFormatFlags, bytesPerPacket: format.mBytesPerPacket,
            framesPerPacket: format.mFramesPerPacket, bytesPerFrame: format.mBytesPerFrame
        )
    }

    public func supports(_ rate: Int) -> Bool { rates.contains(Double(rate)) }

    func description(rate: Int) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: Double(rate), mFormatID: formatID, mFormatFlags: formatFlags,
            mBytesPerPacket: bytesPerPacket, mFramesPerPacket: framesPerPacket, mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: UInt32(bitDepth), mReserved: 0
        )
    }
}

/// The advertised physical format chosen for a source rate and bit depth.
public struct PhysicalFormatPlan: Sendable, Equatable {
    public let option: PhysicalFormatOption
    public let rate: Int
    /// False when the device does not offer the source depth and a wider (or, failing that, the widest) one is used.
    public let matchesSourceDepth: Bool

    public var bitDepth: Int { option.bitDepth }
}

public struct OutputDevice: Sendable, Equatable {
    public let objectID: AudioObjectID
    public let uid: String
    public let name: String
    public let transport: UInt32
    public let nominalRate: Int?
    public let availableRates: [ClosedRange<Double>]
    public let isRateSettable: Bool
    /// The device's single output stream; nil when it has none or several.
    public let outputStream: AudioObjectID?
    public let physicalFormat: PhysicalFormat?
    public let physicalFormats: [PhysicalFormatOption]
    public let isPhysicalFormatSettable: Bool

    public init(
        objectID: AudioObjectID, uid: String, name: String, transport: UInt32, nominalRate: Int?,
        availableRates: [ClosedRange<Double>], isRateSettable: Bool, outputStream: AudioObjectID? = nil,
        physicalFormat: PhysicalFormat? = nil, physicalFormats: [PhysicalFormatOption] = [],
        isPhysicalFormatSettable: Bool = false
    ) {
        self.objectID = objectID
        self.uid = uid
        self.name = name
        self.transport = transport
        self.nominalRate = nominalRate
        self.availableRates = availableRates
        self.isRateSettable = isRateSettable
        self.outputStream = outputStream
        self.physicalFormat = physicalFormat
        self.physicalFormats = physicalFormats
        self.isPhysicalFormatSettable = isPhysicalFormatSettable
    }

    public var endpoint: String { "\(objectID):\(uid)" }

    public var isWiredExternal: Bool {
        transport == kAudioDeviceTransportTypeUSB || transport == kAudioDeviceTransportTypeThunderbolt
    }

    /// True for the Mac's own output, such as its speakers or its headphone socket.
    public var isBuiltIn: Bool { transport == kAudioDeviceTransportTypeBuiltIn }

    public func supports(_ rate: Int) -> Bool {
        isRateSettable && availableRates.contains { $0.contains(Double(rate)) }
    }

    /// Bit depths the single output stream can take at `rate` without changing its channel count or mixing mode.
    public func bitDepths(at rate: Int) -> [Int] {
        Array(Set(compatibleFormats(at: rate).map(\.bitDepth))).sorted()
    }

    private func compatibleFormats(at rate: Int) -> [PhysicalFormatOption] {
        guard outputStream != nil, isPhysicalFormatSettable, let current = physicalFormat else { return [] }
        return physicalFormats.filter {
            $0.isInteger && $0.supports(rate) && $0.channels == current.channels && $0.isMixable == current.isMixable
        }
    }

    /// Chooses the advertised format for a source. The source depth is used when offered; otherwise the
    /// narrowest wider depth, which carries the samples unchanged; otherwise the widest available.
    public func physicalFormatPlan(rate: Int, sourceDepth: Int) -> PhysicalFormatPlan? {
        let candidates = compatibleFormats(at: rate)
        guard sourceDepth > 0, supports(rate),
              let option = candidates.filter({ $0.bitDepth >= sourceDepth }).min(by: { $0.bitDepth < $1.bitDepth })
                ?? candidates.max(by: { $0.bitDepth < $1.bitDepth }) else { return nil }
        return PhysicalFormatPlan(option: option, rate: rate, matchesSourceDepth: option.bitDepth == sourceDepth)
    }
}

public enum AudioHardware {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: UInt32, scope: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(
        _ id: AudioObjectID, _ selector: UInt32, scope: UInt32 = kAudioObjectPropertyScopeGlobal, into value: inout T
    ) -> Bool {
        var property = address(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) { buffer in
            guard let ptr = buffer.baseAddress else { return OSStatus(kAudioHardwareBadPropertySizeError) }
            return AudioObjectGetPropertyData(id, &property, 0, nil, &size, ptr)
        }
        return status == noErr && size == MemoryLayout<T>.size
    }

    private static func string(_ id: AudioObjectID, _ selector: UInt32) -> String? {
        var result: Unmanaged<CFString>?
        guard read(id, selector, into: &result), let result else { return nil }
        return result.takeRetainedValue() as String
    }

    private static func array<T>(
        _ id: AudioObjectID, _ selector: UInt32, scope: UInt32 = kAudioObjectPropertyScopeGlobal, zero: T
    ) -> [T]? {
        var property = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr,
              size % UInt32(MemoryLayout<T>.stride) == 0 else { return nil }
        if size == 0 { return [] }
        var items = [T](repeating: zero, count: Int(size) / MemoryLayout<T>.stride)
        let status = items.withUnsafeMutableBytes { buffer in
            guard let ptr = buffer.baseAddress else { return OSStatus(kAudioHardwareBadPropertySizeError) }
            return AudioObjectGetPropertyData(id, &property, 0, nil, &size, ptr)
        }
        let count = Int(size) / MemoryLayout<T>.stride
        guard status == noErr, size % UInt32(MemoryLayout<T>.stride) == 0, count <= items.count else { return nil }
        return Array(items.prefix(count))
    }

    private static func nominalRate(_ id: AudioObjectID) -> Int? {
        var rate = 0.0
        guard read(id, kAudioDevicePropertyNominalSampleRate, into: &rate), rate.isFinite, rate > 0 else { return nil }
        return Int(exactly: rate)
    }

    static func readRate(on device: OutputDevice) -> Int? {
        guard string(device.objectID, kAudioDevicePropertyDeviceUID) == device.uid else { return nil }
        return nominalRate(device.objectID)
    }

    private static func physicalFormat(_ stream: AudioObjectID) -> PhysicalFormat? {
        var format = AudioStreamBasicDescription()
        guard read(stream, kAudioStreamPropertyPhysicalFormat, into: &format), format.mSampleRate.isFinite,
              let rate = Int(exactly: format.mSampleRate), rate > 0, format.mBitsPerChannel > 0 else { return nil }
        return PhysicalFormat(
            rate: rate, bitDepth: Int(format.mBitsPerChannel), channels: Int(format.mChannelsPerFrame),
            isMixable: format.mFormatFlags & kAudioFormatFlagIsNonMixable == 0
        )
    }

    private static func physicalFormats(_ stream: AudioObjectID) -> [PhysicalFormatOption] {
        array(stream, kAudioStreamPropertyAvailablePhysicalFormats, zero: AudioStreamRangedDescription())?
            .compactMap(PhysicalFormatOption.init) ?? []
    }

    private static func singleOutputStream(_ device: AudioObjectID) -> AudioObjectID? {
        guard let streams = array(device, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput,
                                  zero: AudioObjectID(0)), streams.count == 1 else { return nil }
        return streams[0]
    }

    /// The device's nominal rate and its output stream's physical bit depth, read from the same device identity.
    static func readFormat(on device: OutputDevice) -> RateReadback {
        let at = ProcessInfo.processInfo.systemUptime
        guard string(device.objectID, kAudioDevicePropertyDeviceUID) == device.uid else {
            return RateReadback(rate: nil, at: at)
        }
        let depth = device.outputStream.flatMap { stream in
            singleOutputStream(device.objectID) == stream ? physicalFormat(stream)?.bitDepth : nil
        }
        return RateReadback(rate: nominalRate(device.objectID), at: at, depth: depth)
    }

    public static func outputs() -> [OutputDevice]? {
        array(system, kAudioHardwarePropertyDevices, zero: AudioObjectID(0))?.compactMap { id in
            guard let streams = array(id, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput,
                                      zero: AudioObjectID(0)), !streams.isEmpty,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            var alive: UInt32 = 0
            guard read(id, kAudioDevicePropertyDeviceIsAlive, into: &alive), alive != 0 else { return nil }
            var transport: UInt32 = 0
            _ = read(id, kAudioDevicePropertyTransportType, into: &transport)
            var property = address(kAudioDevicePropertyNominalSampleRate, scope: kAudioObjectPropertyScopeGlobal)
            var writable: DarwinBoolean = false
            let settable = AudioObjectIsPropertySettable(id, &property, &writable) == noErr && writable.boolValue
            let ranges = array(id, kAudioDevicePropertyAvailableNominalSampleRates, zero: AudioValueRange())?
                .compactMap { range -> ClosedRange<Double>? in
                    guard range.mMinimum.isFinite, range.mMaximum.isFinite, range.mMinimum > 0,
                          range.mMinimum <= range.mMaximum else { return nil }
                    return range.mMinimum...range.mMaximum
                } ?? []
            // Bit depth is a property of the stream. A device with several output streams stays rate-only.
            let stream = streams.count == 1 ? streams[0] : nil
            var formatSettable = false
            if let stream {
                var formatProperty = address(kAudioStreamPropertyPhysicalFormat, scope: kAudioObjectPropertyScopeGlobal)
                var formatWritable: DarwinBoolean = false
                formatSettable = AudioObjectIsPropertySettable(stream, &formatProperty, &formatWritable) == noErr
                    && formatWritable.boolValue
            }
            return OutputDevice(objectID: id, uid: uid, name: name, transport: transport, nominalRate: nominalRate(id),
                                availableRates: ranges, isRateSettable: settable, outputStream: stream,
                                physicalFormat: stream.flatMap(physicalFormat),
                                physicalFormats: stream.map(physicalFormats) ?? [],
                                isPhysicalFormatSettable: formatSettable)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The device macOS plays alerts and sound effects through: the one Audio MIDI Setup marks with
    /// "Play Alerts and Sound Effects Through This Device". It is not the device Music plays to.
    public static func alertsOutput() -> AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        guard read(system, kAudioHardwarePropertyDefaultSystemOutputDevice, into: &id),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// Sends alerts and sound effects to `device`. The device Music plays to, and every device's
    /// format, are left as they are.
    static func setAlertsOutput(_ device: OutputDevice) -> OSStatus {
        guard string(device.objectID, kAudioDevicePropertyDeviceUID) == device.uid else {
            return kAudioHardwareBadDeviceError
        }
        var property = address(kAudioHardwarePropertyDefaultSystemOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var target = device.objectID
        return AudioObjectSetPropertyData(
            system, &property, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &target
        )
    }

    static func musicProcessObjects(pid: pid_t) -> [AudioObjectID]? {
        guard let processes = array(system, kAudioHardwarePropertyProcessObjectList, zero: AudioObjectID(0)) else { return nil }
        return processes.filter { process in
            var processPID: pid_t = 0
            return read(process, kAudioProcessPropertyPID, into: &processPID) && pid == processPID
                && string(process, kAudioProcessPropertyBundleID) == "com.apple.Music"
        }
    }

    public static func confirmedMusicOutputs(pid: pid_t) -> [AudioObjectID]? {
        guard let processes = musicProcessObjects(pid: pid) else { return nil }
        var matches: [AudioObjectID] = []
        for process in processes {
            var running: UInt32 = 0
            guard read(process, kAudioProcessPropertyIsRunningOutput, into: &running), running != 0 else { continue }
            guard let outputs = array(process, kAudioProcessPropertyDevices, scope: kAudioDevicePropertyScopeOutput,
                                      zero: AudioObjectID(0)) else { return nil }
            matches.append(contentsOf: outputs)
        }
        return matches.isEmpty ? nil : Array(Set(matches)).sorted()
    }

    /// True when Music is the only process playing to the device. While RateCue holds Music paused for a
    /// write (`musicHeld`), Music may have stopped its own output, so it is then enough that Music plays
    /// nowhere else; the caller confirmed the route before pausing. No other process may play to the device.
    static func musicHasExclusiveOutput(pid: pid_t, deviceID: AudioObjectID, musicHeld: Bool = false) -> Bool {
        let outputs = confirmedMusicOutputs(pid: pid)
        guard outputs == [deviceID] || (musicHeld && outputs == nil),
              let processes = array(system, kAudioHardwarePropertyProcessObjectList, zero: AudioObjectID(0)) else { return false }
        for process in processes {
            var running: UInt32 = 0
            guard read(process, kAudioProcessPropertyIsRunningOutput, into: &running) else { return false }
            guard running != 0 else { continue }
            var processPID: pid_t = 0
            guard read(process, kAudioProcessPropertyPID, into: &processPID) else { return false }
            guard processPID != pid else { continue }
            guard let outputs = array(process, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput,
                                      zero: AudioObjectID(0)), !outputs.contains(deviceID) else { return false }
        }
        return true
    }

    public static func setRate(
        _ rate: Int, device: OutputDevice, musicPID: pid_t, deadline: TimeInterval, musicHeld: Bool = false
    ) -> OSStatus {
        guard musicHasExclusiveOutput(pid: musicPID, deviceID: device.objectID, musicHeld: musicHeld),
              string(device.objectID, kAudioDevicePropertyDeviceUID) == device.uid,
              device.isWiredExternal, device.supports(rate) else { return kAudioHardwareIllegalOperationError }
        guard let current = nominalRate(device.objectID), current == device.nominalRate,
              ProcessInfo.processInfo.systemUptime < deadline else {
            return kAudioHardwareBadDeviceError
        }
        if current == rate { return kAudioHardwareUnsupportedOperationError }
        var property = address(kAudioDevicePropertyNominalSampleRate, scope: kAudioObjectPropertyScopeGlobal)
        var target = Double(rate)
        return AudioObjectSetPropertyData(device.objectID, &property, 0, nil, UInt32(MemoryLayout<Double>.size), &target)
    }

    /// Writes one advertised physical format to the device's single output stream, which sets the bit depth and
    /// the sample rate in one reconfiguration. The same route, identity and staleness guards as `setRate` apply.
    public static func setPhysicalFormat(
        _ plan: PhysicalFormatPlan, device: OutputDevice, musicPID: pid_t, deadline: TimeInterval,
        musicHeld: Bool = false
    ) -> OSStatus {
        guard musicHasExclusiveOutput(pid: musicPID, deviceID: device.objectID, musicHeld: musicHeld),
              string(device.objectID, kAudioDevicePropertyDeviceUID) == device.uid,
              device.isWiredExternal, device.supports(plan.rate), device.isPhysicalFormatSettable,
              let stream = device.outputStream, singleOutputStream(device.objectID) == stream,
              physicalFormats(stream).contains(plan.option), plan.option.supports(plan.rate) else {
            return kAudioHardwareIllegalOperationError
        }
        guard let currentRate = nominalRate(device.objectID), currentRate == device.nominalRate,
              let current = physicalFormat(stream), current == device.physicalFormat,
              ProcessInfo.processInfo.systemUptime < deadline else {
            return kAudioHardwareBadDeviceError
        }
        if currentRate == plan.rate, current.rate == plan.rate, current.bitDepth == plan.bitDepth {
            return kAudioHardwareUnsupportedOperationError
        }
        var property = address(kAudioStreamPropertyPhysicalFormat, scope: kAudioObjectPropertyScopeGlobal)
        var target = plan.option.description(rate: plan.rate)
        return AudioObjectSetPropertyData(
            stream, &property, 0, nil, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &target
        )
    }

    public static func writeDisposition(_ status: OSStatus) -> WriteDisposition {
        switch status {
        case noErr: .submitted
        case kAudioHardwareNotReadyError: .transientFailure
        default: .failed
        }
    }
}
