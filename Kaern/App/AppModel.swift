import AppKit
import KaernKit
import Observation
import OSLog

/// App-wide state: the git Kaern runs, the open windows and the repositories their tabs show.
///
/// Repositories live in a registry keyed by folder, so a tab's model stays alive while other
/// tabs are selected (switching never reloads), and two windows showing the same repository
/// share one model.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var git: GitLocator.Resolution?
    private(set) var runner: GitRunner?
    private(set) var windows: [MainWindowController] = []
    private(set) var lastClosed: Session.ClosedWindow?
    private(set) var recent: [Session.RecentRepository] = []
    /// The window whose menu commands apply (the key window, or the last one that was).
    private(set) var activeWindow: MainWindowController?
    /// The start window, while it's open (`showWelcome`).
    private(set) var welcome: WelcomeWindowController?
    /// Settings › Advanced › Use the SSH agent as this launch started git (changes apply next launch).
    private(set) var launchUsesSSHAgent = true

    @ObservationIgnored private var repositories: [String: RepositoryModel] = [:]
    @ObservationIgnored private let store = SessionStore()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var preloadTask: Task<Void, Never>?
    @ObservationIgnored var isTerminating = false
    /// Closed tabs per window, for Reopen Closed Tab (⇧⌘T).
    @ObservationIgnored private var closedTabs: [UUID: [ClosedTab]] = [:]
    @ObservationIgnored private static let log = Logger(subsystem: "com.progresshans.kaern", category: "app")

    struct ClosedTab {
        var path: String
        var group: TabGroup?
    }

    // MARK: Launch and quit

    /// Restores the last session (or shows the start window) and locates git.
    func launch() {
        let session = store.load()
        lastClosed = session.lastClosed
        recent = session.recent

        // A window without tabs isn't brought back: the start window stands for no repository.
        var states = session.windows.filter { !$0.tabs.isEmpty }
        // General › On launch: anything but "Reopen" keeps last time's front window behind the
        // start window's Reopen button instead of opening it.
        let behavior = AppSettings.onLaunch
        if behavior != .reopen, let front = states.first {
            lastClosed = Session.ClosedWindow(window: front, date: .now)
            states = []
        }

        // Back to front, so the first saved window ends up in front and key.
        for state in states.reversed() {
            let model = WindowModel(state: state)
            for tab in model.tabs { _ = repository(for: tab.path) }
            addWindow(model)
        }
        // Nothing to reopen: the start window, unless On launch is "Open nothing".
        if windows.isEmpty, behavior != .nothing { showWelcome() }
        updateVisibility()
        // Repositories open in the session belong in the recent list too.
        for controller in windows {
            for tab in controller.model.tabs where !recent.contains(where: { $0.path == tab.path }) {
                let group = tab.group.flatMap { controller.model.group($0) }
                recent.append(Session.RecentRepository(path: tab.path, name: tab.name, groupName: group?.name,
                                                       groupColor: group?.color, lastOpened: .now))
            }
        }
        observeSettings()

        Task {
            let userPath = UserDefaults.kaern.string(forKey: GitLocator.userPathKey)
            let resolution = await GitLocator.resolve(userPath: userPath)
            git = resolution
            GitHubSignIns.shared.updateServers()
            launchUsesSSHAgent = AppSettings.usesSSHAgent
            // Every command goes to Window › Command Log (secrets masked by KaernKit). Without the
            // SSH agent (Settings › Advanced), git and ssh don't see SSH_AUTH_SOCK.
            #if DEBUG
            // A test instance's git config and credentials stay next to its session file.
            let testEnvironment = TestSession.gitEnvironment()
            #else
            let testEnvironment: [String: String] = [:]
            #endif
            runner = GitRunner(executableURL: resolution.url,
                               extraEnvironment: testEnvironment,
                               removedEnvironment: launchUsesSSHAgent ? [] : ["SSH_AUTH_SOCK"],
                               searchPath: LoginPath.searchPath,
                               askpass: AskpassServer.shared.start(),
                               signIns: GitHubSignIns.shared.forGit,
                               onCommand: { CommandLog.receive($0) })
            Self.log.info("Using git at \(resolution.url.path(percentEncoded: false), privacy: .public) (\(resolution.source.rawValue, privacy: .public)), version \(resolution.version ?? "unknown", privacy: .public)")
            startRepositories()
            AutoFetcher.shared.start()
        }
    }

    /// Settings that running parts of Kaern pick up right away.
    private func observeSettings() {
        let center = NotificationCenter.default
        center.addObserver(forName: .kaernSettingsChanged, object: nil, queue: .main) { [weak self] note in
            let key = note.object as? String
            MainActor.assumeIsolated {
                guard let self else { return }
                if key == SettingsKey.watchFiles {
                    for model in self.repositories.values { model.updateWatching() }
                }
                if key == SettingsKey.accounts {
                    GitHubSignIns.shared.updateServers()
                    PullRequestStore.keepOnlySignedIn()
                    for model in self.repositories.values { model.pullRequests.accountsChanged() }
                }
            }
        }
        // Coming back to Kaern refreshes the pull requests, and without the file watcher (Settings › Advanced) the rest.
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // An editor or a terminal may have been installed or removed meanwhile (OpenIn).
                OpenIn.refresh()
                guard let self else { return }
                for model in self.repositories.values where model.isVisible {
                    model.pullRequests.appBecameActive()
                    if !AppSettings.watchesFiles { model.refreshAfterActivation() }
                }
            }
        }
    }

    /// Saves now (on quit).
    func saveNow() {
        saveTask?.cancel()
        store.save(currentSession)
    }

    private var currentSession: Session {
        // Front to back, as macOS orders the windows.
        let ordered = NSApp.orderedWindows.compactMap { window in windows.first { $0.window === window } }
        let rest = windows.filter { controller in !ordered.contains { $0 === controller } }
        return Session(
            windows: (ordered + rest).map(\.model.state),
            lastClosed: lastClosed,
            recent: recent
        )
    }

    func scheduleSave() {
        guard !isTerminating else { return }
        refreshRecentGroups()
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            store.save(currentSession)
        }
    }

    // MARK: Windows

    @discardableResult
    func addWindow(_ model: WindowModel, show: Bool = true) -> MainWindowController {
        model.onChange = { [weak self] in self?.scheduleSave() }
        model.onActiveTabChange = { [weak self, weak model] in
            self?.updateVisibility()
            if let model { self?.noteRecent(model) }
        }
        let controller = MainWindowController(model: model, app: self)
        windows.append(controller)
        if show { controller.showWindow(nil) }
        if activeWindow == nil { activeWindow = controller }
        return controller
    }

    /// File › New Window: the start window, where what opens next becomes the new window.
    func newWindow() {
        showWelcome()
    }

    func windowBecameKey(_ controller: MainWindowController) {
        activeWindow = controller
    }

    func windowWillClose(_ controller: MainWindowController) {
        guard !isTerminating else { return }
        windows.removeAll { $0 === controller }
        if activeWindow === controller { activeWindow = windows.last }
        if !controller.model.tabs.isEmpty {
            lastClosed = Session.ClosedWindow(window: controller.model.state, date: .now)
        }
        closedTabs[controller.model.id] = nil
        releaseUnusedRepositories()
        updateVisibility()
        scheduleSave()
    }

    /// The Dock icon was clicked with no window open: the start window.
    func reopen() {
        if windows.isEmpty { showWelcome() }
    }

    /// Opens the last closed window's tabs in `window` (the start window's Reopen button), where
    /// that window was.
    func reopenLastSession(in window: WindowModel) {
        guard let closed = lastClosed else { return }
        let state = closed.window
        for tab in state.tabs { _ = repository(for: tab.path) }
        if window.frame == nil { window.frame = state.frame }
        window.restore(from: state)
        lastClosed = nil
        startRepositories()
        updateVisibility()
        scheduleSave()
    }

    // MARK: The start window

    /// Shows the start window, or brings it to the front, and returns the window model it holds:
    /// Open, Clone, Create and Reopen fill that model, and its first tab makes it a main window.
    @discardableResult
    func showWelcome() -> WindowModel {
        if let welcome {
            welcome.window?.makeKeyAndOrderFront(nil)
            return welcome.model
        }
        let model = pendingWindowModel()
        let controller = WelcomeWindowController(model: model, app: self)
        welcome = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        return model
    }

    /// A window model that becomes a main window when its first tab opens: the start window's, or
    /// one that opens folders while no window is open (Finder, the Repositories window).
    func pendingWindowModel() -> WindowModel {
        let model = WindowModel()
        model.onActiveTabChange = { [weak self, weak model] in
            guard let self, let model, model.activeTab != nil else { return }
            self.adopt(model)
        }
        return model
    }

    /// The first tab opened in a pending model: the model becomes a main window, in front, and the
    /// start window that held it closes. It happens as the tab opens, so the window's repositories
    /// are never taken for unused (`releaseUnusedRepositories`).
    private func adopt(_ model: WindowModel) {
        guard !windows.contains(where: { $0.model === model }) else { return }
        let controller = addWindow(model)
        controller.window?.makeKeyAndOrderFront(nil)
        if let welcome, welcome.model === model {
            self.welcome = nil
            welcome.close()
        }
        scheduleSave()
    }

    func welcomeWillClose(_ controller: WelcomeWindowController) {
        if welcome === controller { welcome = nil }
    }

    /// Where File › Open, Clone, Create and Open Recent put what they open: the start window when
    /// it's in front (or no main window is open), else the front main window.
    var openingWindow: WindowModel? {
        if let welcome, welcome.window?.isKeyWindow == true || activeWindow == nil { return welcome.model }
        return activeWindow?.model
    }

    /// The window that shows `model`: a main window, or the start window.
    func hostWindow(for model: WindowModel) -> NSWindow? {
        if let controller = windows.first(where: { $0.model === model }) { return controller.window }
        return welcome?.model === model ? welcome?.window : nil
    }

    // MARK: Repositories

    /// Every repository open in a tab, in tab order (windows front to back).
    var openRepositories: [RepositoryModel] {
        var seen = Set<String>()
        return windows.flatMap { $0.model.tabs.map(\.path) }.compactMap { path in
            guard seen.insert(path).inserted else { return nil }
            return repositories[path]
        }
    }

    /// The open repository at `path` (the folder a command ran in), if there's one.
    func openRepository(at path: String) -> RepositoryModel? {
        let trimmed = path.trimmingTrailingSlash
        return repositories[trimmed] ?? repositories.values.first { $0.repository?.root.path(percentEncoded: false).trimmingTrailingSlash == trimmed }
    }

    func repository(for path: String) -> RepositoryModel {
        if let model = repositories[path] { return model }
        let model = RepositoryModel(path: path)
        repositories[path] = model
        if let runner { model.start(runner: runner) }
        return model
    }

    private func startRepositories() {
        guard let runner else { return }
        // Visible tabs first; the rest get their light status.
        let ordered = repositories.values.sorted { $0.isVisible && !$1.isVisible }
        for model in ordered { model.start(runner: runner) }
        schedulePreload()
    }

    /// Which repositories are on screen: the selected tab of each window.
    func updateVisibility() {
        let visible = Set(windows.compactMap { $0.model.activeTab?.path })
        for (path, model) in repositories {
            model.isVisible = visible.contains(path)
        }
    }

    /// After launch, background tabs load their history one at a time, so the first switch to
    /// them is instant. Afterwards they only run the light status.
    private func schedulePreload() {
        preloadTask?.cancel()
        preloadTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            let order = windows.flatMap { $0.model.tabs.map(\.path) }
            for path in order {
                guard !Task.isCancelled else { return }
                guard let model = repositories[path] else { continue }
                // Wait for the light open to finish.
                var waited = 0
                while model.phase == .opening || model.phase == .waiting, waited < 100 {
                    try? await Task.sleep(for: .milliseconds(100))
                    waited += 1
                }
                if model.phase == .light {
                    await model.loadEverything()
                }
            }
        }
    }

    func releaseUnusedRepositoriesNow() {
        releaseUnusedRepositories()
    }

    private func releaseUnusedRepositories() {
        let used = Set(windows.flatMap { $0.model.tabs.map(\.path) })
        for (path, model) in repositories where !used.contains(path) {
            model.close()
            repositories[path] = nil
        }
    }

    /// Opens folders as tabs. Any folder inside a repository opens that repository; a folder
    /// that isn't in one opens as a tab that offers to create it (`openNow`).
    func open(_ urls: [URL], in window: WindowModel) {
        Task { await openNow(urls, in: window) }
    }

    func showOpenPanel(for window: WindowModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        panel.message = "Choose one or more repository folders to open as tabs."
        let host = hostWindow(for: window)
        let handler: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            self?.open(panel.urls, in: window)
        }
        if let host { panel.beginSheetModal(for: host, completionHandler: handler) } else { handler(panel.runModal()) }
    }

    // MARK: Tabs

    func close(_ tabIDs: [UUID], in window: WindowModel) {
        let before = window.state
        var stack = closedTabs[window.id] ?? []
        for id in tabIDs {
            guard let tab = window.tab(id) else { continue }
            stack.append(ClosedTab(path: tab.path, group: tab.group.flatMap { window.group($0) }))
        }
        closedTabs[window.id] = Array(stack.suffix(30))
        window.close(tabIDs)
        // The last tab: its window closes and, when no other window is open, the start window
        // comes with them behind its Reopen button.
        if window.tabs.isEmpty, let controller = windows.first(where: { $0.model === window }) {
            lastClosed = Session.ClosedWindow(window: before, date: .now)
            controller.window?.close()
            if windows.isEmpty { showWelcome() }
            return
        }
        releaseUnusedRepositories()
        updateVisibility()
    }

    var canReopenClosedTab: Bool {
        guard let window = activeWindow?.model else { return false }
        return !(closedTabs[window.id] ?? []).isEmpty
    }

    func reopenClosedTab(in window: WindowModel) {
        guard var stack = closedTabs[window.id], let last = stack.popLast() else { return }
        closedTabs[window.id] = stack
        _ = repository(for: last.path)
        window.open(paths: [last.path])
        if let group = last.group, let tab = window.tabs.first(where: { $0.path == last.path }) {
            if window.group(group.id) != nil {
                window.add(tab.id, to: group.id)
            } else {
                // The group went with its last tab. Its other closed tabs come back into the new
                // one, not each into a group of its own.
                let revived = window.group(window.newGroup(named: group.name, color: group.color, with: [tab.id]))
                closedTabs[window.id] = closedTabs[window.id]?.map { closed in
                    closed.group?.id == group.id ? ClosedTab(path: closed.path, group: revived) : closed
                }
            }
        }
        updateVisibility()
    }

    /// Moves a tab (with its group's name and color) into a window of its own.
    func moveToNewWindow(_ tabID: UUID, from window: WindowModel) {
        guard let tab = window.tab(tabID), window.tabs.count > 1 else { return }
        let group = tab.group.flatMap { window.group($0) }
        window.close([tabID])
        let model = WindowModel()
        model.open(paths: [tab.path])
        if let group {
            model.newGroup(named: group.name, color: group.color, with: model.tabs.map(\.id))
        }
        let controller = addWindow(model)
        controller.window?.makeKeyAndOrderFront(nil)
        updateVisibility()
        scheduleSave()
    }

    func retry(_ repository: RepositoryModel) {
        guard let runner else { return }
        repository.start(runner: runner)
    }

    // MARK: Recent repositories

    private func noteRecent(_ window: WindowModel) {
        guard let tab = window.activeTab else { return }
        noteRecent(path: tab.path, in: window)
    }

    /// A repository that isn't open in any window (a clone that didn't open a tab).
    func noteRecent(path: String, name: String) {
        recent.removeAll { $0.path == path }
        recent.insert(Session.RecentRepository(path: path, name: name, groupName: nil, groupColor: nil, lastOpened: .now), at: 0)
        if recent.count > 30 { recent.removeLast(recent.count - 30) }
        scheduleSave()
    }

    func noteRecent(path: String, in window: WindowModel) {
        guard let tab = window.tabs.first(where: { $0.path == path }) else { return }
        let group = tab.group.flatMap { window.group($0) }
        recent.removeAll { $0.path == tab.path }
        recent.insert(Session.RecentRepository(path: tab.path, name: tab.name, groupName: group?.name,
                                               groupColor: group?.color, lastOpened: .now), at: 0)
        if recent.count > 30 { recent.removeLast(recent.count - 30) }
        scheduleSave()
    }

    /// Keeps each recent repository's folder group current (the start window groups the list
    /// by it).
    private func refreshRecentGroups() {
        for controller in windows {
            let model = controller.model
            for tab in model.tabs {
                guard let index = recent.firstIndex(where: { $0.path == tab.path }) else { continue }
                let group = tab.group.flatMap { model.group($0) }
                if recent[index].groupName != group?.name || recent[index].groupColor != group?.color {
                    recent[index].groupName = group?.name
                    recent[index].groupColor = group?.color
                }
            }
        }
    }

    /// Recent repositories that aren't open in `window`.
    func recentNotOpen(in window: WindowModel) -> [Session.RecentRepository] {
        let open = Set(window.tabs.map(\.path))
        return recent.filter { !open.contains($0.path) }
    }

    func forgetRecent(_ path: String) {
        recent.removeAll { $0.path == path }
        scheduleSave()
    }

    func clearRecent() {
        recent.removeAll()
        scheduleSave()
    }
}

extension WindowModel {
    /// Replaces the strip with a saved window's tabs (Reopen N Tabs).
    func restore(from state: Session.WindowState) {
        let restored = WindowModel(state: state)
        restoreContents(of: restored)
    }
}

extension String {
    var trimmingTrailingSlash: String {
        hasSuffix("/") && count > 1 ? String(dropLast()) : self
    }
}
