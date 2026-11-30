import Foundation
import Synchronization

/// Where git and what it starts (hooks, credential helpers, ssh, git-lfs) find programs: the PATH your login shell
/// has, as in Terminal, once the app has read it, ahead of the PATH Kaern was started with. A Mac app gets a short
/// one, so a hook that runs a tool from nvm, mise, asdf, pyenv or `~/.local/bin` (husky, lint-staged, pre-commit)
/// would say "command not found" in Kaern only. Every copy of a runner shares one (`GitRunner.searchPath`).
public final class GitSearchPath: Sendable {
    private struct State {
        var login: [String]?
        var providesLFS = false
        var pending = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    public init() {}

    /// The app has started reading the login shell's PATH: a command that may run hooks waits for it.
    public func expect() {
        state.withLock { $0.pending = true }
    }

    /// The login shell's PATH (`nil` when it couldn't be read: git keeps Kaern's own). Wakes whoever waited.
    public func provide(_ path: String?) {
        let folders = path.map { $0.split(separator: ":").map(String.init).filter { !$0.isEmpty } }
        let lfs = folders?.contains { FileManager.default.isExecutableFile(atPath: "\($0)/git-lfs") } ?? false
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            if let folders {
                state.login = folders
                state.providesLFS = lfs
            }
            state.pending = false
            let waiters = state.waiters
            state.waiters = []
            return waiters
        }
        waiters.forEach { $0.resume() }
    }

    /// Whether `git-lfs` is in one of the login shell's folders.
    public var providesLFS: Bool {
        state.withLock { $0.providesLFS }
    }

    /// `environment` with the login shell's folders first in its PATH, when they're known (no waiting).
    public func applied(to environment: [String: String]) -> [String: String] {
        guard let login = state.withLock({ $0.login }) else { return environment }
        var result = environment
        result["PATH"] = GitSearchPath.merged(login, before: environment["PATH"])
        return result
    }

    /// The login shell's folders, `nil` until known. With `waiting`, first waits while the app is still reading them.
    func folders(waiting: Bool) async -> [String]? {
        if waiting {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let ready = state.withLock { state -> Bool in
                    guard state.pending else { return true }
                    state.waiters.append(continuation)
                    return false
                }
                if ready { continuation.resume() }
            }
        }
        return state.withLock { $0.login }
    }

    /// `path` with the login shell's folders first, then its own that they don't have.
    static func merged(_ login: [String], before path: String?) -> String {
        var seen = Set<String>()
        let rest = (path ?? "").split(separator: ":").map(String.init)
        return (login + rest).filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
    }

    /// The commands that can start a hook (or a tool a hook would): these wait for the login shell's PATH while
    /// the app reads it, so one started in Kaern's first moments doesn't fail where Terminal wouldn't.
    static let hookCommands: Set<String> = ["commit", "merge", "rebase", "cherry-pick", "revert", "am", "push", "pull",
                                            "checkout", "switch", "worktree", "clone"]

    /// Whether a command waits for the login shell's PATH: one of ``hookCommands``, and of `git worktree` only
    /// `add`, which checks out. `git worktree list` is part of every repository's first load: waiting there kept
    /// each tab from showing its history until the login shell had answered, at every launch.
    static func waits(for arguments: [String]) -> Bool {
        guard let index = GitRunner.subcommandIndex(of: arguments) else { return false }
        let command = arguments[index]
        if command == "worktree" { return arguments.dropFirst(index + 1).first == "add" }
        return hookCommands.contains(command)
    }
}
