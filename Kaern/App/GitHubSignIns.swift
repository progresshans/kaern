import CryptoKit
import Foundation
import KaernKit
import Security

/// What you signed in with in the browser: one sign-in per account, which only Kaern uses, in the login Keychain ("Kaern
/// GitHub sign-in"). When a token is about to end, Kaern gets the next; the git Kaern starts asks for it here
/// (`GitSignIns`). More than one Kaern on this Mac has the same sign-in: when another one got the next token, GitHub turns
/// down the one from before, and the Keychain has the good one.
@MainActor
final class GitHubSignIns {
    static let shared = GitHubSignIns()

    /// The OAuth App this build signs in as. `nil`: none is built in, and there's only signing in with a token.
    let app: GitHubOAuthApp? = {
        #if DEBUG
        if TestSession.stem != nil {
            // A test instance signs in at the check's stand-in, and nowhere else.
            let arguments = UserDefaults.standard
            guard let id = arguments.string(forKey: "KaernGitHubClientID"), var app = GitHubOAuthApp(clientID: id, clientSecret: "check-secret") else { return nil }
            app.apiURL = GitHubAccess.apiURL(for: "github.com")
            app.webURL = GitHubSignIns.testServer ?? URL(string: "https://github.invalid")!
            return app
        }
        #endif
        let info = Bundle.main.infoDictionary ?? [:]
        return GitHubOAuthApp(clientID: info["KaernGitHubClientID"] as? String ?? "", clientSecret: info["KaernGitHubClientSecret"] as? String ?? "")
    }()

    private let keychain: SignInKeychain = {
        #if DEBUG
        if let stem = TestSession.stem { return SignInKeychain(file: URL(filePath: stem + ".sign-ins.json")) }
        #endif
        return SignInKeychain(file: nil)
    }()

    /// For the gits Kaern starts.
    let forGit: GitSignIns? = Bundle.main.executableURL.map { GitSignIns(program: $0.path(percentEncoded: false)) }

    /// The tokens as they were read or written last, by account. (The Keychain isn't asked for every request: a build with
    /// another signature makes macOS ask you each time.)
    private var known: [String: GitHubSignInToken] = [:]
    /// The accounts whose token the Keychain didn't take: it's good until Kaern quits.
    private var unsaved: Set<String> = []
    /// The next token is on its way, by account.
    private var renewals: [String: Task<String, any Error>] = [:]
    /// The tokens git was given since Kaern started, as digests: what git says about one of them is Kaern's to hear, and never
    /// goes on to your own helpers.
    private var given: Set<String> = []
    /// The tokens a server turned down, by account.
    private var turnedDown: [String: String] = [:]

    /// The browser can be used to sign in to `host`: Kaern's app is registered on github.com, and a server of a company's own
    /// doesn't know it.
    func canSignIn(to host: String) -> Bool { app != nil && host.lowercased() == "github.com" }

    // MARK: Keeping

    func keep(_ token: GitHubSignInToken, for account: HostingAccount) async {
        turnedDown[account.id] = nil
        let before = await kept(account.id, read: true)
        // (The next token of the one before may be on its way: it isn't wanted anymore. Who waits for it gets this one.)
        renewals.removeValue(forKey: account.id)?.cancel()
        await save(token, for: account.id)
        end(before)
    }

    /// Signing out: it's gone here, and the token ends on GitHub too.
    func remove(_ account: HostingAccount) {
        renewals.removeValue(forKey: account.id)?.cancel()
        turnedDown[account.id] = nil
        Task {
            let token = await kept(account.id, read: true)
            known[account.id] = nil
            unsaved.remove(account.id)
            await keychain.write(nil, for: account.id)
            end(token)
        }
    }

    /// The account's token. `read`: as it's in the Keychain now.
    private func kept(_ id: String, read: Bool = false) async -> GitHubSignInToken? {
        if !read || unsaved.contains(id), let token = known[id] { return token }
        guard let token = await keychain.read(id) else { return known[id] }
        known[id] = token
        return token
    }

    private func save(_ token: GitHubSignInToken, for id: String) async {
        known[id] = token
        if await keychain.write(token, for: id) { unsaved.remove(id) } else { unsaved.insert(id) }
    }

