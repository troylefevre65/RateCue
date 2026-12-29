// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import RateCuePlatform

/// The form for adding or editing a model the StreamWatch agent can be pointed at.
@MainActor
final class ModelEditor: NSObject, NSTextFieldDelegate, NSComboBoxDelegate {
    struct Outcome {
        let profile: ModelProfile
        let key: StreamWatchModels.KeyChange
        /// Point the agent at the model as soon as it is saved.
        let use: Bool
    }

    private let existing: ModelProfile?
    private let hasSavedKey: Bool
    private let isActive: Bool
    private let store: StreamWatchModels
    private let presets = NSPopUpButton(frame: .zero, pullsDown: false)
    private let name = NSTextField(string: "")
    private let endpoint = NSTextField(string: "")
    private let model = NSComboBox()
    private let list = NSButton(title: "List Models", target: nil, action: nil)
    private let key = NSSecureTextField(string: "")
    private let login = NSButton(
        checkboxWithTitle: "Sign in with my Anthropic CLI login; store no key", target: nil, action: nil
    )
    private let thinking = NSButton(
        checkboxWithTitle: "Ask the server to turn off the model's thinking", target: nil, action: nil
    )
    private let pause = NSTextField(string: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private var pauseEdited = false
    private(set) lazy var form: NSView = makeForm()
    private(set) lazy var alert: NSAlert = makeAlert()

    init(existing: ModelProfile?, hasSavedKey: Bool, isActive: Bool, store: StreamWatchModels) {
        self.existing = existing
        self.hasSavedKey = hasSavedKey
        self.isActive = isActive
        self.store = store
        super.init()
    }

    /// Shows the form until it holds a valid model or is cancelled.
    func run() -> Outcome? {
        while true {
            let answer = alert.runModal()
            let cancel: NSApplication.ModalResponse = isActive ? .alertSecondButtonReturn : .alertThirdButtonReturn
            if answer == cancel { return nil }
            if let outcome = outcome(use: answer == .alertFirstButtonReturn) { return outcome }
        }
    }

    func show(error message: String) {
        status.textColor = .systemRed
        status.stringValue = message
    }

    private func outcome(use: Bool) -> Outcome? {
        guard let seconds = Int(pause.stringValue.trimmingCharacters(in: .whitespaces)) else {
            show(error: "The pause must be a whole number of seconds.")
            return nil
        }
        let useLogin = login.isEnabled && login.state == .on
        let profile = ModelProfile(
            id: existing?.id ?? UUID().uuidString, name: name.stringValue, baseURL: endpoint.stringValue,
            model: model.stringValue, disableThinking: thinking.state == .on, cyclePauseSeconds: seconds,
            anthropicLogin: useLogin
        )
        let typed = key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try profile.validate()
            if !typed.isEmpty, !useLogin { try ModelProfile.validate(key: typed) }
        } catch {
            show(error: error.localizedDescription)
            return nil
        }
        // A saved key belongs to the host it was saved for. It is never carried to another one.
        let sameHost = existing.map { profile.isAtTheHost(of: $0) } ?? false
        if useLogin { return Outcome(profile: profile, key: .clear, use: use) }
        if profile.reach == .internet, typed.isEmpty, !(hasSavedKey && sameHost) {
            show(error: "A hosted endpoint needs an API key.")
            return nil
        }
        let change: StreamWatchModels.KeyChange = !typed.isEmpty ? .set(typed) : sameHost ? .keep : .clear
        return Outcome(profile: profile, key: change, use: use)
    }

