// SPDX-License-Identifier: GPL-3.0-only
@testable import RateCuePlatform
import CoreAudio
import AppKit
import Foundation
import Testing

@MainActor
private final class FakeAudioListeners {
    var blocks: [AudioListenerKey: AudioObjectPropertyListenerBlock] = [:]
    var additions: [AudioListenerKey] = []
    var removals: [AudioListenerKey] = []
    var failed: Set<AudioListenerKey> = []
    var processes: [AudioObjectID]? = [101]

    var driver: AudioChangeMonitor.Driver {
        AudioChangeMonitor.Driver(
            musicProcesses: { _ in self.processes },
            add: { key, block in
                self.additions.append(key)
                guard !self.failed.contains(key) else { return kAudioHardwareUnspecifiedError }
                self.blocks[key] = block
                return noErr
            },
            remove: { key, _ in
                self.removals.append(key)
                self.blocks.removeValue(forKey: key)
                return noErr
            }
        )
    }
}

@MainActor
struct AudioChangeMonitorTests {
    private func device(_ id: AudioObjectID) -> OutputDevice {
        OutputDevice(objectID: id, uid: "device-\(id)", name: "Test", transport: 0,
                     nominalRate: 44_100, availableRates: [44_100...44_100], isRateSettable: true)
    }

    @Test func subscribesAndReconcilesDevicesAndMusicProcesses() async throws {
        let backend = FakeAudioListeners()
        var wakes = 0
        var errors: [String] = []
        let observer = AudioChangeMonitor(driver: backend.driver, onChange: { wakes += 1 }, onError: { errors.append($0) })
        observer.start()
        observer.update(preferred: device(21), musicPID: 42)
        let rate = AudioListenerKey(21, kAudioDevicePropertyNominalSampleRate)
        let route = AudioListenerKey(101, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
        #expect(backend.blocks[rate] != nil)
        #expect(backend.blocks[route] != nil)
        let callback = try #require(backend.blocks[rate])
        var address = rate.address
        withUnsafePointer(to: &address) { callback(1, $0) }
        await Task.yield()
        #expect(wakes == 1)

        let originalCount = backend.additions.count
        observer.update(preferred: device(21), musicPID: 42)
        #expect(backend.additions.count == originalCount)
        backend.processes = [102]
        observer.update(preferred: device(22), musicPID: 42)
        #expect(backend.blocks[rate] == nil)
        #expect(backend.blocks[route] == nil)
        #expect(backend.blocks[AudioListenerKey(22, kAudioDevicePropertyNominalSampleRate)] != nil)
        #expect(backend.blocks[AudioListenerKey(102, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)] != nil)
        withUnsafePointer(to: &address) { callback(1, $0) }
        await Task.yield()
        #expect(wakes == 1)
        observer.stop()
        #expect(backend.blocks.isEmpty)
        #expect(errors.isEmpty)
    }

    @Test func reportsFailedListenersOnceAndRetriesOnNextRefresh() {
        let backend = FakeAudioListeners()
        let key = AudioListenerKey(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
        backend.failed = [key]
        var errors: [String] = []
        let observer = AudioChangeMonitor(driver: backend.driver, onChange: {}, onError: { errors.append($0) })
        observer.start()
        observer.update(preferred: nil, musicPID: nil)
        #expect(errors.count == 1)
        #expect(backend.blocks[key] == nil)
        backend.failed.remove(key)
        observer.update(preferred: nil, musicPID: nil)
        #expect(backend.blocks[key] != nil)
        observer.stop()
        #expect(backend.blocks.isEmpty)
    }

    @Test func processEnumerationFailurePreservesExistingListenersUntilRecovery() {
        let backend = FakeAudioListeners()
        var errors: [String] = []
        let observer = AudioChangeMonitor(driver: backend.driver, onChange: {}, onError: { errors.append($0) })
        let route = AudioListenerKey(101, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
        observer.start()
        observer.update(preferred: nil, musicPID: 42)
        backend.processes = nil
        observer.update(preferred: nil, musicPID: 42)
        observer.update(preferred: nil, musicPID: 42)
        #expect(backend.blocks[route] != nil)
        #expect(errors.count == 1)
        backend.processes = []
        observer.update(preferred: nil, musicPID: 42)
        #expect(backend.blocks[route] == nil)
        observer.stop()
    }

    @Test func registersAndRemovesSystemListenersWithoutChangingAudio() {
        var errors: [String] = []
        let observer = AudioChangeMonitor(onChange: {}, onError: { errors.append($0) })
        observer.start()
        if let preferred = AudioHardware.outputs()?.first {
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: PlaybackSample.musicBundleID).first?.processIdentifier
            observer.update(preferred: preferred, musicPID: pid)
        }
        observer.stop()
        #expect(errors.isEmpty)
    }

    @Test func refreshGateDoesNotLoseChangesDuringSampling() async {
        // A wait lasts 30 seconds when a change is lost, so a 10-second limit tells the two cases apart.
        // The limit is generous because every suite shares the main actor: on a busy runner the wake-up
        // has arrived more than a second after the change.
        let timeoutMilliseconds = 30_000
        let limit = Duration.seconds(10)
        let gate = AudioRefreshGate()
        let version = gate.version
        gate.signal()
        let start = ContinuousClock.now
        await gate.wait(since: version, milliseconds: timeoutMilliseconds)
        #expect(start.duration(to: .now) < limit)

        let waiter = Task { @MainActor in
            let start = ContinuousClock.now
            await gate.wait(since: gate.version, milliseconds: timeoutMilliseconds)
            return start.duration(to: .now)
        }
        await Task.yield()
        gate.signal()
        let duration = await waiter.value
        #expect(duration < limit)
        gate.stop()
    }

    @Test func aRecordFromMusicEndsTheWaitAndLeavesTheLookUnderWayStanding() async {
        // As traced on Dec 11, 2026: a skip at 8:39:37.058 AM. The look that began 3 ms later was in
        // hand at 182 ms and the next at 437 ms, and both were thrown away, because Music logged the
        // command twice and then the start of the new item while each was under way. The third was
        // used at 551 ms. A record from Music's log asks for another look. It does not spoil the one
        // under way, which has what Music showed when it was asked.
        let timeoutMilliseconds = 30_000
        let limit = Duration.seconds(10)
        let gate = AudioRefreshGate()
        // A look notes both counts as it begins.
        let version = gate.version
        let spoilCount = gate.spoilCount

        gate.nudge()
        #expect(gate.spoilCount == spoilCount)
        #expect(gate.version != version)
        // The wait that follows the look ends at once: the next look is not put off.
        var start = ContinuousClock.now
        await gate.wait(since: version, milliseconds: timeoutMilliseconds)
        #expect(start.duration(to: .now) < limit)

        // A nudge ends a wait that is already under way, as a signal does.
        let waiter = Task { @MainActor in
            let start = ContinuousClock.now
            await gate.wait(since: gate.version, milliseconds: timeoutMilliseconds)
            return start.duration(to: .now)
        }
        await Task.yield()
        gate.nudge()
        #expect(await waiter.value < limit)
        #expect(gate.spoilCount == spoilCount)

        // A change of what the look reads, such as the audio device, spoils it and ends the wait too.
        let before = gate.version
        gate.signal()
        #expect(gate.spoilCount != spoilCount)
        #expect(gate.version != before)
        start = ContinuousClock.now
        await gate.wait(since: before, milliseconds: timeoutMilliseconds)
        #expect(start.duration(to: .now) < limit)
        gate.stop()
    }
}
