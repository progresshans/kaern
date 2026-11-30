import Foundation
import Testing
@testable import KaernKit

/// What ssh asks, read from its prompts; the failures that follow; and the variables ssh and the asker get.
@Suite("SSH questions", .hangGuard)
struct AskpassTests {
    /// One ssh: the saved passphrase first; asked again, it was wrong, so it goes and the user is asked; asked a
    /// third time, the user's answer was wrong too.
    @Test func aSavedPassphraseThatIsTurnedDownGoes() {
        var attempts = AskpassAttempts()
        let start = Date()
        #expect(attempts.next(key: "id", process: 7, saved: "old", at: start) == .give("old"))
        #expect(attempts.next(key: "id", process: 7, saved: "old", at: start + 1) == .ask(again: true, forget: true))
        attempts.answered("typo", key: "id", process: 7, at: start + 5)
        // Saved with the window's checkbox before ssh could say it was wrong.
        #expect(attempts.next(key: "id", process: 7, saved: "typo", at: start + 6) == .ask(again: true, forget: true))
        // Nothing saved, nothing given: just asked.
        #expect(attempts.next(key: "id", process: 8, saved: nil, at: start + 7) == .ask(again: false, forget: false))
        // Long after, the same process number is another ssh.
        #expect(attempts.next(key: "id", process: 7, saved: "new", at: start + 120) == .give("new"))
    }

    /// Two fetches at once with one key, whose saved passphrase no longer fits: each ssh's second question is its
    /// own retry, whichever asks in between. (With one note per key, each read as the other's first, the saved one
    /// went out six times and nobody was asked.)
    @Test func twoAskersWithOneKeyEachGetTheirOwnRetry() {
        var attempts = AskpassAttempts()
        let start = Date()
        #expect(attempts.next(key: "id", process: 1, saved: "old", at: start) == .give("old"))
        #expect(attempts.next(key: "id", process: 2, saved: "old", at: start + 0.1) == .give("old"))
        #expect(attempts.next(key: "id", process: 1, saved: "old", at: start + 0.2) == .ask(again: true, forget: true))
        // The first one's retry took the saved passphrase away; the second is turned down too.
        #expect(attempts.next(key: "id", process: 2, saved: nil, at: start + 0.3) == .ask(again: true, forget: false))
        // Another key is another matter.
        #expect(attempts.next(key: "other", process: 1, saved: "old", at: start + 0.4) == .give("old"))
    }

    /// An ssh turned down with the old saved passphrase gets the one saved since: it isn't asked, and the new one
    /// isn't taken for the one that failed.
    @Test func aNewerSavedPassphraseIsTriedNotForgotten() {
        var attempts = AskpassAttempts()
        let start = Date()
        #expect(attempts.next(key: "id", process: 1, saved: "old", at: start) == .give("old"))
        #expect(attempts.next(key: "id", process: 2, saved: "old", at: start + 0.1) == .give("old"))
        #expect(attempts.next(key: "id", process: 1, saved: "old", at: start + 0.2) == .ask(again: true, forget: true))
        attempts.answered("new", key: "id", process: 1, at: start + 4)
        #expect(attempts.next(key: "id", process: 2, saved: "new", at: start + 4.1) == .give("new"))
        // And if that one is wrong as well, it goes.
        #expect(attempts.next(key: "id", process: 2, saved: "new", at: start + 4.2) == .ask(again: true, forget: true))
    }

