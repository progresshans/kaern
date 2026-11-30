import AppKit
import KaernKit
import Observation
import Security

/// What ssh asks, answered: from what Kaern remembers (a saved passphrase), or in a window (`AskpassWindowController`),
/// one question at a time. A background command gets no window: a locked key or a new host fails it with a note
/// that says so (`GitAskpass.Note`), and auto-fetch pauses until you fetch by hand.
@MainActor @Observable
final class AskpassCenter {
    static let shared = AskpassCenter()

    struct Question: Identifiable {
        let id: UUID
        let kind: AskpassQuestion
        /// What you did ("Fetch").
        let action: String
        /// The repository's name.
        let repository: String
        /// The passphrase is asked again: the last one given didn't unlock the key.
        let retry: Bool
        fileprivate let reply: CheckedContinuation<AskpassReply, Never>
    }

    private(set) var questions: [Question] = []
    var current: Question? { questions.first }
    /// Remember the passphrase in the Keychain (the window's checkbox).
    var remember = true
    /// How many questions Kaern showed in its window (the checks count them).
    private(set) var shownCount = 0
    /// The ssh each key's passphrase last went to, and when: a second question from it soon after is a retry (a
    /// process number comes round again only much later).
    @ObservationIgnored private var given: [String: (asker: Int32, at: Date)] = [:]

    func answer(_ request: AskpassRequest, id: UUID) async -> AskpassReply {
        let kind = AskpassQuestion.read(prompt: request.prompt, mode: request.mode)
        var retry = false
        if case .passphrase(let key) = kind {
            retry = given[key].map { $0.asker == request.asker && Date().timeIntervalSince($0.at) < 30 } ?? false
            // The saved one, unless it was just turned down; then it goes, and you're asked.
            if retry {
                SSHPassphrases.forget(key)
            } else if let saved = SSHPassphrases.saved(for: key) {
                given[key] = (request.asker, Date())
                return AskpassReply(ok: true, answer: saved)
            }
        }
        if request.action.isEmpty {
            switch kind {
            case .passphrase: return AskpassReply(ok: false, note: GitAskpass.Note.locked)
            case .newHost: return AskpassReply(ok: false, note: GitAskpass.Note.newHost)
            default: return .no
            }
        }
        if case .gitCredential = kind { return .no }
        let name = request.repository.isEmpty ? "" : (request.repository as NSString).lastPathComponent
        // "Toolbar › Fetch" in the Command Log; the window says what you did.
        let action = request.action.components(separatedBy: " › ").last ?? request.action
        let reply = await withCheckedContinuation { continuation in
            questions.append(Question(id: id, kind: kind, action: action, repository: name, retry: retry, reply: continuation))
            if questions.count == 1 { present() }
        }
        if reply.ok, case .passphrase(let key) = kind { given[key] = (request.asker, Date()) }
        return reply
    }

    /// The window's answer to the question it shows: what was typed, or nil for Connect and Yes.
    func respond(_ text: String?) {
        guard let question = questions.first else { return }
        switch question.kind {
        case .passphrase(let key):
            guard let text else { return }
            if remember { SSHPassphrases.save(text, for: key) }
            finish(AskpassReply(ok: true, answer: text))
        case .newHost:
            finish(AskpassReply(ok: true, answer: "yes"))
        case .confirm:
            finish(AskpassReply(ok: true))
        case .pin, .other:
            finish(AskpassReply(ok: true, answer: text ?? ""))
        case .touch, .gitCredential:
            finish(.no)
        }
    }

    /// Cancel: ssh gets no answer, and the command ends without an alert (`GitFailure.promptCancelled`).
    func cancel() {
        guard let question = questions.first else { return }
        if case .touch = question.kind { finish(.no) } else { finish(AskpassReply(ok: false, note: GitAskpass.Note.cancelled)) }
    }

    /// The asker went away (ssh ended it, or the command was stopped): its question goes.
    func withdraw(_ id: UUID) {
        guard let index = questions.firstIndex(where: { $0.id == id }) else { return }
        let question = questions.remove(at: index)
        question.reply.resume(returning: .no)
        if index == 0 { present() }
    }

    private func finish(_ reply: AskpassReply) {
        let question = questions.removeFirst()
        question.reply.resume(returning: reply)
        present()
    }

    private func present() {
        remember = true
        if let current {
            shownCount += 1
            AskpassWindowController.shared.show(current)
        } else {
            AskpassWindowController.shared.hide()
        }
    }
}

/// SSH key passphrases Kaern remembers, in your login Keychain: one item per key file, "Kaern SSH key passphrase".
/// A test instance keeps them in memory only.
enum SSHPassphrases {
    private static let service = "Kaern SSH key passphrase"
    #if DEBUG
    private static var memory: [String: String] = [:]
    private static var inMemory: Bool { SessionStore.testSessionPath != nil }
    #endif

    static func saved(for key: String) -> String? {
        #if DEBUG
        if inMemory { return memory[key] }
        #endif
        var query = item(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ passphrase: String, for key: String) {
        #if DEBUG
        if inMemory {
            memory[key] = passphrase
            return
        }
        #endif
        let data = Data(passphrase.utf8)
        if SecItemUpdate(item(key) as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecItemNotFound {
            var new = item(key)
            new[kSecValueData as String] = data
            new[kSecAttrLabel as String] = service + " (" + (key as NSString).lastPathComponent + ")"
            SecItemAdd(new as CFDictionary, nil)
        }
    }

    static func forget(_ key: String) {
        #if DEBUG
        if inMemory {
            memory[key] = nil
            return
        }
        #endif
        SecItemDelete(item(key) as CFDictionary)
    }

    /// The key files whose passphrase is saved.
    static var keys: [String] {
        #if DEBUG
        if inMemory { return memory.keys.sorted() }
        #endif
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    static func forgetAll() {
        for key in keys { forget(key) }
    }

    private static func item(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }
}
