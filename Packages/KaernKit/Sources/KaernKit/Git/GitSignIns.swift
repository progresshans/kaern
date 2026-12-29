import Foundation
import Synchronization

/// Gives git what you signed in with in the browser. That sign-in is Kaern's own: its tokens end after some hours and only
/// Kaern gets the next one, so it isn't put where Terminal's git looks (git's credential helper), over what you may have
/// there. Instead each git Kaern starts asks Kaern first, for the servers you're signed in to that way: Kaern's executable
/// is its credential helper there (`credential.https://github.com.helper`), and hands the question to the running app over
/// the socket of ``GitAskpass``. What the app doesn't have goes on to your own helpers (``GitCredentialHelper/passOn``).
///
/// All copies of a runner share one, so signing in and out counts for the repositories that are open.
public final class GitSignIns: Sendable {
    /// Kaern's executable.
    let program: String
    /// `https://github.com`
    private let servers = Mutex<[String]>([])

    public init(program: String) {
        self.program = program
    }

    public func set(_ servers: [String]) {
        self.servers.withLock { $0 = servers }
    }

    /// The configuration for one command, after what `environment` has already (`GIT_CONFIG_COUNT`): an empty helper
    /// clears the ones from your configuration for that server, then comes Kaern's.
    func environment(after environment: [String: String]) -> [String: String] {
        let servers = servers.withLock { $0 }
        guard !servers.isEmpty else { return [:] }
        let first = environment["GIT_CONFIG_COUNT"].flatMap(Int.init) ?? 0
        var result = [GitCredentialHelper.firstKey: String(first), "GIT_CONFIG_COUNT": String(first + servers.count * 2)]
        let helper = "!'" + program.replacing("'", with: "'\\''") + "' " + GitCredentialHelper.flag
        for (index, server) in servers.enumerated() {
            for (offset, value) in ["", helper].enumerated() {
                result["GIT_CONFIG_KEY_\(first + index * 2 + offset)"] = "credential.\(server).helper"
                result["GIT_CONFIG_VALUE_\(first + index * 2 + offset)"] = value
            }
        }
        return result
    }
}

/// Kaern's executable started by git as a credential helper: `Kaern --git-credential get|store|erase`, with what it's about
/// on standard input (`protocol=https`, `host=github.com`, …).
public enum GitCredentialHelper {
    public static let flag = "--git-credential"
    /// How many `GIT_CONFIG_…` entries there were before Kaern's.
    static let firstKey = "KAERN_GIT_CONFIG_FIRST"

    /// What git asks about, or what it tells the outcome of.
    public struct Question: Codable, Sendable, Hashable {
        public enum Operation: String, Codable, Sendable { case get, store, erase }

        public var operation: Operation
        public var scheme: String
        /// With its port, when it isn't the usual one.
        public var host: String
        /// In the remote's URL, or in `credential.username`.
        public var username: String?
        /// What git used: it was good (`store`), or it was turned down (`erase`).
        public var password: String?

        /// `nil`: not something Kaern is asked about.
        public init?(operation: String, input: Data) {
            guard let operation = Operation(rawValue: operation) else { return nil }
            var fields: [Substring: Substring] = [:]
            let text = String(decoding: input, as: UTF8.self)
            for line in text.split(separator: "\n") {
                guard let equals = line.firstIndex(of: "=") else { continue }
                fields[line[..<equals]] = line[line.index(after: equals)...]
            }
            guard let scheme = fields["protocol"], let host = fields["host"] else { return nil }
            self.operation = operation
            self.scheme = String(scheme)
            self.host = String(host)
            username = fields["username"].map(String.init)
            password = fields["password"].map(String.init)
        }

        /// `https://github.com`
        public var server: String { "\(scheme)://\(host)".lowercased() }
    }

    /// What git reads: who, the token, and until when it's good (git drops it after that).
    public static func answer(username: String, password: String, expires: Date?) -> String {
        var lines = ["username=\(username)", "password=\(password)"]
        if let expires { lines.append("password_expiry_utc=\(Int(expires.timeIntervalSince1970))") }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The environment as it was before Kaern's entries.
    static func withoutKaern(_ environment: [String: String]) -> [String: String] {
        var result = environment
        result[firstKey] = nil
        guard let first = environment[firstKey].flatMap(Int.init), let count = environment["GIT_CONFIG_COUNT"].flatMap(Int.init),
              count > first else { return result }
        for index in first ..< count {
            result["GIT_CONFIG_KEY_\(index)"] = nil
            result["GIT_CONFIG_VALUE_\(index)"] = nil
        }
        result["GIT_CONFIG_COUNT"] = first == 0 ? nil : String(first)
        return result
    }

    /// Hands git's question to the helpers of your own configuration (`git credential`), whose answer goes to git as it is.
    /// Returns the exit status.
    public static func passOn(_ operation: String, input: Data, environment: [String: String],
                              output: FileHandle = .standardOutput) -> Int32 {
        let command = ["get": "fill", "store": "approve", "erase": "reject"][operation]
        guard let command else { return 0 }
        let process = Process()
        // git puts its own folder first on the PATH of what it starts.
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = ["git", "credential", command]
        process.environment = withoutKaern(environment)
        let pipe = Pipe()
        process.standardInput = pipe
        process.standardOutput = output
        do {
            try process.run()
        } catch {
            return 1
        }
        try? pipe.fileHandleForWriting.write(contentsOf: input)
        try? pipe.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
