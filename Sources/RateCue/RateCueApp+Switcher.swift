// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import os
import RateCuePlatform
import RateCuePolicy

// The MIDI Setup Switcher itself is in RateCuePlatform, as the extensions of `SwitcherHost`. This is what the
// app does for it: the two clocks, and one guarded write made off the main actor, against Music and the device.
extension RateCueApp: SwitcherHost {
    var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var wallClock: Date { Date() }
    var decoderFeedRuns: Bool { decoderFeedState.isRunning }
    var isSwitching: Bool { midiSetupSwitchTask != nil }

    /// Runs one guarded write off the main actor.
    func run(_ work: SwitchWork, then: @escaping @MainActor (MIDISetupSwitcher.Outcome, _ wasCancelled: Bool) -> Void) {
        midiSetupSwitchTask = Task {
            let worker = Task.detached(priority: .userInitiated) {
                MIDISetupSwitcher.apply(
                    work.request,
                    candidate: work.candidate,
                    device: work.device,
                    musicPID: work.pid,
                    settings: work.settings,
                    observe: {
                        if let lastPlayback = work.lastPlayback {
                            return PlaybackSample.collectForSkipWrite(pid: work.pid, lastPlayback: lastPlayback)
                        }
                        // A write made ahead of the track change has no time for a full sample.
                        return work.candidate.source.precedesPlayback
                            ? PlaybackSample.collectForPredictedWrite(pid: work.pid, endingTrackID: work.candidate.trackID)
                            : PlaybackSample.collect(
                                pid: work.pid, automation: true, folder: nil, includeRateEstimate: true
                            )
                    },
                    stillEnabled: {
                        guard let current = try? SettingsStore().read() else { return false }
                        return work.isWanted(by: current)
                    },
                    hold: work.holdsPlayback ? .music(pid: work.pid, device: work.device, trackEnd: work.trackEnd) : nil
                )
            }
            let outcome = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            then(outcome, Task.isCancelled)
        }
    }

    func switchIsOver() { midiSetupSwitchTask = nil }

    func cancelSwitch() {
        midiSetupSwitchTask?.cancel()
        midiSetupSwitchTask = nil
    }

    func lookAgain() { audioRefresh.signal() }
}
