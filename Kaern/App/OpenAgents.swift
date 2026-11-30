import AppKit
import Darwin
import KaernKit

/// Something besides the editors that the Open menus open a repository or a file in: an agent such as Claude Code or
/// Codex — in its app, or in the terminal — or what was added in Settings › Open In: an app, a command for the
/// terminal, or a link.
struct OpenAgent: Codable, Hashable, Identifiable {
    enum Way: String, Codable, CaseIterable {
        case app, terminal, link
    }

    var id: String
    var name: String
    var way: Way
    /// `.app`: the app, by its bundle identifier. For the other ways, the app whose icon its row shows.
    var app: String?
    /// `.terminal`: what runs in the repository's folder, in the terminal. `{folder}`, `{file}` and `{line}` become the
    /// repository's folder, a file's path and its first changed line, quoted for the shell.
    var command: String?
    /// `.link`: what's opened. `{folder}`, `{file}`, `{line}` and `{prompt}` (“@path” for a file) are percent-encoded
    /// into it, and a query item they leave empty goes. One of Kaern's agents in the terminal can have one too: its own
    /// handler's link, used while that's installed (Claude Code's opens the terminal itself and fills in the prompt).
    var link: String?
    var forRepositories = true
    var forFiles = true

    init(id: String, name: String, way: Way, app: String? = nil, command: String? = nil, link: String? = nil,
         forRepositories: Bool = true, forFiles: Bool = true) {
        self.id = id
        self.name = name
        self.way = way
        self.app = app
        self.command = command
        self.link = link
        self.forRepositories = forRepositories
        self.forFiles = forFiles
    }

    /// An added one as Settings › Open In saved it; what it leaves out is as Kaern's are.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        way = try values.decode(Way.self, forKey: .way)
        app = try values.decodeIfPresent(String.self, forKey: .app)
        command = try values.decodeIfPresent(String.self, forKey: .command)
        link = try values.decodeIfPresent(String.self, forKey: .link)
        forRepositories = try values.decodeIfPresent(Bool.self, forKey: .forRepositories) ?? true
        forFiles = try values.decodeIfPresent(Bool.self, forKey: .forFiles) ?? true
    }

    /// One Kaern knows, not one added in Settings.
    var isBuiltIn: Bool { OpenAgents.builtIn.contains { $0.id == id } }
}

/// The agents the Open menus list (`OpenAgent`): Kaern's own once they're installed, then the ones added in Settings ›
/// Open In, without what's hidden there. A test instance opens none of them (`OpenIn.debugLog`).
@MainActor
enum OpenAgents {
    /// The ones Kaern knows. One shows when its app takes its link, or its command is on your PATH.
    static let builtIn: [OpenAgent] = [
        OpenAgent(id: "claude.app", name: "Claude Code", way: .link, app: "com.anthropic.claudefordesktop",
                  link: "claude://code/new?folder={folder}&q={prompt}"),
        OpenAgent(id: "claude.terminal", name: "Claude Code", way: .terminal, app: "com.anthropic.claudefordesktop", command: "claude",
                  link: "claude-cli://open?cwd={folder}&q={prompt}"),
        // The ChatGPT app has Codex since July 2026 (bundle com.openai.codex); `path` is the new thread's folder.
        OpenAgent(id: "codex.app", name: "Codex", way: .link, app: "com.openai.codex",
                  link: "codex://threads/new?path={folder}&prompt={prompt}"),
        OpenAgent(id: "codex.terminal", name: "Codex", way: .terminal, app: "com.openai.codex", command: "codex"),
        OpenAgent(id: "kiro.terminal", name: "Kiro CLI", way: .terminal, app: "com.amazon.codewhisperer", command: "kiro-cli chat"),
        OpenAgent(id: "gemini.terminal", name: "Gemini CLI", way: .terminal, command: "gemini"),
        OpenAgent(id: "cursor.terminal", name: "Cursor Agent", way: .terminal, app: "com.todesktop.230313mzl4w4u92", command: "cursor-agent"),
        OpenAgent(id: "copilot.terminal", name: "Copilot CLI", way: .terminal, command: "copilot"),
    ]

    // MARK: Settings › Open In

