// SPDX-License-Identifier: GPL-3.0-only
import CoreAudio
import Foundation

struct AudioListenerKey: Hashable {
    let object: AudioObjectID
    let selector: AudioObjectPropertySelector
    let scope: AudioObjectPropertyScope

    init(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        self.object = object
        self.selector = selector
        self.scope = scope
    }

    var address: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
}

@MainActor
public final class AudioChangeMonitor {
    struct Driver {
        let musicProcesses: (pid_t) -> [AudioObjectID]?
        let add: (AudioListenerKey, @escaping AudioObjectPropertyListenerBlock) -> OSStatus
        let remove: (AudioListenerKey, @escaping AudioObjectPropertyListenerBlock) -> OSStatus

        @MainActor static let system = Driver(
            musicProcesses: AudioHardware.musicProcessObjects,
            add: { key, block in
                var address = key.address
                return AudioObjectAddPropertyListenerBlock(key.object, &address, .main, block)
            },
            remove: { key, block in
                var address = key.address
                return AudioObjectRemovePropertyListenerBlock(key.object, &address, .main, block)
            }
        )
    }

    private let driver: Driver
    private let onChange: @MainActor () -> Void
    private let onError: @MainActor (String) -> Void
    private var listeners: [AudioListenerKey: AudioObjectPropertyListenerBlock] = [:]
    private var failures: [AudioListenerKey: OSStatus] = [:]
    private var processEnumerationFailed = false
    private var started = false

    public convenience init(onChange: @escaping @MainActor () -> Void, onError: @escaping @MainActor (String) -> Void) {
        self.init(driver: .system, onChange: onChange, onError: onError)
    }

    init(driver: Driver, onChange: @escaping @MainActor () -> Void, onError: @escaping @MainActor (String) -> Void) {
        self.driver = driver
        self.onChange = onChange
        self.onError = onError
    }

    public func start() {
        guard !started else { return }
        started = true
        update(preferred: nil, musicPID: nil)
    }

    public func update(preferred: OutputDevice?, musicPID: pid_t?) {
        guard started else { return }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var desired: Set<AudioListenerKey> = [
            AudioListenerKey(system, kAudioHardwarePropertyDevices),
            AudioListenerKey(system, kAudioHardwarePropertyDefaultOutputDevice),
            AudioListenerKey(system, kAudioHardwarePropertyProcessObjectList)
        ]
        if let preferred {
            desired.insert(AudioListenerKey(preferred.objectID, kAudioDevicePropertyNominalSampleRate))
            desired.insert(AudioListenerKey(preferred.objectID, kAudioDevicePropertyDeviceIsAlive))
            desired.insert(AudioListenerKey(preferred.objectID, kAudioDevicePropertyAvailableNominalSampleRates))
        }
        if let musicPID {
            if let processes = driver.musicProcesses(musicPID) {
                processEnumerationFailed = false
                for process in processes {
                    desired.insert(AudioListenerKey(process, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput))
                    desired.insert(AudioListenerKey(process, kAudioProcessPropertyIsRunningOutput))
                }
            } else {
                if !processEnumerationFailed {
                    onError("Unable to observe Music output changes; periodic monitoring continues.")
                    processEnumerationFailed = true
                }
                // Keep existing process listeners until enumeration succeeds or Music exits.
                desired.formUnion(listeners.keys.filter {
                    $0.selector == kAudioProcessPropertyDevices || $0.selector == kAudioProcessPropertyIsRunningOutput
                })
            }
        }
        reconcile(desired)
    }

    public func stop() {
        guard started else { return }
        started = false
        reconcile([])
        failures.removeAll()
        processEnumerationFailed = false
    }

    private func reconcile(_ desired: Set<AudioListenerKey>) {
        for key in listeners.keys.filter({ !desired.contains($0) }) {
            guard let block = listeners.removeValue(forKey: key) else { continue }
            let status = driver.remove(key, block)
            if status != noErr && status != kAudioHardwareBadObjectError {
                onError("Could not remove a Core Audio listener (status \(status)).")
            }
        }
        failures = failures.filter { desired.contains($0.key) }
        for key in desired where listeners[key] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.started, self.listeners[key] != nil else { return }
                    self.onChange()
                }
            }
            let status = driver.add(key, block)
            if status == noErr {
                listeners[key] = block
                failures.removeValue(forKey: key)
            } else {
                if failures[key] != status {
                    onError("Core Audio change listener unavailable (status \(status)); periodic monitoring continues.")
                }
                failures[key] = status
            }
        }
    }
}

/// What ends the wait between two looks at Music, and what spoils a look that is under way.
///
/// A look takes a tenth of a second or more, off the main actor, and two kinds of thing can happen
/// meanwhile. Something the look reads can change: the audio device, the route, a setting, or the
/// device's format after a write. What was read may then not belong together, and the look is
/// thrown away: `signal()`. Or Music can log a record that says a track is starting: `nudge()`.
/// The look under way may show the moment before that record, or the track it is about. Either is
/// what Music showed when it was asked, so the look stands, and the next one follows it at once.
@MainActor
public final class AudioRefreshGate {
    /// Counts every request to look again. The app's loop waits on it.
    public private(set) var version: UInt64 = 0
    /// Counts the requests that spoil a look under way. A look is thrown away when this has
    /// changed since it began.
    public private(set) var spoilCount: UInt64 = 0
    private var sleeper: Task<Void, Never>?

    public init() {}

    /// Ends the wait and spoils a look under way.
    public func signal() {
        spoilCount &+= 1
        nudge()
    }

    /// Ends the wait. A look under way stands.
    public func nudge() {
        version &+= 1
        sleeper?.cancel()
    }

    /// `exact` asks the system not to let the timer run late, for a wait that ends at a moment that matters.
    public func wait(since version: UInt64, milliseconds: Int, exact: Bool = false) async {
        guard version == self.version, !Task.isCancelled else { return }
        let task = Task {
            _ = try? await Task.sleep(for: .milliseconds(milliseconds), tolerance: exact ? .zero : nil)
        }
        sleeper = task
        await task.value
        sleeper = nil
    }

    public func stop() {
        sleeper?.cancel()
    }
}