    /// GitHub is told that a token isn't used anymore. When it can't be, the token is left there; nobody has it.
    private func end(_ token: GitHubSignInToken?) {
        guard let app, let token else { return }
        Task { try? await app.revoke(token) }
    }

    /// The accounts changed: which servers git asks Kaern about.
    func updateServers() {
        let hosts = Set(HostingAccount.all.filter(\.usesBrowser).map(\.host))
        forGit?.set(hosts.sorted().map(Self.server(of:)))
    }

    /// `https://github.com`, as git has it in what it asks.
    private static func server(of host: String) -> String {
        #if DEBUG
        if let testServer { return testServer.absoluteString }
        #endif
        return "https://\(host.lowercased())"
    }

    #if DEBUG
    /// `http://127.0.0.1:<port>`: the check's stand-in for GitHub (`-KaernGitHubAPI`), whose git server is there too.
    static let testServer: URL? = {
        guard TestSession.stem != nil, let api = UserDefaults.standard.string(forKey: "KaernGitHubAPI").flatMap(URL.init(string:)) else { return nil }
        var server = URLComponents()
        (server.scheme, server.host, server.port) = (api.scheme, api.host(), api.port)
        return server.url
    }()
    #endif

    // MARK: Tokens

    /// The account's token. `instead`: one that a server just turned down.
    func token(for account: HostingAccount, instead turnedDown: String? = nil) async throws(HostingProblem) -> String {
        guard let kept = await kept(account.id, read: turnedDown != nil) else { throw .signInTurnedDown }
        if kept.access != turnedDown, !kept.isEnding() { return kept.access }
        // It doesn't get another by itself.
        if kept.refresh == nil {
            guard kept.access != turnedDown, kept.isGood() else { throw .signInTurnedDown }
            return kept.access
        }
        let renewal = renewals[account.id] ?? Task { try await self.renew(account.id, instead: turnedDown) }
        renewals[account.id] = renewal
        defer { if renewals[account.id] == renewal { renewals[account.id] = nil } }
        do {
            return try await renewal.value
        } catch let problem as HostingProblem {
            throw problem
        } catch {
            // Signed in again meanwhile: with that one. (Or signed out.)
            guard let now = await self.kept(account.id), now.access != kept.access, now.isGood() else { throw .signInTurnedDown }
            return now.access
        }
    }

    private func renew(_ id: String, instead turnedDown: String?) async throws -> String {
        // One Kaern at a time on this Mac: a refresh token is good once.
        let lock = await keychain.lock()
        defer { lock?.release() }
        guard var kept = await kept(id, read: true) else { throw HostingProblem.signInTurnedDown }
        // Another one was faster.
        if kept.access != turnedDown, !kept.isEnding() { return kept.access }
        /// It isn't over yet, so it's used while there's no next one.
        let last = kept.access != turnedDown && kept.isGood() ? kept.access : nil
        guard let app else {
            guard let last else { throw HostingProblem.signInTurnedDown }
            return last
        }
        do {
            let next = try await app.renewed(kept)
            // (Signed out meanwhile, or in again: it doesn't come back, nor in the place of the new one.)
            guard !Task.isCancelled else { throw CancellationError() }
            await save(next, for: id)
            return next.access
        } catch GitHubSignInProblem.over {
            guard !Task.isCancelled else { throw CancellationError() }
            // Asking with it again gives the same answer.
            kept.refresh = nil
            await save(kept, for: id)
            guard let last else { throw HostingProblem.signInTurnedDown }
            return last
        } catch let problem as GitHubSignInProblem {
            guard last == nil else { return kept.access }
            if case .refused(let said) = problem { throw HostingProblem.failed(said) }
            throw HostingProblem.unreachable
        }
    }

    /// Kaern quits: the next token of a sign-in that's on its way is kept first. GitHub gives it once.
    var isRenewing: Bool { !renewals.isEmpty }

