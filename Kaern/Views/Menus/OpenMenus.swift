import AppKit
import KaernKit

/// The Open menus: the toolbar Open button's ▾ (a repository), a file's Open ▾ (Review), and the Open items of the
/// files' right-click menus. What they open in is `OpenIn`'s.
extension ContextMenus {
    /// ⌘↓ as a menu shows it (Finder's Open).
    static let openKey = String(Character(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!))

    /// An app's icon beside an item. From macOS 27, menus hide an item's image unless it asks to show it.
    @discardableResult
    static func showIcon(_ item: NSMenuItem, _ icon: NSImage) -> NSMenuItem {
        item.image = icon
        if #available(macOS 27, *) { item.preferredImageVisibility = .visible }
        return item
    }

    /// An Open ▾ menu. It has no ✓ column (its one ✓ is in Default Editor ▸), so nothing is indented: the header's text,
    /// the apps' icons and the rows without an app (Copy Path, Show in Finder…) all start 16 pt in from its left side.
    private static func openMenu(_ title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        menu.showsStateColumn = false
        return menu
    }

    /// An Open menu's header, in line with the rest: its text where the icons start, its hairline where the separators
    /// run (16 pt in from each side). Measured in macOS 27's menus without a ✓ column.
    static func openHeader(_ title: String, _ subtitle: String) -> NSMenuItem {
        header(title, subtitle, textInset: 16, rule: (16, 16))
    }

