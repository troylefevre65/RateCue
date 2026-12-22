// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform

/// The window RateCue shows while RateCue Remote's helper has a pairing open. It is not modal: the
/// menu bar app goes on with its work behind it.
@MainActor
final class RemotePairingWindow: NSObject, NSWindowDelegate {
    private let session: RemoteHelper.PairingSession
    private let ended: (Bool) -> Void
    private let panel: NSPanel
    private var card: RemotePairingCard?
    private var paired = false
    private var finished = false

    /// `ended` is called once, when the window has closed, with whether a handset paired.
    init(session: RemoteHelper.PairingSession, ended: @escaping (Bool) -> Void) {
        self.session = session
        self.ended = ended
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: RemotePairingCard.width, height: 120),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        super.init()
        panel.title = "Pair a Handset"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        show(NSTextField(wrappingLabelWithString: "Asking the helper to open a pairing…"))
    }

    /// Starts the pairing and shows the window.
    func begin() {
        session.start { [weak self] event in
            Task { @MainActor in self?.took(event) }
        }
        panel.center()
        bringForward()
    }

    func bringForward() {
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func took(_ event: RemoteHelper.PairingEvent) {
        switch event {
        case let .opened(pairing):
            let card = RemotePairingCard(pairing)
            self.card = card
            show(card.view)
        case .paired, .closed, .failed:
            if case .paired = event { paired = true }
            finished = true
            if let card {
                card.show(event)
            } else {
                // The helper refused before it opened anything.
                show(NSTextField(wrappingLabelWithString: RemotePairingCard.statusText(for: event) ?? ""))
            }
        }
    }

    /// Puts `content` in the window above its one button, and sizes the window to fit.
    private func show(_ content: NSView) {
        let close = NSButton(title: "Close", target: self, action: #selector(closeWindow))
        close.keyEquivalent = "\r"
        let stack = NSStackView(views: [content, close])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: content is NSStackView ? 0 : 16, left: 16, bottom: 16, right: 16)
        (content as? NSTextField)?.preferredMaxLayoutWidth = RemotePairingCard.width - 32
        panel.contentView = stack
        panel.setContentSize(stack.fittingSize)
    }

    @objc private func closeWindow() {
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        // A pairing that is still open stays open in the helper for the rest of its two minutes.
        if !finished { session.cancel() }
        // Told after the window has finished closing: the one told lets go of this object, and of
        // the window with it.
        Task { @MainActor in self.ended(self.paired) }
    }
}
