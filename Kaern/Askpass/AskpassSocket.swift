import Darwin
import Foundation
import KaernKit

/// One question from the asker to the app: a line of JSON (`GitAskpass`).
nonisolated struct AskpassRequest: Codable, Sendable {
    var token: String
    var prompt: String
    /// `SSH_ASKPASS_PROMPT`: "none" (a notice ssh ends itself) or "confirm" (yes or no).
    var mode: String?
    /// What the user did ("Fetch"); empty for a background command.
    var action: String
    var repository: String
    /// The asker's parent, ssh: a second question about the same key from it means the first answer was wrong.
    var asker: Int32
    /// Not ssh's question but git's: a sign-in for a server (`GitSignIns`).
    var credential: GitCredentialHelper.Question?
}

/// The app's reply, a line of JSON: the answer to print, or none (`ok` false) with a note for ssh's error output.
nonisolated struct AskpassReply: Codable, Sendable {
    var ok: Bool
    var answer: String?
    var note: String?

    static let no = AskpassReply(ok: false)
}

/// The Unix socket both ends use: in the temporary folder, which is yours alone, with a token besides.
nonisolated enum AskpassSocket {
    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8CString).map { UInt8(bitPattern: $0) }
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    /// The asker's side: sends `request` and waits for the reply. `nil` when the app isn't there to ask.
    static func send(_ request: AskpassRequest, to path: String) -> AskpassReply? {
        guard var address = address(path), let body = try? JSONEncoder().encode(request) else { return nil }
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { return nil }
        defer { close(socket) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0, writeAll(socket, body + Data([0x0A])), let line = readLine(socket, limit: 64 * 1024) else { return nil }
        return try? JSONDecoder().decode(AskpassReply.self, from: line)
    }

    static func writeAll(_ socket: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return true }
            var offset = 0
            while offset < buffer.count {
                let written = write(socket, base + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
    }

    /// One line, without its newline; `nil` at the end before one, or past `limit` bytes.
    static func readLine(_ socket: Int32, limit: Int) -> Data? {
        var line = Data()
        var byte: UInt8 = 0
        while line.count < limit {
            let count = read(socket, &byte, 1)
            if count < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if count == 0 { return nil }
            if byte == 0x0A { return line }
            line.append(byte)
        }
        return nil
    }
}

/// Kaern started by ssh as its asker (`SSH_ASKPASS`, with `KAERN_ASKPASS` set), or by git as a credential helper: hands
/// the question to the running app, prints the answer, and ends, without starting the app.
nonisolated enum AskpassClient {
    /// Asks and exits when that's how Kaern was started; returns otherwise.
    static func runIfAsked() {
        let environment = ProcessInfo.processInfo.environment
        let arguments = CommandLine.arguments
        if arguments.count >= 3, arguments[1] == GitCredentialHelper.flag {
            answerGit(arguments[2], environment)
        }
        guard let socket = environment[GitAskpass.Key.socket], !socket.isEmpty,
              arguments.count >= 2, !arguments[1].hasPrefix("-") else { return }
        let request = AskpassRequest(token: environment[GitAskpass.Key.token] ?? "", prompt: arguments[1],
                                     mode: environment["SSH_ASKPASS_PROMPT"], action: environment[GitAskpass.Key.action] ?? "",
                                     repository: environment[GitAskpass.Key.repository] ?? "", asker: getppid())
        guard let reply = AskpassSocket.send(request, to: socket) else { exit(1) }
        if let note = reply.note { FileHandle.standardError.write(Data((note + "\n").utf8)) }
        guard reply.ok else { exit(1) }
        if let answer = reply.answer { FileHandle.standardOutput.write(Data((answer + "\n").utf8)) }
        exit(0)
    }

    /// `git-credential-…get`, `store` or `erase`: what isn't Kaern's goes on to your own helpers.
    private static func answerGit(_ operation: String, _ environment: [String: String]) -> Never {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if let question = GitCredentialHelper.Question(operation: operation, input: input),
           let socket = environment[GitAskpass.Key.socket], !socket.isEmpty {
            let request = AskpassRequest(token: environment[GitAskpass.Key.token] ?? "", prompt: "", mode: nil,
                                         action: environment[GitAskpass.Key.action] ?? "",
                                         repository: environment[GitAskpass.Key.repository] ?? "", asker: getppid(), credential: question)
            if let reply = AskpassSocket.send(request, to: socket), reply.ok {
                if let answer = reply.answer { FileHandle.standardOutput.write(Data(answer.utf8)) }
                exit(0)
            }
        }
        exit(GitCredentialHelper.passOn(operation, input: input, environment: environment))
    }
}
