import EchoNylaCore
import SwiftUI

/// Settings: which model answers, and Claude's key, model, effort, status and use.
struct ModelProviderSettings: View {
    @Environment(AppModel.self) private var model
    @State private var keyText = ""

    private enum Provider: Hashable { case apple, claude }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Who answers", selection: Binding(
                get: { model.claudeSettings.isOn ? Provider.claude : .apple },
                set: { model.setClaudeOn($0 == .claude) }
            )) {
                Text("Apple Intelligence (on this Mac)").tag(Provider.apple)
                Text("Claude (sends file details to Anthropic)").tag(Provider.claude)
            }
            .pickerStyle(.radioGroup)
            .disabled(!model.aiEnabled)
            if model.claudeSettings.isOn {
                claude
            } else if model.claudeHasKey {
                // A saved key stays visible, and removable, with Claude off.
                savedKeyRow
                // Remove Key can fail with Claude off too: say why rather than doing nothing.
                if let message = model.claudeKeyMessage { ErrorLabel(message: message).font(.caption) }
            }
        }
    }

    @ViewBuilder private var claude: some View {
        Caption("For each file, Claude gets its name and kind, up to 1,500 characters of its text or of what's said in it (long numbers hidden), names and objects found in it, its page count and language, and the website it came from. It gets a picture only when the words aren't enough. It also gets your folder names and notes, and names of similar files you filed before. Folder notes send file names with short descriptions, and new-folder ideas send file names with a short bit of each file's text. What you type in Find is sent too.")
        HStack(spacing: 8) {
            SecureField(model.claudeHasKey ? "Paste a new key to replace the saved one" : "Paste your Claude API key", text: $keyText)
                .textFieldStyle(.roundedBorder)
                .onSubmit(saveKey)
            Button("Save", action: saveKey)
                .disabled(keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        // A key pasted but not saved isn't kept once Claude is turned off or Settings closes.
        .onDisappear { keyText = "" }
        if model.claudeHasKey { savedKeyRow }
        if let message = model.claudeKeyMessage { ErrorLabel(message: message).font(.caption) }
        modelPicker
        effortPicker
        ClaudeStatusLine()
        HStack(spacing: 8) {
            Caption(model.claudeUsageText)
            Spacer()
            Caption(listDateText)
            Button(model.claudeRefreshingModels ? "Refreshing…" : "Refresh Models") { model.refreshClaudeModels() }
                .disabled(!model.claudeHasKey || model.claudeRefreshingModels)
        }
        if let note = model.claudeModelsNote { Caption(note) }
    }

    private var savedKeyRow: some View {
        HStack(spacing: 8) {
            Label("A key is saved in the Keychain on this Mac.", systemImage: "key")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Remove Key") { model.removeClaudeKey() }
                .buttonStyle(.borderless)
                .font(.caption)
        }
    }

    private func saveKey() {
        guard !keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // The field keeps the key only when the Keychain refused it, so it can be saved again.
        if model.saveClaudeKey(keyText) { keyText = "" }
    }

    private var listDateText: String {
        guard let date = model.claudeModelsFetchedAt else { return "No model list yet." }
        return "List from \(date.formatted(date: .abbreviated, time: .shortened))."
    }

    // MARK: Model and effort

    private var choosable: [ClaudeModelInfo] {
        model.claudeModels.filter { $0.isActive && $0.supportsStructuredOutputs }
    }

    @ViewBuilder private var modelPicker: some View {
        let models = model.claudeModels
        let lines = ClaudeLines.available(in: models)
        let choices = lines.map { ClaudeModelChoice.latest(line: $0) } + choosable.map { .pinned(id: $0.id) }
        Picker("Claude model", selection: Binding(
            get: { model.claudeSettings.choice },
            set: { model.setClaudeChoice($0) }
        )) {
            ForEach(lines, id: \.self) { line in
                let choice = ClaudeModelChoice.latest(line: line)
                Text(choice.label(in: models)).tag(choice)
            }
            if !choosable.isEmpty { Divider() }
            ForEach(choosable) { info in
                Text(info.name).tag(ClaudeModelChoice.pinned(id: info.id))
            }
            if !choices.contains(model.claudeSettings.choice) {
                let current = model.claudeSettings.choice
                // A pinned model Anthropic is retiring still answers until it's gone.
                let note = current.resolve(in: models).model != nil ? " (retiring soon)" : " (not available)"
                Text(current.label(in: models) + note).tag(current)
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var effortPicker: some View {
        if let info = model.claudeModel, !info.supportedEfforts.isEmpty {
            let saved = model.claudeSettings.effort
            let supported = info.supportedEfforts
            Picker("Effort", selection: Binding(
                get: { saved },
                set: { model.setClaudeEffort($0) }
            )) {
                ForEach(supported, id: \.self) { effort in
                    Text(Self.effortName(effort)).tag(effort)
                }
                if !supported.contains(saved) {
                    Text(Self.effortName(saved) + " (not supported)").tag(saved)
                }
            }
            .fixedSize()
            Caption("Higher effort thinks longer about each file, which costs more and takes longer. Low is enough for naming and sorting.")
            if !supported.contains(saved) {
                Caption("\(info.name) doesn't take \(Self.effortName(saved).lowercased()) effort. Pick one: \(supported.map { Self.effortName($0).lowercased() }.joined(separator: ", ")). \(model.claudeMeanwhile)")
            }
        }
    }

    static func effortName(_ effort: ClaudeEffort) -> String {
        switch effort {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "Extra high"
        case .max: return "Max"
        }
    }
}

/// The one Claude status line, with Try Again while it's paused. `compact` for the menu-bar panel.
struct ClaudeStatusLine: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        if let text = model.claudeStatusText {
            HStack(spacing: 8) {
                Label(text, systemImage: icon)
                    .font(.caption)
                    .foregroundStyle(model.claudeAnswers ? NylaStyle.brass : Color.secondary)
                    .lineLimit(compact ? 2 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                if model.claudeIsPaused {
                    Spacer(minLength: 0)
                    Button("Try Again") { model.claudeTryAgain() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }
        }
    }

    private var icon: String {
        switch model.claudeStatus {
        case .on: return "sparkles"
        case .paused: return "pause.circle"
        case .readyToTest: return "arrow.clockwise"
        default: return "exclamationmark.circle"
        }
    }
}

/// Which model wrote something, and what left the Mac: one quiet line.
struct ProvenanceLine: View {
    let provenance: AnswerProvenance?

    var body: some View {
        // Shown only when Claude had a part (it answered, or Apple stood in for it): with Claude
        // never on, rows look as they always did.
        if let provenance, provenance.provider == .claude || provenance.fallbackReason != nil {
            Text(AppModel.provenanceText(provenance))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
