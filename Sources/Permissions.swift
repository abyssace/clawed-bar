// Permission prompts answered from the menu bar.
//
// Claude Code obeys whatever its hook prints, so an "allow" must only ever come from you. The hook is this same
// program started as `ClawdBar --ask`. It hands the prompt to the menu bar app over a local socket, and both ends
// check with macOS code signing that the other one is this very program. If anything looks wrong the hook prints
// nothing, and Claude Code goes on with its normal dialog.
import Foundation
import Security

/// A prompt waiting for you. The hook makes up a new id each time and only accepts an answer that repeats it.
struct PermissionAsk: Codable {
    let id: String
    let sessionID: String
    let tool: String
    let what: String
}

private let socketPath = baseDir.appendingPathComponent("app.sock").path

private func withSocketAddress(_ use: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Bool {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    guard socketPath.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: socketPath.utf8) }
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    } == 0
}

/// The process that last used the other end of a socket. The value changes if that process turns into another program.
private func peer(of fd: Int32) -> Data? {
    var token = audit_token_t(), size = socklen_t(MemoryLayout<audit_token_t>.size)
    guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0 else { return nil }
    return withUnsafeBytes(of: token) { Data($0) }
}

/// Whether that process is running this very program, unmodified.
private func isClawdBar(_ process: Data) -> Bool {
    var other: SecCode?, me: SecCode?, file: SecStaticCode?, rule: SecRequirement?
    guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: process] as CFDictionary, [], &other) == errSecSuccess,
          SecCodeCopySelf([], &me) == errSecSuccess, let other, let me,
          SecCodeCopyStaticCode(me, [], &file) == errSecSuccess, let file,
          SecCodeCopyDesignatedRequirement(file, [], &rule) == errSecSuccess, let rule
    else { return false }
    return SecCodeCheckValidity(other, [], rule) == errSecSuccess
}

// MARK: - In the menu bar app

/// Receives the prompts and sends each answer to the hook that asked, and to no other.
final class PermissionDesk {
    private(set) var waiting: [PermissionAsk] = []   // newest first
    var changed: () -> Void = {}                     // a prompt arrived, or its hook is gone
    private var hooks: [String: Int32] = [:]         // prompt id -> connection to its hook
    private var listener: DispatchSourceRead?

    func open() {
        signal(SIGPIPE, SIG_IGN)   // a hook may be gone by the time we answer
        unlink(socketPath)         // left over from the last run
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard withSocketAddress({ bind(fd, $0, $1) }), chmod(socketPath, 0o600) == 0, listen(fd, 8) == 0 else { close(fd); return }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.receive(accept(fd, nil, nil)) }
        source.resume()
        listener = source
    }

    private func receive(_ fd: Int32) {
        guard fd >= 0 else { return }
        guard let hook = peer(of: fd), isClawdBar(hook) else { close(fd); return }
        var line = Data(), id: String?
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            var chunk = [UInt8](repeating: 0, count: 16384)
            let count = read(fd, &chunk, chunk.count)
            if count > 0, id == nil, line.count < 65536 {
                line.append(contentsOf: chunk[..<count])
                guard line.last == UInt8(ascii: "\n") else { return }   // the rest is on its way
                if let ask = try? JSONDecoder().decode(PermissionAsk.self, from: line) {
                    id = ask.id
                    self?.hooks[ask.id] = fd
                    self?.waiting.insert(ask, at: 0)
                    self?.changed()
                    return
                }
            }
            // The hook hung up: it has its answer, or it got tired of waiting.
            source.cancel()
            if let id { self?.forget(id); self?.changed() }
        }
        source.resume()
    }

    /// "allow", "deny", or "terminal" to leave the prompt to Claude Code's own dialog.
    func answer(_ ask: PermissionAsk, with answer: String) {
        guard let fd = hooks[ask.id] else { return }
        let reply = Array("\(answer) \(ask.id)".utf8)
        _ = write(fd, reply, reply.count)
        forget(ask.id)   // but leave the connection to the hook, which still has to check who answered
    }

    private func forget(_ id: String) {
        hooks[id] = nil
        waiting.removeAll { $0.id == id }
    }
}

// MARK: - In the hook

/// `ClawdBar --ask <session>`: shows Claude Code's prompt (JSON on stdin) in the menu bar and prints your answer.
func askFromHook(sessionID: String) -> Never {
    signal(SIGPIPE, SIG_IGN)
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let hook = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else { exit(0) }
    let tool = hook["tool_name"] as? String ?? "?"
    // Questions and plans take more than a yes or no, so they are answered in Claude Code's own dialog.
    if ["AskUserQuestion", "ExitPlanMode"].contains(tool) { exit(0) }
    let details = hook["tool_input"] as? [String: Any] ?? [:]
    let what = ["command", "file_path", "url", "pattern", "description"].lazy
        .compactMap { details[$0] as? String }.first { !$0.isEmpty } ?? ""
    let ask = PermissionAsk(id: UUID().uuidString, sessionID: sessionID, tool: tool,
                            what: shortened(what.split(whereSeparator: \.isWhitespace).joined(separator: " "), to: 4000))

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var patience = timeval(tv_sec: 30, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
    guard let line = try? JSONEncoder().encode(ask) + Data("\n".utf8),
          withSocketAddress({ connect(fd, $0, $1) }), let app = peer(of: fd), isClawdBar(app),
          line.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == line.count
    else { exit(0) }

    var reply = [UInt8](repeating: 0, count: 64)
    let count = read(fd, &reply, reply.count)                      // waits for you, up to 30 s
    guard count > 0, peer(of: fd) == app else { exit(0) }          // still the same process that was checked above
    switch String(decoding: reply[..<count], as: UTF8.self) {
    case "allow \(ask.id)":
        print(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#)
    case "deny \(ask.id)":
        print(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"The user denied this from ClawdBar.","interrupt":false}}}"#)
    default: break
    }
    exit(0)
}

/// Long text cut short, saying how much is missing, so you don't approve something you can't see.
func shortened(_ text: String, to limit: Int) -> String {
    text.count > limit ? "\(text.prefix(limit))… (+\(text.count - limit) more characters)" : text
}