    /// A row's note (Claude app, Terminal, macOS default, Read-only copy, Not on disk), in small secondary text right
    /// after its title. At the row's right end (`titled`) it would stop short of the shortcuts, before their column.
    @discardableResult
    static func noted(_ item: NSMenuItem, _ note: String?) -> NSMenuItem {
        guard let note else { return item }
        let font = NSFont.menuFont(ofSize: 0)
        let title = NSMutableAttributedString(string: item.title, attributes: [.font: font])
        let style = NSMutableParagraphStyle()
        style.tabStops = [NSTextTab(textAlignment: .left, location: (item.title as NSString).size(withAttributes: [.font: font]).width + 6)]
        title.append(NSAttributedString(string: "\t" + note, attributes: [
            .font: NSFont.systemFont(ofSize: z(11)), .foregroundColor: NSColor.tertiaryLabelColor, .baselineOffset: 1,
        ]))
        title.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: title.length))
        item.attributedTitle = title
        return item
    }

    /// The toolbar Open button's ▾: the editors (⌥E on the button's), Claude Code, Finder (⌥O), the terminal (⌥T),
    /// Copy Path, and which editor the button uses (Default Editor ▸, with the ✓).
    static func openInMenu(_ r: RepositoryModel) -> NSMenu {
        let path = r.path
        let menu = openMenu("Open In")
        menu.addItem(openHeader(r.name, Formatters.abbreviatedPath(path)))
        let editors = OpenIn.installedEditors
        let current = OpenIn.editor()
        for editor in editors {
            let menuItem = item(editor.name, key: editor == current ? "e" : "", modifiers: [.option]) { OpenIn.open(folder: path, in: editor) }
            showIcon(menuItem, editor.icon(16))
            menu.addItem(menuItem)
        }
        if !editors.isEmpty { menu.addItem(.separator()) }
        let claude = claudeItems(folder: path, prompt: nil)
        claude.forEach(menu.addItem)
        if !claude.isEmpty { menu.addItem(.separator()) }
        let finder = item("Finder", key: "o", modifiers: [.option]) { OpenIn.open(folder: path, in: .finder) }
        showIcon(finder, ExternalApp.finder.icon(16))
        menu.addItem(finder)
        let terminal = OpenIn.terminal()
        let terminalItem = item(terminal.name, key: "t", modifiers: [.option]) { OpenIn.openInTerminal(path) }
        showIcon(terminalItem, terminal.icon(16))
        menu.addItem(terminalItem)
        menu.addItem(.separator())
        menu.addItem(item("Copy Path") { r.copy(path, toast: "Copied \(Formatters.abbreviatedPath(path))") })
        if editors.count > 1 {
            menu.addItem(submenu("Default Editor", enabled: true, items: editors.map { editor in
                let menuItem = item(editor.name) { UserDefaults.kaern.set(editor.id, forKey: SettingsKey.openEditor) }
                showIcon(menuItem, editor.icon(16))
                menuItem.state = editor == current ? .on : .off
                return menuItem
            }))
        }
        return fitHeader(menu)
    }

    /// A file's Open ▾ (Review's header, All Files' file headers): the apps it opens in at its first change (⌘↓ on the
    /// button's), Claude Code with the file named, the version Review shows when that's a commit's, Finder.
    static func openFileMenu(_ opening: FileOpening, subtitle: String, _ r: RepositoryModel) -> NSMenu {
        let menu = openMenu(opening.path)
        let directory = (opening.path as NSString).deletingLastPathComponent
        menu.addItem(openHeader(opening.name, (directory.isEmpty ? "" : directory + "/ · ") + subtitle))
        let choices = openChoices(opening, r)
        for app in choices.apps {
            let isFirst = app == choices.first
            let menuItem = item(app.name, key: isFirst ? openKey : "", modifiers: [.command], enabled: choices.enabled) {
                r.open(opening, in: app)
            }
            noted(menuItem, app == choices.macDefault && !isFirst ? "macOS default" : choices.reason)
            showIcon(menuItem, app.icon(16))
            menu.addItem(menuItem)
        }
        menu.addItem(.separator())
        let claude = claudeItems(folder: r.path, prompt: OpenIn.mention(opening.path))
        claude.forEach(menu.addItem)
        if !claude.isEmpty { menu.addItem(.separator()) }
        if let version = opening.version {
            menu.addItem(noted(item("Open Version at \(version.commit.prefix(7))") { r.openVersion(opening) }, "Read-only copy"))
            menu.addItem(.separator())
        }
        let file = r.existingFile(opening.path)
        menu.addItem(item("Show in Finder", enabled: file != nil) { if let file { OpenIn.reveal(file) } })
        menu.addItem(item("Copy Path") { r.copy(opening.path, toast: "Copied \(opening.path)") })
        return fitHeader(menu)
    }

    /// A file's right-click Open items: Open in <the app its button uses> (⌘↓), then Open With ▸ the others and
    /// Claude Code; for a commit's file, Open Version at….
    static func openItems(_ opening: FileOpening, _ r: RepositoryModel) -> [NSMenuItem] {
        let choices = openChoices(opening, r)
        var items: [NSMenuItem] = []
        if let first = choices.first {
            items.append(noted(item("Open in \(first.name)", key: openKey, modifiers: [.command], enabled: choices.enabled) {
                r.open(opening, in: first)
            }, choices.reason))
        }
        var others: [NSMenuItem] = choices.apps.filter { $0 != choices.first }.map { app in
            let menuItem = item(app.name, enabled: choices.enabled) { r.open(opening, in: app) }
            noted(menuItem, app == choices.macDefault ? "macOS default" : nil)
            showIcon(menuItem, app.icon(16))
            return menuItem
        }
        let claude = claudeItems(folder: r.path, prompt: OpenIn.mention(opening.path))
        if !others.isEmpty, !claude.isEmpty { others.append(.separator()) }
        others += claude
        if !others.isEmpty { items.append(submenu("Open With", enabled: true, items: others)) }
        if let version = opening.version {
            items.append(noted(item("Open Version at \(version.commit.prefix(7))") { r.openVersion(opening) }, "Read-only copy"))
        }
        return items
    }

    /// Where a file can open: the app its button uses first, then the editors, then the app macOS opens it with.
    /// A file that isn't on disk opens its commit's version, or nothing (`reason`).
    private static func openChoices(_ opening: FileOpening, _ r: RepositoryModel)
        -> (apps: [ExternalApp], first: ExternalApp?, macDefault: ExternalApp?, enabled: Bool, reason: String?) {
        let file = r.existingFile(opening.path)
        let first = OpenIn.app(forFile: file ?? URL(filePath: opening.path))
        let macDefault = file.flatMap(ExternalApp.opening)
        var seen = Set<String>()
        let apps = ([first].compactMap { $0 } + OpenIn.installedEditors + [macDefault].compactMap { $0 }).filter { seen.insert($0.id).inserted }
        let enabled = file != nil || opening.version != nil
        return (apps, first, macDefault, enabled, enabled ? nil : "Not on disk")
    }

    /// Claude Code's two ways in, as far as they're set up on this Mac: the Claude app's Code tab, and claude in a
    /// terminal window. `prompt` waits in its input field.
    static func claudeItems(folder: String, prompt: String?) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if let app = OpenIn.claudeApp {
            let menuItem = noted(item("Claude Code") { OpenIn.claudeCode(folder: folder, prompt: prompt, inTerminal: false) }, "Claude app")
            showIcon(menuItem, app.icon(16))
            items.append(menuItem)
        }
        if let handler = OpenIn.claudeTerminal {
            let menuItem = noted(item("Claude Code") { OpenIn.claudeCode(folder: folder, prompt: prompt, inTerminal: true) }, "Terminal")
            showIcon(menuItem, (OpenIn.claudeApp ?? handler).icon(16))
            items.append(menuItem)
        }
        return items
    }
}