    @Test func readsWhatSSHAsks() {
        #expect(AskpassQuestion.read(prompt: "Enter passphrase for key '/Users/me/.ssh/id_ed25519': ", mode: nil)
                == .passphrase(key: "/Users/me/.ssh/id_ed25519"))
        let host = """
            The authenticity of host 'github.com (140.82.112.3)' can't be established.
            ED25519 key fingerprint is SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU.
            This key is not known by any other names.
            Are you sure you want to continue connecting (yes/no/[fingerprint])?
            """
        #expect(AskpassQuestion.read(prompt: host, mode: nil)
                == .newHost(host: "github.com", keyType: "ED25519", fingerprint: "SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"))
        #expect(AskpassQuestion.read(prompt: "Enter PIN for ED25519-SK key /Users/me/.ssh/id_ed25519_sk: ", mode: nil)
                == .pin(key: "/Users/me/.ssh/id_ed25519_sk"))
        #expect(AskpassQuestion.read(prompt: "Confirm user presence for key ED25519-SK SHA256:abc", mode: "none")
                == .touch(message: "Confirm user presence for key ED25519-SK SHA256:abc"))
        #expect(AskpassQuestion.read(prompt: "Allow use of key /k?", mode: "confirm") == .confirm(message: "Allow use of key /k?"))
        #expect(AskpassQuestion.read(prompt: "Username for 'https://github.com': ", mode: nil)
                == .gitCredential(message: "Username for 'https://github.com':"))
        #expect(AskpassQuestion.read(prompt: "(git@example.com) Password: ", mode: nil) == .other(message: "(git@example.com) Password:"))
    }

    @Test func tellsTheSSHFailuresApart() {
        func explain(_ text: String) -> GitFailure? {
            GitFailure.explain(arguments: ["fetch", "--all"], errorOutput: text, status: 128)
        }
        #expect(explain(GitAskpass.Note.cancelled + "\nHost key verification failed.\nfatal: Could not read from remote repository.")
                == .promptCancelled)
        #expect(explain(GitAskpass.Note.locked + "\ngit@github.com: Permission denied (publickey).") == .sshKeyLocked(host: "github.com"))
        #expect(explain(GitAskpass.Note.newHost + "\nHost key verification failed.") == .hostKeyUnknown(host: nil))
        #expect(explain("""
            @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
            @    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
            @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
            Host key for github.com has changed and you have requested strict checking.
            Host key verification failed.
            """) == .hostKeyChanged(host: "github.com"))
        #expect(explain("Host key verification failed.\nfatal: Could not read from remote repository.") == .hostKeyUnknown(host: nil))
        #expect(explain("git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.")
                == .sshKey(host: "github.com"))
    }

    @Test func gitsOwnQuestionTurnedDownReadsAsBefore() {
        let error = GitError(arguments: ["fetch"], status: 128, message: """
            error: unable to read askpass response from '/Applications/Kaern.app/Contents/MacOS/Kaern'
            fatal: could not read Username for 'https://github.com': terminal prompts disabled
            """)
        #expect(error.errorDescription == "could not read Username for 'https://github.com': terminal prompts disabled")
        #expect(GitFailure.explain(arguments: ["fetch"], errorOutput: error.message, status: 128) == .signIn(host: "github.com"))
    }

    /// The variables reach ssh: what asks, that it must, and what the user did (empty in the background).
    @Test func sshGetsTheAskerAndWhatTheUserDid() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kaern-askpass-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let seen = folder.appending(path: "seen").path(percentEncoded: false)
        // A stand-in ssh: writes what it was given, then gives up as ssh does without an answer.
        let ssh = folder.appending(path: "fake-ssh")
        try Data("""
            #!/bin/sh
            printf '%s|%s|%s|%s\\n' "$SSH_ASKPASS" "$SSH_ASKPASS_REQUIRE" "$KAERN_ASKPASS_TOKEN" "$KAERN_ASKPASS_ACTION" >> \(seen)
            echo "Host key verification failed." >&2
            exit 255

            """.utf8).write(to: ssh)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ssh.path(percentEncoded: false))

        var runner = RepositoryTests.runner
        runner.askpass = GitAskpass(program: "/kaern/asker", socket: "/tmp/socket", token: "t0k3n")
        let url = FileManager.default.temporaryDirectory.appending(path: "kaern-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let repository = try await GitRepository.initialize(at: url, defaultBranch: "main", runner: runner)
        defer { TestRepositories.remove(repository) }
        try await repository.git(["config", "core.sshCommand", ssh.path(percentEncoded: false)])
        try await repository.git(["config", "ssh.variant", "simple"])
        try await repository.git(["remote", "add", "far", "kaern-check.invalid:/nowhere.git"])

        await #expect(throws: GitError.self) {
            try await GitCommandTrigger.$current.withValue(GitCommandTrigger("Fetch")) { try await repository.fetch(remote: "far") }
        }
        await #expect(throws: GitError.self) {
            try await GitCommandTrigger.$current.withValue(.background("Auto-fetch")) { try await repository.fetch(remote: "far") }
        }
        let lines = try String(contentsOfFile: seen, encoding: .utf8).split(separator: "\n")
        #expect(lines == ["/kaern/asker|force|t0k3n|Fetch", "/kaern/asker|force|t0k3n|"])
    }
}
