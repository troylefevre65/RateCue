// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform

/// Tells the app that the helper's submenu is about to open.
@MainActor
final class RemoteMenuOpening: NSObject, NSMenuDelegate {
    private let opening: () -> Void

    init(_ opening: @escaping () -> Void) {
        self.opening = opening
    }

    func menuWillOpen(_ menu: NSMenu) {
        opening()
    }
}

// RateCue Remote's helper in the menu: how it stands, its handsets, pairing one, and starting and
// stopping it. The helper is a program of its own, and the menu has nothing of it unless its app is
// on this Mac.
extension RateCueApp {
    /// Adds the helper's submenu to the menu being built, with the rows last read. The helper is asked
    /// when the submenu opens, and not here: asked for its handsets, it looks at Music, as it does for
    /// a handset that connects, and RateCue's menu is opened far more often than this part of it.
    func appendRemoteHelperMenu() {
        guard remoteHelper.isInstalled else {
            remoteMenu = nil
            remoteStatus = nil
            return
        }
        let remote = NSMenu(title: "RateCue Remote")
        remote.delegate = remoteMenuOpening
        fillRemoteHelperMenu(remote)
        remoteMenu = remote
        append("RateCue Remote", line: .remote).submenu = remote
    }

    func fillRemoteHelperMenu(_ remote: NSMenu) {
        remote.removeAllItems()
        guard let snapshot = remoteStatus else {
            append("Asking the helper…", line: .remoteChecking, to: remote)
            return
        }
        for line in snapshot.statusLines { append(line, line: .remoteStatus, to: remote) }
        let handsets = snapshot.handsets ?? []
        for handset in handsets { append(handset.menuTitle, line: .remoteHandset, to: remote) }
        if let note = snapshot.managementNote { append(note, line: .remoteNotManaged, to: remote) }
        if let problem = snapshot.problem { append(problem, line: .remoteProblem, to: remote) }
        remote.addItem(.separator())
        append(
            remotePairingWindow == nil ? "Pair a Handset…" : "Pairing a Handset…",
            action: #selector(pairRemoteHandset), enabled: snapshot.canPair, to: remote
        )
        if !handsets.isEmpty {
            let remove = NSMenu(title: "Remove Handset")
            for handset in handsets {
                append(
                    "\(handset.name.isEmpty ? handset.id : handset.name)…",
                    action: #selector(removeRemoteHandset(_:)), to: remove
                ).representedObject = handset.id
            }
            append("Remove Handset", line: .removeHandset, to: remote).submenu = remove
        }
        remote.addItem(.separator())
        append(
            snapshot.running ? "Stop Helper" : "Start Helper",
            action: #selector(toggleRemoteHelper), enabled: snapshot.agentInstalled, to: remote
        )
        append(
            "Restart Helper", action: #selector(restartRemoteHelper),
            enabled: snapshot.agentInstalled && snapshot.running, to: remote
        )
    }

    /// Asks the helper how it stands, off the main thread, and fills the submenu in again.
    func refreshRemoteHelper() {
        guard remoteStatusTask == nil else { return }
        remoteStatusTask = Task.detached { [remoteHelper] in
            let snapshot = remoteHelper.snapshot()
            Task { @MainActor in
                self.remoteStatusTask = nil
                self.showRemoteHelper(snapshot)
            }
        }
    }

    /// Keeps what the helper said, and fills the submenu in again when that differs from what it
    /// shows. An open submenu whose rows are still right is left alone, so that nothing moves under
    /// the pointer.
    private func showRemoteHelper(_ snapshot: RemoteHelper.Snapshot) {
        let changed = snapshot != remoteStatus
        remoteStatus = snapshot
        if changed, let remoteMenu { fillRemoteHelperMenu(remoteMenu) }
    }

    @objc func toggleRemoteHelper() {
        controlRemoteHelper(remoteStatus?.running == true ? .stop : .start)
    }

    @objc func restartRemoteHelper() {
        controlRemoteHelper(.restart)
    }

    private func controlRemoteHelper(_ command: RemoteHelper.Control) {
        Task.detached { [remoteHelper] in
            let outcome = Result { try remoteHelper.control(command) }
            Task { @MainActor in
                switch outcome {
                case let .success(snapshot):
                    self.showRemoteHelper(snapshot)
                    self.appendLog(snapshot.controlLogLine(command))
                case let .failure(error):
                    self.appendLog("RateCue Remote helper: \(command.rawValue) failed")
                    self.alert("The helper could not be \(Self.done(command))", detail: error.localizedDescription)
                }
            }
        }
    }

    private static func done(_ command: RemoteHelper.Control) -> String {
        switch command {
        case .start: "started"
        case .stop: "stopped"
        case .restart: "restarted"
        }
    }

    @objc func removeRemoteHandset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        let name = remoteStatus?.handsets?.first { $0.id == id }?.name ?? ""
        let prompt = NSAlert()
        prompt.messageText = "Remove \(name.isEmpty ? "this handset" : name)?"
        prompt.informativeText = "It can no longer control Music on this Mac until it is paired again."
        prompt.addButton(withTitle: "Remove")
        prompt.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        Task.detached { [remoteHelper] in
            let outcome = Result { try remoteHelper.forget(id: id) }
            let snapshot = remoteHelper.snapshot()
            Task { @MainActor in
                self.showRemoteHelper(snapshot)
                switch outcome {
                case .success:
                    self.appendLog("RateCue Remote helper: a handset was removed")
                case let .failure(error):
                    self.alert("The handset could not be removed", detail: error.localizedDescription)
                }
            }
        }
    }

    /// Has the helper open a pairing and shows it in a window of its own, which stays until it is closed.
    @objc func pairRemoteHandset() {
        if let remotePairingWindow {
            remotePairingWindow.bringForward()
            return
        }
        // The helper is asked once more before anything opens: the menu's rows are as old as the menu.
        Task.detached { [remoteHelper] in
            let outcome = Result { try remoteHelper.pairing() }
            Task { @MainActor in
                switch outcome {
                case let .success(session): self.showPairing(session)
                case let .failure(error):
                    self.alert("A pairing could not be opened", detail: error.localizedDescription)
                    self.refreshRemoteHelper()
                }
            }
        }
    }

    private func showPairing(_ session: RemoteHelper.PairingSession) {
        guard remotePairingWindow == nil else { return }
        let window = RemotePairingWindow(session: session) { [weak self] paired in
            guard let self else { return }
            self.remotePairingWindow = nil
            if paired { self.appendLog("RateCue Remote helper: a handset was paired") }
            self.refreshRemoteHelper()
        }
        remotePairingWindow = window
        window.begin()
    }
}