    /// The ones added in Settings.
    static var custom: [OpenAgent] {
        get {
            guard let text = UserDefaults.kaern.string(forKey: SettingsKey.openCustom), let data = text.data(using: .utf8),
                  let list = try? JSONDecoder().decode([OpenAgent].self, from: data) else { return [] }
            return list
        }
        set {
            let data = (try? JSONEncoder().encode(newValue)) ?? Data("[]".utf8)
            UserDefaults.kaern.set(String(decoding: data, as: UTF8.self), forKey: SettingsKey.openCustom)
        }
    }

    /// What the Open menus leave out: editors by bundle identifier, agents by id.
    static var hidden: Set<String> {
        get {
            guard let text = UserDefaults.kaern.string(forKey: SettingsKey.openHidden), let data = text.data(using: .utf8),
                  let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
            return Set(list)
        }
        set {
            let data = (try? JSONEncoder().encode(newValue.sorted())) ?? Data("[]".utf8)
            UserDefaults.kaern.set(String(decoding: data, as: UTF8.self), forKey: SettingsKey.openHidden)
        }
    }

    // MARK: What is installed

    private static var installed: [OpenAgent]?
    private static var handlers: [String: URL?] = [:]

    /// Looks again (Kaern became active, or the login shell's PATH came).
    static func refresh() {
        installed = nil
        handlers = [:]
    }

    /// Kaern's that are installed, then the added ones (Settings lists these).
    static var all: [OpenAgent] {
        if installed == nil { installed = builtIn.filter { handler($0) != nil || $0.command.flatMap(commandPath) != nil } }
        return (installed ?? []) + custom
    }

    /// Kaern's that aren't installed (Settings names them).
    static var missing: [String] {
        let shown = Set(all.map(\.name))
        var names: [String] = []
        for agent in builtIn where !shown.contains(agent.name) && !names.contains(agent.name) { names.append(agent.name) }
        return names
    }

    /// What an Open menu lists: for a repository, or for a file; without the hidden ones.
    static func shown(forFiles: Bool) -> [OpenAgent] {
        let hidden = hidden
        return all.filter { !hidden.contains($0.id) && (forFiles ? $0.forFiles : $0.forRepositories) }
    }

    /// The app that takes an agent's link, if one is installed.
    static func handler(_ agent: OpenAgent) -> URL? {
        guard let link = agent.link, let scheme = link.range(of: "://").map({ String(link[..<$0.lowerBound]) }), !scheme.isEmpty else { return nil }
        if let known = handlers[scheme] { return known }
        let app = URL(string: scheme + "://").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
        handlers.updateValue(app, forKey: scheme)  // nil too: no app takes it (`handlers[scheme] = nil` would forget it)
        return app
    }

    /// Where a command's program is, from its first word.
    private static func commandPath(_ command: String) -> String? {
        command.split(separator: " ").first.flatMap { LoginPath.find(String($0)) }
    }

    /// What a row says after its name: the app a link opens ("Claude app", "ChatGPT app"), "Terminal"; nothing for an
    /// app, whose name is the row's.
    static func note(_ agent: OpenAgent) -> String? {
        switch agent.way {
        case .app: return nil
        case .terminal: return "Terminal"
        case .link:
            guard let app = handler(agent) else { return "Link" }
            return FileManager.default.displayName(atPath: app.path(percentEncoded: false)).replacingOccurrences(of: ".app", with: "") + " app"
        }
    }

