import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import KaernKit

@Suite("Signing in to GitHub in the browser", .hangGuard) struct GitHubSignInTests {
    private static func app(_ standIn: GitHubStandIn? = nil) -> GitHubOAuthApp {
        var app = GitHubOAuthApp(clientID: "Ov23liTest", clientSecret: "s3cret")!
        if let standIn {
            app.webURL = URL(string: "https://\(standIn.host)")!
            app.apiURL = GitHubClient.apiURL(for: standIn.host)
            app.session = standIn.session
        }
        return app
    }

    private static func callback(_ query: String, to address: String = "kaern://sign-in/github") -> URL {
        URL(string: address + "?" + query)!
    }

    @Test func aBuildWithoutAnAppHasNoSignIn() {
        #expect(GitHubOAuthApp(clientID: "", clientSecret: "") == nil)
        #expect(GitHubOAuthApp(clientID: " ", clientSecret: "x") == nil)
        #expect(GitHubOAuthApp(clientID: "$(KAERN_GITHUB_CLIENT_ID)", clientSecret: "x") == nil)
        #expect(Self.app().settingsPage.absoluteString == "https://github.com/settings/connections/applications/Ov23liTest")
    }

    @Test func thePageHasWhatGitHubNeedsAndNothingSecret() throws {
        let authorization = GitHubAuthorization(app: Self.app())
        let items = try #require(URLComponents(url: authorization.page, resolvingAgainstBaseURL: false)?.queryItems)
        let fields = Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
        #expect(authorization.page.absoluteString.hasPrefix("https://github.com/login/oauth/authorize?"))
        #expect(fields["client_id"] == "Ov23liTest")
        #expect(fields["redirect_uri"] == "kaern://sign-in/github")
        #expect(fields["scope"] == "repo workflow read:user user:email")
        #expect(fields["code_challenge_method"] == "S256")
        #expect(fields["state"] == authorization.state)
        // 32 random bytes each, in 43 characters.
        #expect(authorization.verifier.wholeMatch(of: /[A-Za-z0-9_-]{43}/) != nil)
        let digest = Data(SHA256.hash(data: Data(authorization.verifier.utf8))).base64EncodedString()
        #expect(fields["code_challenge"] == digest.replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: ""))
        #expect(!authorization.page.absoluteString.contains(authorization.verifier))
        #expect(!authorization.page.absoluteString.contains("s3cret"))
        #expect(GitHubAuthorization(app: Self.app()).state != authorization.state)
    }

