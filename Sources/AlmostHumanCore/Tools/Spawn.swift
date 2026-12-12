import Foundation

/// Runs a program in its own process group, reading its output as it comes, so that:
/// big output can't fill a pipe and deadlock, a job left running in the background can't hold the
/// call open, and a timeout or the owner's stop ends the whole group. Waiting happens on GCD threads,
/// never on Swift's shared async threads (BUGS.md #11–12, review I2/I3).
public enum Spawn {
    public struct Result: Sendable {
        public var status: Int32
        public var output: Data
        public var errors: Data
        public var timedOut: Bool
        public var cut: Bool
    }

    public struct Failure: LocalizedError { public let errorDescription: String? }

    public static func run(_ path: String, _ args: [String], environment: [String: String], folder: String? = nil, input: Data? = nil,
                           mergeErrors: Bool = false, timeout: Duration, maxBytes: Int = 200_000) async throws -> Result {
        var outFD: [Int32] = [0, 0], errFD: [Int32] = [0, 0], inFD: [Int32] = [0, 0]
        guard pipe(&outFD) == 0, pipe(&errFD) == 0, pipe(&inFD) == 0 else { throw Failure(errorDescription: "Couldn't make pipes.") }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if input != nil { posix_spawn_file_actions_adddup2(&actions, inFD[0], 0) }
        else { posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0) }
        posix_spawn_file_actions_adddup2(&actions, outFD[1], 1)
        posix_spawn_file_actions_adddup2(&actions, mergeErrors ? outFD[1] : errFD[1], 2)
        if let folder { posix_spawn_file_actions_addchdir_np(&actions, folder) }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attr, 0)

        let argv = ([path] + args).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }

        var pid: pid_t = 0
        let rc = posix_spawn(&pid, path, &actions, &attr, argv, envp)
        close(outFD[1]); close(errFD[1]); close(inFD[0])
        guard rc == 0 else {
            close(outFD[0]); close(errFD[0]); close(inFD[1])
            throw Failure(errorDescription: "Couldn't start \(path) (\(String(cString: strerror(rc)))).")
        }

        let out = Buffer(max: maxBytes), err = Buffer(max: maxBytes)
        let readers = DispatchGroup()
        for (fd, buf) in [(outFD[0], out), (errFD[0], err)] {
            readers.enter()
            DispatchQueue.global().async {
                var chunk = [UInt8](repeating: 0, count: 65_536)
                while true {
                    let n = read(fd, &chunk, chunk.count)
                    if n <= 0 { break }
                    buf.add(chunk, n)
                }
                close(fd)
                readers.leave()
            }
        }
        let writeFD = inFD[1]
        _ = fcntl(writeFD, F_SETNOSIGPIPE, 1)
        DispatchQueue.global().async {
            if let input {
                input.withUnsafeBytes { raw in
                    var off = 0
                    while off < raw.count {
                        let n = write(writeFD, raw.baseAddress! + off, raw.count - off)
                        if n <= 0 { break }
                        off += n
                    }
                }
            }
            close(writeFD)
        }

        let stopped = Once()
        let group = pid
        func stop() { if stopped.first() { killpg(group, SIGTERM); DispatchQueue.global().asyncAfter(deadline: .now() + 1) { killpg(group, SIGKILL) } } }
        let timer = Task { try? await Task.sleep(for: timeout); if !Task.isCancelled { stop() } }

        let status: Int32 = await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                DispatchQueue.global().async {
                    var s: Int32 = 0
                    while waitpid(pid, &s, 0) == -1 && errno == EINTR {}
                    // Whatever the command left running in the background goes with it, so the pipes close.
                    killpg(group, SIGKILL)
                    _ = readers.wait(timeout: .now() + 1)
                    c.resume(returning: s)
                }
            }
        } onCancel: { stop() }
        timer.cancel()

        let exited = status & 0x7f == 0
        return Result(status: exited ? (status >> 8) & 0xff : 128 + (status & 0x7f), output: out.data, errors: err.data,
                      timedOut: stopped.happened && !Task.isCancelled, cut: out.cut || err.cut)
    }

    final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var d = Data()
        private var over = false
        let max: Int
        init(max: Int) { self.max = max }
        func add(_ bytes: [UInt8], _ n: Int) {
            lock.withLock {
                let room = max - d.count
                if room > 0 { d.append(contentsOf: bytes[0..<min(n, room)]) }
                if n > room { over = true }
            }
        }
        var data: Data { lock.withLock { d } }
        var cut: Bool { lock.withLock { over } }
    }

    final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func first() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
        var happened: Bool { lock.withLock { done } }
    }
}
