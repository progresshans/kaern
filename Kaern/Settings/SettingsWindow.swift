import AppKit
import KaernKit
import SwiftUI

/// Kaern › Settings… (⌘,): General, Accounts, Git, Diff, Open In and Advanced as toolbar tabs, like
/// every Mac app's settings. The window title follows the pane.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    enum Pane: String, CaseIterable {
        case general = "General", accounts = "Accounts", git = "Git", diff = "Diff", openIn = "Open In", advanced = "Advanced"

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .accounts: "person.crop.circle"
            case .git: "arrow.triangle.branch"
            case .diff: "rectangle.split.2x1"
            case .openIn: "arrow.up.forward.app"
            case .advanced: "slider.horizontal.3"
            }
        }
    }

    private let tabs = NSTabViewController()

    private init() {
        tabs.tabStyle = .toolbar
        tabs.canPropagateSelectedChildViewControllerTitle = true
        for pane in Pane.allCases {
            let host = NSHostingController(rootView: SettingsPaneView(pane: pane).environment(AppModel.shared).zoomed())
            host.sizingOptions = [.preferredContentSize]
            host.title = pane.rawValue
            let item = NSTabViewItem(viewController: host)
            item.label = pane.rawValue
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.rawValue)
            tabs.addTabViewItem(item)
        }
        let window = AppWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.toolbarStyle = .preference
        super.init(window: window)
        window.delegate = self
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ pane: Pane? = nil) {
        if let pane, let index = Pane.allCases.firstIndex(of: pane) {
            tabs.selectedTabViewItemIndex = index
        }
        window?.makeKeyAndOrderFront(nil)
    }

    var currentPane: Pane { Pane.allCases[max(0, tabs.selectedTabViewItemIndex)] }

    /// Sign In to GitHub… from a failure: Accounts with the sign-in sheet open for that host.
    func showSignIn(host: String) {
        show(.accounts)
        SettingsRouter.shared.signInHost = host
    }

    /// Open In with its + sheet open (the debug driver's pictures).
    func showAddOpenItem() {
        show(.openIn)
        SettingsRouter.shared.addsOpenItem = true
    }
}

/// Asks a pane to do something when the window opens on it (the sign-in sheet, the Open In + sheet).
@MainActor @Observable
final class SettingsRouter {
    static let shared = SettingsRouter()
    var signInHost: String?
    var addsOpenItem = false
}

// MARK: - Layout

/// One pane: its rows on the content color, then the note that these are app-wide settings.
private struct SettingsPaneView: View {
    let pane: SettingsWindowController.Pane

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch pane {
                case .general: GeneralPane()
                case .accounts: AccountsPane()
                case .git: GitPane()
                case .diff: DiffPane()
                case .openIn: OpenInPane()
                case .advanced: AdvancedPane()
                }
            }
            .padding(EdgeInsets(top: z(24), leading: z(40), bottom: z(18), trailing: z(40)))
            .frame(maxWidth: .infinity, minHeight: z(430), alignment: .topLeading)
            K.sep.frame(height: 1)
            Text("These apply to every repository. Options for one repository are in Repository Settings (⌥⌘,).")
                .font(.system(size: z(11.5)))
                .foregroundStyle(K.label2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: z(12), leading: z(40), bottom: z(14), trailing: z(40)))
        }
        .frame(width: z(780))
        .fixedSize(horizontal: false, vertical: true)
        .background(K.content)
        .foregroundStyle(K.label)
    }
}

/// `.grid2`: right-aligned labels in a 170 pt column, controls on the right.
struct SettingsGrid<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: z(14), verticalSpacing: z(16)) {
            content
        }
    }
}

struct SettingsRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        GridRow {
            Text(label)
                .font(.system(size: z(13)))
                .frame(width: z(170), alignment: .trailing)
                .padding(.top, z(5))
            VStack(alignment: .leading, spacing: z(7)) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// `.chk`: a checkbox row, 26 pt tall so its text lines up with the row's label.
struct Checkbox: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.checkbox)
            .font(.system(size: z(13)))
            .frame(minHeight: z(26))
    }
}

/// `.hint`: gray help text under a control.
struct Hint: View {
    let text: String
    var strong = false

    init(_ text: String, strong: Bool = false) {
        self.text = text
        self.strong = strong
    }