    /// The example of RFC 7636 (appendix B).
    @Test func theChallengeIsTheVerifiersDigest() {
        let authorization = GitHubAuthorization(app: Self.app(), state: "s", verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        #expect(authorization.page.absoluteString.contains("code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&"))
    }

    @Test func readsTheAnswerAndOnlyItsOwn() throws {
        let authorization = GitHubAuthorization(app: Self.app(), state: "abc", verifier: "v")
        #expect(try authorization.code(from: Self.callback("code=42&state=abc")) == "42")
        #expect(throws: GitHubSignInProblem.unexpected) { try authorization.code(from: Self.callback("code=42&state=other")) }
        #expect(throws: GitHubSignInProblem.unexpected) { try authorization.code(from: Self.callback("code=42")) }
        #expect(throws: GitHubSignInProblem.unexpected) { try authorization.code(from: Self.callback("state=abc")) }
        #expect(throws: GitHubSignInProblem.unexpected) { try authorization.code(from: Self.callback("code=42&state=abc", to: "kaern://other/github")) }
        #expect(throws: GitHubSignInProblem.unexpected) { try authorization.code(from: Self.callback("code=42&state=abc", to: "https://sign-in/github")) }
        #expect(throws: GitHubSignInProblem.denied) {
            try authorization.code(from: Self.callback("error=access_denied&error_description=The+user+has+denied+your+application+access.&state=abc"))
        }
        #expect(throws: GitHubSignInProblem.refused("The redirect_uri MUST match the registered callback URL.")) {
            try authorization.code(from: Self.callback(
                "error=redirect_uri_mismatch&error_description=The+redirect_uri+MUST+match+the+registered+callback+URL.&state=abc"))
        }
        // Somebody else's failure is none of this sign-in's.
        #expect(throws: GitHubSignInProblem.unexpected) { try authorization.code(from: Self.callback("error=access_denied&state=other")) }
    }

    @Test func aCodeBecomesAToken() async throws {
        let standIn = GitHubStandIn(requests: { request, name, fields in
            #expect(request.url?.path() == "/login/oauth/access_token" && request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
            #expect(fields as? [String: String] == ["client_id": "Ov23liTest", "client_secret": "s3cret", "code": "4&2", "code_verifier": "v-1",
                                                    "redirect_uri": "kaern://sign-in/github"])
            return .init(body: #"{"access_token":"gho_one","scope":"read:user,repo,user:email,workflow","token_type":"bearer"}"#)
        })
        let app = Self.app(standIn)
        let token = try await app.token(for: "4&2", of: GitHubAuthorization(app: app, state: "s", verifier: "v-1"))
        #expect(token == GitHubSignInToken(access: "gho_one", scopes: ["read:user", "repo", "user:email", "workflow"]))
        // It doesn't end by itself.
        #expect(!token.isEnding(at: .distantFuture) && token.isGood(at: .distantFuture))
    }

    @Test func aTokenThatEndsGetsTheNextOne() async throws {
        let standIn = GitHubStandIn(requests: { _, _, fields in
            if fields["code"] != nil {
                return .init(body: #"""
                {"access_token":"gho_one","expires_in":28800,"refresh_token":"ghr_one","refresh_token_expires_in":15897600,"scope":"repo","token_type":"bearer"}
                """#)
            }
            #expect(fields["grant_type"] as? String == "refresh_token" && fields["client_secret"] as? String == "s3cret")
            guard fields["refresh_token"] as? String == "ghr_one" else {
                return .init(body: #"{"error":"bad_refresh_token","error_description":"The refresh token passed is incorrect or expired."}"#)
            }
            return .init(body: #"{"access_token":"gho_two","expires_in":28800,"refresh_token":"ghr_two","refresh_token_expires_in":15897600,"token_type":"bearer"}"#)
        })
        let app = Self.app(standIn)
        let first = try await app.token(for: "42", of: GitHubAuthorization(app: app))
        let expires = try #require(first.expires)
        #expect(abs(expires.timeIntervalSinceNow - 28800) < 60)
        #expect(!first.isEnding() && first.isEnding(at: expires - 300) && first.isGood(at: expires - 300) && !first.isGood(at: expires + 1))

        let second = try await app.renewed(first)
        #expect(second.access == "gho_two" && second.refresh == "ghr_two" && second.scopes == ["repo"])
        // A refresh token is good once.
        await #expect(throws: GitHubSignInProblem.over) { try await app.renewed(second) }
        await #expect(throws: GitHubSignInProblem.over) { try await app.renewed(GitHubSignInToken(access: "gho_x")) }
        // It's kept as it is.
        #expect(try JSONDecoder().decode(GitHubSignInToken.self, from: JSONEncoder().encode(second)) == second)
    }

    @Test func saysWhatGitHubSaid() async throws {
        let answers = Mutex([
            GitHubStandIn.Answer(body: #"{"error":"bad_verification_code","error_description":"The code passed is incorrect or expired."}"#),
            GitHubStandIn.Answer(status: 502, body: "<html>Unicorn</html>"),
            GitHubStandIn.Answer(body: "{}"),
        ])
        let standIn = GitHubStandIn { _, _ in answers.withLock { $0.removeFirst() } }
        let app = Self.app(standIn), authorization = GitHubAuthorization(app: app)
        await #expect(throws: GitHubSignInProblem.refused("The code passed is incorrect or expired.")) { try await app.token(for: "1", of: authorization) }
        await #expect(throws: GitHubSignInProblem.refused("GitHub’s answer couldn’t be read (502).")) { try await app.token(for: "1", of: authorization) }
        await #expect(throws: GitHubSignInProblem.refused("GitHub gave no token.")) { try await app.token(for: "1", of: authorization) }

        var away = app
        away.webURL = URL(string: "https://nobody.test")!
        await #expect(throws: GitHubSignInProblem.unreachable) { try await away.token(for: "1", of: authorization) }
    }

    @Test func signingOutEndsTheTokenOnGitHub() async throws {
        let sent = Mutex<[String]>([])
        let standIn = GitHubStandIn(requests: { request, name, body in
            sent.withLock { $0 += [name, request.value(forHTTPHeaderField: "Authorization") ?? "", body["access_token"] as? String ?? ""] }
            return .init(status: 204, body: "")
        })
        try await Self.app(standIn).revoke(GitHubSignInToken(access: "gho_one"))
        #expect(sent.withLock { $0 } == ["DELETE applications/Ov23liTest/token", "Basic " + Data("Ov23liTest:s3cret".utf8).base64EncodedString(), "gho_one"])
    }

    /// GitHub ends a token when its next one is made, maybe by Kaern on the same Mac in another copy: the request that was
    /// turned down goes out once more, and the steps after it go on.
    @Test func aRequestThatWasTurnedDownGoesOutAgainWithTheNextToken() async throws {
        let tokens = Mutex<[String]>([])
        let standIn = GitHubStandIn(requests: { request, _, _ in
            let token = request.value(forHTTPHeaderField: "Authorization") ?? ""
            tokens.withLock { $0.append(token) }
            return token == "Bearer gho_two" ? .init(body: #"{"login":"minji-park","id":7}"#) : .init(status: 401, body: #"{"message":"Bad credentials"}"#)
        })
        var client = standIn.client(token: "gho_one")
        client.renewal = { turnedDown in
            #expect(turnedDown == "gho_one")
            return "gho_two"
        }
        #expect(try await client.user().login == "minji-park")
        #expect(tokens.withLock { $0 } == ["Bearer gho_one", "Bearer gho_two"])

        // No other token, or the same one: that's the answer.
        for next in [nil, "gho_one"] as [String?] {
            tokens.withLock { $0 = [] }
            client.renewal = { _ in next }
            await #expect(throws: HostingError.self) { try await client.user() }
            await #expect(throws: HostingProblem.signInTurnedDown) { try await client.pullRequests(of: "progresshans/powerlens") }
            #expect(tokens.withLock { $0 } == ["Bearer gho_one", "Bearer gho_one"])
        }
    }
}

@Suite("git asks Kaern for a sign-in", .hangGuard) struct GitSignInsTests {
    /// A folder with a stand-in for Kaern's executable, one for your own credential helper, and what they were asked.
    private struct Helpers {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Kaern's helpers \(UUID().uuidString)", directoryHint: .isDirectory)
        var log: URL { folder.appending(path: "log") }
        var kaern: String { folder.appending(path: "Kaern").path(percentEncoded: false) }

        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (name, login) in [("Kaern", "minji-park"), ("yours", "sungho-lee")] {
                let script = """
                #!/bin/sh
                for operation; do :; done
                echo "\(name) $operation $(tr '\\n' ' ')" >>"$(dirname "$0")/log"
                test "$operation" = get && printf 'username=\(login)\\npassword=\(name)-token\\n'
                exit 0
                """
                let file = folder.appending(path: name)
                try script.write(to: file, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path(percentEncoded: false))
            }
            try "[credential]\n\thelper = \"!'\(folder.path(percentEncoded: false).replacing("'", with: "'\\\\''"))yours'\"\n"
                .write(to: folder.appending(path: "config"), atomically: true, encoding: .utf8)
        }

        /// Never the Mac's own helpers: Apple's git has the Keychain's in a configuration that only `GIT_CONFIG_NOSYSTEM`
        /// turns off.
        var environment: [String: String] {
            ["GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": folder.appending(path: "config").path(percentEncoded: false)]
        }

        func asked() -> [String] {
            let lines = ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            try? FileManager.default.removeItem(at: log)
            return lines
        }
    }

    /// What git finds for a server, as fetching from it would (an alias, because `git credential` is Kaern's own question).
    private func fill(_ host: String, with runner: GitRunner, username: String? = nil) async throws -> String {
        let input = "protocol=https\nhost=\(host)\n" + (username.map { "username=\($0)\n" } ?? "") + "\n"
        return try await runner.run(["-c", "alias.ask=credential", "ask", "fill"], in: nil, input: Data(input.utf8)).text
    }

    @Test func gitAsksKaernFirstWhereYouSignedInWithIt() async throws {
        let helpers = try Helpers()
        defer { try? FileManager.default.removeItem(at: helpers.folder) }
        let signIns = GitSignIns(program: helpers.kaern)
        let runner = GitRunner(extraEnvironment: helpers.environment, signIns: signIns)

        // Not signed in in the browser: git has its own helpers, as ever.
        #expect(try await fill("github.com", with: runner).contains("password=yours-token"))
        #expect(helpers.asked() == ["yours get protocol=https host=github.com"])

        signIns.set(["https://github.com"])
        #expect(try await fill("github.com", with: runner).contains("username=minji-park\npassword=Kaern-token"))
        #expect(helpers.asked().allSatisfy { $0.hasPrefix("Kaern get ") && $0.contains("host=github.com") })
        // Another server is none of Kaern's.
        #expect(try await fill("gitlab.com", with: runner).contains("password=yours-token"))
        #expect(helpers.asked().allSatisfy { $0.hasPrefix("yours get ") })
        // Kaern looking for a token you gave it asks your helpers.
        #expect(await runner.credential(host: "github.com", username: "sungho-lee") == "yours-token")
        #expect(helpers.asked().allSatisfy { $0.hasPrefix("yours get ") })

        signIns.set([])
        #expect(try await fill("github.com", with: runner).contains("password=yours-token"))
    }

    @Test func keepsTheConfigurationThatWasInTheEnvironment() throws {
        let signIns = GitSignIns(program: "/Applications/Kaern's.app/Contents/MacOS/Kaern")
        signIns.set(["https://github.com", "http://127.0.0.1:8080"])
        let before = ["PATH": "/usr/bin", "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "user.name", "GIT_CONFIG_VALUE_0": "Minji"]
        let environment = before.merging(signIns.environment(after: before)) { $1 }
        #expect(environment["GIT_CONFIG_COUNT"] == "5")
        #expect(environment["GIT_CONFIG_KEY_0"] == "user.name")
        #expect(environment["GIT_CONFIG_KEY_1"] == "credential.https://github.com.helper" && environment["GIT_CONFIG_VALUE_1"] == "")
        #expect(environment["GIT_CONFIG_VALUE_2"] == #"!'/Applications/Kaern'\''s.app/Contents/MacOS/Kaern' --git-credential"#)
        #expect(environment["GIT_CONFIG_KEY_4"] == "credential.http://127.0.0.1:8080.helper")
        #expect(GitCredentialHelper.withoutKaern(environment) == before)

        let none = ["PATH": "/usr/bin"]
        #expect(GitCredentialHelper.withoutKaern(none.merging(signIns.environment(after: none)) { $1 }) == none)
        #expect(GitCredentialHelper.withoutKaern(before) == before)
        signIns.set([])
        #expect(signIns.environment(after: before).isEmpty)
    }

    @Test func readsWhatGitAsksAbout() throws {
        let input = Data("capability[]=authtype\nprotocol=https\nhost=GitHub.com\nusername=minji-park\npassword=a=b\nwwwauth[]=Basic realm=\"GitHub\"\n\n".utf8)
        let question = try #require(GitCredentialHelper.Question(operation: "erase", input: input))
        #expect(question.operation == .erase && question.server == "https://github.com")
        #expect(question.username == "minji-park" && question.password == "a=b")
        #expect(GitCredentialHelper.Question(operation: "get", input: Data("host=github.com\n".utf8)) == nil)
        #expect(GitCredentialHelper.Question(operation: "capability", input: input) == nil)
        #expect(GitCredentialHelper.answer(username: "minji-park", password: "gho_one", expires: Date(timeIntervalSince1970: 1_800_000_000))
                == "username=minji-park\npassword=gho_one\npassword_expiry_utc=1800000000\n")
    }

    @Test func whatKaernDoesntHaveGoesToYourHelpers() throws {
        let helpers = try Helpers()
        defer { try? FileManager.default.removeItem(at: helpers.folder) }
        let signIns = GitSignIns(program: helpers.kaern)
        signIns.set(["https://github.com"])
        let own = ProcessInfo.processInfo.environment.merging(helpers.environment) { $1 }
        let environment = own.merging(signIns.environment(after: own)) { $1 }
        let output = Pipe()
        let input = Data("protocol=https\nhost=github.com\nusername=sungho-lee\n\n".utf8)
        #expect(GitCredentialHelper.passOn("get", input: input, environment: environment, output: output.fileHandleForWriting) == 0)
        try output.fileHandleForWriting.close()
        let answer = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
        #expect(answer.contains("password=yours-token"))
        let approved = Data("protocol=https\nhost=github.com\nusername=sungho-lee\npassword=yours-token\n\n".utf8)
        #expect(GitCredentialHelper.passOn("store", input: approved, environment: environment, output: .nullDevice) == 0)
        #expect(GitCredentialHelper.passOn("erase", input: approved, environment: environment, output: .nullDevice) == 0)
        #expect(helpers.asked().map { $0.split(separator: " ").prefix(2).joined(separator: " ") } == ["yours get", "yours store", "yours erase"])
    }
}
