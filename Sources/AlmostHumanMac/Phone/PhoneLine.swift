import Foundation
import AlmostHumanCore

/// The way Almost Human talks to the phone engine: commands out, events back.
public protocol PhoneLine: Sendable {
    func send(_ command: PhoneCommand)
    /// Everything the engine reports. Finishes when the engine is gone.
    var events: AsyncStream<PhoneEvent> { get }
    func stop()
}

/// The phone engine as a separate program (almost-human-phone-helper). It holds the call code and its licence;
/// Almost Human only starts it and exchanges lines of JSON with it.
public final class HelperProcess: PhoneLine, @unchecked Sendable {
    public let events: AsyncStream<PhoneEvent>
    private let cont: AsyncStream<PhoneEvent>.Continuation
    private let process = Process()
    private let input = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var stopped = false

    /// `password` goes to the program through its environment only, never on a command line.
    public init(executable: URL, password: String) throws {
        (events, cont) = AsyncStream.makeStream(of: PhoneEvent.self)
        let out = Pipe()
        process.executableURL = executable
        process.environment = ["ALMOSTHUMAN_PHONE_PASSWORD": password, "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory()]
        process.standardInput = input
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; self?.cont.finish(); return }
            self?.feed(d)
        }
        process.terminationHandler = { [weak self] _ in self?.cont.finish() }
        try process.run()
        // A helper that dies must never take Almost Human down with it: a write to its closed pipe fails quietly.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    private func feed(_ d: Data) {
        let lines: [String] = lock.withLock {
            buffer.append(d)
            var found: [String] = []
            while let i = buffer.firstIndex(of: 10) {
                found.append(String(decoding: buffer[buffer.startIndex..<i], as: UTF8.self))
                buffer.removeSubrange(buffer.startIndex...i)
            }
            return found
        }
        for l in lines { if let e = PhoneEvent.parse(l) { cont.yield(e) } }
    }

    public func send(_ command: PhoneCommand) {
        guard process.isRunning else { return }
        try? input.fileHandleForWriting.write(contentsOf: Data((command.line + "\n").utf8))
    }

    public func stop() {
        let already = lock.withLock { defer { stopped = true }; return stopped }
        guard !already else { return }
        send(.quit)
        let p = process
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { p.terminate() } }
    }

    deinit { stop() }
}

/// A queue of engine events that one reader waits on, with a time limit.
final class PhoneMailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [PhoneEvent] = []
    private var waiter: (id: Int, c: CheckedContinuation<PhoneEvent?, Never>)?
    private var closed = false
    private var counter = 0

    func push(_ e: PhoneEvent) {
        let c: CheckedContinuation<PhoneEvent?, Never>? = lock.withLock {
            if let w = waiter { waiter = nil; return w.c }
            queue.append(e); return nil
        }
        c?.resume(returning: e)
    }

    func close() {
        let c: CheckedContinuation<PhoneEvent?, Never>? = lock.withLock {
            closed = true
            defer { waiter = nil }
            return waiter?.c
        }
        c?.resume(returning: nil)
    }

    var isClosed: Bool { lock.withLock { closed } }
    func clear() { lock.withLock { queue.removeAll() } }

    /// The next event, or nil after `timeout` seconds or when the engine is gone.
    func next(timeout: TimeInterval) async -> PhoneEvent? {
        let id: Int = lock.withLock { counter += 1; return counter }
        return await withCheckedContinuation { (c: CheckedContinuation<PhoneEvent?, Never>) in
            var displaced: CheckedContinuation<PhoneEvent?, Never>?
            let ready: PhoneEvent?? = lock.withLock {
                if !queue.isEmpty { return .some(queue.removeFirst()) }
                if closed { return .some(nil) }
                displaced = waiter?.c   // only one reader at a time: an older one is let go, never left hanging
                waiter = (id, c)
                return nil
            }
            displaced?.resume(returning: nil)
            if let ready { c.resume(returning: ready); return }
            Task { [self] in
                try? await Task.sleep(for: .seconds(timeout))
                let w: CheckedContinuation<PhoneEvent?, Never>? = lock.withLock {
                    guard waiter?.id == id else { return nil }
                    defer { waiter = nil }
                    return waiter?.c
                }
                w?.resume(returning: nil)
            }
        }
    }
}
