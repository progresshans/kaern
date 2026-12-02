#if DEBUG
import AppKit
import KaernKit

/// Phase-4 debug commands: Settings, conflicts, stashes, sheets, interactive rebase, file
/// history and blame, the Activity popover and auto-fetch.
extension DebugDriver {
    static let phase4Commands: Set<String> = [
        "settings", "setting", "fakeAccount",
        "conflicts", "conflictShow", "conflictPick", "conflictKeep", "conflictEdit", "markResolved", "continueOp", "skipOp", "abortOp",
        "undoPop", "openStash", "closeScreen", "stashBranch", "renameStash", "sheet", "sheetName", "sheetSubmit", "sheetClose", "finishFeature",
        "irAction", "irMove", "irStart", "irBase", "squash", "type",
        "history", "blame", "historySelect", "blameFocus", "blameBefore", "exploreMode", "blameOption", "showInHistory",
        "autoFetchNow", "fetchAll", "activity", "fakeFailure", "signInSheet", "openInSheet", "quickOpen",
    ]

    func phase4(_ command: String, _ args: [String]) {
        switch command {
        case "settings":
            // settings <General|Accounts|Git|Diff|Open In|Advanced> | settings close
            if args.first == "close" {
                SettingsWindowController.shared.window?.close()
            } else {
                let pane = SettingsWindowController.Pane(rawValue: args.isEmpty ? "General" : args.joined(separator: " ")) ?? .general
                SettingsWindowController.shared.show(pane)
            }
            return
        case "setting":
            // setting <key> <value> — in this test instance's own settings file.
            guard args.count >= 2 else { return }
            let value = args.dropFirst().joined(separator: " ")
            if let number = Int(value) {
                UserDefaults.kaern.set(number, forKey: args[0])
            } else if value == "YES" || value == "NO" {
                UserDefaults.kaern.set(value == "YES", forKey: args[0])
            } else if value == "-" {
                UserDefaults.kaern.removeObject(forKey: args[0])
            } else {
                UserDefaults.kaern.set(value, forKey: args[0])
            }
            NotificationCenter.default.post(name: .kaernSettingsChanged, object: args[0])
            if args[0] == SettingsKey.theme { AppSettings.applyTheme() }
            return
        case "type":
            // type <text…> — key events for each character, to the focused field of the window.
            typeText(args.joined(separator: " "))
            return
        case "autoFetchNow":
            AutoFetcher.shared.fetchAll(auto: true)
            return
        case "fetchAll":
            AutoFetcher.shared.fetchAll(auto: false)
            return
        case "signInSheet":
            SettingsWindowController.shared.showSignIn(host: args.first ?? "github.com")
            return
        case "openInSheet":
            // openInSheet — Settings › Open In with its + sheet open (Add to the Open Menus).
            SettingsWindowController.shared.showAddOpenItem()
            return
        case "fakeAccount":
            // fakeAccount <login> <host> [Full Name] — shows an account without a token (Accounts pane).
            guard args.count >= 2 else { return }
            var list = HostingAccount.all
            list.append(HostingAccount(kind: args[1].contains("gitlab") ? .gitlab : .github, host: args[1], login: args[0],
                                       name: args.count > 2 ? args.dropFirst(2).joined(separator: " ") : nil, userID: 4_120_731,
                                       email: nil))
            HostingAccount.all = list
            return
        default:
            break
        }
        guard let window, let tab = window.activeTab else { return }
        let repository = app.repository(for: tab.path)
        /// A history row's commit, by its index or the start of its hash.
        func commitID(_ text: String?) -> String? {
            guard let text, !text.isEmpty else { return nil }
            if let index = Int(text), repository.commits.indices.contains(index) { return repository.commits[index].id }
            return repository.commits.first { $0.id.hasPrefix(text) }?.id
        }
        let rest = args.joined(separator: " ")
        switch command {
        case "conflicts":
            repository.openConflicts(path: args.first)
        case "conflictShow":
            repository.showConflict(rest)
        case "conflictPick":
            // conflictPick <block> ours|theirs|both
            if args.count == 2, let index = Int(args[0]) { repository.pickConflict(index, resolution(args[1])) }
        case "conflictKeep":
            repository.keepAll(resolution(args.first ?? "ours"))
        case "conflictEdit":
            repository.toggleDirectEdit()
        case "markResolved":
            repository.from("Debug") { repository.markResolved() }
        case "continueOp":
            repository.from("Debug") { repository.continueOperation() }
        case "skipOp":
            repository.from("Debug") { repository.skipOperationCommit() }
        case "abortOp":
            repository.from("Debug") { repository.abortOperation() }
        case "undoPop":
            repository.from("Debug") { repository.takeBackStashConflict() }
        case "openStash":
            if let index = args.first.flatMap(Int.init), repository.stashes.indices.contains(index) {
                repository.openStash(repository.stashes[index].id)
            }
        case "closeScreen":
            repository.screen = nil
        case "stashBranch":
            // stashBranch <n> <name>
            if args.count == 2, let index = Int(args[0]), repository.stashes.indices.contains(index) {
                repository.from("Debug") { repository.createBranch(args[1], from: repository.stashes[index]) }
            }
        case "renameStash":
            // renameStash <n> <title…>
            if args.count >= 2, let index = Int(args[0]), repository.stashes.indices.contains(index) {
                repository.from("Debug") { repository.renameStash(repository.stashes[index], to: args.dropFirst().joined(separator: " ")) }
            }
        case "sheet":
            // sheet newBranch [n] | rename <branch> | tag <n> | merge | rebase | delete | settings | ir <n> | fromStash <n> | renameStash <n>
            // (a commit's n is its history row or the start of its hash)
            switch args.first {
            case "newBranch": repository.askCreateBranch(at: commitID(args.count > 1 ? args[1] : nil))
            case "rename": repository.askRename(branch: args.count > 1 ? args[1] : repository.status.branch ?? "")
            case "tag": if let id = commitID(args.count > 1 ? args[1] : "0") { repository.askCreateTag(at: id) }
            case "merge": repository.askMerge()
            case "finish": repository.askFinish(branch: args.count > 1 ? args[1] : repository.status.branch ?? "")
            case "rebase": repository.askRebase()
            case "delete": repository.askDeleteBranch(args.count > 1 ? args[1] : nil)
            case "settings": repository.sheet = .repositorySettings
            case "ir": if let id = commitID(args.count > 1 ? args[1] : nil) { repository.askInteractiveRebase(onto: id) }
            case "fromStash": if let index = args.count > 1 ? Int(args[1]) : nil, repository.stashes.indices.contains(index) { repository.askBranchFromStash(repository.stashes[index]) }
            case "renameStash": if let index = args.count > 1 ? Int(args[1]) : nil, repository.stashes.indices.contains(index) { repository.sheet = .renameStash(repository.stashes[index]) }
            default: break
            }
        case "finishFeature":
            // finishFeature <branch> [merge] [delete] [rebase] [-- message…] — what the sheet's Finish does
            // with those boxes ticked: keeps them for the repository, then finishes the branch into develop.
            if let branch = args.first, let target = repository.finishTarget {
                let words = args.dropFirst().prefix { $0 != "--" }
                let message = args.drop { $0 != "--" }.dropFirst().joined(separator: " ")
                repository.from("Debug") {
                    repository.confirmFinish(FinishSheetRequest(branch: branch, target: target),
                                             message: message.isEmpty ? RepositoryModel.finishMessageStart(for: branch) : message,
                                             options: FinishOptions(mergeCommit: words.contains("merge"), deleteBranch: words.contains("delete"),
                                                                    rebaseFirst: words.contains("rebase")))
                }
            }
        case "sheetClose":
            repository.sheet = nil
        case "irAction":
            // irAction <row> <pick|reword|edit|squash|fixup|drop> [new message…]
            if args.count >= 2, let row = Int(args[0]), let action = RebaseStep.Action(rawValue: args[1]) {
                repository.updateRebaseDraft { draft in
                    guard draft.steps.indices.contains(row) else { return }
                    draft.steps[row].action = action
                    if action == .reword { draft.steps[row].message = args.count > 2 ? args.dropFirst(2).joined(separator: " ") : draft.steps[row].commit.subject }
                }
            }
        case "irMove":
            // irMove <row> <offset>
            if args.count == 2, let row = Int(args[0]), let offset = Int(args[1]) {
                repository.updateRebaseDraft { draft in
                    let target = row + offset
                    guard draft.steps.indices.contains(row), draft.steps.indices.contains(target) else { return }
                    draft.steps.swapAt(row, target)
                }
            }
        case "irBase":
            // irBase <choice> — picks an item of the Onto pop-up: the commit the sheet opened with (its whole
            // hash, as `choices` in the dump has it) or a branch's name.
            if let choice = args.first, case .interactiveRebase(let draft) = repository.sheet,
               repository.rebaseOntoChoices(draft).contains(where: { $0.id == choice }) {
                repository.changeRebaseBase(choice)
            }
        case "irStart":
            if case .interactiveRebase(let draft) = repository.sheet { repository.from("Debug") { repository.startInteractiveRebase(draft) } }
        case "activity":
            NotificationCenter.default.post(name: .kaernShowActivity, object: repository.id)
        case "quickOpen":
            // quickOpen on|off
            window.showsQuickOpen = args.first != "off"
        case "fakeFailure":
            // fakeFailure signIn|network — as if the last fetch had failed that way (status bar, Activity).
            let failure: GitFailure = args.first == "network" ? .network(host: "github.com") : .signIn(host: "github.com")
            repository.fetchProblem = FetchProblem(failure: failure, remote: repository.defaultRemote ?? "origin", message: "", date: .now)
            if case .signIn = failure { repository.autoFetchPaused = true }
        case "history":
            // history <path> [commit row]
            if let path = args.first { repository.showFileHistory(path, at: commitID(args.count > 1 ? args[1] : nil)) }
        case "blame":
            // blame <path> [commit row]
            if let path = args.first { repository.showBlame(path, at: commitID(args.count > 1 ? args[1] : nil)) }
        case "historySelect":
            // historySelect <entry index>
            if let index = args.first.flatMap(Int.init), let entries = repository.fileHistory?.entries, entries.indices.contains(index) {
                repository.selectHistoryEntry(entries[index].commit.id)
            }
        case "blameFocus":
            // blameFocus <chunk index>
            if let index = args.first.flatMap(Int.init), let blame = repository.currentBlame, blame.chunks.indices.contains(index) {
                repository.focusBlame(blame.chunks[index].commitID, chunk: blame.chunks[index].id)
            }
        case "blameBefore":
            if let focused = repository.explore?.focused { repository.blameBefore(focused) }
        case "exploreMode":
            repository.setExploreMode(args.first == "blame" ? .blame : .history)
        case "blameOption":
            // blameOption ws|moves on|off
            if args.count == 2 {
                if args[0] == "ws" { repository.setBlameOptions(ignoreWhitespace: args[1] == "on") } else { repository.setBlameOptions(detectMoves: args[1] == "on") }
            }
        case "showInHistory":
            if let id = repository.exploreCommitID { repository.showCommitInHistory(id) }
        case "squash":
            // squash <n> <n>… (history rows or the starts of hashes)
            let ids = args.compactMap { commitID($0) }
            repository.from("Debug") { repository.askSquash(ids) }
        default:
            break
        }
    }

