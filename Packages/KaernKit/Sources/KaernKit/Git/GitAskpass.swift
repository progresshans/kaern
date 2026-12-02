import Foundation

/// How ssh asks Kaern what it would ask in a terminal: an SSH key's passphrase, whether to trust a host it hasn't
/// seen, a security key's PIN or touch. git starts ssh with no terminal, so ssh runs the program `SSH_ASKPASS` names
/// (`SSH_ASKPASS_REQUIRE=force`): Kaern's own, which hands the question to the running app over a Unix socket (with a
/// token) and prints the answer. Without it, ssh had no one to ask: a locked key and a new host failed, and Kaern
/// said the server didn't accept the key.
///
/// A command Kaern runs on its own (auto-fetch, a refresh) is marked background: the app answers it only from what it
/// remembers (a saved passphrase), never with a window. git's own HTTPS questions ("Username for…") are turned down,
/// so they fail as before and Kaern offers Sign In. `core.askPass` and `GIT_ASKPASS`, when set, still come first.
public struct GitAskpass: Sendable, Hashable {
    /// Kaern's executable, which acts as the asker when started with ``Key/socket`` set.
    public var program: String
    public var socket: String
    public var token: String

    public init(program: String, socket: String, token: String) {
        self.program = program
        self.socket = socket
        self.token = token
    }

    /// The variables the asker reads.
    public enum Key {
        public static let socket = "KAERN_ASKPASS"
        public static let token = "KAERN_ASKPASS_TOKEN"
        /// What the user did ("Fetch", "Push"); empty for a background command.
        public static let action = "KAERN_ASKPASS_ACTION"
        /// The repository's folder.
        public static let repository = "KAERN_ASKPASS_REPOSITORY"
    }

    /// What the asker writes on ssh's standard error when it gives no answer (it ends up in git's), so a failure can
    /// be told from a key the server turned down (`GitFailure`).
    public enum Note {
        public static let cancelled = "Kaern: cancelled."
        public static let locked = "Kaern: the SSH key is locked, and Kaern asks for its passphrase only when you start the command."
        public static let newHost = "Kaern: the server's host key isn't known yet, and Kaern asks about it only when you start the command."
    }

    /// One command's variables.
    func environment(trigger: GitCommandTrigger?, directory: URL?) -> [String: String] {
        [
            "SSH_ASKPASS": program,
            "SSH_ASKPASS_REQUIRE": "force",
            Key.socket: socket,
            Key.token: token,
            Key.action: trigger.flatMap { $0.isBackground ? nil : $0.action } ?? "",
            Key.repository: directory?.path(percentEncoded: false) ?? "",
        ]
    }
}

/// Which ssh was given which passphrase for which key, a moment ago, and from that what to do when one asks:
/// ssh asks again when a passphrase didn't unlock the key (up to three times), so a second question from the same
/// ssh for the same key means the answer it got was wrong.
///
/// Kept per ssh and per key. Two commands at once that use one key (a fetch in each of two tabs) ask in turn, and
/// with one note per key each one's question read as the other's first: a saved passphrase that no longer fits went
/// out again and again, and nobody was asked. And what an ssh was given is remembered (as a digest), so one that
/// was turned down with an old saved passphrase gets the new one saved since, and doesn't take that away.
public struct AskpassAttempts: Sendable {
    public enum Step: Sendable, Equatable {
        /// Answer with the saved passphrase.
        case give(String)
        /// Ask the user. `again`: this ssh was just given a passphrase that didn't unlock the key. `forget`: that
        /// one is the saved one, which goes.
        case ask(again: Bool, forget: Bool)
    }

    private struct Asker: Hashable {
        var key: String
        var process: Int32
    }

    private var given: [Asker: (digest: Int, at: Date)] = [:]
    /// How long after an answer the same ssh's question for the same key counts as asked again (a process number
    /// comes round again only much later).
    public var window: TimeInterval = 30

    public init() {}

    /// What to do with `process` asking for `key`'s passphrase, `saved` being the one remembered for the key.
    public mutating func next(key: String, process: Int32, saved: String?, at now: Date = Date()) -> Step {
        let asker = Asker(key: key, process: process)
        let last = given[asker].flatMap { now.timeIntervalSince($0.at) < window ? $0.digest : nil }
        // A saved one this ssh hasn't just been turned down with: its first question, or another was saved since.
        if let saved, last != Self.digest(saved) {
            note(saved, asker, now)
            return .give(saved)
        }
        return .ask(again: last != nil, forget: saved != nil)
    }

    /// The user's answer went to `process` for `key`.
    public mutating func answered(_ passphrase: String, key: String, process: Int32, at now: Date = Date()) {
        note(passphrase, Asker(key: key, process: process), now)
    }

    private mutating func note(_ passphrase: String, _ asker: Asker, _ now: Date) {
        given = given.filter { now.timeIntervalSince($0.value.at) < window }
        given[asker] = (Self.digest(passphrase), now)
    }

    /// Enough to tell one passphrase from another for half a minute, without keeping it.
    private static func digest(_ passphrase: String) -> Int {
        var hasher = Hasher()
        hasher.combine(passphrase)
        return hasher.finalize()
    }
}

/// A question ssh asked, read from its prompt.
public enum AskpassQuestion: Sendable, Hashable {
    /// "Enter passphrase for key '/Users/me/.ssh/id_ed25519': "
    case passphrase(key: String)
    /// "The authenticity of host 'github.com (140.82.112.3)' can't be established. ED25519 key fingerprint is …"
    case newHost(host: String, keyType: String?, fingerprint: String?)
    /// "Enter PIN for ED25519-SK key /Users/me/.ssh/id_ed25519_sk: "
    case pin(key: String)
    /// `SSH_ASKPASS_PROMPT=none`: "Confirm user presence for key …" — shown until ssh ends the asker.
    case touch(message: String)
    /// `SSH_ASKPASS_PROMPT=confirm`: a yes-or-no question (an agent's key confirmation).
    case confirm(message: String)
    /// git's own HTTPS question ("Username for 'https://github.com': "): turned down, Kaern signs in its own way.
    case gitCredential(message: String)
    /// Anything else ssh asks (a password, a one-time code), answered as typed.
    case other(message: String)

    public static func read(prompt: String, mode: String?) -> AskpassQuestion {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case "none": return .touch(message: text)
        case "confirm": return .confirm(message: text)
        default: break
        }
        if text.hasPrefix("Username for '") || text.hasPrefix("Password for '") {
            return .gitCredential(message: text)
        }
        if let match = text.firstMatch(of: /Enter passphrase for (?:key )?['"](.+?)['"]/) {
            return .passphrase(key: String(match.output.1))
        }
        if let match = text.firstMatch(of: /The authenticity of host '([^' ]+)/) {
            let key = text.firstMatch(of: /([A-Za-z0-9\-]+) key fingerprint is ([^\s]+?)\.?(?:\s|$)/)
            return .newHost(host: String(match.output.1), keyType: key.map { String($0.output.1) }, fingerprint: key.map { String($0.output.2) })
        }
        if let match = text.firstMatch(of: /Enter PIN for .*? key (.+?):?$/) {
            return .pin(key: String(match.output.1))
        }
        return .other(message: text)
    }
}
