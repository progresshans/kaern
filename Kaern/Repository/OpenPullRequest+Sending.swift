import Foundation
import KaernKit

extension OpenPullRequest {
    func isSending(_ box: Box) -> Bool { drafts.sending.contains(.text(box)) }

    /// A draft operation reserves its box until the mutation and any required reread have finished.
    func send<Answer: Sendable>(_ action: PullRequestDraftSession.Action, _ what: String, rereads: Bool = true,
                                _ request: @escaping @MainActor (GitHubClient) async throws -> Answer,
                                done: @escaping @MainActor (Answer) async -> Void,
                                failed: @escaping @MainActor (Answer?) -> Void = { _ in }) {
        send(action.name, what, writing: action, rereads: rereads, request, done: done, failed: failed)
    }

    /// A switch may change again during a request. Send until the latest choice has been acknowledged.
    func send<Answer: Sendable>(_ key: String, _ what: @escaping @autoclosure @MainActor () -> String,
                                writing: PullRequestDraftSession.Action? = nil, rereads: Bool = true,
                                _ request: @escaping @MainActor (GitHubClient) async throws -> Answer,
                                isDone: @escaping @MainActor () -> Bool = { true },
                                done: @escaping @MainActor (Answer) async -> Void,
                                failed: @escaping @MainActor (Answer?) -> Void = { _ in }) {
        guard canSend, let details, let login, let pulls else { return }
        let delivery: PullRequestDraftSession.Delivery?
        if let writing {
            guard let started = drafts.start(writing, as: login, on: details) else { return }
            delivery = started
        } else {
            guard localWrites.insert(key).inserted else { return }
            delivery = nil
        }
        willWrite()
        // The request belongs to its original account and PR even after navigation or closing the tab.
        Task {
            var answer: Answer?, failure: (any Error)?, attempted = false
            repeat {
                do {
                    answer = try await pulls.ask(about: source, as: login) { client in
                        attempted = true
                        return try await request(client)
                    }
                } catch { failure = error }
            } while failure == nil && !isDone()
            didWrite()
            if let failure {
                let description = what()
                failed(answer)
                if let delivery {
                    let lost = attempted && failure as? HostingProblem == .unreachable
                    drafts.finish(delivery, from: self, lost ? .lostAnswer : .failed)
                } else { localWrites.remove(key) }
                if !isClosed { report((failure as? ReviewCheckFailure)?.problem ?? failure, description) }
            } else if let answer {
                await done(answer)
                if let delivery { drafts.finish(delivery, from: self, .succeeded) }
                else { localWrites.remove(key) }
                if !rereads { keepOnDisk() }
            }
            readAfterWriting(ifNeeded: failure == nil && rereads)
        }
    }

    /// What is either on or off (a file that's viewed, a resolved conversation, a reaction): how GitHub has it, and how it was
    /// switched here, by names.
    struct Switches {
        var there: [String: Bool] = [:]
        var here: [String: Bool] = [:]

        mutating func set(_ names: [String], to isOn: Bool) {
            for name in names {
                if there[name] == nil { there[name] = !isOn }
                here[name] = isOn
            }
        }

        /// What GitHub has to be told next: one, or all that go the same way.
        func next(together: Bool) -> (names: [String], isOn: Bool)? {
            let rest = here.filter { there[$0.key] != $0.value }.sorted { $0.key < $1.key }
            guard let first = rest.first else { return nil }
            return (together ? rest.filter { $0.value == first.value }.map(\.key) : [first.key], first.value)
        }
    }

    /// Sends what is on or off and shows so already: the switches of a `group`, one request after another (or the ones that go
    /// the same way `together`). One that's switched again while it's on its way goes out again after that, so GitHub ends up with
    /// what shows here, however fast the clicks come. `taken`: which of them GitHub did, and what was in the way of the others, when
    /// its answer may be about some only. When GitHub can't be told, `failed` gets its last answer and how it has them.
    func sendSwitches<Answer: Sendable>(_ group: String, _ names: [String], _ isOn: Bool, together: Bool = false,
                                        what: @escaping @MainActor (_ names: [String], _ isOn: Bool) -> String,
                                        _ request: @escaping @MainActor (GitHubClient, _ names: [String], _ isOn: Bool) async throws -> Answer,
                                        taken: @escaping @MainActor (Answer) -> (names: [String], problem: HostingProblem?)? = { _ in nil },
                                        done: @escaping @MainActor (Answer) -> Void = { _ in },
                                        failed: @escaping @MainActor (Answer?, _ there: [String: Bool]) -> Void) {
        switches[group, default: Switches()].set(names, to: isOn)
        func next() -> (names: [String], isOn: Bool)? { switches[group]?.next(together: together) }
        func failure() -> String {
            let next = next() ?? (names, isOn)
            return what(next.names, next.isOn)
        }
        // (While one of the group is on its way this does nothing: that one goes on with these.)
        send(group, failure(), rereads: false) { [self] client -> Answer? in
            // Switched back before it went out: there's nothing to tell.
            guard let next = next() else { return nil }
            let answer = try await request(client, next.names, next.isOn), taken = taken(answer) ?? (next.names, nil)
            for name in taken.names { switches[group]?.there[name] = next.isOn }
            if let problem = taken.problem { throw problem }
            return answer
        } isDone: {
            next() == nil
        } done: { [self] answer in
            switches[group] = nil
            if let answer { done(answer) }
        } failed: { [self] answer in
            let there = switches.removeValue(forKey: group)?.there ?? [:]
            failed(answer ?? nil, there)
        }
    }

    private func report(_ error: any Error, _ what: String) {
        guard let problem = error as? HostingProblem else { return }
        let usesBrowser = GitHubAccess.accounts(for: source).first { $0.login == login }?.usesBrowser == true
        let why: String
        switch problem {
        case .unreachable, .signInTurnedDown, .limit:
            // The page says why over the conversation, and the boxes that what's in them stays.
            self.problem = problem
            if case .limit(let until) = problem { pulls?.goOn(at: until) }
            toast("Couldn’t \(what)")
            return
        case .noPermission where usesBrowser:
            why = "This account may read the pull request, but not change it. Ask for write access to the repository."
            refresh()
        case .noPermission(let fineGrained):
            why = "The token saved for this account may read the pull request, but not change it." + (fineGrained
                ? " On GitHub, give it “Read and write” for pull requests (and for actions, to run checks again), or sign in with another one."
                : " Sign in with another one, or ask for write access to the repository.")
            refresh()
        case .notFound:
            why = "It isn’t on GitHub anymore. Someone may have deleted it."
            refresh()
        case .organizationApproval:
            why = usesBrowser ? "This organization hasn’t approved Kaern yet. You can ask its owners to: Settings › Accounts › Manage on GitHub…"
                : "This organization hasn’t approved the app your token is from. A personal access token works too."
        case .singleSignOn: why = "This organization wants your \(usesBrowser ? "sign-in" : "token") authorized for its single sign-on first."
        case .failed(let message):
            why = message.prefix(1).uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : ".")
            refresh()
        }
        pulls?.repository?.alert = RepositoryAlert(title: "Couldn’t \(what)", message: why)
    }

    /// The page as it is now, for the next time it opens. (What an account saw goes from the disk when it signs out.)
    private func keepOnDisk() {
        guard !isClosed, changesUnderWay == 0, let details, !details.isPartial, let readAt, let login,
              GitHubAccess.accounts(for: source).contains(where: { $0.login == login }) else { return }
        PullRequestStore.store(details, readAt: readAt, for: source, login: login)
    }
}
