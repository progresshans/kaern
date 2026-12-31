import AppKit
import AuthenticationServices
import KaernKit
import Observation

/// Signing in to GitHub in the browser. There's one at a time, whatever it was begun from: the pull requests' page, the
/// sidebar, or the sign-in sheet, which all show it. The system opens the page in your browser, where you may be signed in
/// already, and hands what GitHub answers to the Kaern that asked, so nothing else on the Mac has to know `kaern://`.
@MainActor @Observable
final class BrowserSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = BrowserSignIn()

    private(set) var isWaiting = false
    /// Why the last one came to nothing, in a sentence.
    private(set) var failure: String?
    /// How many went well, for what's open to notice.
    private(set) var count = 0
    /// Who the last one signed in.
    @ObservationIgnored private(set) var account: HostingAccount?

    @ObservationIgnored private var authorization: GitHubAuthorization?
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    /// How many pages were opened: what an earlier one ends with doesn't count.
    @ObservationIgnored private var opened = 0
    /// The code is being made into a token.
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The page a check opens in place of the browser.
    var page: URL? { isWaiting ? authorization?.page : nil }

    func start() {
        guard let app = GitHubSignIns.shared.app else { return }
        stop()
        failure = nil
        isWaiting = true
        authorization = GitHubAuthorization(app: app)
        openPage()
    }

    /// The page again, for a window that was closed or lost behind others.
    func openAgain() {
        guard isWaiting, task == nil else { return }
        openPage()
    }

    func cancel() {
        stop()
        failure = nil
    }

    private func stop() {
        task?.cancel()
        task = nil
        authorization = nil
        isWaiting = false
        closePage()
    }

    private func closePage() {
        let old = session
        session = nil
        old?.cancel()
    }

    private func openPage() {
        guard let authorization else { return }
        closePage()
        #if DEBUG
        // A test instance opens no browser: the check asks its stand-in for the page (`BrowserSignIn.page`).
        if TestSession.stem != nil { return }
        #endif
        opened += 1
        let session = ASWebAuthenticationSession(url: authorization.page, callback: .customScheme(GitHubOAuthApp.callback.scheme ?? "kaern"),
                                                 completionHandler: Self.ending(of: opened))
        session.presentationContextProvider = self
        self.session = session
        if !session.start() { fail("Couldn’t open the page in your browser.") }
    }

    /// The system calls this on a queue of its own.
    nonisolated private static func ending(of number: Int) -> @Sendable (URL?, (any Error)?) -> Void {
        { callback, error in
            let wasClosed = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            let reason = error?.localizedDescription
            Task { @MainActor in shared.pageEnded(number, callback: callback, wasClosed: wasClosed, reason: reason) }
        }
    }

    private func pageEnded(_ number: Int, callback: URL?, wasClosed: Bool, reason: String?) {
        // One that was closed for the page to open again, or by Cancel.
        guard number == opened, session != nil else { return }
        session = nil
        if let callback {
            receive(callback)
        } else if wasClosed {
            stop()
        } else {
            fail("Couldn’t open the page in your browser" + (reason.map { ": " + $0 } ?? "."))
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible } ?? ASPresentationAnchor()
    }

    /// What GitHub sent back.
    func receive(_ callback: URL) {
        guard isWaiting, task == nil, let authorization, let app = GitHubSignIns.shared.app else { return }
        let code: String
        do {
            code = try authorization.code(from: callback)
        } catch {
            fail(Self.sentence(for: error))
            return
        }
        NSApp.activate()
        task = Task { [weak self] in
            var given: GitHubSignInToken?
            do {
                let token = try await app.token(for: code, of: authorization)
                given = token
                let user = try await GitHubClient(baseURL: app.apiURL, token: token.access).user()
                try Task.checkCancellation()
                await self?.signedIn(user, with: token)
            } catch {
                guard Task.isCancelled else {
                    self?.fail(Self.sentence(for: error))
                    return
                }
                // Cancelled, and maybe begun again since: nothing is said about this one, and a token it got already ends on GitHub.
                if let given { Task { try? await app.revoke(given) } }
            }
        }
    }

    private func signedIn(_ user: HostingUser, with token: GitHubSignInToken) async {
        var account = HostingAccount(kind: .github, host: "github.com", login: user.login, name: user.name, userID: user.id, email: user.email)
        account.signedInWithBrowser = true
        await GitHubSignIns.shared.keep(token, for: account)
        guard !Task.isCancelled else {
            // Cancelled while it was kept.
            GitHubSignIns.shared.remove(account)
            return
        }
        account.add()
        self.account = account
        task = nil
        stop()
        count += 1
        if let tab = AppModel.shared.activeWindow?.model.activeTab {
            AppModel.shared.repository(for: tab.path).showToast("Signed in as \(account.login)")
        }
    }

    private func fail(_ sentence: String) {
        stop()
        failure = sentence
    }

    private static func sentence(for error: any Error) -> String {
        switch error {
        case let problem as GitHubSignInProblem: sentence(for: problem)
        case let error as HostingError: "GitHub didn’t say who signed in: \(error.message)"
        default: sentence(for: GitHubSignInProblem.unreachable)
        }
    }

    private static func sentence(for problem: GitHubSignInProblem) -> String {
        switch problem {
        case .denied: "You cancelled on GitHub’s page, so Kaern isn’t signed in."
        case .unexpected: "What came back wasn’t the answer to this sign-in. Try again."
        case .over: "GitHub took this sign-in back. Try again."
        case .unreachable: "Couldn’t reach GitHub to finish signing in. Check the connection, then try again."
        case .refused(let said): "GitHub didn’t sign you in: " + said + (said.hasSuffix(".") ? "" : ".")
        }
    }
}
