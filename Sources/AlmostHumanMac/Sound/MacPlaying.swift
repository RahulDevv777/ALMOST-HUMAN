import AlmostHumanCore
import CoreAudio
import Foundation

/// Whether another app on the Mac is playing sound right now (a video, music, a call). Almost Human's own voice and
/// mics don't count. Checked when the owner's words reach the brain: then only words clearly meant for her count
/// (owner's log, 2026-12-15: three lines from a video were answered).
public enum MacPlaying {
    public static func otherAppIsPlaying() -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        for process in processes() where pid(of: process) != me && isPlaying(process) { return true }
        return false
    }

    @available(macOS 14.2, *)
    private static func processes() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    @available(macOS 14.2, *)
    private static func pid(of process: AudioObjectID) -> pid_t {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr ? value : -1
    }

    @available(macOS 14.2, *)
    private static func isPlaying(_ process: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningOutput,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    /// The line the brain gets while another app plays sound.
    public static let stateLine = "sound playing: another app on the Mac is playing a video, music or a call right now, so the microphone hears it too. Be strict: unless what you heard is clearly said to you (a request or question for an assistant), reply with exactly \(Overheard.marker) and nothing else."
}
