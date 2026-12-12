import AVFoundation

/// Plays WAV clips through the Mac's speakers, one at a time.
public final class AudioPlayer: NSObject, AudioOut, AVAudioPlayerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var player: AVAudioPlayer?
    private var waiting: CheckedContinuation<Void, Never>?
    /// Clips are numbered, so a timer or a cancel only ever ends its own (BUG-29). A player's memory address
    /// can't tell them apart: a new one often gets the address of the one just released.
    private var made = 0, playing = 0
    /// Paused because the owner may be cutting in.
    private var held = false
    private var endBy = Date.distantFuture

    public override init() {}

    public func play(_ wav: Data) async throws {
        let p = try AVAudioPlayer(data: wav)
        p.delegate = self
        let clip = lock.withLock { made += 1; return made }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                // Started under the lock, so a pause can't slip in between the check and the start.
                let started: Bool = lock.withLock {
                    finishLocked(); player = p; waiting = c; playing = clip
                    endBy = Date().addingTimeInterval(p.duration + 1)
                    if held || p.play() { return true }
                    finishLocked(); return false
                }
                guard started else { NSLog("[almost-human] clip failed to start"); return }
                NSLog("[almost-human] clip start %.1fs", p.duration)
                // If the clip never reports its end (an audio device change), give up after its length.
                watch(clip, after: p.duration + 1)
            }
        } onCancel: {
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = self.end(clip) } }
        }
    }

    public func stop() async { NSLog("[almost-human] speech stopped"); lock.withLock { held = false; finishLocked() } }

    public func pause() async { lock.withLock { held = true; player?.pause() } }

    public func resume() async {
        lock.withLock {
            guard held else { return }
            held = false
            guard let player else { return }
            endBy = Date().addingTimeInterval(player.duration - player.currentTime + 1)
            if !player.play() { NSLog("[almost-human] clip failed to resume"); finishLocked() }
        }
    }

    /// Ends a clip that has had its time and not said so. Time spent paused doesn't count.
    private func watch(_ clip: Int, after seconds: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let wait: TimeInterval? = self.lock.withLock {
                    guard self.playing == clip, self.player != nil else { return nil }
                    return self.held ? 1 : max(0, self.endBy.timeIntervalSinceNow)
                }
                guard let wait else { return }
                if wait > 0.01 { return self.watch(clip, after: wait) }
                if self.end(clip) { NSLog("[almost-human] clip TIMED OUT") }
            }
        }
    }

    public func audioPlayerDecodeErrorDidOccur(_ p: AVAudioPlayer, error: Error?) {
        NSLog("[almost-human] clip decode error")
        lock.withLock { if p === player { finishLocked() } }
    }

    public func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        NSLog("[almost-human] clip finished ok=%d", flag ? 1 : 0)
        lock.withLock { if p === player { finishLocked() } }
    }

    /// Ends that clip if it is still the one playing.
    private func end(_ clip: Int) -> Bool {
        lock.withLock {
            guard playing == clip, player != nil else { return false }
            finishLocked()
            return true
        }
    }

    private func finishLocked() {
        player?.stop(); player = nil
        waiting?.resume(); waiting = nil
    }
}
