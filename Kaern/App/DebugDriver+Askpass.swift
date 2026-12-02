#if DEBUG
import AppKit
import KaernKit

/// Debug commands for what ssh asks (`AskpassCenter`): answer the question the window shows, cancel it, the Keychain
/// checkbox, and forgetting what's saved (a test instance keeps it in memory).
extension DebugDriver {
    static let askpassCommands: Set<String> = ["askpassAnswer", "askpassCancel", "askpassRemember", "askpassForget"]

    func askpassCommand(_ command: String, _ args: [String]) {
        let center = AskpassCenter.shared
        switch command {
        case "askpassAnswer":
            // askpassAnswer [text…]: what was typed; nothing for Connect and Allow.
            let text = args.joined(separator: " ")
            center.respond(text.isEmpty ? nil : text)
        case "askpassCancel":
            center.cancel()
        case "askpassRemember":
            center.remember = args.first != "off"
        case "askpassForget":
            SSHPassphrases.forgetAll()
        default:
            break
        }
    }

    /// The question shown (its kind and words), how many wait, how many the window showed, and the saved keys.
    func askpassDump() -> [String: Any] {
        let center = AskpassCenter.shared
        var result: [String: Any] = [
            "shown": center.shownCount, "waiting": center.questions.count, "saved": SSHPassphrases.keys,
            "remember": center.remember, "window": AskpassWindowController.shared.window?.isVisible ?? false,
        ]
        if let question = center.current {
            result["kind"] = String("\(question.kind)".prefix { $0 != "(" })
            result["question"] = "\(question.kind)"
            result["action"] = question.action
            result["repository"] = question.repository
            result["retry"] = question.retry
        }
        return result
    }
}
#endif