    var body: some View {
        Text(text)
            .font(.system(size: z(11.5)))
            .lineSpacing(z(2))
            .foregroundStyle(strong ? K.label : K.label2)
            .frame(maxWidth: z(440), alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @AppStorage(SettingsKey.onLaunch, store: .kaern) private var onLaunch = LaunchBehavior.reopen
    @AppStorage(SettingsKey.groupFolders, store: .kaern) private var groupFolders = true
    @AppStorage(SettingsKey.repositorySwitching, store: .kaern) private var switching = RepositorySwitching.tabs
    @AppStorage(SettingsKey.listShowsBranch, store: .kaern) private var listShowsBranch = true
    @AppStorage(SettingsKey.listFoldsNarrow, store: .kaern) private var listFoldsNarrow = true
    @AppStorage(SettingsKey.toolbarMarksAttention, store: .kaern) private var toolbarMarksAttention = true
    @AppStorage(SettingsKey.tabCharacters, store: .kaern) private var tabCharacters = 12
    @AppStorage(SettingsKey.autoFetch, store: .kaern) private var autoFetch = true
    @AppStorage(SettingsKey.autoFetchMinutes, store: .kaern) private var autoFetchMinutes = 5
    @AppStorage("KaernPullStrategy", store: .kaern) private var pull = PullChoice.fastForwardIfPossible
    @AppStorage(SettingsKey.theme, store: .kaern) private var theme = AppTheme.system
    @State private var checksForUpdates = UpdateController.shared.automaticallyChecksForUpdates
    @State private var getsBetaVersions = UpdateController.shared.getsBetaVersions

    var body: some View {
        SettingsGrid {
            SettingsRow(label: "On launch:") {
                Picker("On launch", selection: $onLaunch) {
                    Text(switching == .tabs ? "Reopen the tabs from last time" : "Reopen the repositories from last time").tag(LaunchBehavior.reopen)
                    Text("Show the welcome window").tag(LaunchBehavior.welcome)
                    Text("Open nothing").tag(LaunchBehavior.nothing)
                }
                .labelsHidden()
                .fixedSize()
                Hint(onLaunch == .reopen
                     ? (switching == .tabs ? "Kaern saves your tabs and groups itself" : "Kaern saves your open repositories and groups itself")
                        + ", so they come back even when macOS doesn’t restore windows."
                     : "Last time’s \(switching == .tabs ? "tabs wait" : "repositories wait") behind the Reopen button of the welcome window.")
            }
            SettingsRow(label: "Switch repositories:") {
                HStack(alignment: .top, spacing: z(10)) {
                    ForEach(RepositorySwitching.allCases, id: \.self) { mode in
                        SwitchingModeButton(mode: mode, isOn: switching == mode)
                            .onTapGesture { switching = mode }
                    }
                }
                .padding(.top, -z(2))
                Hint(switchingDescription, strong: true)
                Hint("Quick Open (⇧⌘O) and Window › Repositories (⇧⌘R) work with every option. Changing it keeps your open repositories and groups.")
            }
            SettingsRow(label: switching == .tabs ? "Tabs:" : "Repository list:") {
                Checkbox("Group repositories from the same folder", isOn: $groupFolders)
                switch switching {
                case .tabs:
                    HStack(spacing: z(7)) {
                        Text("Shrink a tab until it shows")
                        Picker("Characters kept", selection: $tabCharacters) {
                            ForEach([8, 12, 16], id: \.self) { Text("\($0)").tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Text("characters, then scroll")
                    }
                    .font(.system(size: z(13)))
                case .sidebar:
                    Checkbox("Show the current branch under each name", isOn: $listShowsBranch)
                    Checkbox("Fold into icons when the window is narrower than 1,100 pt", isOn: $listFoldsNarrow)
                case .toolbar:
                    Checkbox("Mark the button when another repository needs attention", isOn: $toolbarMarksAttention)
                }
            }
            SettingsRow(label: "Fetch:") {
                HStack(spacing: z(7)) {
                    Checkbox("Fetch in the background every", isOn: $autoFetch)
                    Picker("Fetch interval", selection: $autoFetchMinutes) {
                        Text("1 minute").tag(1)
                        Text("5 minutes").tag(5)
                        Text("15 minutes").tag(15)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(!autoFetch)
                }
                .font(.system(size: z(13)))
            }
            SettingsRow(label: "Pull:") {
                Picker("Default pull", selection: $pull) {
                    Text("Fast-forward if possible").tag(PullChoice.fastForwardIfPossible)
                    Text("Fast-forward only").tag(PullChoice.fastForwardOnly)
                    Text("Rebase").tag(PullChoice.rebase)
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow(label: "Appearance:") {
                SegmentedChoice(options: [(AppTheme.system, "System"), (.light, "Light"), (.dark, "Dark")], selection: $theme, label: "Appearance")
                    .padding(.top, 1)
            }
            if UpdateController.isAvailable {
                SettingsRow(label: "Updates:") {
                    Checkbox("Check for updates automatically", isOn: $checksForUpdates)
                    Checkbox("Get beta versions", isOn: $getsBetaVersions)
                    Button("Check Now") { UpdateController.shared.checkForUpdates() }
                        .disabled(!UpdateController.shared.canCheckForUpdates)
                    Hint("Kaern looks for a new version once a day and asks before installing it. Betas come before each release and change more often.")
                }
            }
        }
        .onChange(of: checksForUpdates) { UpdateController.shared.automaticallyChecksForUpdates = checksForUpdates }
        .onChange(of: getsBetaVersions) { UpdateController.shared.getsBetaVersions = getsBetaVersions }
        .onChange(of: theme) { AppSettings.applyTheme() }
        .onChange(of: switching) { NotificationCenter.default.post(name: .kaernSettingsChanged, object: SettingsKey.repositorySwitching) }
        .onChange(of: autoFetch) { NotificationCenter.default.post(name: .kaernSettingsChanged, object: SettingsKey.autoFetch) }
        .onChange(of: autoFetchMinutes) { NotificationCenter.default.post(name: .kaernSettingsChanged, object: SettingsKey.autoFetch) }
    }
}

extension GeneralPane {
    /// The line under the three layouts.
    var switchingDescription: String {
        switch switching {
        case .tabs:
            "Every open repository is a tab at the top of the window, grouped by folder. Best when you move between a handful of repositories all day."
        case .sidebar:
            "Repositories are listed down the left with their branch and status, so you can see every repository’s state at once. Press ‹ to fold the list into colored icons when you need the width."
        case .toolbar:
            "One clean row: a repository button sits next to the branch and opens the list. Gives the graph the most room; other repositories are one click away."
        }
    }
}

/// `.mode`: a thumbnail of the layout and its name.
private struct SwitchingModeButton: View {
    let mode: RepositorySwitching
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        VStack(spacing: z(5)) {
            SwitchingThumbnail(mode: mode)
                .frame(width: z(74), height: z(50))
                .clipShape(RoundedRectangle(cornerRadius: z(7), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: z(7), style: .continuous)
                    .strokeBorder(isOn ? K.accent : K.sepStrong, lineWidth: 1))
                .background(RoundedRectangle(cornerRadius: z(8), style: .continuous).fill(isOn ? K.accentSoft : .clear).padding(-z(3)))
            Text(title)
                .font(KFont.weighted(11.5, isOn ? 0.4 : 0.23))
                .foregroundStyle(isOn ? K.accentText : K.label)
            // Every option keeps this line, so the three are the same height and line up; only Tabs shows it.
            Text("DEFAULT")
                .font(KFont.weighted(9.5, 0.4))
                .tracking(0.3)
                .foregroundStyle(K.label3)
                .padding(.top, -z(3))
                .opacity(mode == .tabs ? 1 : 0)
        }
        .frame(width: z(86))
        .padding(EdgeInsets(top: z(6), leading: z(4), bottom: z(5), trailing: z(4)))
        .background(RoundedRectangle(cornerRadius: z(9), style: .continuous).fill(hovering && isEnabled && !isOn ? K.hover : .clear))
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    private var title: String {
        switch mode {
        case .tabs: "Tabs"
        case .sidebar: "Sidebar"
        case .toolbar: "Toolbar"
        }
    }
}

/// `.th-tabs` / `.th-sidebar` / `.th-toolbar`, drawn in the board's sizes (74 × 50).
private struct SwitchingThumbnail: View {
    let mode: RepositorySwitching

    var body: some View {
        Canvas { context, size in
            // Drawn in the board's sizes, in a canvas that's at the zoom.
            var context = context
            context.scaleBy(x: UIScale.value, y: UIScale.value)
            let size = CGSize(width: size.width / UIScale.value, height: size.height / UIScale.value)
            func fill(_ rect: CGRect, _ color: Color, radius: CGFloat = 2) {
                context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(color))
            }
            func lines(left: CGFloat, top: CGFloat, count: Int) {
                for index in 0..<count {
                    fill(CGRect(x: left, y: top + CGFloat(index) * 8, width: size.width - left - 6, height: 4), K.chip2)
                }
            }
            fill(CGRect(origin: .zero, size: size), K.content, radius: 0)
            switch mode {
            case .tabs:
                fill(CGRect(x: 0, y: 0, width: size.width, height: 9), K.band, radius: 0)
                fill(CGRect(x: 6, y: 2, width: 16, height: 7), K.accent)
                fill(CGRect(x: 24, y: 2, width: 16, height: 7), K.label3)
                lines(left: 6, top: 15, count: 4)
            case .sidebar:
                fill(CGRect(x: 0, y: 0, width: size.width, height: 7), K.chip2, radius: 0)
                fill(CGRect(x: 0, y: 0, width: 22, height: size.height), K.band, radius: 0)
                fill(CGRect(x: 4, y: 6, width: 14, height: 4), K.accent)
                for index in 1...3 { fill(CGRect(x: 4, y: 6 + CGFloat(index) * 8, width: 14, height: 4), K.label3) }
                lines(left: 28, top: 14, count: 3)
            case .toolbar:
                fill(CGRect(x: 0, y: 0, width: size.width, height: 11), K.chip2, radius: 0)
                fill(CGRect(x: 6, y: 3, width: 30, height: 5), K.accent, radius: z(3))
                fill(CGRect(x: 38, y: 3, width: 18, height: 5), K.label3, radius: z(3))
                lines(left: 6, top: 17, count: 4)
            }
        }
    }
}

// MARK: - Accounts

/// A GitHub or GitLab account Kaern signed in to: with a token, which lives in the Keychain (git's credential helper), or
/// in the browser (`GitHubSignIns`). This is only who it is.
struct HostingAccount: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case github, gitlab }

    var kind: Kind
    var host: String
    var login: String
    var name: String?
    var userID: Int?
    var email: String?
    /// Clone with HTTPS or SSH.
    var clonesWithSSH = false
    /// (Accounts from before there was that don't have it.)
    var signedInWithBrowser: Bool?

    var usesBrowser: Bool { signedInWithBrowser == true }

    var id: String { "\(host)/\(login)" }

    var initials: String {
        let source = (name?.isEmpty == false ? name! : login)
        let words = source.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" || $0 == "." })
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.joined().isEmpty ? "?" : letters.joined()
    }

    var noreplyEmail: String? {
        guard kind == .github, let userID else { return nil }
        return "\(userID)+\(login)@users.noreply.\(host)"
    }

    /// Reading the list observes it, so what's open while you sign in (Create's "Also publish to
    /// GitHub", Clone's account list) shows the account right away.
    @MainActor static var all: [HostingAccount] {
        get {
            _ = AccountsChange.shared.count
            guard let data = UserDefaults.kaern.data(forKey: SettingsKey.accounts),
                  let list = try? JSONDecoder().decode([HostingAccount].self, from: data) else { return [] }
            return list
        }
        set {
            UserDefaults.kaern.set(try? JSONEncoder().encode(newValue), forKey: SettingsKey.accounts)
            AccountsChange.shared.count += 1
            NotificationCenter.default.post(name: .kaernSettingsChanged, object: SettingsKey.accounts)
        }
    }

    /// Signed in: it takes the place of the same account from before, and keeps what was chosen for it. Every open
    /// repository hears of it (`AppModel.observeSettings`).
    @MainActor func add() {
        var all = Self.all
        var account = self
        if let index = all.firstIndex(where: { $0.id == id }) {
            account.clonesWithSSH = all[index].clonesWithSSH
            if all[index].usesBrowser, !usesBrowser { GitHubSignIns.shared.remove(all[index]) }
            all[index] = account
        } else {
            all.append(account)
        }
        Self.all = all
    }

    /// Signed out: what it signed in with goes too.
    @MainActor func remove() {
        Self.all.removeAll { $0.id == id }
        if usesBrowser {
            GitHubSignIns.shared.remove(self)
        } else if let runner = AppModel.shared.runner {
            Task { await runner.rejectCredential(host: host, username: login) }
        }
    }

    /// The account for a remote's host, if one is signed in.
    @MainActor static func account(forHost host: String) -> HostingAccount? {
        all.first { $0.host.caseInsensitiveCompare(host) == .orderedSame }
    }
}

/// Counts changes to the signed-in accounts (see `HostingAccount.all`).
@MainActor @Observable
final class AccountsChange {
    static let shared = AccountsChange()
    var count = 0
}

private struct AccountsPane: View {
    @Environment(AppModel.self) private var app
    @State private var accounts = HostingAccount.all
    @State private var selection: String?
    @State private var signingIn = false
    @State private var signInHost = "github.com"
    @State private var identity: (name: String?, email: String?) = (nil, nil)
    /// Sign Out… and the list's − ask first: the token leaves the Keychain.
    @State private var asksToSignOut = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: z(28)) {
                VStack(alignment: .leading, spacing: z(8)) {
                    accountList
                    HStack(spacing: 0) {
                        SmallSquareButton(title: "+", label: "Add account") {
                    signInHost = "github.com"
                    signingIn = true
                }
                        SmallSquareButton(title: "−", label: "Remove account") { asksToSignOut = selected != nil }
                            .disabled(selected == nil)
                    }
                }
                if let account = selected {
                    details(account)
                } else {
                    Text(accounts.isEmpty
                         ? "Sign in to GitHub or GitLab so Kaern can fetch and push over HTTPS. With GitHub it shows your repositories’ pull requests too."
                         : "Choose an account.")
                        .font(.system(size: z(12.5)))
                        .foregroundStyle(K.label2)
                        .frame(maxWidth: z(360), alignment: .leading)
                        .padding(.top, z(8))
                }
            }
            Text(selected?.usesBrowser == true
                 ? "Kaern keeps this sign-in in the Keychain and gives it to the git it runs. Terminal’s git goes on with its own."
                 : "Kaern keeps each token in the Keychain through git’s credential helper — the same place Terminal’s git looks.")
                .font(.system(size: z(11.5)))
                .foregroundStyle(K.label2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, z(52))
        }
        .sheet(isPresented: $signingIn) {
            SignInSheet(initialHost: signInHost) { selection = $0.id }
                .environment(app)
        }
        .onAppear {
            accounts = HostingAccount.all
            if selection == nil { selection = accounts.first?.id }
            takeSignInRequest()
        }
        .onChange(of: SettingsRouter.shared.signInHost) { takeSignInRequest() }
        // Signed in here, or from the pull requests' page meanwhile.
        .onChange(of: AccountsChange.shared.count) {
            accounts = HostingAccount.all
            if selected == nil { selection = accounts.first?.id }
        }
        .task(id: selection) { await loadIdentity() }
        .alert(selected.map { "Sign out of \($0.login) on \($0.host)?" } ?? "Sign out?", isPresented: $asksToSignOut) {
            Button("Sign Out", role: .destructive) { removeSelected() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text((selected?.usesBrowser == true ? "Kaern takes this sign-in out of the Keychain and ends it on GitHub." : "Kaern takes its token out of the Keychain.")
                + " Your repositories stay as they are; to fetch or push over HTTPS on this server, you sign in again.")
        }
    }

    private var selected: HostingAccount? { accounts.first { $0.id == selection } }

    private func takeSignInRequest() {
        guard let host = SettingsRouter.shared.signInHost else { return }
        SettingsRouter.shared.signInHost = nil
        signInHost = host
        signingIn = true
    }

    private var accountList: some View {
        VStack(spacing: z(2)) {
            ForEach(accounts) { account in
                let isOn = account.id == selection
                Button { selection = account.id } label: {
                    HStack(spacing: z(9)) {
                        Text(account.initials)
                            .font(.system(size: z(10), weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: z(26), height: z(26))
                            .background(Circle().fill(account.kind == .gitlab ? Color(nsColor: K.hex(0xc2410c)) : Color(nsColor: K.hex(0x2f62c8))))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.login).font(.system(size: z(12.5), weight: .bold))
                            Text(account.host).font(.system(size: z(11.5))).foregroundStyle(isOn ? .white.opacity(0.85) : K.label2)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(isOn ? .white : K.label)
                    .padding(.horizontal, z(8))
                    .frame(height: z(44))
                    .background(RoundedRectangle(cornerRadius: z(7), style: .continuous).fill(isOn ? K.sel : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(z(6))
        .frame(width: z(230), height: z(250), alignment: .top)
        .background(RoundedRectangle(cornerRadius: z(9), style: .continuous).fill(K.field)
            .overlay(RoundedRectangle(cornerRadius: z(9), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 0.5)))
    }

    private func details(_ account: HostingAccount) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: z(14), verticalSpacing: z(14)) {
            GridRow {
                label("Account:")
                Text(account.login).font(.system(size: z(13))).padding(.top, z(5))
            }
            GridRow {
                label("Server:")
                Text(account.host).font(.system(size: z(13))).padding(.top, z(5))
            }
            GridRow {
                label("Signed in:")
                Text((account.usesBrowser ? "in the browser" : "with a token") + " · in the Keychain").font(.system(size: z(13))).padding(.top, z(5))
            }
            GridRow {
                label("Clone with:")
                SegmentedChoice(options: [(false, "HTTPS"), (true, "SSH")], selection: Binding(
                    get: { account.clonesWithSSH },
                    set: { value in update(account) { $0.clonesWithSSH = value } }
                ), label: "Clone protocol")
                .padding(.top, 1)
            }
            if !commitIdentities(account).isEmpty {
                GridRow {
                    label("Commit as:")
                    Picker("Commit identity", selection: Binding(
                        get: { identity.email ?? "" },
                        set: { email in setIdentity(account, email: email) }
                    )) {
                        if let email = identity.email, !commitIdentities(account).contains(where: { $0.email == email }) {
                            Text("\(identity.name ?? "") (\(email))").tag(email)
                        }
                        ForEach(commitIdentities(account), id: \.email) { option in
                            Text(option.title).tag(option.email)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            GridRow {
                Color.clear.frame(width: z(100), height: 1)
                HStack(spacing: z(8)) {
                    Button("Sign Out…") { asksToSignOut = true }
                    if account.usesBrowser, let page = GitHubSignIns.shared.app?.settingsPage {
                        Button("Manage on GitHub…") { NSWorkspace.shared.open(page) }
                            .help("What Kaern may open on GitHub, and asking an organization’s owners to approve it")
                    }
                }
                .controlSize(.regular)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: z(13))).frame(width: z(100), alignment: .trailing).padding(.top, z(5))
    }

    private struct Identity { var title: String; var email: String }

    private func commitIdentities(_ account: HostingAccount) -> [Identity] {
        let name = account.name?.isEmpty == false ? account.name! : account.login
        var options: [Identity] = []
        if let noreply = account.noreplyEmail { options.append(Identity(title: "\(name) (noreply)", email: noreply)) }
        if let email = account.email, !email.isEmpty { options.append(Identity(title: "\(name) (\(email))", email: email)) }
        return options
    }

    private func setIdentity(_ account: HostingAccount, email: String) {
        guard let runner = app.runner, !email.isEmpty else { return }
        let name = account.name?.isEmpty == false ? account.name! : account.login
        Task {
            try? await runner.setGlobalConfig("user.name", name)
            try? await runner.setGlobalConfig("user.email", email)
            await loadIdentity()
        }
    }

    private func loadIdentity() async {
        guard let runner = app.runner else { return }
        async let name = runner.globalConfig("user.name")
        async let email = runner.globalConfig("user.email")
        identity = (await name, await email)
    }

    private func update(_ account: HostingAccount, _ change: (inout HostingAccount) -> Void) {
        guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        change(&accounts[index])
        HostingAccount.all = accounts
    }

    private func removeSelected() {
        selected?.remove()
        accounts = HostingAccount.all
        selection = accounts.first?.id
    }
}

/// `.apm button`: + and − under a list.
private struct SmallSquareButton: View {
    let title: String
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: z(13), weight: .semibold))
                .frame(width: z(24), height: z(22))
                .controlSurface(radius: z(5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

/// Add account: the server, and either the browser (github.com) or a personal access token, checked with the server before
/// it's stored in the Keychain.
struct SignInSheet: View {
    var initialHost = "github.com"
    /// Who signed in.
    var completion: (HostingAccount) -> Void = { _ in }
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var server = "github.com"
    @State private var otherHost = ""
    @State private var token = ""
    @State private var checking = false
    @State private var failure: String?
    /// The check with the server; Cancel stops it, so an answer that comes later adds nothing.
    @State private var check: Task<Void, Never>?
    private let browser = BrowserSignIn.shared

    private var canUseBrowser: Bool { GitHubSignIns.shared.canSignIn(to: host) }
    private var hasToken: Bool { !token.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: z(12)) {
            Text("Sign In").font(.system(size: z(13), weight: .bold))
            if browser.isWaiting { waiting } else { form }
        }
        .padding(z(20))
        .frame(width: z(420))
        .onAppear {
            if initialHost == "github.com" || initialHost == "gitlab.com" {
                server = initialHost
            } else {
                server = "enterprise"
                otherHost = initialHost
            }
        }
        .onChange(of: browser.count) {
            browser.account.map(completion)
            dismiss()
        }
    }

    @ViewBuilder
    private var waiting: some View {
        HStack(alignment: .firstTextBaseline, spacing: z(9)) {
            Spinner(size: 13).alignmentGuide(.firstTextBaseline) { $0[.bottom] - z(2) }
            VStack(alignment: .leading, spacing: z(3)) {
                Text("Waiting for GitHub…").font(.system(size: z(12.5), weight: .semibold))
                Text("Finish in your browser. Kaern picks it up by itself.").font(.system(size: z(12))).foregroundStyle(K.label2)
            }
        }
        .padding(.vertical, z(6))
        HStack(spacing: z(8)) {
            Button("Open the Page Again") { browser.openAgain() }
            Spacer(minLength: 0)
            Button("Cancel") { browser.cancel() }
                .keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder
    private var form: some View {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: z(10), verticalSpacing: z(10)) {
                GridRow {
                    Text("Server").foregroundStyle(K.label2).gridColumnAlignment(.trailing)
                    Picker("Server", selection: $server) {
                        Text("GitHub (github.com)").tag("github.com")
                        Text("GitLab (gitlab.com)").tag("gitlab.com")
                        Divider()
                        Text("GitHub Enterprise…").tag("enterprise")
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if server == "enterprise" {
                    GridRow {
                        Text("Host").foregroundStyle(K.label2)
                        TextField("github.example.com", text: $otherHost)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                if canUseBrowser {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        VStack(alignment: .leading, spacing: z(5)) {
                            Button("Sign In with Browser…") { browser.start() }
                                .keyboardShortcut(hasToken ? nil : .defaultAction)
                            Text(browser.failure ?? "You sign in on github.com, so Kaern never sees your password.")
                                .font(.system(size: z(11.5)))
                                .foregroundStyle(browser.failure == nil ? K.label2 : K.err)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.bottom, z(6))
                    }
                }
                GridRow {
                    Text(canUseBrowser ? "Or a token" : "Token").foregroundStyle(K.label2)
                    SecureField("Personal access token", text: $token)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(signIn)
                }
            }
            .font(.system(size: z(12.5)))
            Text(note)
                .font(.system(size: z(11.5)))
                .foregroundStyle(failure == nil ? K.label2 : K.err)
                .fixedSize(horizontal: false, vertical: true)
            if let page = tokenPage {
                Button(server == "gitlab.com" ? "Create a Token on GitLab…" : "Create a Token on GitHub…") { NSWorkspace.shared.open(page) }
                    .buttonStyle(.link)
                    .font(.system(size: z(12)))
            }
            HStack(spacing: z(8)) {
                if checking { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
                Button("Cancel") {
                    check?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Sign In", action: signIn)
                    .keyboardShortcut(canUseBrowser && !hasToken ? nil : .defaultAction)
                    .disabled(checking || !hasToken || host.isEmpty)
            }
    }

    private var host: String {
        server == "enterprise" ? otherHost.trimmingCharacters(in: .whitespaces).lowercased() : server
    }

    private var note: String {
        if let failure { return failure }
        return server == "gitlab.com"
            ? "Use a token with the read_api, read_repository and write_repository scopes."
            : "Use a token with the repo scope (classic), or with Contents and Pull requests read and write (fine-grained)."
    }

    private var tokenPage: URL? {
        switch server {
        case "github.com": URL(string: "https://github.com/settings/tokens/new?scopes=repo,read:user,user:email&description=Kaern")
        case "gitlab.com": URL(string: "https://gitlab.com/-/user_settings/personal_access_tokens?name=Kaern&scopes=read_api,read_repository,write_repository")
        default: otherHost.isEmpty ? nil : URL(string: "https://\(host)/settings/tokens/new?scopes=repo,read:user,user:email&description=Kaern")
        }
    }

    private func signIn() {
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = host
        guard !secret.isEmpty, !host.isEmpty, !checking, let runner = app.runner else { return }
        checking = true
        failure = nil
        let isGitLab = server == "gitlab.com"
        check = Task {
            do {
                let user = isGitLab
                    ? try await GitLabClient.user(host: host, token: secret)
                    : try await GitHubClient(baseURL: GitHubAccess.apiURL(for: host), token: secret).user()
                // Cancelled while the server answered: no token in the Keychain, no account.
                try Task.checkCancellation()
                try await runner.approveCredential(host: host, username: user.login, secret: secret)
                let account = HostingAccount(kind: isGitLab ? .gitlab : .github, host: host, login: user.login, name: user.name,
                                             userID: user.id, email: user.email)
                account.add()
                completion(account)
                checking = false
                dismiss()
            } catch let error as HostingError where error.isUnauthorized {
                failure = "\(host) didn’t accept this token. Check that you copied all of it and that it hasn’t expired."
                checking = false
            } catch {
                if !Task.isCancelled { failure = "Couldn’t sign in: \(error.localizedDescription)" }
                checking = false
            }
        }
    }
}

// MARK: - Git

private struct GitPane: View {
    @Environment(AppModel.self) private var app
    @State private var name = ""
    @State private var email = ""
    @State private var branch = ""
    @State private var signs = false
    @State private var signingKey: String?
    @State private var lineEndings = "keep"
    @State private var loaded = false
    @State private var failure: String?

    var body: some View {
        SettingsGrid {
            SettingsRow(label: "Name:") {
                field($name, label: "Name", key: "user.name")
            }
            SettingsRow(label: "Email:") {
                field($email, label: "Email", key: "user.email")
                Hint("Saved in your global Git config. Repository Settings (⌥⌘,) can override it per repository.")
            }
            SettingsRow(label: "New repositories:") {
                HStack(spacing: z(7)) {
                    Text("Default branch name").font(.system(size: z(13)))
                    field($branch, label: "Default branch name", key: "init.defaultBranch", width: 110)
                }
            }
            SettingsRow(label: "Signing:") {
                Checkbox("Sign commits with my SSH key", isOn: Binding(get: { signs }, set: { setSigning($0) }))
                    .disabled(!signs && signingKey == nil)
                if !signs && signingKey == nil {
                    Hint("No SSH key found in ~/.ssh. Create one with ssh-keygen, then turn this on.")
                } else if let signingKey {
                    Hint("Uses \(Formatters.abbreviatedPath(signingKey)).")
                }
            }
            SettingsRow(label: "Line endings:") {
                Picker("Line endings", selection: Binding(get: { lineEndings }, set: { setLineEndings($0) })) {
                    Text("Keep as they are").tag("keep")
                    Text("Convert to LF on commit").tag("input")
                }
                .labelsHidden()
                .fixedSize()
            }
            if let failure {
                SettingsRow(label: "") { Hint(failure) }
            }
        }
        .disabled(!loaded)
        .task { await load() }
    }

    private func field(_ text: Binding<String>, label: String, key: String, width: CGFloat = 320) -> some View {
        TextField(label, text: text)
            .textFieldStyle(.roundedBorder)
            .font(.system(size: z(13)))
            .frame(width: z(width))
            .labelsHidden()
            .onSubmit { save(key, text.wrappedValue) }
            .onChange(of: text.wrappedValue) { old, new in
                guard loaded else { return }
                // Saved a moment after typing stops, and on Return.
                pending[key] = new
                scheduleSave()
            }
    }

    @State private var pending: [String: String] = [:]
    @State private var saveTask: Task<Void, Never>?

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            for (key, value) in pending { save(key, value) }
            pending = [:]
        }
    }

    private func save(_ key: String, _ value: String) {
        guard let runner = app.runner else { return }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        Task {
            do {
                try await runner.setGlobalConfig(key, trimmed.isEmpty ? nil : trimmed)
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func load() async {
        guard let runner = app.runner else { return }
        async let name = runner.globalConfig("user.name")
        async let email = runner.globalConfig("user.email")
        async let branch = runner.globalConfig("init.defaultBranch")
        async let sign = runner.globalConfig("commit.gpgsign")
        async let signingFormat = runner.globalConfig("gpg.format")
        async let key = runner.globalConfig("user.signingkey")
        async let autocrlf = runner.globalConfig("core.autocrlf")
        self.name = await name ?? ""
        self.email = await email ?? ""
        self.branch = await branch ?? ""
        let format = await signingFormat
        self.signs = (await sign)?.lowercased() == "true" && format == "ssh"
        self.signingKey = await key ?? Self.defaultSSHKey()
        self.lineEndings = (await autocrlf) == "input" ? "input" : "keep"
        // Let the fields settle before typing counts as a change.
        try? await Task.sleep(for: .milliseconds(50))
        loaded = true
    }

    /// `~/.ssh/id_ed25519.pub` (or the RSA / ECDSA one) when there's one.
    private static func defaultSSHKey() -> String? {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ssh")
        for name in ["id_ed25519.pub", "id_ecdsa.pub", "id_rsa.pub"] {
            let path = folder.appending(path: name).path(percentEncoded: false)
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        return nil
    }

    private func setSigning(_ on: Bool) {
        guard let runner = app.runner else { return }
        signs = on
        let key = signingKey
        Task {
            do {
                if on {
                    try await runner.setGlobalConfig("gpg.format", "ssh")
                    if await runner.globalConfig("user.signingkey") == nil, let key { try await runner.setGlobalConfig("user.signingkey", key) }
                    try await runner.setGlobalConfig("commit.gpgsign", "true")
                } else {
                    try await runner.setGlobalConfig("commit.gpgsign", "false")
                }
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func setLineEndings(_ value: String) {
        lineEndings = value
        guard let runner = app.runner else { return }
        Task { try? await runner.setGlobalConfig("core.autocrlf", value == "input" ? "input" : nil) }
    }
}

// MARK: - Diff

private struct DiffPane: View {
    @AppStorage(DiffPreferences.layoutKey, store: .kaern) private var layout = DiffLayout.split
    @AppStorage(SettingsKey.diffContext, store: .kaern) private var context = 3
    @AppStorage(SettingsKey.diffWords, store: .kaern) private var words = true
    @AppStorage(SettingsKey.diffSyntax, store: .kaern) private var syntax = true
    @AppStorage(SettingsKey.diffWrap, store: .kaern) private var wraps = true
    @AppStorage(DiffPreferences.ignoreWhitespaceKey, store: .kaern) private var ignoresWhitespace = false
    @AppStorage(SettingsKey.diffFontName, store: .kaern) private var fontName = ""
    @AppStorage(SettingsKey.diffFontSize, store: .kaern) private var fontSize = 12.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsGrid {
                SettingsRow(label: "Default view:") {
                    SegmentedChoice(options: [(DiffLayout.split, "Split"), (.unified, "Unified")], selection: $layout, label: "Default diff view")
                        .padding(.top, 1)
                    Hint("Every diff opens this way. Switch one diff with the Split / Unified control or ⌥⌘D.")
                }
                SettingsRow(label: "Context:") {
                    HStack(spacing: z(7)) {
                        Text("Show")
                        Picker("Context lines", selection: $context) {
                            ForEach([3, 5, 10], id: \.self) { Text("\($0)").tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Text("unchanged lines around each change")
                    }
                    .font(.system(size: z(13)))
                }
                SettingsRow(label: "Display:") {
                    VStack(alignment: .leading, spacing: 0) {
                        Checkbox("Highlight the changed words in a line", isOn: $words)
                        Checkbox("Color the code: keywords, strings, comments", isOn: $syntax)
                        Checkbox("Wrap long lines", isOn: $wraps)
                        Checkbox("Ignore whitespace-only changes", isOn: $ignoresWhitespace)
                    }
                }
                SettingsRow(label: "Font:") {
                    HStack(spacing: z(10)) {
                        Text(fontDescription).font(.system(size: z(13)))
                        Button("Choose…") { DiffFontPicker.shared.show() }
                    }
                }
            }
            DiffPreview(layout: layout, font: previewFont)
                .padding(.leading, z(184))
                .padding(.top, z(22))
        }
        .onChange(of: context) { reloadDiffs() }
        .onChange(of: ignoresWhitespace) { reloadDiffs() }
    }

    private var fontDescription: String {
        _ = fontName
        _ = fontSize
        return AppSettings.diffFontDescription
    }

    private var previewFont: Font {
        _ = fontName
        _ = fontSize
        return Font(AppSettings.diffFont)
    }

    private func reloadDiffs() {
        for controller in AppModel.shared.windows {
            guard let tab = controller.model.activeTab else { continue }
            AppModel.shared.repository(for: tab.path).reloadDiffs()
        }
    }
}

/// `.prev`: two lines of AlphaVersion.swift in the chosen layout and font.
private struct DiffPreview: View {
    let layout: DiffLayout
    let font: Font

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Preview")
                Spacer()
                Text(layout == .split ? "Split — before on the left, after on the right" : "Unified — one column")
            }
            .font(.system(size: z(11), weight: .semibold))
            .foregroundStyle(K.hunkText)
            .padding(.horizontal, z(10))
            .padding(.vertical, z(4))
            .background(K.hunk)
            if layout == .split {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        line(13, "    let marketing: String", nil)
                        line(14, "    let build: Int", K.delBg)
                        line(15, "", nil)
                    }
                    K.sep.frame(width: 1)
                    VStack(spacing: 0) {
                        line(13, "    let marketing: String", nil)
                        line(14, "    let alpha: Int", K.addBg)
                        line(15, "", nil)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    line(13, "    let marketing: String", nil)
                    line(14, "  - let build: Int", K.delBg)
                    line(14, "  + let alpha: Int", K.addBg)
                }
            }
        }
        .font(font)
        .clipShape(RoundedRectangle(cornerRadius: z(9), style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: z(9), style: .continuous).strokeBorder(K.sepStrong, lineWidth: 0.5))
    }

    private func line(_ number: Int, _ text: String, _ fill: Color?) -> some View {
        HStack(spacing: 0) {
            Text("\(number)")
                .foregroundStyle(K.label2)
                .frame(width: z(34), alignment: .trailing)
                .padding(.trailing, z(8))
            Text(text).foregroundStyle(K.code)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .frame(height: z(20))
        .background(fill ?? .clear)
    }
}

/// Diff › Font › Choose…: the system font panel, saving what's picked.
@MainActor
final class DiffFontPicker: NSObject {
    static let shared = DiffFontPicker()

    func show() {
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        manager.setSelectedFont(AppSettings.diffFont, isMultiple: false)
        manager.orderFrontFontPanel(self)
    }

    @objc func changeFont(_ sender: Any?) {
        let manager = NSFontManager.shared
        let font = manager.convert(AppSettings.diffFont)
        let isSystemMono = font.fontName.hasPrefix(".") || font.familyName == NSFont.monospacedSystemFont(ofSize: z(12), weight: .regular).familyName
        UserDefaults.kaern.set(isSystemMono ? "" : font.fontName, forKey: SettingsKey.diffFontName)
        UserDefaults.kaern.set(Double(font.pointSize), forKey: SettingsKey.diffFontSize)
    }
}

// MARK: - Advanced

private struct AdvancedPane: View {
    @Environment(AppModel.self) private var app
    @AppStorage(GitLocator.userPathKey, store: .kaern) private var gitPath = ""
    @AppStorage(SettingsKey.sshAgent, store: .kaern) private var sshAgent = true
    @AppStorage(SettingsKey.watchFiles, store: .kaern) private var watchFiles = true
    @AppStorage(SettingsKey.historyLoading, store: .kaern) private var historyLoading = HistoryLoading.pages
    @State private var chosen: (path: String, version: String?)?
    @State private var choiceError: String?

    var body: some View {
        SettingsGrid {
            SettingsRow(label: "Git:") {
                HStack(spacing: z(10)) {
                    Text(currentGit)
                        .font(.system(size: z(13)))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(app.git.map { "\($0.url.path(percentEncoded: false)) · \($0.version ?? "")" } ?? "")
                    Button("Choose…", action: choose)
                    if !gitPath.isEmpty {
                        Button("Use Default") { setGitPath("") }
                    }
                }
                Hint("Kaern runs this git, so your config, hooks, credential helpers and LFS all apply.")
                if let choiceError {
                    Hint(choiceError).foregroundStyle(K.err)
                }
                if needsRelaunch {
                    HStack(spacing: z(8)) {
                        Hint("Kaern switches to \(gitPath.isEmpty ? "the default git" : Formatters.abbreviatedPath(gitPath)) the next time it opens.")
                        Button("Relaunch Now") { Relauncher.relaunch() }
                            .controlSize(.small)
                    }
                }
            }
            SettingsRow(label: "SSH:") {
                Checkbox("Use the SSH agent (ssh-agent, 1Password)", isOn: $sshAgent)
                if sshAgent != launchSSHAgent {
                    Hint("Applies the next time Kaern opens.")
                }
                SavedPassphrasesRow()
            }
            SettingsRow(label: "File changes:") {
                Checkbox("Refresh as soon as files change on disk", isOn: $watchFiles)
                if !watchFiles {
                    Hint("Kaern refreshes when you come back to it and after its own actions.")
                }
            }
            SettingsRow(label: "Large repositories:") {
                Picker("History loading", selection: $historyLoading) {
                    Text("Load history as you scroll").tag(HistoryLoading.pages)
                    Text("Load all history").tag(HistoryLoading.all)
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow(label: "Command log:") {
                Button("Show Command Log…") { CommandLogWindowController.shared.show(repository: nil) }
                Hint("Every git command Kaern ran, with its output — useful for bug reports.")
            }
        }
        .onChange(of: watchFiles) { NotificationCenter.default.post(name: .kaernSettingsChanged, object: SettingsKey.watchFiles) }
    }

    /// The SSH setting the running git was started with.
    private var launchSSHAgent: Bool { app.launchUsesSSHAgent }

    /// "/usr/bin/git — 2.50.1" (the version number without Apple's build).
    private var currentGit: String {
        guard let git = app.git else { return "Looking for git…" }
        let version = git.version?.split(separator: " ").first.map(String.init)
        return Formatters.abbreviatedPath(git.url.path(percentEncoded: false)) + (version.map { " — \($0)" } ?? "")
    }

    /// The chosen path differs from the git this launch runs.
    private var needsRelaunch: Bool {
        guard let git = app.git else { return false }
        if gitPath.isEmpty { return git.source == .userChoice }
        return git.url.path(percentEncoded: false) != gitPath
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = true
        panel.showsHiddenFiles = true
        panel.prompt = "Use This Git"
        panel.message = "Choose the git executable Kaern should run (for example /opt/homebrew/bin/git)."
        panel.directoryURL = URL(filePath: "/usr/local/bin")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let path = url.resolvingSymlinksInPath().path(percentEncoded: false)
            guard FileManager.default.isExecutableFile(atPath: path),
                  let version = await GitRunner(executableURL: URL(filePath: path)).version() else {
                choiceError = "\(url.lastPathComponent) isn’t a git Kaern can run."
                return
            }
            choiceError = nil
            chosen = (path, version)
            setGitPath(url.path(percentEncoded: false))
        }
    }

    private func setGitPath(_ path: String) {
        gitPath = path
    }
}

/// Quits and opens Kaern again (a new git or SSH setting).
@MainActor
enum Relauncher {
    static func relaunch() {
        let path = Bundle.main.bundleURL.path(percentEncoded: false)
        #if DEBUG
        // A test instance comes back on its own test session, in the background.
        let testArguments = SessionStore.testSessionPath != nil ? TestSession.launchArguments : nil
        #else
        let testArguments: [String]? = nil
        #endif
        let open = testArguments == nil ? "/usr/bin/open \"$0\"" : "/usr/bin/open -n -g \"$0\" --args \"$@\""
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        // Waits for this process to end, then opens the app again.
        process.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; " + open, path]
            + (testArguments ?? [])
        try? process.run()
        NSApp.terminate(nil)
    }
}

/// Settings › Advanced › SSH: what Kaern does when ssh asks for a key's passphrase, the keys whose passphrase it
/// remembers in your Keychain (`SSHPassphrases`), and Forget.
private struct SavedPassphrasesRow: View {
    @State private var keys: [String] = []

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: z(8)) {
            Hint(keys.isEmpty
                 ? "When ssh asks for a key’s passphrase or about a new server, Kaern asks you, and can remember the passphrase in your Keychain."
                 : "Kaern remembers the passphrase of " + keys.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
                   + " in your Keychain.")
            if !keys.isEmpty {
                Button("Forget") {
                    SSHPassphrases.forgetAll()
                    keys = SSHPassphrases.keys
                }
                .controlSize(.small)
            }
        }
        .onAppear { keys = SSHPassphrases.keys }
    }
}
