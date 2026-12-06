// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform
import RateCuePolicy

// The check for a newer release: the one asked for from the menu and the daily one.
extension RateCueApp {
    @objc func checkForUpdates() {
        Task { [weak self] in await self?.runUpdateCheck(announce: true) }
    }

    @objc func showAvailableUpdate() {
        guard let updateOutcome else { return }
        show(UpdateCheck.notice(for: .success(updateOutcome)))
    }

    /// Asks GitHub for the releases. A check the listener asked for reports whatever comes back. The daily
    /// one only adds a line to the menu when there is a newer release.
    private func runUpdateCheck(announce: Bool) async {
        if announce { updateCheckAnnounces = true }
        guard !updateCheckInFlight else { return }
        updateCheckInFlight = true
        let version = (try? AppInformation().version) ?? ""
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<Result<UpdateCheck.Outcome, UpdateCheck.Failure>, Never>) in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: UpdateCheck.run(currentVersion: version))
            }
        }
        updateCheckInFlight = false
        appendLog(UpdateCheck.summary(of: result))
        switch result {
        case let .success(outcome):
            updateOutcome = outcome
            updateCheckFailedAt = nil
            defaults.set(Date().timeIntervalSince1970, forKey: "updateCheckedAt")
        case .failure:
            updateCheckFailedAt = Date()
        }
        guard updateCheckAnnounces else { return }
        updateCheckAnnounces = false
        show(UpdateCheck.notice(for: result))
    }

    /// When GitHub last answered a check, by hand or automatic. It is kept across launches.
    private var updateAnsweredAt: Date? {
        let answered = defaults.double(forKey: "updateCheckedAt")
        return answered > 0 ? Date(timeIntervalSince1970: answered) : nil
    }

    private func show(_ notice: UpdateNotice) {
        let prompt = NSAlert()
        prompt.messageText = notice.title
        prompt.informativeText = notice.detail
        let pageButton: NSApplication.ModalResponse = notice.offersDownload ? .alertFirstButtonReturn : .alertSecondButtonReturn
        if notice.offersDownload {
            prompt.addButton(withTitle: notice.pageButton)
            prompt.addButton(withTitle: "Not Now")
        } else {
            prompt.addButton(withTitle: "OK")
            prompt.addButton(withTitle: notice.pageButton)
        }
        NSApp.activate()
        guard prompt.runModal() == pageButton else { return }
        if !NSWorkspace.shared.open(notice.page) {
            alert("The page could not be opened", detail: notice.page.absoluteString)
        }
    }

    /// Starts or stops the daily check to match the option. A check made by hand counts as that day's.
    func scheduleAutomaticUpdateCheck() {
        automaticUpdateTask?.cancel()
        automaticUpdateTask = nil
        guard settings.automaticUpdateCheck else { return }
        automaticUpdateTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let delay = UpdateCheck.automaticDelay(
                    lastAnswered: self.updateAnsweredAt, lastFailed: self.updateCheckFailedAt, now: Date()
                )
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                // A check made by hand while this one waited puts it off.
                guard UpdateCheck.automaticCheckIsDue(
                    lastAnswered: self.updateAnsweredAt, lastFailed: self.updateCheckFailedAt, now: Date()
                ) else { continue }
                await self.runUpdateCheck(announce: false)
            }
        }
    }

    @objc func toggleAutomaticUpdateCheck() {
        guard !settings.automaticUpdateCheck else {
            updatePreference(.automaticUpdateCheck(false))
            return
        }
        let prompt = NSAlert()
        prompt.messageText = "Check for updates automatically?"
        prompt.informativeText = """
            Once a day, RateCue will ask GitHub for the list of its releases and add a line to this menu when there is a newer one. It downloads and installs nothing.

            The request shows GitHub this Mac's network address, as any visit to a website does, and the version of RateCue you have. It carries nothing about you, your library or what you play. With this option off, RateCue contacts GitHub only when you choose Check for Updates.
            """
        prompt.addButton(withTitle: "Check Automatically")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        updatePreference(.automaticUpdateCheck(true))
    }
}
