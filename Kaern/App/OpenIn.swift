import AppKit
import KaernKit
import UniformTypeIdentifiers

/// An app Kaern opens a repository or a file in: an editor, a terminal, Finder.
struct ExternalApp: Hashable, Identifiable {
    /// Its bundle identifier.
    let id: String
    /// Its name while it isn't installed; an installed app goes by the name it has on this Mac.
    let fallbackName: String
    /// `<scheme>://file/<path>:<line>:<column>`: VS Code and the editors built on it open a file at a line this way.
    var fileScheme: String?

    static let finder = ExternalApp(id: "com.apple.finder", fallbackName: "Finder")

    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }

    var name: String {
        guard let url else { return fallbackName }
        return FileManager.default.displayName(atPath: url.path(percentEncoded: false)).replacingOccurrences(of: ".app", with: "")
    }

    /// Its icon, `size` points square (16 in menus, 18 in the toolbar).
    func icon(_ size: CGFloat) -> NSImage {
        let key = "\(id) \(size)"
        if let icon = ExternalApp.icons[key] { return icon }
        let path = url?.path(percentEncoded: false) ?? "/System/Applications/Utilities/Terminal.app"
        let icon = (NSWorkspace.shared.icon(forFile: path).copy() as? NSImage) ?? NSImage()
        icon.size = NSSize(width: size, height: size)
        ExternalApp.icons[key] = icon
        return icon
    }

    private static var icons: [String: NSImage] = [:]

    /// The app macOS opens `url` with (a file's default app).
    static func opening(_ url: URL) -> ExternalApp? {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url), let id = Bundle(url: app)?.bundleIdentifier else { return nil }
        return ExternalApp(id: id, fallbackName: app.deletingPathExtension().lastPathComponent)
    }
}

/// Opening a repository or a file somewhere else (the toolbar's Open button, File › Open in…, the file menus): in
/// an editor, a terminal, Finder or an agent (`OpenAgents`). The editor and the terminal are Settings › Open In's;
/// until one is chosen, the first one of these lists that is installed.
///
/// A test instance (`-KaernSessionFile`) opens nothing: it notes what it would have opened (`debugLog`).
@MainActor
enum OpenIn {
    static let editors: [ExternalApp] = [
        ExternalApp(id: "com.microsoft.VSCode", fallbackName: "Visual Studio Code", fileScheme: "vscode"),
        ExternalApp(id: "com.todesktop.230313mzl4w4u92", fallbackName: "Cursor", fileScheme: "cursor"),
        ExternalApp(id: "com.exafunction.windsurf", fallbackName: "Windsurf", fileScheme: "windsurf"),
        ExternalApp(id: "dev.zed.Zed", fallbackName: "Zed"),
        ExternalApp(id: "dev.kiro.desktop", fallbackName: "Kiro"),
        ExternalApp(id: "com.microsoft.VSCodeInsiders", fallbackName: "Visual Studio Code - Insiders", fileScheme: "vscode-insiders"),
        ExternalApp(id: "com.sublimetext.4", fallbackName: "Sublime Text"),
        ExternalApp(id: "com.panic.Nova", fallbackName: "Nova"),
        ExternalApp(id: "com.barebones.bbedit", fallbackName: "BBEdit"),
        ExternalApp(id: "com.jetbrains.intellij", fallbackName: "IntelliJ IDEA"),
        ExternalApp(id: "com.jetbrains.intellij.ce", fallbackName: "IntelliJ IDEA CE"),
        ExternalApp(id: "com.jetbrains.WebStorm", fallbackName: "WebStorm"),
        ExternalApp(id: "com.jetbrains.pycharm", fallbackName: "PyCharm"),
        ExternalApp(id: "com.jetbrains.pycharm.ce", fallbackName: "PyCharm CE"),
        ExternalApp(id: "com.google.android.studio", fallbackName: "Android Studio"),
        ExternalApp(id: "com.apple.dt.Xcode", fallbackName: "Xcode"),
    ]

