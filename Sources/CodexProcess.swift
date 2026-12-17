import Darwin
import Foundation

/// Run an executable directly, without a terminal, a shell, or a file containing
/// the selected passage. The entire loop runs off AppKit's main thread.
struct CodexProcess {
    let executable: URL
    let directory: URL
    let ticket: Progress

    struct Output {
        var stdout = Data()
        var stderr = Data()
        var status: Int32 = -1
        var diagnostics: String { String(decoding: stderr, as: UTF8.self) }
    }

    // Finder does not inherit the user's interactive PATH. Include the CLI's bin
    // directory for npm launchers. Do not inherit endpoint, API key or plugin overrides.
    static func environment(for executable: URL, from env: [String: String] = ProcessInfo.processInfo.environment)
        -> [String: String]
    {
        let keys = [
            "HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "CODEX_HOME",
            "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "NO_PROXY", "https_proxy", "http_proxy",
            "all_proxy", "no_proxy", "SSL_CERT_FILE", "SSL_CERT_DIR",
        ]
        var result = env.filter { keys.contains($0.key) }
        let bin = executable.deletingLastPathComponent().path
        var search = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        if !bin.contains(":") && !search.contains(bin) { search.insert(bin, at: 0) }
        result["PATH"] = search.joined(separator: ":")
        result["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
        result["NO_COLOR"] = "1"
        result["TERM"] = "dumb"
        return result
    }

    private func stop(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        // npm can launch a child. Signal the group only if it belongs to this child.
        let ownGroup = pid > 1 && getpgid(pid) == pid && pid != getpgrp()
        if ownGroup { _ = killpg(pid, SIGTERM) } else { process.terminate() }
        for _ in 0..<10 {
            if !process.isRunning && (!ownGroup || killpg(pid, 0) != 0) { return }
            usleep(20_000)
        }
        if ownGroup { _ = killpg(pid, SIGKILL) } else if process.isRunning { _ = kill(pid, SIGKILL) }
    }

    func run(_ arguments: [String], input: Data = Data(), timeout: TimeInterval) throws -> Output {
        if ticket.isCancelled { throw CancellationError() }
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.currentDirectoryURL = directory
        process.executableURL = executable
        process.arguments = arguments
        process.environment = Self.environment(for: executable)
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        let writer = stdin.fileHandleForWriting
        let readers = [stdout.fileHandleForReading, stderr.fileHandleForReading]
        let handles = readers + [writer]
        defer { handles.forEach { try? $0.close() } }
        let ioError = ZYError("无法和 Codex CLI 通信，请检查安装或重新选择程序。")
        for handle in handles {
            let fd = handle.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard flags != -1, fcntl(fd, F_SETFL, flags | O_NONBLOCK) != -1 else { throw ioError }
        }
        // A CLI rejecting its flags may close stdin while a long selection is still in flight.
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { throw ioError }
        do { try process.run() } catch { throw ZYError("启动 Codex CLI 失败，请在「设置 → 写作助手」检查程序路径和执行权限。") }
        defer { stop(process) }

        var fds = handles.enumerated().map { i, h in
            pollfd(fd: h.fileDescriptor, events: Int16(i == 2 ? POLLOUT : POLLIN), revents: 0)
        }
        var result = Output()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        var sent = 0
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        // Service both output pipes while feeding stdin. A blocking write followed
        // by a read can deadlock when the CLI logs before reading a long prompt.
        while true {
            if ticket.isCancelled { throw CancellationError() }
            if ProcessInfo.processInfo.systemUptime >= deadline { throw ZYError("等待 Codex 超时，请检查网络或缩短选段再试。") }
            if sent == input.count && fds[2].fd >= 0 {
                fds[2].fd = -1
                try? writer.close()
            }
            if fds[0].fd < 0 && fds[1].fd < 0 && !process.isRunning { break }
            let ready = poll(&fds, 3, 40)
            if ready < 0 {
                if errno == EINTR { continue }
                throw ioError
            }
            for i in 0..<2 where fds[i].revents != 0 {
                let size = Darwin.read(fds[i].fd, &buffer, buffer.count)
                if size == 0 {
                    fds[i].fd = -1
                    continue
                }
                if size < 0 {
                    if errno == EAGAIN || errno == EINTR { continue }
                    throw ioError
                }
                if i == 0 {
                    if result.stdout.count + size > 8 * 1024 * 1024 { throw ZYError("返回内容过长，请缩短选段再试。") }
                    result.stdout.append(buffer, count: size)
                } else {
                    result.stderr.append(buffer, count: size)
                    if result.stderr.count > 65_536 { result.stderr.removeFirst(result.stderr.count - 65_536) }
                }
            }
            if fds[2].revents != 0, fds[2].fd >= 0 {
                let count = input.withUnsafeBytes { raw in
                    Darwin.write(fds[2].fd, raw.baseAddress!.advanced(by: sent), min(input.count - sent, 16_384))
                }
                if count > 0 {
                    sent += count
                } else if count < 0 && errno != EAGAIN && errno != EINTR {
                    fds[2].fd = -1
                    try? writer.close()
                }
            }
        }
        result.status = process.terminationStatus
        if result.status == 0 && sent != input.count { throw ioError }
        return result
    }
}