    func finishRenewing() async {
        let end = ContinuousClock.now + .seconds(5)
        while isRenewing, .now < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: git's questions

    /// What git asks Kaern's executable (`GitCredentialHelper`): whose token to use at a server, or how it went with it.
    /// `ok` false: it's not Kaern's, and git's question goes to your own helpers.
    func answer(_ question: GitCredentialHelper.Question, repository: String) async -> AskpassReply {
        switch question.operation {
        case .get:
            guard let account = account(for: question, repository: repository) else { return .no }
            // git doesn't ask again when a token is turned down, so it gets the one that's in the Keychain now.
            _ = await kept(account.id, read: true)
            // Turned down before: another one, or none.
            guard let token = try? await token(for: account, instead: turnedDown[account.id]) else { return .no }
            turnedDown[account.id] = nil
            given.insert(Self.digest(token))
            return AskpassReply(ok: true, answer: GitCredentialHelper.answer(username: account.login, password: token, expires: known[account.id]?.expires))
        case .store:
            return AskpassReply(ok: question.password.map(Self.digest).map(given.contains) == true)
        case .erase:
            guard let password = question.password, given.contains(Self.digest(password)) else { return .no }
            if let account = account(for: question, repository: repository) { turnedDown[account.id] = password }
            return AskpassReply(ok: true)
        }
    }

    /// The account git's question is about: the one in the remote's address, or else the one the repository's pull requests
    /// are read with.
    private func account(for question: GitCredentialHelper.Question, repository: String) -> HostingAccount? {
        let there = HostingAccount.all.filter { $0.usesBrowser && Self.server(of: $0.host) == question.server }
        if let name = question.username { return there.first { $0.login.caseInsensitiveCompare(name) == .orderedSame } }
        let reader = AppModel.shared.openRepository(at: repository)?.pullRequests.login
        return there.first { $0.login == reader } ?? there.first
    }

    private static func digest(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Where the browser's sign-ins are kept: a login Keychain item per account. A test instance has a file next to its session
/// instead, and never reads or writes the Keychain.
nonisolated struct SignInKeychain: Sendable {
    /// A test instance's.
    let file: URL?
    private static let service = "Kaern GitHub sign-in"
    /// The Keychain may ask first (it's locked): that never holds up the main thread.
    private static let queue = DispatchQueue(label: "com.progresshans.kaern.sign-ins", qos: .userInitiated)

    func read(_ id: String) async -> GitHubSignInToken? {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                let data = file.map { (try? Self.kept(in: $0))?[id] } ?? (file == nil ? Self.item(id) : nil)
                continuation.resume(returning: data.flatMap { try? JSONDecoder().decode(GitHubSignInToken.self, from: $0) })
            }
        }
    }

    /// `nil` takes it out. Returns whether it's kept.
    @discardableResult
    func write(_ token: GitHubSignInToken?, for id: String) async -> Bool {
        let data = token.flatMap { try? JSONEncoder().encode($0) }
        return await withCheckedContinuation { continuation in
            Self.queue.async {
                if let file {
                    var all = (try? Self.kept(in: file)) ?? [:]
                    all[id] = data
                    continuation.resume(returning: (try? JSONEncoder().encode(all).write(to: file, options: .atomic)) != nil)
                } else {
                    continuation.resume(returning: Self.store(data, for: id))
                }
            }
        }
    }

    /// Held while the next token is asked for, by one Kaern on this Mac at a time.
    struct Lock: Sendable {
        fileprivate let descriptor: Int32
        func release() { close(descriptor) }
    }

    /// `nil` when it can't be had in the time a token takes: then without.
    func lock() async -> Lock? {
        let path = lockFile.path(percentEncoded: false)
        try? FileManager.default.createDirectory(at: lockFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        for _ in 0 ..< 400 {
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return Lock(descriptor: descriptor) }
            try? await Task.sleep(for: .milliseconds(100))
        }
        close(descriptor)
        return nil
    }

    private var lockFile: URL {
        file?.appendingPathExtension("lock") ?? URL.applicationSupportDirectory.appending(path: "Kaern/Sign-ins.lock")
    }

    private static func kept(in file: URL) throws -> [String: Data] {
        try JSONDecoder().decode([String: Data].self, from: Data(contentsOf: file))
    }

    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id]
    }

    private static func item(_ id: String) -> Data? {
        var query = query(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func store(_ data: Data?, for id: String) -> Bool {
        guard let data else { return SecItemDelete(query(id) as CFDictionary) == errSecSuccess }
        let status = SecItemUpdate(query(id) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var new = query(id)
        new[kSecValueData as String] = data
        new[kSecAttrLabel as String] = service + " (" + id + ")"
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}
