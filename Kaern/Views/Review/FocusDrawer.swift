import KaernKit
import SwiftUI

/// Focus mode's bottom drawer (`.drawer`, 330 pt unless dragged): the selection's title and facts,
/// its files on the left (working-copy files with a checkbox to stage them) and the picked file's diff.
struct FocusDrawer: View {
    static var height: CGFloat { z(330) }

    @Bindable var repository: RepositoryModel
    let height: CGFloat
    let close: () -> Void
    @AppStorage(DiffPreferences.layoutKey, store: .kaern) private var layout = DiffLayout.split
    @AppStorage(SettingsKey.diffWords, store: .kaern) private var words = true
    @AppStorage(SettingsKey.diffSyntax, store: .kaern) private var syntax = true
    @State private var expanded: Set<String> = []
    /// The rows of the files looked at, kept from one pass to the next (`DiffRowCache`).
    @State private var rowCache = DiffRowCache(capacity: 12)
    /// The file list has keyboard focus: ↑ ↓ show the file above or below.
    @FocusState private var filesFocused: Bool

    var body: some View {
        let files = repository.reviewFiles
        let current = files.flatMap { files in files.first { $0.path == repository.drawerPath } ?? files.first }
        VStack(spacing: 0) {
            header
            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(files ?? []) { file in
                                DrawerFileRow(repository: repository, file: file, isCurrent: file.path == current?.path) {
                                    filesFocused = true
                                    repository.drawerPath = file.path
                                }
                                .id(file.path)
                            }
                        }
                        .padding(.horizontal, z(8))
                        .padding(.vertical, z(4))
                    }
                    .arrowKeySteps($filesFocused) { step($0, files: files ?? [], current: current, proxy: proxy) }
                }
                .frame(width: z(310))
                .overlay(alignment: .trailing) { K.sep.frame(width: 1) }
                Group {
                    if let current, let special = current.special {
                        SpecialFileView(file: current, special: special, repository: repository)
                    } else if let current {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                let limit = expanded.contains(current.path) ? Int.max : 2_000
                                ForEach(rowCache.rows(for: current, layout: layout, limit: limit, words: words, syntax: syntax)) { item in
                                    DiffRowView(item: item, repository: repository) { expanded.insert(current.path) }
                                }
                            }
                        }
                        .diffSideScrolling(resetKey: current.path + "\(layout)")
                    } else if files == nil {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Text("No changes").font(.system(size: z(13))).foregroundStyle(K.label2)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(K.content)
            }
        }
        .frame(height: height)
        .background(K.inspector)
        .overlay(alignment: .top) { K.sepStrong.frame(height: 1) }
        .shadow(color: .black.opacity(0.06), radius: z(9), y: -6)
        .diffSettings()
        .onAppear { repository.diffViewers += 1 }
        .onDisappear { repository.diffViewers -= 1 }
    }

    /// ↑ / ↓: shows the file above or below, scrolled into view.
    private func step(_ offset: Int, files: [ReviewFile], current: ReviewFile?, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !files.isEmpty else { return .ignored }
        let index = current.flatMap { current in files.firstIndex { $0.path == current.path } }
        let next = ArrowKeyStep.target(from: index, by: offset, count: files.count)
        guard next != index else { return .handled }
        repository.drawerPath = files[next].path
        proxy.scrollTo(files[next].path)
        return .handled
    }

    /// `.dhead`: title, facts, Split / Unified, Review All, ×.
    private var header: some View {
        HStack(spacing: z(10)) {
            Text(title)
                .font(.system(size: z(13), weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            Text(meta)
                .font(.system(size: z(12)))
                .foregroundStyle(K.label2)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 0)
            SegmentedChoice(options: [(DiffLayout.split, "Split"), (.unified, "Unified")], selection: $layout, label: "Diff layout")
            GhostButton(title: "Review All") { repository.review = ReviewState(showsAllFiles: true) }
            Button(action: close) {
                Icon(Icons.closeLarge, size: 12)
                    .foregroundStyle(K.label2)
                    .frame(width: z(26), height: z(26))
                    .contentShape(Circle())
            }
            .buttonStyle(HoverPlateStyle(radius: z(13)))
            .accessibilityLabel("Close details")
        }
        .padding(.leading, z(16))
        .padding(.trailing, z(10))
        .frame(height: z(40))
        .overlay(alignment: .bottom) { K.sep.frame(height: 1) }
    }

    private var title: String {
        switch repository.selection {
        case .workingCopy: return "Uncommitted changes"
        case .commit(let id): return repository.commits.first { $0.id == id }?.subject ?? String(id.prefix(7))
        }
    }

    private var meta: String {
        switch repository.selection {
        case .workingCopy:
            return Formatters.count(repository.changeCount, "file", "files") + " · \(repository.stagedCount) staged"
        case .commit(let id):
            guard let commit = repository.commits.first(where: { $0.id == id }) else { return "" }
            return "\(commit.author.name) · \(Formatters.historyDate(commit.author.date)) · \(commit.shortID)"
        }
    }
}

/// A file in the drawer's list: a checkbox for working-copy files, then the file.
private struct DrawerFileRow: View {
    let repository: RepositoryModel
    let file: ReviewFile
    let isCurrent: Bool
    let show: () -> Void

    var body: some View {
        HStack(spacing: z(2)) {
            if file.isWorking {
                let staged = file.hasStaged
                StageCheckbox(isOn: staged, label: (staged ? "Unstage " : "Stage ") + file.path) {
                    if staged { repository.unstage([file.path]) } else { repository.stage([file.path]) }
                }
                .disabled(!repository.canChangeIndex)
            }
            Button(action: show) {
                HStack(spacing: z(7)) {
                    StatusTile(letter: file.letter, selected: isCurrent)
                    FilePathText(path: file.path, selected: isCurrent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    LineCounts(additions: file.additions, deletions: file.deletions, selected: isCurrent)
                }
                .padding(.horizontal, z(6))
                .frame(height: KMetric.fileRow)
                .background(RoundedRectangle(cornerRadius: z(6), style: .continuous).fill(isCurrent ? K.sel : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(file.path)
        }
    }
}

/// `.cbx`: the system checkbox, 14 pt, with 4 pt on each side.
struct StageCheckbox: View {
    let isOn: Bool
    let label: String
    let toggle: () -> Void

    var body: some View {
        Toggle(label, isOn: Binding(get: { isOn }, set: { _ in toggle() }))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: z(22), height: KMetric.fileRow)
            .accessibilityLabel(label)
    }
}
