import AppKit
import SwiftUI

/// A file's Open button (ScreenOpenIn: Review's header, All Files' file headers): the app the file opens in, shown by
/// its icon, opens it at its first change; ▾ lists the other apps, Claude Code, Open Version at… and Finder. A file
/// that isn't on disk opens the commit's version Review shows, or nothing.
struct FileOpenButton: View {
    let repository: RepositoryModel
    let opening: FileOpening
    /// The menu header's second line ("uncommitted", "in e7b7dd2").
    let subtitle: String
    /// The key that opens it too, for its tooltip (⌘↓ for the file Review shows on its own).
    var shortcut: String?
    /// Settings › General's editor: the button follows it.
    @AppStorage(SettingsKey.openEditor, store: .kaern) private var editorID = ""
    @State private var hovering = false
    @State private var menuHovering = false
    @State private var anchor = MenuAnchor()

    var body: some View {
        let file = repository.existingFile(opening.path)
        let enabled = file != nil || opening.version != nil
        let app = enabled ? OpenIn.app(forFile: file ?? URL(filePath: opening.path), chosen: editorID) : nil
        HStack(spacing: 0) {
            Button { repository.open(opening, in: app) } label: {
                Group {
                    if let app {
                        Image(nsImage: app.icon(16)).resizable().interpolation(.high)
                    } else {
                        Icon(Icons.file, size: 13).foregroundStyle(K.label3)
                    }
                }
                .frame(width: z(15), height: z(15))
                .frame(width: z(26), height: z(24))
                .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(hovering && enabled ? K.hover : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .onHover { hovering = $0 }
            .help(app.map { "Open in \($0.name)" + (shortcut.map { " (\($0))" } ?? "") } ?? "\(opening.name) isn’t on disk")
            .accessibilityLabel(app.map { "Open \(opening.name) in \($0.name)" } ?? "\(opening.name) isn’t on disk")
            .debugFrame("openFile \(repository.path) \(opening.path)")
            Button { showMenu() } label: {
                Icon(Icons.chevronDown, size: 8)
                    .foregroundStyle(K.label2)
                    .frame(width: z(14), height: z(24))
                    .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(menuHovering ? K.hover : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { menuHovering = $0 }
            .help("Open In")
            .accessibilityLabel("Open \(opening.name) in another app")
            .debugFrame("openFileMenu \(repository.path) \(opening.path)")
        }
        .padding(.horizontal, z(1))
        .controlSurface(radius: z(7))
        .background(MenuAnchorView(anchor: anchor))
        .fixedSize()
    }

    /// Under the button, its right edge at the button's: the button ends its header.
    private func showMenu() {
        guard let view = anchor.view else { return }
        let menu = ContextMenus.openFileMenu(opening, subtitle: subtitle, repository)
        menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.width - menu.size.width, y: -4), in: view)
    }
}
