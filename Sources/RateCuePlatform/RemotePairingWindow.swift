// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// The window RateCue shows while RateCue Remote's helper has a pairing open. It is not modal: the
/// menu bar app goes on with its work behind it.
@MainActor
public final class RemotePairingWindow: NSObject, NSWindowDelegate {
    private let open: @Sendable () throws -> RemoteHelper.PairingSession
    private let toFront: (NSPanel) -> Void
    private let paired: () -> Void
    private let ended: () -> Void
    let panel: NSPanel
    private var session: RemoteHelper.PairingSession?
    private var card: RemotePairingCard?
    private var closed = false

    /// Whether a pairing is open, or the helper is being asked for one. The window stays after that,
    /// with how the pairing ended.
    public private(set) var isPairing = false

    /// `open` has the helper open a pairing. It waits for the helper, so it is called off the main
    /// thread. `paired` is called for each handset that pairs, and `ended` once, when the window has closed.
    public convenience init(
        open: @escaping @Sendable () throws -> RemoteHelper.PairingSession,
        paired: @escaping () -> Void, ended: @escaping () -> Void
    ) {
        self.init(open: open, toFront: Self.bringToFront, paired: paired, ended: ended)
    }

    /// The tests give a `toFront` of their own, and show nothing on the screen.
    init(
        open: @escaping @Sendable () throws -> RemoteHelper.PairingSession,
        toFront: @escaping (NSPanel) -> Void,
        paired: @escaping () -> Void, ended: @escaping () -> Void
    ) {
        self.open = open
        self.toFront = toFront
        self.paired = paired
        self.ended = ended
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: RemotePairingCard.width, height: 120),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        super.init()
        panel.title = "Pair a Handset"
        panel.isReleasedWhenClosed = false
        // A panel leaves the screen while its app is in the background, and that is where a menu bar app
        // mostly is. This one stays: its code is for a person with a handset in the hand.
        panel.hidesOnDeactivate = false
        panel.delegate = self
    }

    /// Shows the window, and then has the helper open a pairing. It is called in the click on the menu,
    /// and it is in this order for the sake of that click: macOS lets a menu bar app come to the front
    /// in it, and leaves the app in the background once it has waited for something first.
    ///
    /// Called again, it brings the window forward, and opens the next pairing once the last one has ended.
    public func begin() {
        guard !isPairing else { return toFront(panel) }
        isPairing = true
        card = nil
        say("Asking the helper to open a pairing…")
        panel.center()
        toFront(panel)
        Task.detached { [open] in
            let answer = Result { try open() }
            await self.follow(answer)
        }
    }

    private static func bringToFront(_ panel: NSPanel) {
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        // Before the other apps' windows also when macOS leaves RateCue in the background.
        panel.orderFrontRegardless()
    }

    private func follow(_ answer: Result<RemoteHelper.PairingSession, any Error>) {
        // Closed before the helper answered: no pairing is opened that nobody sees.
        guard !closed else { return }
        switch answer {
        case let .success(session):
            self.session = session
            session.start { [weak self] event in
                Task { @MainActor in self?.took(event) }
            }
        case let .failure(error):
            took(.failed(error.localizedDescription))
        }
    }

    private func took(_ event: RemoteHelper.PairingEvent) {
        switch event {
        case let .opened(pairing):
            let card = RemotePairingCard(pairing)
            self.card = card
            show(card.view)
            // The window was centered for one line of text, a moment ago.
            panel.center()
        case .paired, .closed, .failed:
            isPairing = false
            if let card {
                card.show(event)
                show(card.view)
            } else {
                // The helper refused before it opened anything.
                say(RemotePairingCard.statusText(for: event) ?? "")
            }
            if case .paired = event { paired() }
        }
    }

    private func say(_ sentence: String) {
        show(RemotePairingCard.page([RemotePairingCard.text(sentence)]))
    }

    /// Puts `content` in the window above its one button, and sizes the window to fit.
    private func show(_ content: NSView) {
        let close = NSButton(title: "Close", target: self, action: #selector(closeWindow))
        close.keyEquivalent = "\r"
        let stack = NSStackView(views: [content, close])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 16, right: 0)
        panel.contentView = stack
        panel.setContentSize(stack.fittingSize)
    }

    @objc private func closeWindow() {
        panel.close()
    }

    public func windowWillClose(_ notification: Notification) {
        closed = true
        // A pairing that is still open stays open in the helper for the rest of its two minutes.
        if isPairing { session?.cancel() }
        // Told after the window has finished closing: the one told lets go of this object, and of
        // the window with it.
        Task { @MainActor in self.ended() }
    }
}
