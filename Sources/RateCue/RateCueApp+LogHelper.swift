// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform

// For an account that is not an administrator: the two ways to have formats confirmed, and the
// installation and removal of the log helper. Everything said here is in `MusicLogHelper`, so the
// menu, its alerts, the session log and the command line use one wording.
extension RateCueApp {
    /// The menu's warning line: why formats stay estimates, and the choice between the log helper
    /// and an administrator account.
    @objc func showLogAccessOptions() {
        let prompt = NSAlert()
        prompt.messageText = MusicLogHelper.optionsTitle
        prompt.informativeText = MusicLogHelper.optionsText
        prompt.addButton(withTitle: "Install Log Helper…")
        prompt.addButton(withTitle: "Open Users & Groups")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        switch prompt.runModal() {
        case .alertFirstButtonReturn: confirmLogHelperInstall()
        case .alertSecondButtonReturn:
            if let pane = URL(string: "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension") {
                NSWorkspace.shared.open(pane)
            }
        default: break
        }
    }

    /// Music Evidence → Log Helper…: what is installed, and the button that changes it.
    @objc func showLogHelper() {
        guard logHelperTask == nil else {
            alert(
                "The log helper is being changed",
                detail: "macOS is asking for an administrator's name and password. Answer that dialog first."
            )
            return
        }
        let status = MusicLogHelper.status()
        // Installed and stopped: installing it again starts it.
        let stopped = status.installed && !status.daemon.hasPrefix("running")
        let prompt = NSAlert()
        prompt.messageText = "RateCue Log Helper"
        prompt.informativeText = status.summary + "\n\n" + MusicLogHelper.aboutText
        if !status.installed || stopped {
            prompt.addButton(withTitle: stopped ? "Install Log Helper Again…" : "Install Log Helper…")
        }
        if status.installed { prompt.addButton(withTitle: "Remove Log Helper…") }
        prompt.addButton(withTitle: "Close")
        NSApp.activate()
        switch (prompt.runModal(), status.installed, stopped) {
        case (.alertFirstButtonReturn, false, _), (.alertFirstButtonReturn, true, true): confirmLogHelperInstall()
        case (.alertFirstButtonReturn, true, false), (.alertSecondButtonReturn, true, true): changeLogHelper(install: false)
        default: break
        }
    }

    /// RateCue reads through the helper and the helper's service is not running.
    var logHelperNotRunning: Bool {
        decoderFeedUsesHelper && logHelperWatch.notRunning
    }

    /// While RateCue reads through the helper, sees to it that the helper's service is still the
    /// process it was. The file is there whether or not anything writes it, so a stopped service
    /// would otherwise read as a live feed that happens to be quiet. Looking costs one signal that
    /// sends nothing; launchd is asked only when that process is gone, and then every fifteen
    /// seconds until the service runs.
    func refreshLogHelperWatch() {
        guard automation, decoderFeedUsesHelper, decoderFeedState.isRunning else {
            if logHelperWatch.daemon != nil {
                logHelperWatch = MusicLogHelper.Watch()
                logHelperAskedAt = nil
            }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard logHelperWatchTask == nil, logHelperWatch.shouldAsk(now: now, lastAsked: logHelperAskedAt) else { return }
        logHelperAskedAt = now
        logHelperWatchTask = Task { [weak self] in
            let found = await Task.detached { MusicLogHelper.daemon() }.value
            guard let self else { return }
            self.logHelperWatchTask = nil
            guard !Task.isCancelled, self.automation, self.decoderFeedUsesHelper, self.decoderFeedState.isRunning else { return }
            switch self.logHelperWatch.note(found) {
            case .none: break
            case let .stopped(why):
                self.appendLog(MusicLogHelper.stoppedLogLine(why))
                // Nothing is followed while it is down: the labels kept so far end here.
                self.decoderLabelsFollowedSince = nil
                self.updateButton()
            case let .resumed(pid):
                self.appendLog(MusicLogHelper.resumedLogLine(pid: pid))
                // A new unbroken stretch starts now.
                self.restartDecoderFeed()
                self.updateButton()
            }
        }
    }

    /// Says exactly what is added to the Mac before macOS asks for the administrator.
    private func confirmLogHelperInstall() {
        let prompt = NSAlert()
        prompt.messageText = MusicLogHelper.installTitle
        prompt.informativeText = MusicLogHelper.installText
        prompt.addButton(withTitle: "Install")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        if prompt.runModal() == .alertFirstButtonReturn { changeLogHelper(install: true) }
    }

    private func changeLogHelper(install: Bool) {
        guard logHelperTask == nil else { return }
        appendLog("Log helper: \(install ? "installation" : "removal") requested; macOS asks for an administrator.")
        logHelperTask = Task { [weak self] in
            let result = await Task.detached {
                Result { try install ? MusicLogHelper.install() : MusicLogHelper.remove() }
            }.value
            guard let self else { return }
            self.logHelperTask = nil
            switch result {
            case .success:
                let status = MusicLogHelper.status()
                self.appendLog("Log helper: \(install ? "installed" : "removed"). \(status.summary)")
                // The feed looks again for where this account can read Music's records.
                self.restartDecoderFeed()
                self.alert(
                    install ? "The log helper is installed" : "The log helper is removed",
                    detail: status.summary + (install ? " " + MusicLogHelper.afterInstallText : "")
                )
            case let .failure(error):
                let reason = error.localizedDescription
                self.appendLog("Log helper: not \(install ? "installed" : "removed"). \(reason)")
                self.alert(
                    install ? "The log helper was not installed" : "The log helper was not removed", detail: reason
                )
            }
        }
    }
}