    /// Its row's icon: its own app's when that's installed, else the link's handler's or the terminal's.
    static func icon(_ agent: OpenAgent, _ size: CGFloat) -> NSImage {
        if let id = agent.app, NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
            return ExternalApp(id: id, fallbackName: agent.name).icon(size)
        }
        if agent.way == .link, let app = handler(agent), let id = Bundle(url: app)?.bundleIdentifier {
            return ExternalApp(id: id, fallbackName: agent.name).icon(size)
        }
        return OpenIn.terminal().icon(size)
    }

    // MARK: Opening

    /// Where an agent opens: the repository's folder, and a file there for a file's menu.
    struct Place {
        var folder: String
        /// The file's full path.
        var file: String?
        /// Its path in the repository, which a prompt names (“@path”).
        var path: String?
        var line: Int?
    }

    static func open(_ agent: OpenAgent, at place: Place) {
        switch agent.way {
        case .app:
            guard let id = agent.app else { return }
            let app = ExternalApp(id: id, fallbackName: agent.name)
            if let file = place.file { OpenIn.open(file: URL(filePath: file), line: place.line, in: app) } else { OpenIn.open(folder: place.folder, in: app) }
        case .link:
            if let template = agent.link, let url = link(template, place) { OpenIn.openLink(url) }
        case .terminal:
            if let template = agent.link, handler(agent) != nil, let url = link(template, place) {
                OpenIn.openLink(url)
            } else if let command = agent.command {
                OpenIn.runInTerminal(filled(command, place), folder: place.folder)
            }
        }
    }

    /// A link with the place in it, each value percent-encoded. A query item goes when its value was only names that
    /// came out empty ("q={prompt}" without a prompt); what the link writes itself stays, a value ending in "=" (Base64
    /// padding) and an empty item too. So it's decided item by item on the link as written, not on the filled-in text.
    static func link(_ template: String, _ place: Place) -> URL? {
        let values = ["folder": place.folder, "file": place.file ?? "", "line": place.line.map(String.init) ?? "",
                      "prompt": place.path.map(OpenIn.mention) ?? ""]
            .mapValues { $0.addingPercentEncoding(withAllowedCharacters: .linkValue) ?? "" }
        guard let mark = template.firstIndex(of: "?") else { return URL(string: substitute(template, values)) }
        let items = template[template.index(after: mark)...].split(separator: "&").compactMap { item -> String? in
            guard let equals = item.firstIndex(of: "=") else { return substitute(String(item), values) }
            let value = item[item.index(after: equals)...]
            let filled = substitute(String(value), values)
            if filled.isEmpty, !value.isEmpty { return nil }
            return substitute(String(item[..<equals]), values) + "=" + filled
        }
        return URL(string: substitute(String(template[..<mark]), values) + (items.isEmpty ? "" : "?" + items.joined(separator: "&")))
    }

    /// A command with the place in it, each value quoted for the shell (nothing for a file in a repository's menu).
    static func filled(_ command: String, _ place: Place) -> String {
        substitute(command, ["folder": TerminalCommands.quoted(place.folder), "file": place.file.map(TerminalCommands.quoted) ?? "",
                             "line": place.line.map(String.init) ?? ""])
    }

    /// `template` with each `{name}` of `values` replaced, in one pass: a value with such a name in it (a folder named
    /// "{file}") stays as it is. Other braces stay too.
    private static func substitute(_ template: String, _ values: [String: String]) -> String {
        var result = ""
        var rest = template[...]
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            let after = rest.index(after: open)
            if let close = rest[after...].firstIndex(of: "}"), let value = values[String(rest[after..<close])] {
                result += value
                rest = rest[rest.index(after: close)...]
            } else {
                result += "{"
                rest = rest[after...]
            }
        }
        return result + rest
    }
}

extension RepositoryModel {
    /// The repository, or a file of it, in an agent. An app opens a file that isn't on disk at its commit's version,
    /// as the editors do.
    func open(_ opening: FileOpening?, inAgent agent: OpenAgent) {
        if agent.way == .app, let id = agent.app {
            let app = ExternalApp(id: id, fallbackName: agent.name)
            if let opening { open(opening, in: app) } else { OpenIn.open(folder: path, in: app) }
            return
        }
        OpenAgents.open(agent, at: OpenAgents.Place(folder: path, file: opening.flatMap { fileURL($0.path)?.path(percentEncoded: false) },
                                                    path: opening?.path, line: opening?.line))
    }
}

/// The folders on the PATH your login shell sets up. Kaern opened from the Dock has only macOS's own PATH, so it asks
/// your shell once a launch, in the background, as editors do; it also looks in the usual places, for the time before
/// the shell answers, or if it doesn't.
@MainActor
enum LoginPath {
    private static var folders: [String] = []
    private static var asked = false
    /// What git and its hooks run with: this PATH, once read, ahead of Kaern's own (`GitRunner.searchPath`).
    nonisolated static let searchPath = GitSearchPath()

    /// Your login shell (the one Terminal starts).
    static let shell: String = {
        if let entry = getpwuid(getuid()), let raw = entry.pointee.pw_shell {
            let shell = String(cString: raw)
            if !shell.isEmpty { return shell }
        }
        return ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    }()

