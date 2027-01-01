import Foundation
import KaernKit

/// The box a text is written in.
protocol WrittenTextBox: AnyObject {
    func follow(_ update: WrittenText.Update)
}

/// One text may be open in several native editors. Update them synchronously, without
/// making SwiftUI redraw the conversation for every keystroke.
@Observable
final class WrittenText {
    struct Update {
        let text: String
        let version: Int
    }

    @ObservationIgnored private var words: String
    /// Nothing is in it, and nothing but spaces.
    private(set) var isEmpty: Bool
    private(set) var isBlank: Bool
    /// An editor must have seen this version before it can replace the entire buffer.
    private var version = 0
    /// The boxes it's in: more than one when a pull request is open in two windows.
    @ObservationIgnored private let boxes = NSHashTable<AnyObject>.weakObjects()
    @ObservationIgnored private let changed: () -> Void
    /// Appending a quote updates every editor but keeps an in-flight submission valid.
    @ObservationIgnored private var lastReplacement = 0

    /// A new editor, or a replacement even with the same final words, is a different draft. Quotes can be
    /// appended to the version on its way and stay in the box after that version is acknowledged.
    struct Submission {
        fileprivate let editor: WrittenText
        fileprivate let revision: Int
        let text: String
    }

    var submission: Submission { Submission(editor: self, revision: lastReplacement, text: words.asSent) }

    func matches(_ sent: Submission) -> Bool { self === sent.editor && lastReplacement == sent.revision }

    func append(_ more: String) {
        guard !isBlank else { text = more; return }
        replace(words.asSent + "\n\n" + more, appending: true)
    }

    /// Returns true when the entire box can be removed.
    @discardableResult
    func acknowledge(_ sent: Submission) -> Bool {
        guard matches(sent) else { return false }
        if words.asSent == sent.text {
            text = ""
            return true
        }
        guard !sent.text.isEmpty, let rest = words.added(after: sent.text) else { return false }
        text = rest
        return rest.isEmpty
    }

    init(_ text: String = "", changed: @escaping () -> Void) {
        words = text
        isEmpty = text.isEmpty
        isBlank = text.isBlank
        self.changed = changed
    }

    var text: String {
        get { words }
        set { replace(newValue) }
    }

    private var update: Update { Update(text: words, version: version) }

    func attach(_ box: WrittenTextBox) -> Update {
        boxes.add(box)
        return update
    }

    func leave(_ box: WrittenTextBox) { boxes.remove(box) }

    func typed(_ text: String, replacing seen: Int, in box: WrittenTextBox) {
        guard boxes.contains(box) else { return }
        guard seen == version else { return box.follow(update) }
        replace(text)
    }

    /// Every origin (typing, quoting, restoring, acknowledging a send) follows the same path.
    private func replace(_ text: String, appending: Bool = false) {
        guard text != words else { return }
        words = text
        version += 1
        if !appending { lastReplacement = version }
        if isEmpty != text.isEmpty { isEmpty = text.isEmpty }
        if isBlank != text.isBlank { isBlank = text.isBlank }
        for case let box as WrittenTextBox in boxes.allObjects { box.follow(update) }
        changed()
    }

    /// Its first line with something in it. (Read where its box doesn't show.)
    var firstLine: String? {
        _ = version
        return words.split(whereSeparator: \.isNewline).first { !$0.allSatisfy(\.isWhitespace) }.map(String.init)
    }
}

/// What you wrote on a pull request and haven't sent, as it's kept on disk. It stays until you send it or throw it away, also
/// when Kaern quits or GitHub can't be reached. Nothing of it is ever sent by itself.
struct PullRequestDraft: Codable {
    /// A comment on lines of the changes, or on a file.
    struct OnLines: Codable, Equatable, Identifiable {
        var id = UUID()
        var path: String
        var side: ReviewThread.Side
        /// `nil`: about the file.
        var line: Int?
        /// The first line, when there are several.
        var firstLine: Int?
        /// The line it was begun on: a ⇧-click takes the ones from there.
        var begunAt: Int?
        /// The changes its lines are in go to this commit: the new side's are counted in it.
        var commit: String
        /// Where these changes begin, which is where the branch leaves its base: the old side's are counted in it. (`nil`: not known.)
        var base: String?
        /// A pending comment can be removed before the diff has ever been read. Keep the two
        /// endpoints from that moment so Undo can still recover the original merge base.
        var baseTip: String?
        var text = ""

        init(path: String, side: ReviewThread.Side, line: Int?, firstLine: Int? = nil, anchor: PullRequestLineAnchor) {
            self.path = path
            self.side = side
            self.line = line
            self.firstLine = firstLine
            begunAt = line
            commit = anchor.head
            base = anchor.base
            baseTip = anchor.baseTip
        }

