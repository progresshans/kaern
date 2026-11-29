import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Open In: the editor and the terminal Kaern opens repositories and files in, and what the Open menus list
/// — the editors and agents found on this Mac, each of which can be left out, and the apps, commands and links added
/// here with +.
struct OpenInPane: View {
    @AppStorage(SettingsKey.openEditor, store: .kaern) private var editorID = ""
    @AppStorage(SettingsKey.openTerminal, store: .kaern) private var terminalID = ""
    @AppStorage(SettingsKey.openHidden, store: .kaern) private var hiddenText = ""
    @AppStorage(SettingsKey.openCustom, store: .kaern) private var customText = ""
    /// The added one selected in the list, which − removes.
    @State private var selection: String?
    /// The sheet: a new one (+), or an added one to change (a double-click on it).
    @State private var editing: Editing?

    struct Editing: Identifiable {
        var agent: OpenAgent
        var isNew: Bool
        var id: String { agent.id }
    }

    var body: some View {
        let editors = OpenIn.installedEditors
        SettingsGrid {
            SettingsRow(label: "Editor:") {
                if editors.isEmpty {
                    Text("None found · repositories open in Finder")
                        .font(.system(size: z(13)))
                        .foregroundStyle(K.label2)
                        .padding(.top, z(5))
                } else {
                    Picker("Editor", selection: Binding(get: { OpenIn.editor(chosen: editorID)?.id ?? "" }, set: { editorID = $0 })) {
                        ForEach(editors) { app in
                            Label { Text(app.name) } icon: { Image(nsImage: app.icon(16)) }.tag(app.id)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsRow(label: "Terminal:") {
                Picker("Terminal", selection: Binding(get: { OpenIn.terminal(chosen: terminalID).id }, set: { terminalID = $0 })) {
                    ForEach(OpenIn.installedTerminals) { app in
                        Label { Text(app.name) } icon: { Image(nsImage: app.icon(16)) }.tag(app.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Hint("The toolbar’s Open button opens a repository in the editor (⌥E), and Review’s opens a file there at its first change (⌘↓). ⌥O opens the repository in Finder and ⌥T in the terminal, where the agents’ commands run too.")
            }
            SettingsRow(label: "Open menus:") {
                list
                HStack(spacing: 0) {
                    SmallSquareButton(title: "+", label: "Add an app, a command or a link") { add() }
                    SmallSquareButton(title: "−", label: "Remove the selected one") { remove() }
                        .disabled(selection == nil)
                }
                Hint(hint)
            }
        }
        .sheet(item: $editing) { edit in
            OpenItemSheet(agent: edit.agent, isNew: edit.isNew) { save($0) }
        }
        .onAppear { takeAddRequest() }
        .onChange(of: SettingsRouter.shared.addsOpenItem) { takeAddRequest() }
    }

    // MARK: The list

    private struct Row: Identifiable {
        var id: String
        var icon: NSImage
        var name: String
        var note: String?
        /// At the right: "Default", an agent's command, "Added".
        var detail: String?
        var isAdded = false
        /// The default editor stays in the menus.
        var isLocked = false
    }

    private var editorRows: [Row] {
        let current = OpenIn.editor(chosen: editorID)
        return OpenIn.installedEditors.map { app in
            Row(id: app.id, icon: app.icon(16), name: app.name, detail: app == current ? "Default" : nil, isLocked: app == current)
        }
    }

    private var agentRows: [Row] {
        _ = customText
        return OpenAgents.all.map { agent in
            let added = !agent.isBuiltIn
            return Row(id: agent.id, icon: OpenAgents.icon(agent, 16), name: agent.name, note: OpenAgents.note(agent),
                       detail: added ? "Added" : (agent.way == .terminal ? agent.command : nil), isAdded: added)
        }
    }

    private var list: some View {
        let editors = editorRows
        let agents = agentRows
        let groups = (editors.isEmpty ? 0 : 1) + (agents.isEmpty ? 0 : 1)
        let height = CGFloat(editors.count + agents.count) * z(26) + CGFloat(groups) * z(24) + z(6)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !editors.isEmpty {
                    group("EDITORS")
                    ForEach(Array(editors.enumerated()), id: \.element.id) { index, row in line(row, index) }
                }
                if !agents.isEmpty {
                    group("AGENTS")
                    ForEach(Array(agents.enumerated()), id: \.element.id) { index, row in line(row, index) }
                }
            }
            .padding(.bottom, z(6))
        }
        .frame(width: z(470), height: min(height, z(400)))
        .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(K.field))
        .clipShape(RoundedRectangle(cornerRadius: z(8), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: z(8), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 0.5))
    }

    private func group(_ title: String) -> some View {
        Text(title)
            .font(.system(size: z(10.5), weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(K.label2)
            .frame(height: z(24), alignment: .bottomLeading)
            .padding(.leading, z(10))
            .padding(.bottom, z(2))
    }

    private func line(_ row: Row, _ index: Int) -> some View {
        let hidden = hiddenSet
        let shown = row.isLocked || !hidden.contains(row.id)
        let isSelected = row.isAdded && selection == row.id
        let names = HStack(spacing: z(8)) {
            Text(row.name)
                .font(.system(size: z(13)))
                .foregroundStyle(isSelected ? Color.white : (shown ? K.label : K.label2))
            if let note = row.note {
                Text(note)
                    .font(.system(size: z(11)))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.8) : K.label2)
            }
        }
        return HStack(spacing: z(8)) {
            Toggle("Show \(row.name) in the Open menus", isOn: Binding(get: { shown }, set: { setHidden(row.id, !$0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(row.isLocked)
            Image(nsImage: row.icon)
                .resizable()
                .frame(width: z(16), height: z(16))
            // A double-click on an added one's name changes it. Only there: a double-click gesture holds each click
            // it covers until it knows no second one comes (~350 ms), and over the whole row it held the checkbox's.
            if row.isAdded {
                names.onTapGesture(count: 2) { edit(row.id) }
            } else {
                names
            }
            Spacer(minLength: z(8))
            if let detail = row.detail {
                Text(detail)
                    .font(.system(size: z(11), weight: row.isAdded ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.85) : (row.isAdded ? K.accentText : K.label2))
            }
        }
        .lineLimit(1)
        .padding(.horizontal, z(10))
        .frame(height: z(26))
        .background(isSelected ? K.sel : (index % 2 == 1 ? K.alt : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { selection = row.isAdded ? row.id : nil }
    }

    private func edit(_ id: String) {
        guard let agent = OpenAgents.custom.first(where: { $0.id == id }) else { return }
        selection = id
        editing = Editing(agent: agent, isNew: false)
    }

    private var hint: String {
        var text = "Untick one to leave it out of the Open menus; the default editor stays. + adds an app, a command for your terminal or a link — for an agent or an app Kaern doesn’t know. Double-click the name of one you added to change it."
        let missing = OpenAgents.missing
        if !missing.isEmpty {
            let names = missing.count == 1 ? missing[0] : missing.dropLast().joined(separator: ", ") + " and " + missing[missing.count - 1]
            text += " \(names) \(missing.count == 1 ? "shows" : "show") up here once installed."
        }
        return text
    }

    // MARK: Changes

    private var hiddenSet: Set<String> {
        _ = hiddenText
        return OpenAgents.hidden
    }

    private func setHidden(_ id: String, _ isHidden: Bool) {
        var hidden = OpenAgents.hidden
        if isHidden { hidden.insert(id) } else { hidden.remove(id) }
        OpenAgents.hidden = hidden
    }

    private func add() {
        editing = Editing(agent: OpenAgent(id: UUID().uuidString, name: "", way: .terminal), isNew: true)
    }

    private func save(_ agent: OpenAgent) {
        var custom = OpenAgents.custom
        if let index = custom.firstIndex(where: { $0.id == agent.id }) { custom[index] = agent } else { custom.append(agent) }
        OpenAgents.custom = custom
        selection = agent.id
    }

    private func remove() {
        guard let selection else { return }
        OpenAgents.custom = OpenAgents.custom.filter { $0.id != selection }
        setHidden(selection, false)
        self.selection = nil
    }

    private func takeAddRequest() {
        guard SettingsRouter.shared.addsOpenItem else { return }
        SettingsRouter.shared.addsOpenItem = false
        add()
    }
}

/// Add to the Open Menus, or change one added before: its name; how it opens — an app, a command in the terminal, a
/// link —; and whether a repository's Open menus list it, a file's, or both.
struct OpenItemSheet: View {
    @State var agent: OpenAgent
    let isNew: Bool
    let save: (OpenAgent) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: z(16)) {
            Text(isNew ? "Add to the Open Menus" : "Edit “\(agent.name)”")
                .font(.system(size: z(13), weight: .bold))
            Grid(alignment: .topLeading, horizontalSpacing: z(10), verticalSpacing: z(12)) {
                GridRow {
                    label("Name:")
                    TextField("Name", text: $agent.name, prompt: Text(namePrompt))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                }
                GridRow {
                    label("Opens:")
                    SegmentedChoice(options: [(OpenAgent.Way.app, "App"), (.terminal, "Terminal"), (.link, "Link")],
                                    selection: $agent.way, label: "Opens")
                }
                switch agent.way {
                case .app:
                    GridRow {
                        label("App:")
                        VStack(alignment: .leading, spacing: z(5)) {
                            appChoice
                            Hint("Opens the repository’s folder, or the file, with that app.")
                        }
                    }
                case .terminal:
                    GridRow {
                        label("Command:")
                        VStack(alignment: .leading, spacing: z(5)) {
                            TextField("Command", text: text(\.command), prompt: Text("opencode"))
                                .font(.system(size: z(12), design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                                .labelsHidden()
                            Hint("Runs in the repository’s folder, in \(OpenIn.terminal().name). For a file, {file} and {line} are its path and its first change.")
                        }
                    }
                case .link:
                    GridRow {
                        label("Link:")
                        VStack(alignment: .leading, spacing: z(5)) {
                            TextField("Link", text: text(\.link), prompt: Text("myagent://new?folder={folder}&prompt={prompt}"))
                                .font(.system(size: z(12), design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                                .labelsHidden()
                            Hint("{folder} the repository · {file} and {line} a file and its first change · {prompt} “@file” for a file")
                        }
                    }
                }
                GridRow {
                    label("Show for:")
                    HStack(spacing: z(18)) {
                        Toggle("Repositories", isOn: $agent.forRepositories).toggleStyle(.checkbox)
                        Toggle("Files", isOn: $agent.forFiles).toggleStyle(.checkbox)
                    }
                    .font(.system(size: z(13)))
                    .padding(.top, z(3))
                }
            }
            HStack(spacing: z(10)) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add" : "Save") {
                    save(cleaned)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(z(20))
        .frame(width: z(540))
    }

    private var namePrompt: String {
        switch agent.way {
        case .app: "Zed"
        case .terminal: "opencode"
        case .link: "My Agent"
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: z(13)))
            .frame(width: z(80), alignment: .trailing)
            .padding(.top, z(4))
    }

    private func text(_ key: WritableKeyPath<OpenAgent, String?>) -> Binding<String> {
        Binding(get: { agent[keyPath: key] ?? "" }, set: { agent[keyPath: key] = $0 })
    }

    private var appChoice: some View {
        HStack(spacing: z(8)) {
            if let id = agent.app, NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
                let app = ExternalApp(id: id, fallbackName: id)
                Image(nsImage: app.icon(16))
                Text(app.name).font(.system(size: z(13)))
            }
            Button(agent.app == nil ? "Choose App…" : "Change…") { chooseApp() }
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        agent.app = id
        if agent.name.trimmingCharacters(in: .whitespaces).isEmpty {
            agent.name = FileManager.default.displayName(atPath: url.path(percentEncoded: false)).replacingOccurrences(of: ".app", with: "")
        }
    }

    private var isValid: Bool {
        guard !agent.name.trimmingCharacters(in: .whitespaces).isEmpty, agent.forRepositories || agent.forFiles else { return false }
        switch agent.way {
        case .app: return agent.app != nil
        case .terminal: return !(agent.command ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        case .link: return (agent.link ?? "").contains("://")
        }
    }

    /// What's saved: the name, command and link trimmed, and only what its way uses.
    private var cleaned: OpenAgent {
        var result = agent
        result.name = agent.name.trimmingCharacters(in: .whitespacesAndNewlines)
        result.app = agent.way == .app ? agent.app : nil
        result.command = agent.way == .terminal ? agent.command?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        result.link = agent.way == .link ? agent.link?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        return result
    }
}