    /// Terminals that open a window in a folder handed to them.
    static let terminals: [ExternalApp] = [
        ExternalApp(id: "com.apple.Terminal", fallbackName: "Terminal"),
        ExternalApp(id: "com.googlecode.iterm2", fallbackName: "iTerm"),
        ExternalApp(id: "com.mitchellh.ghostty", fallbackName: "Ghostty"),
    ]

    // MARK: What is installed

    private struct Found {
        var editors: [ExternalApp]
        var terminals: [ExternalApp]
    }

    private static var found: Found?

    private static var installed: Found {
        if let found { return found }
        let result = Found(editors: editors.filter { $0.url != nil }, terminals: terminals.filter { $0.url != nil })
        found = result
        return result
    }

    /// Looks for the apps and agents again (Kaern became active: one may have been installed or removed meanwhile).
    static func refresh() {
        found = nil
        OpenAgents.refresh()
    }

    static var installedEditors: [ExternalApp] { installed.editors }
    static var installedTerminals: [ExternalApp] { installed.terminals }

    /// The editors the Open menus list: the installed ones Settings › Open In doesn't leave out, and always the
    /// default one.
    static var shownEditors: [ExternalApp] {
        let hidden = OpenAgents.hidden
        let current = editor()
        return installedEditors.filter { !hidden.contains($0.id) || $0 == current }
    }

    /// The editor chosen in Settings (its bundle identifier), else the first one installed; nil when none is.
    static func editor(chosen: String? = UserDefaults.kaern.string(forKey: SettingsKey.openEditor)) -> ExternalApp? {
        installedEditors.first { $0.id == chosen } ?? installedEditors.first
    }

    /// The terminal chosen in Settings, else the first one installed (Terminal comes with macOS).
    static func terminal(chosen: String? = UserDefaults.kaern.string(forKey: SettingsKey.openTerminal)) -> ExternalApp {
        installedTerminals.first { $0.id == chosen } ?? installedTerminals.first ?? terminals[0]
    }

    /// What the toolbar's Open button opens a repository in: the editor, else Finder.
    static func repositoryApp(chosen: String? = UserDefaults.kaern.string(forKey: SettingsKey.openEditor)) -> ExternalApp {
        editor(chosen: chosen) ?? .finder
    }