        /// Keep the on-disk fields flat so existing drafts remain readable.
        var anchor: PullRequestLineAnchor {
            get { PullRequestLineAnchor(head: commit, base: base, baseTip: baseTip) }
            set { (commit, base, baseTip) = (newValue.head, newValue.base, newValue.baseTip) }
        }

        /// The commit its lines are counted in.
        var countedIn: String { side == .old ? base ?? commit : commit }
    }

    var comment = ""
    /// By the conversation they answer in.
    var replies: [String: String] = [:]
    /// Texts that are being changed, by their comments.
    var edits: [String: String] = [:]
    var lines: [OnLines] = []
    /// The words of the review, and what it says.
    var review = ""
    var decision = ReviewDecision.comment

    init(comment: String = "", replies: [String: String] = [:], edits: [String: String] = [:], lines: [OnLines] = [], review: String = "",
         decision: ReviewDecision = .comment) {
        self.comment = comment
        self.replies = replies
        self.edits = edits
        self.lines = lines
        self.review = review
        self.decision = decision
    }

    /// A file from another version of Kaern may miss something, or have more.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        comment = try values.decodeIfPresent(String.self, forKey: .comment) ?? ""
        replies = try values.decodeIfPresent([String: String].self, forKey: .replies) ?? [:]
        edits = try values.decodeIfPresent([String: String].self, forKey: .edits) ?? [:]
        lines = (try? values.decodeIfPresent([OnLines].self, forKey: .lines)) ?? []
        review = try values.decodeIfPresent(String.self, forKey: .review) ?? ""
        decision = (try? values.decodeIfPresent(ReviewDecision.self, forKey: .decision)) ?? .comment
    }

    /// Nothing in it is worth keeping.
    var isBlank: Bool {
        comment.isBlank && replies.values.allSatisfy(\.isBlank) && edits.isEmpty && lines.allSatisfy(\.text.isBlank) && review.isBlank
    }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }

    /// As it's sent: without empty lines around it. (Spaces at its beginning mean code in Markdown.)
    var asSent: String {
        var text = self[...]
        while let first = text.firstIndex(where: \.isNewline), text[..<first].allSatisfy(\.isWhitespace) { text = text[text.index(after: first)...] }
        while let last = text.last, last.isWhitespace { text.removeLast() }
        return String(text)
    }

    /// What was added after a text while that was being sent from here (a quote). `nil`: it doesn't begin with it anymore.
    func added(after sent: String) -> String? {
        guard let there = range(of: sent), self[..<there.lowerBound].allSatisfy(\.isWhitespace) else { return nil }
        return String(self[there.upperBound...].drop(while: \.isWhitespace))
    }
}

/// The drafts on disk: a small file for each pull request with one. (Not among the caches, which macOS may clear.)
enum PullRequestDraftStore {
    /// What's still to be written: a draft changes with every key, and is put together only when it's written.
    private static var waiting: [URL: PullRequestDraftSession] = [:]
    // A page, an in-flight request or a scheduled save keeps its editor alive. Browsing PRs must not retain them forever.
    private static let sessions = NSMapTable<NSURL, PullRequestDraftSession>.strongToWeakObjects()
    private static var task: Task<Void, Never>?

    private static func file(_ number: Int, of repository: GitHubRepositoryName) -> URL {
        folder.appending(path: repository.host.lowercased(), directoryHint: .isDirectory)
            .appending(path: repository.owner.lowercased(), directoryHint: .isDirectory)
            .appending(path: repository.name.lowercased(), directoryHint: .isDirectory)
            .appending(path: "\(number).json")
    }

    private static var folder: URL {
        #if DEBUG
        if let stem = TestSession.stem { return URL(filePath: stem + ".drafts", directoryHint: .isDirectory) }
        #endif
        return SessionStore.defaultURL.deletingLastPathComponent().appending(path: "Drafts", directoryHint: .isDirectory)
    }

    static func session(for page: OpenPullRequest) -> PullRequestDraftSession {
        let file = file(page.number, of: page.source)
        let session: PullRequestDraftSession
        if let existing = sessions.object(forKey: file as NSURL) {
            session = existing
        } else {
            let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(PullRequestDraft.self, from: $0) }
            session = PullRequestDraftSession(file: file, draft: saved ?? PullRequestDraft())
            sessions.setObject(session, forKey: file as NSURL)
        }
        session.attach(page)
        return session
    }

    static func keep(_ session: PullRequestDraftSession) {
        waiting[session.file] = session
        guard task == nil else { return }
        task = Task {
            try? await Task.sleep(for: .seconds(0.4))
            task = nil
            flush()
        }
    }

    /// Writes what's still to be written: a moment after the last key, and when Kaern quits.
    static func flush() {
        for (file, session) in waiting {
            let draft = session.snapshot
            if draft.isBlank {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            guard let data = try? JSONEncoder().encode(draft) else { continue }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        waiting = [:]
    }
}
