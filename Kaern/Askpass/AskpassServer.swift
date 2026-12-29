import Darwin
import Foundation
import KaernKit

/// The running app's end of `GitAskpass`: a Unix socket read on a thread of its own. Each question goes to
/// `AskpassCenter` on the main actor (git's, about signing in to a server, to `GitHubSignIns`) and its answer back to the
/// asker. A question whose asker goes away (ssh ended
/// it, or the command was stopped) is taken back.
nonisolated final class AskpassServer: @unchecked Sendable {
    static let shared = AskpassServer()

    private let lock = NSLock()
    private var started: GitAskpass?
    private let token = UUID().uuidString

    /// Starts listening, once. `nil` when the socket can't be made: ssh then asks no one, as before.
    func start() -> GitAskpass? {
        lock.lock()
        defer { lock.unlock() }
        if let started { return started }
        guard let program = Bundle.main.executableURL?.path(percentEncoded: false) else { return nil }
        let path = FileManager.default.temporaryDirectory
            .appending(path: "kaern-askpass-\(UUID().uuidString.prefix(8)).sock").path(percentEncoded: false)
        guard var address = AskpassSocket.address(path) else { return nil }
        unlink(path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { return nil }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(listener, 16) == 0 else {
            close(listener)
            return nil
        }
        let thread = Thread { [self] in acceptLoop(listener) }
        thread.name = "Kaern askpass"
        thread.start()
        let askpass = GitAskpass(program: program, socket: path, token: token)
        started = askpass
        return askpass
    }

    private func acceptLoop(_ listener: Int32) {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            DispatchQueue.global(qos: .userInitiated).async { [self] in serve(client) }
        }
    }

    /// One question: read, answered on the main actor, replied, closed.
    private func serve(_ client: Int32) {
        defer { close(client) }
        guard let line = AskpassSocket.readLine(client, limit: 64 * 1024),
              let request = try? JSONDecoder().decode(AskpassRequest.self, from: line), request.token == token else { return }
        let id = UUID()
        let done = DispatchSemaphore(value: 0)
        let reply = ReplyBox()
        Task { @MainActor in
            if let question = request.credential {
                reply.set(await GitHubSignIns.shared.answer(question, repository: request.repository))
            } else {
                reply.set(await AskpassCenter.shared.answer(request, id: id))
            }
            done.signal()
        }
        // Until the answer comes, notice the asker going away.
        var gone = false
        while done.wait(timeout: .now() + .milliseconds(200)) == .timedOut {
            if !gone, Self.hungUp(client) {
                gone = true
                Task { @MainActor in AskpassCenter.shared.withdraw(id) }
            }
        }
        guard !gone, let body = try? JSONEncoder().encode(reply.value) else { return }
        _ = AskpassSocket.writeAll(client, body + Data([0x0A]))
    }

    /// The other end closed: readable, with nothing to read.
    private static func hungUp(_ socket: Int32) -> Bool {
        var descriptor = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
        guard poll(&descriptor, 1, 0) > 0 else { return false }
        var byte: UInt8 = 0
        return recv(socket, &byte, 1, MSG_PEEK | MSG_DONTWAIT) <= 0
    }
}

nonisolated private final class ReplyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var reply = AskpassReply.no

    func set(_ value: AskpassReply) {
        lock.lock()
        reply = value
        lock.unlock()
    }

    var value: AskpassReply {
        lock.lock()
        defer { lock.unlock() }
        return reply
    }
}
