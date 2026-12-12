import AppKit

/// For the screen helper (M4.10): tells Almost Human's own input from the owner's by the process that sent it.
/// Nothing about which key, which character or where is read or kept.
public final class TouchWatch: @unchecked Sendable {
    /// Mouse movement is left out: a resting hand moves the pointer.
    static let watched: NSEvent.EventTypeMask = [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]

    private let ownPID: Int64
    private let lock = NSLock()
    private var monitor: Any?
    private var onOwner: (@Sendable () -> Void)?

    public init(ownPID: Int64 = Int64(ProcessInfo.processInfo.processIdentifier)) { self.ownPID = ownPID }

    /// Watches other apps, as the Right Shift key does (the Accessibility permission Almost Human already has).
    @MainActor public func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: Self.watched) { [weak self] e in
            self?.note(sourcePID: e.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID))
        }
    }

    /// Anything that isn't certainly hers counts as the owner's.
    func note(sourcePID: Int64?) {
        let hers = sourcePID == ownPID
        let tell: (@Sendable () -> Void)? = lock.withLock {
            return hers ? nil : onOwner
        }
        tell?()
    }

    /// While armed, every touch of the owner's is reported.
    public func arm(_ onOwner: @escaping @Sendable () -> Void) { lock.withLock { self.onOwner = onOwner } }
    public func disarm() { lock.withLock { onOwner = nil } }
}