    private func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = existing.map { "Edit \($0.name)" } ?? "Add a Model for the StreamWatch Agent"
        alert.informativeText = """
            Any server that speaks the OpenAI chat-completions protocol works: a local one such as Ollama, \
            LM Studio or llama.cpp, or a hosted one such as Claude, OpenAI or OpenRouter.
            """
        alert.accessoryView = form
        if isActive {
            alert.addButton(withTitle: "Save and Apply")
        } else {
            alert.addButton(withTitle: "Save and Use")
            alert.addButton(withTitle: "Save")
        }
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = existing == nil ? presets : name
        return alert
    }

    private func makeForm() -> NSView {
        let fieldWidth: CGFloat = 330
        func label(_ text: String) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.alignment = .right
            return label
        }
        func row(_ views: [NSView]) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.orientation = .horizontal
            stack.spacing = 8
            stack.alignment = .firstBaseline
            return stack
        }
        func pin(_ view: NSView, _ width: CGFloat) {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalToConstant: width).isActive = true
        }

        presets.addItem(withTitle: "Custom")
        presets.addItems(withTitles: ModelPreset.all.map(\.name))
        presets.target = self
        presets.action = #selector(presetChosen)

        endpoint.placeholderString = "https://api.example.com/v1"
        endpoint.delegate = self
        model.completes = true
        model.placeholderString = "Model name"
        list.target = self
        list.action = #selector(listModels)
        list.bezelStyle = .rounded
        key.placeholderString = hasSavedKey
            ? "Saved in the Keychain. Leave empty to keep it."
            : "Most local servers need none"
        login.target = self
        login.action = #selector(loginToggled)
        pause.delegate = self
        pause.alignment = .right
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.isSelectable = true

        for view in [presets, name, endpoint, key] as [NSView] { pin(view, fieldWidth) }
        pin(list, 104)
        pin(model, fieldWidth - 112)
        pin(pause, 64)
        pin(status, fieldWidth)
        status.heightAnchor.constraint(equalToConstant: 58).isActive = true

        var rows: [[NSView]] = []
        if existing == nil { rows.append([label("Start from"), presets]) }
        rows += [
            [label("Name"), name],
            [label("Endpoint"), endpoint],
            [label("Model"), row([model, list])],
            [label("API key"), key],
            [NSGridCell.emptyContentView, login],
            [NSGridCell.emptyContentView, thinking],
            [label("Pause"), row([pause, NSTextField(labelWithString: "seconds between research cycles")])],
            [NSGridCell.emptyContentView, status]
        ]
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 9
        grid.columnSpacing = 8
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: rows.count - 1).rowAlignment = .none
        grid.row(at: rows.count - 1).yPlacement = .top

        if let existing {
            name.stringValue = existing.name
            endpoint.stringValue = existing.baseURL
            model.stringValue = existing.model
            thinking.state = existing.disableThinking ? .on : .off
            login.state = existing.usesAnthropicLogin ? .on : .off
            pause.stringValue = String(existing.cyclePauseSeconds)
            pauseEdited = true
        } else {
            pause.stringValue = String(ModelProfile.localCyclePause)
        }
        describeEndpoint()
        grid.frame = NSRect(origin: .zero, size: grid.fittingSize)
        return grid
    }

    @objc private func loginToggled() {
        describeEndpoint()
    }

    @objc private func presetChosen() {
        let index = presets.indexOfSelectedItem - 1
        guard ModelPreset.all.indices.contains(index) else { return }
        let preset = ModelPreset.all[index]
        name.stringValue = preset.name
        endpoint.stringValue = preset.baseURL
        model.removeAllItems()
        model.addItems(withObjectValues: preset.suggestedModels)
        model.stringValue = ""
        thinking.state = preset.disableThinking ? .on : .off
        pauseEdited = false
        describeEndpoint()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === pause { pauseEdited = true }
        if field === endpoint { describeEndpoint() }
    }

    /// Says where the endpoint is and what follows from that, before anything is saved.
    private func describeEndpoint() {
        let text = endpoint.stringValue.trimmingCharacters(in: .whitespaces)
        let reach = ModelProfile.reach(ofBaseURL: text)
        let host = URLComponents(string: text)?.host ?? ""
        if !pauseEdited {
            // A paid endpoint starts with a long pause, because the pause is what limits spending.
            let hosted = !host.isEmpty && reach == .internet
            pause.stringValue = String(hosted ? ModelProfile.hostedCyclePause : ModelProfile.localCyclePause)
        }
        // The login is Anthropic's, so it is offered only for Anthropic's own address.
        login.isEnabled = host.lowercased() == ModelProfile.anthropicHost
        let useLogin = login.isEnabled && login.state == .on
        key.isEnabled = !useLogin
        key.placeholderString = useLogin ? "Not used with the Anthropic login"
            : hasSavedKey ? "Saved in the Keychain. Leave empty to keep it." : "Most local servers need none"
        status.textColor = .secondaryLabelColor
        guard !host.isEmpty else {
            status.stringValue = "Enter the server's address. For most servers it ends in /v1."
            return
        }
        switch reach {
        case .thisMac:
            status.stringValue = "On this Mac. Nothing the agent reads leaves it."
        case .localNetwork:
            status.stringValue = "On your local network (\(host)). Nothing the agent reads leaves it."
        case .internet:
            status.stringValue = """
                Hosted at \(host). The agent's working context is sent there and the provider bills for it. \
                The pause is the spending limit; you are asked to confirm before the agent uses this model.
                """
        }
    }

    @objc private func listModels() {
        let base = endpoint.stringValue
        let typed = key.stringValue
        let useLogin = login.isEnabled && login.state == .on
        list.isEnabled = false
        status.textColor = .secondaryLabelColor
        status.stringValue = "Asking the endpoint…"
        Task.detached { [store, existing] in
            let result = store.models(atBaseURL: base, typedKey: typed, editing: existing, anthropicLogin: useLogin)
            await MainActor.run { [weak self] in self?.listed(result) }
        }
    }

    private func listed(_ result: Result<[String], StreamWatchModels.Failure>) {
        list.isEnabled = true
        switch result {
        case let .success(names):
            model.removeAllItems()
            model.addItems(withObjectValues: names)
            status.textColor = .secondaryLabelColor
            status.stringValue = names.isEmpty
                ? "The endpoint answered with an empty list. Type the model name."
                : "The endpoint offers \(names.count) model\(names.count == 1 ? "" : "s"). Choose one from the list."
            if names.count == 1, model.stringValue.isEmpty { model.stringValue = names[0] }
        case let .failure(failure):
            show(error: failure.message)
        }
    }
}
