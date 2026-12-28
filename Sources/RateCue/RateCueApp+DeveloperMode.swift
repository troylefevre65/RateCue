// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform
import RateCuePolicy

// Developer Mode: the StreamWatch collector and agent, the agent's models, and the status the
// Developer menu shows.
extension RateCueApp {
    @objc func toggleDeveloperMode() {
        updatePreference(.developerMode(!settings.developerMode))
    }

    @objc func toggleDeveloperCollector() {
        controlDeveloper(service: .collector, command: developerStatus?.collector.running == true ? .stop : .start)
    }

    @objc func restartDeveloperCollector() {
        controlDeveloper(service: .collector, command: .restart)
    }

    @objc func toggleDeveloperAgent() {
        controlDeveloper(service: .agent, command: developerStatus?.agent.running == true ? .stop : .start)
    }

    @objc func restartDeveloperAgent() {
        controlDeveloper(service: .agent, command: .restart)
    }

    @objc func checkDeveloperModel() {
        refreshDeveloperStatus(check: .full, announce: .model)
    }

    @objc func refreshDeveloperStatusNow() {
        refreshDeveloperStatus(check: .full, announce: .status)
    }

    func agentModelMenu() -> NSMenu {
        let models = NSMenu(title: "Agent Model")
        let state = developerModels
        let profiles = state?.profiles ?? []
        if profiles.isEmpty {
            append(state == nil ? "Reading saved models…" : "No saved models", line: .savedModels, to: models)
        }
        for profile in profiles {
            let place = profile.reach == .internet ? "hosted, \(profile.host ?? "internet")" : profile.reach.label
            let title = profile.name == profile.model ? profile.name : "\(profile.name): \(profile.model)"
            let row = append("\(title) (\(place))", action: #selector(selectDeveloperModel(_:)), to: models)
            row.representedObject = profile.id
            row.state = profile.id == state?.activeID ? .on : .off
        }
        models.addItem(.separator())
        append("Add Model…", action: #selector(addDeveloperModel), to: models)
        guard !profiles.isEmpty else { return models }
        let edit = NSMenu(title: "Edit Model")
        let remove = NSMenu(title: "Remove Model")
        for profile in profiles {
            append("\(profile.name)…", action: #selector(editDeveloperModel(_:)), to: edit)
                .representedObject = profile.id
            // The model in use is removed by selecting another one first.
            if profile.id != state?.activeID {
                append("\(profile.name)…", action: #selector(removeDeveloperModel(_:)), to: remove)
                    .representedObject = profile.id
            }
        }
        append("Edit Model", line: .editModel, to: models).submenu = edit
        if remove.numberOfItems > 0 { append("Remove Model", line: .removeModel, to: models).submenu = remove }
        return models
    }

    private func developerModel(_ sender: NSMenuItem) -> ModelProfile? {
        guard settings.developerMode, let id = sender.representedObject as? String else { return nil }
        return developerModels?.profiles.first { $0.id == id }
    }

    @objc private func selectDeveloperModel(_ sender: NSMenuItem) {
        guard let profile = developerModel(sender) else { return }
        guard profile.id != developerModels?.activeID else {
            // Choosing the model already in use checks its endpoint.
            refreshDeveloperStatus(check: .full, announce: .model)
            return
        }
        useDeveloperModel(profile)
    }

    /// Points the agent at a model and restarts it. A hosted model is confirmed first, every time.
    private func useDeveloperModel(_ profile: ModelProfile) {
        guard settings.developerMode else { return }
        if profile.reach == .internet {
            let prompt = NSAlert()
            prompt.messageText = "Use a hosted model for the StreamWatch agent?"
            prompt.informativeText = profile.hostedNotice(
                agentVerified: developerModelStore.agentSupport() == .supported
            )
            prompt.addButton(withTitle: "Use Hosted Model")
            prompt.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard prompt.runModal() == .alertFirstButtonReturn else { return }
        }
        Task.detached { [developerController, developerModelStore] in
            let outcome = Result { () -> (StreamWatchDeveloper.Snapshot, Bool) in
                try developerModelStore.activate(id: profile.id)
                // The agent reads its settings when it starts. One that was stopped stays stopped.
                let running = developerController.snapshot(checkLLM: false).agent.running
                if running { _ = try developerController.control(service: .agent, command: .restart) }
                return (developerController.snapshot(check: .full), running)
            }
            let models = developerModelStore.state()
            Task { @MainActor in
                self.developerModels = models
                switch outcome {
                case let .success((snapshot, restarted)):
                    self.developerStatus = snapshot
                    self.lastModelCheck = snapshot.llm
                    self.appendLog(
                        "StreamWatch agent model: \(snapshot.llm.statusText)"
                            + (restarted ? "; agent restarted" : "; the agent is stopped and will use it when started")
                    )
                case let .failure(error):
                    self.alert("Could not switch the agent's model", detail: error.localizedDescription)
                }
                self.updateButton()
            }
        }
    }

    @objc private func addDeveloperModel() {
        presentModelEditor(existing: nil)
    }

    @objc private func editDeveloperModel(_ sender: NSMenuItem) {
        guard let profile = developerModel(sender) else { return }
        presentModelEditor(existing: profile)
    }

    private func presentModelEditor(existing: ModelProfile?) {
        guard settings.developerMode else { return }
        let state = developerModels
        let editor = ModelEditor(
            existing: existing,
            hasSavedKey: existing.map { state?.keyed.contains($0.id) == true } ?? false,
            isActive: existing != nil && existing?.id == state?.activeID,
            store: developerModelStore
        )
        NSApp.activate()
        while let outcome = editor.run() {
            do {
                try developerModelStore.save(outcome.profile, key: outcome.key)
            } catch {
                editor.show(error: error.localizedDescription)
                continue
            }
            developerModels = developerModelStore.state()
            updateButton()
            if outcome.use { useDeveloperModel(outcome.profile) }
            return
        }
    }

    @objc private func removeDeveloperModel(_ sender: NSMenuItem) {
        guard let profile = developerModel(sender) else { return }
        let prompt = NSAlert()
        prompt.messageText = "Remove \(profile.name)?"
        prompt.informativeText = "Its endpoint, model name and any saved API key are deleted from this Mac."
        prompt.addButton(withTitle: "Remove")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        do {
            try developerModelStore.remove(id: profile.id)
        } catch {
            alert("Could not remove the model", detail: error.localizedDescription)
        }
        developerModels = developerModelStore.state()
        updateButton()
    }

    @objc func openDeveloperReport() {
        guard settings.developerMode else { return }
        if !NSWorkspace.shared.open(developerController.reportURL) {
            alert("StreamWatch report unavailable", detail: "The report file has not been created yet.")
        }
    }

    @objc func openDeveloperMasters() {
        guard settings.developerMode else { return }
        let page = developerController.masters()
        if !page.available || !NSWorkspace.shared.open(URL(fileURLWithPath: page.path)) {
            alert("The page of the week's masters is not there yet", detail: StreamWatchDeveloper.noMastersYet)
        }
    }

    @objc func copyDeveloperStatus() {
        guard settings.developerMode else { return }
        let value = developerStatus
            ?? developerController.snapshot(checkLLM: false)
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else {
            alert("Could not read StreamWatch status", detail: "The developer status could not be encoded.")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func controlDeveloper(service: StreamWatchDeveloper.Service, command: StreamWatchDeveloper.Control) {
        guard settings.developerMode else { return }
        Task.detached { [developerController] in
            let outcome = Result { try developerController.control(service: service, command: command) }
            Task { @MainActor in
                switch outcome {
                case let .success(snapshot):
                    self.developerStatus = snapshot
                    self.appendLog(snapshot.controlLogLine(service: service, command: command))
                    self.updateButton()
                case let .failure(error):
                    self.appendLog("StreamWatch \(service.rawValue): \(command.rawValue) failed")
                    self.alert("StreamWatch control failed", detail: error.localizedDescription)
                }
            }
        }
    }

    /// Reads the StreamWatch status. `announce` is what the person asked to be told: the read is then a
    /// full one, and its result is shown when it ends.
    func refreshDeveloperStatus(
        check: StreamWatchDeveloper.ModelCheck, announce: DeveloperAnnouncement? = nil
    ) {
        guard settings.developerMode else { return }
        if let announce { developerAnnouncement = announce }
        guard developerStatusTask == nil else {
            // A read is under way, and it may not ask a hosted endpoint. The check asked for follows it.
            if announce != nil { developerFullCheckWanted = true }
            return
        }
        lastDeveloperRefreshAt = ProcessInfo.processInfo.systemUptime
        developerStatusTask = Task.detached { [developerController, developerModelStore, lastModelCheck] in
            let snapshot = developerController.snapshot(check: check, carrying: lastModelCheck)
            // The first look saves the agent's present settings as a model, so switching away loses nothing.
            _ = try? developerModelStore.adoptCurrentConfiguration()
            let models = developerModelStore.state()
            Task { @MainActor in
                self.developerStatus = snapshot
                if snapshot.llm.checked { self.lastModelCheck = snapshot.llm }
                self.developerModels = models
                self.developerStatusTask = nil
                self.updateButton()
                guard self.settings.developerMode else { return }
                if self.developerFullCheckWanted {
                    self.developerFullCheckWanted = false
                    self.refreshDeveloperStatus(check: .full)
                    return
                }
                guard check == .full, let announcement = self.developerAnnouncement else { return }
                self.developerAnnouncement = nil
                self.announce(announcement, snapshot)
            }
        }
    }

    /// Tells the person what the check they asked for found, and leaves it in the session log.
    private func announce(_ announcement: DeveloperAnnouncement, _ snapshot: StreamWatchDeveloper.Snapshot) {
        switch announcement {
        case .model:
            let notice = snapshot.llm.checkNotice
            appendLog("Model endpoint checked: \(snapshot.llm.statusText)")
            alert(notice.title, detail: notice.detail)
        case .status:
            appendLog("StreamWatch status read: \(snapshot.statusLines.joined(separator: "; "))")
            alert("StreamWatch status", detail: snapshot.statusLines.joined(separator: "\n"))
        }
    }
}
