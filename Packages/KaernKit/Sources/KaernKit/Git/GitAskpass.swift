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