    static let usual = ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "~/.npm-global/bin", "~/.bun/bin", "~/.cargo/bin",
                        "~/.volta/bin", "~/bin"]

    /// Where `name` is on that PATH, or in the usual places.
    static func find(_ name: String) -> String? {
        let home = NSHomeDirectory()
        for folder in folders + usual.map({ $0.hasPrefix("~") ? home + $0.dropFirst() : $0 }) {
            let path = (folder as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// Asks the login shell for its PATH, once a launch: git and its hooks get it (a command that can start a hook
    /// waits for the answer), and the agents are looked for again. A test instance goes by the usual places, or by
    /// the PATH a check gives it (`-KaernLoginPath`): at once, or, with `-KaernLoginPathHeld YES`, when the check
    /// says so (`loginPath`), as a login shell that takes its time.
    static func load() {
        guard !asked else { return }
        asked = true
        #if DEBUG
        if SessionStore.testSessionPath != nil {
            if let given = UserDefaults.standard.string(forKey: "KaernLoginPath") {
                if UserDefaults.standard.bool(forKey: "KaernLoginPathHeld") {
                    held = given
                    searchPath.expect()
                } else {
                    folders = given.split(separator: ":").map(String.init).filter { !$0.isEmpty }
                    searchPath.provide(given)
                }
            }
            return
        }
        #endif
        searchPath.expect()
        let shell = shell
        Task.detached(priority: .utility) {
            let path = readPath(shell)
            searchPath.provide(path)
            guard let path else { return }
            await MainActor.run {
                folders = path.split(separator: ":").map(String.init).filter { !$0.isEmpty }
                OpenAgents.refresh()
            }
        }
    }

    #if DEBUG
    /// The PATH a check holds back until it says `loginPath` (`-KaernLoginPathHeld YES`).
    private static var held: String?
    static var isHeld: Bool { held != nil }

    /// The held PATH arrives, as the login shell's answer does.
    static func provideHeld() {
        guard let given = held else { return }
        held = nil
        folders = given.split(separator: ":").map(String.init).filter { !$0.isEmpty }
        searchPath.provide(given)
    }
    #endif

    /// The shell's PATH, written to a file so what its setup prints doesn't matter; nothing after 6 s.
    nonisolated private static func readPath(_ shell: String) -> String? {
        let file = FileManager.default.temporaryDirectory.appending(path: "kaern-path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let target = TerminalCommands.quoted(file.path(percentEncoded: false))
        let fish = (shell as NSString).lastPathComponent == "fish"
        let process = Process()
        process.executableURL = URL(filePath: shell)
        process.arguments = ["-l", "-i", "-c", fish ? "string join : $PATH > \(target)" : "printf '%s' \"$PATH\" > \(target)"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        if done.wait(timeout: .now() + 6) == .timedOut {
            process.terminate()
            return nil
        }
        return (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A command in a new window of the terminal (Settings › Open In). Kaern writes a small script and hands it to the
/// terminal: Terminal, iTerm and Ghostty all run a `.command` file they're given. The script removes itself, goes to
/// the folder, and starts your login shell (your PATH and setup) to run the command; when that ends, you're in the
/// shell there.
enum TerminalCommands {
    static let folder = FileManager.default.temporaryDirectory.appending(path: "Kaern Commands", directoryHint: .isDirectory)

    /// `text` in single quotes, for the shell.
    nonisolated static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func script(_ command: String, in directory: String, shell: String) -> String {
        let then = (shell as NSString).lastPathComponent == "fish"
            ? "eval $KAERN_COMMAND; set -e KAERN_COMMAND; exec \(quoted(shell)) -l -i"
            : "eval \"$KAERN_COMMAND\"; unset KAERN_COMMAND; exec \(quoted(shell)) -l -i"
        return """
            #!/bin/sh
            rm -f -- "$0"
            cd -- \(quoted(directory)) || exit 1
            KAERN_COMMAND=\(quoted(command))
            export KAERN_COMMAND
            exec \(quoted(shell)) -l -i -c \(quoted(then))

            """
    }

    @MainActor
    static func run(_ command: String, in directory: String, terminal: ExternalApp) throws {
        guard let app = terminal.url else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: String(UUID().uuidString.prefix(8)) + ".command")
        try script(command, in: directory, shell: LoginPath.shell).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path(percentEncoded: false))
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Scripts no terminal ran (each removes itself when it runs).
    static func removeOld() {
        let fileManager = FileManager.default
        guard let items = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return
        }
        let hourAgo = Date().addingTimeInterval(-3_600)
        for item in items where ((try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) < hourAgo {
            try? fileManager.removeItem(at: item)
        }
    }
}