    /// Text and code open in the editor; a picture, a PDF and the like in the app macOS opens them with.
    static func isText(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext), !type.isDynamic else { return true }
        return [UTType.text, .sourceCode, .script, .json, .xml, .propertyList, .yaml].contains { type.conforms(to: $0) }
    }

    /// The app a file opens in: the editor for text, else the app macOS opens it with.
    static func app(forFile url: URL, chosen: String? = UserDefaults.kaern.string(forKey: SettingsKey.openEditor)) -> ExternalApp? {
        if isText(url.lastPathComponent), let editor = editor(chosen: chosen) { return editor }
        return ExternalApp.opening(url) ?? editor(chosen: chosen)
    }

    // MARK: Opening

    /// The folder `path` in `app`: Finder shows what's in it, an editor opens it as a project, a terminal opens a
    /// window there.
    static func open(folder path: String, in app: ExternalApp) {
        let folder = URL(filePath: path, directoryHint: .isDirectory)
        if app.id == ExternalApp.finder.id {
            perform("finder \(path)") { NSWorkspace.shared.open(folder) }
            return
        }
        guard let location = app.url else { return }
        perform("\(app.id) \(path)") {
            NSWorkspace.shared.open([folder], withApplicationAt: location, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    static func openInTerminal(_ path: String) {
        open(folder: path, in: terminal())
    }

    /// A file selected in a Finder window of its folder.
    static func reveal(_ url: URL) {
        perform("reveal \(url.path(percentEncoded: false))") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    /// The file `url` in `app` (nil: the app macOS opens it with), at `line` where the app can: VS Code and its forks
    /// by their file links, Xcode with `xed`.
    static func open(file url: URL, line: Int? = nil, in app: ExternalApp?) {
        let path = url.path(percentEncoded: false)
        guard let app else {
            perform("default \(path)") { NSWorkspace.shared.open(url) }
            return
        }
        let place = line.map { "\(path):\($0)" } ?? path
        if let line, let scheme = app.fileScheme, let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let link = URL(string: "\(scheme)://file\(encoded):\(line):1") {
            perform("\(app.id) \(place)") {
                // Its link handler not set up: the file opens without the line.
                if !NSWorkspace.shared.open(link), let location = app.url {
                    NSWorkspace.shared.open([url], withApplicationAt: location, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            return
        }
        if let line, app.id == "com.apple.dt.Xcode", FileManager.default.isExecutableFile(atPath: "/usr/bin/xed") {
            perform("\(app.id) \(place)") {
                let process = Process()
                process.executableURL = URL(filePath: "/usr/bin/xed")
                process.arguments = ["--line", String(line), path]
                try? process.run()
            }
            return
        }
        guard let location = app.url else { return }
        perform("\(app.id) \(path)") {
            NSWorkspace.shared.open([url], withApplicationAt: location, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// A link, in the app that takes it (an agent's: `claude://`, `codex://`…).
    static func openLink(_ link: URL) {
        perform("link \(link.absoluteString)") { NSWorkspace.shared.open(link) }
    }

    /// A command in a new window of the terminal, in `folder` (an agent in the terminal, `TerminalCommands`).
    static func runInTerminal(_ command: String, folder: String) {
        let terminal = terminal()
        perform("terminal \(terminal.id) \(folder) \(command)") {
            try? TerminalCommands.run(command, in: folder, terminal: terminal)
        }
    }

    /// What an agent's prompt names for a file: `@path`, quoted when it has a space.
    static func mention(_ path: String) -> String {
        (path.contains(" ") ? "@\"\(path)\"" : "@" + path) + " "
    }

    #if DEBUG
    /// What a test instance would have opened: "<bundle id> <path>[:line]", "finder <path>", "reveal <path>",
    /// "default <path>", "link <url>", "terminal <terminal's bundle id> <folder> <command>".
    static var debugLog: [String] = []
    #endif

    private static func perform(_ entry: String, _ open: () -> Void) {
        #if DEBUG
        if SessionStore.testSessionPath != nil {
            debugLog.append(entry)
            return
        }
        #endif
        open()
    }
}

extension CharacterSet {
    /// What a link's query value keeps as it is; the rest is percent-encoded (`&`, `=`, `+`, spaces, `@`…).
    static let linkValue = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")
}

/// A file as the Open buttons and menus open it: its place in the repository, where its first change is, and the
/// version Review shows when that isn't the file on disk (a commit's).
struct FileOpening: Equatable {
    /// The path in the repository.
    let path: String
    /// The first changed line, on the new side.
    var line: Int?
    /// The version Review shows when it's a commit's, for Open Version at…: the commit, and the path there.
    var version: (commit: String, path: String)?

    static func == (lhs: FileOpening, rhs: FileOpening) -> Bool {
        lhs.path == rhs.path && lhs.line == rhs.line && lhs.version?.commit == rhs.version?.commit && lhs.version?.path == rhs.version?.path
    }

    var name: String { (path as NSString).lastPathComponent }
}

extension ReviewFile {
    /// A submodule is a folder of its own: no Open button.
    var isSubmodule: Bool {
        if case .submodule? = special { return true }
        return false
    }

    /// How the Open buttons and menus open this file.
    var opening: FileOpening {
        var opening = FileOpening(path: path, line: firstChangedLine)
        if case .revision(let commit)? = sides.new {
            opening.version = (commit, path)
        } else if sides.new == nil, case .revision(let commit)? = sides.old {
            // Deleted there: the last version it had.
            opening.version = (commit, sides.oldPath ?? path)
        }
        return opening
    }

    /// The first line its change touches in the new version: an added line, or where removed lines were.
    var firstChangedLine: Int? {
        for hunk in hunks.map(\.hunk).sorted(by: { $0.newStart < $1.newStart }) {
            var last = max(hunk.newStart - 1, 0)
            for line in hunk.lines {
                if line.kind == .addition, let number = line.newNumber { return number }
                if line.kind == .deletion { return last + 1 }
                if let number = line.newNumber { last = number }
            }
        }
        return nil
    }
}

extension RepositoryModel {
    func fileOpening(_ path: String) -> FileOpening {
        reviewFiles?.first { $0.path == path }?.opening ?? FileOpening(path: path)
    }

    /// A commit's file as its right-click menu opens and blames it (the commit's details, Review's chips and headers):
    /// the way Review does while Review shows that commit — at the first change, and a file the commit deleted as it was
    /// before — and otherwise at the commit's version, or for a file it deleted, at its parent's. Which commit Review
    /// shows decides it, not the version: a deleted file's version is the parent's.
    func commitFileOpening(_ path: String, commit: String) -> FileOpening {
        let reviewShows = review?.compare.map { $0.target == commit } ?? (selectedCommitID == commit)
        if reviewShows, let file = reviewFiles?.first(where: { $0.path == path }) { return file.opening }
        if selectedCommitID == commit, selectedFiles.first(where: { $0.path == path })?.kind == .deleted,
           let parent = self.commit(commit)?.parents.first {
            return FileOpening(path: path, version: (parent, path))
        }
        return FileOpening(path: path, version: (commit, path))
    }

    /// What a file's Open menu says Review shows of it: "uncommitted", "staged", "in e7b7dd2".
    func openSubtitle(_ file: ReviewFile?) -> String {
        if let compare = review?.compare {
            return compare.target.map { "in \($0.prefix(7))" } ?? "working copy"
        }
        switch selection {
        case .workingCopy: return file.map { $0.hasStaged && !$0.hasUnstaged } == true ? "staged" : "uncommitted"
        case .commit(let id): return "in \(id.prefix(7))"
        }
    }

    /// The file on disk, if it's there.
    func existingFile(_ path: String) -> URL? {
        guard let url = fileURL(path), FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return url
    }

    /// Opens a file in `app` (nil: the app it opens in), at its first change.
    func open(_ opening: FileOpening, in app: ExternalApp? = nil) {
        guard let url = existingFile(opening.path) else {
            if opening.version != nil { openVersion(opening, in: app) }
            return
        }
        OpenIn.open(file: url, line: opening.line, in: app ?? OpenIn.app(forFile: url))
    }

    /// The version a commit has of a file, as a read-only copy named after the commit ("Feed (e7b7dd2).swift"),
    /// opened in `app` (nil: the app it opens in).
    func openVersion(_ opening: FileOpening, in app: ExternalApp? = nil) {
        guard let version = opening.version else { return }
        Task {
            let short = String(version.commit.prefix(7))
            guard let contents = await fileContents(version.path, at: .revision(version.commit)), let data = contents.data else {
                showToast("Couldn’t read \(opening.name) at \(short)")
                return
            }
            do {
                let url = try VersionCopies.make(data, name: opening.name, commit: short)
                OpenIn.open(file: url, line: opening.line, in: app ?? OpenIn.app(forFile: url))
            } catch {
                showToast("Couldn’t open \(opening.name) at \(short): \(error.localizedDescription)")
            }
        }
    }
}

/// The read-only copies Open Version at… opens, in the temporary folder. A copy stays while its editor may show it;
/// copies over a day old go at launch.
enum VersionCopies {
    static let folder = FileManager.default.temporaryDirectory.appending(path: "Kaern Versions", directoryHint: .isDirectory)

    static func make(_ data: Data, name: String, commit: String) throws -> URL {
        let place = folder.appending(path: String(UUID().uuidString.prefix(8)), directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        let url = place.appending(path: "\(base) (\(commit))" + (ext.isEmpty ? "" : ".\(ext)"))
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path(percentEncoded: false))
        return url
    }

    static func removeOld() {
        let fileManager = FileManager.default
        guard let items = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return
        }
        let dayAgo = Date().addingTimeInterval(-86_400)
        for item in items where ((try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) < dayAgo {
            try? fileManager.removeItem(at: item)
        }
    }
}