    private func typeText(_ text: String) {
        guard let nsWindow = controller?.window else { return }
        for character in text {
            let characters = String(character)
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: nsWindow.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: character == " " ? 49 : 0
                ) else { continue }
                nsWindow.sendEvent(event)
            }
        }
    }

    private func resolution(_ text: String) -> ConflictDocument.Resolution {
        switch text {
        case "theirs": .theirs
        case "both": .both
        default: .ours
        }
    }

    /// What `dump` adds for phase 4.
    func phase4Dump(_ repository: RepositoryModel) -> [String: Any] {
        var result: [String: Any] = [
            "screen": repository.screen.map { "\($0)" } ?? "",
            "sheet": repository.sheet?.id ?? "",
            // Finish Feature: where a feature goes ("" without develop) and the choices kept for this repository.
            "finishTarget": repository.finishTarget ?? "",
            "finishOptions": repository.finishOptions.stored,
            "operationFinish": repository.operationFinish.map { $0.title + " " + $0.detail } ?? "",
            "conflicted": repository.conflictedPaths,
            "mergedAutomatically": repository.mergedAutomatically.map(\.path),
            "stashConflict": repository.stashConflict.map { ["stash": $0.stash.reference, "files": $0.conflicted] as [String: Any] } ?? NSNull(),
            "stashDetails": repository.stashDetails.map { ["stash": $0.stash.reference, "files": $0.files.map(\.path), "base": String($0.baseID.prefix(7)),
                                                         "branch": $0.branch ?? "", "untracked": Array($0.untrackedPaths)] as [String: Any] } ?? NSNull(),
            "runsHooks": repository.runsHooks,
            "fetchProblem": repository.fetchProblem.map { "\($0.failure.map { "\($0)" } ?? "") \($0.remote)" } ?? "",
            "autoFetchPaused": repository.autoFetchPaused,
            "activityRunning": ActivityCenter.shared.running.map { $0.title + " " + $0.repositoryName },
            "activityRecent": ActivityCenter.shared.recent.map { ($0.failed ? "FAILED " : "") + ($0.result ?? $0.title) + " · " + $0.repositoryName },
            "online": AutoFetcher.shared.isOnline,
            "quickOpen": window?.showsQuickOpen ?? false,
            "fetchCommands": CommandLog.shared.entries.filter { $0.record.arguments.contains("fetch") }.suffix(6).map { entry in
                "\(entry.record.isBackground ? "bg" : "ui") \(entry.record.status.map(String.init) ?? "…") \(entry.record.trigger?.action ?? "-") :: \(entry.record.commandLine)"
            },
            "pullOverride": repository.pullOverride?.rawValue ?? "",
            "recentBranches": repository.recentBranches,
        ]
        if let session = repository.conflictSession {
            let names = repository.conflictSides
            result["conflictSession"] = [
                "files": session.files, "path": session.path ?? "", "blocks": session.original?.conflictCount ?? -1,
                "open": session.openBlocks, "choices": session.choices.map { "\($0.key):\($0.value)" }.sorted(),
                "editing": session.editingText != nil, "message": session.message,
                "ours": names.oursTitle, "theirs": names.theirsTitle,
            ] as [String: Any]
        }
        if let state = repository.explore {
            let blame = repository.currentBlame
            result["explore"] = [
                "path": state.path, "mode": "\(state.mode)", "selected": state.selected.map { String($0.prefix(7)) } ?? "",
                "blameAt": state.blameAt.map { String($0.prefix(7)) } ?? "", "focused": state.focused.map { String($0.prefix(7)) } ?? "",
                "history": (repository.fileHistory?.entries ?? []).map { "\($0.commit.shortID) \($0.path)\($0.oldPath.map { " <- " + $0 } ?? "")" },
                "diffHunks": repository.historyReviewFile?.hunks.count ?? -1,
                "chunks": blame.map { blame in blame.chunks.map { "\(String($0.commitID.prefix(7))):\($0.lines.count)" } } ?? [],
                "panel": repository.exploreCommit.map { String($0.id.prefix(7)) } ?? "",
                "summary": repository.exploreSummary ?? "",
            ] as [String: Any]
        }
        if case .interactiveRebase(let draft) = repository.sheet {
            result["rebase"] = [
                "base": String(draft.base.prefix(7)), "steps": draft.steps.map { "\($0.action.rawValue) \($0.commit.shortID) \($0.commit.subject)" },
                // The Onto pop-up: what it shows chosen, and what it offers (`irBase`).
                "onto": draft.base, "choices": repository.rebaseOntoChoices(draft).map(\.id),
                // What each row says on the right ("on origin", "into c92aa17", "removed").
                "meta": draft.steps.indices.map { draft.meta(at: $0) },
                "pushed": draft.pushed.map { String($0.prefix(7)) }.sorted(), "result": draft.resultCount, "canStart": draft.canStart,
                "rewritesPushed": draft.rewritesPushed, "loading": draft.isLoading,
                // The line under the table as the sheet shows it: "<ok|warning|error> <text>".
                "check": draft.check(remote: repository.defaultRemote).map { "\($0.kind) \($0.text)" } ?? "",
            ] as [String: Any]
        }
        return result
    }
}
#endif
