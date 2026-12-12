import Foundation

/// What Almost Human knows of the owner's voice: a few short recordings boiled down to numbers (never the audio), kept on this
/// Mac only. Deciding "is this the owner?" is plain arithmetic, so it can be tested without a microphone.
public struct VoicePrint: Codable, Sendable, Equatable {
    /// One 256-number summary per enrolled recording.
    public var clips: [[Float]]
    /// How far (cosine distance, 0 = same, 2 = opposite) a voice may be from the owner's and still count as them.
    public var limit: Float

    public init(clips: [[Float]], limit: Float) { self.clips = clips; self.limit = limit }

    public static let minimumClips = 3
    /// Calibrated limits stay in this range: tighter would reject the owner on a bad day, looser lets others in.
    public static let limitRange: ClosedRange<Float> = 0.25...0.65

    public static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        guard na > 0, nb > 0 else { return .infinity }
        return 1 - dot / (na.squareRoot() * nb.squareRoot())
    }

    /// Builds the print from the enrolled recordings. The limit is set from how much the owner's own voice varies
    /// between clips (their widest spread, with room to spare), kept inside `limitRange`.
    public static func enrolled(_ clips: [[Float]]) -> VoicePrint? {
        guard clips.count >= minimumClips, clips.allSatisfy({ $0.count == clips[0].count && !$0.isEmpty }) else { return nil }
        var widest: Float = 0
        for i in clips.indices { for j in clips.indices where j > i { widest = max(widest, distance(clips[i], clips[j])) } }
        guard widest.isFinite else { return nil }
        let limit = min(max(widest * 1.6, limitRange.lowerBound), limitRange.upperBound)
        return VoicePrint(clips: clips, limit: limit)
    }

    /// How far a heard voice is from the owner's: the closest of the enrolled recordings.
    public func distance(to heard: [Float]) -> Float { clips.map { Self.distance($0, heard) }.min() ?? .infinity }

    public func isOwner(_ heard: [Float]) -> Bool { distance(to: heard) <= limit }
}

/// When the check is worth making. A one-word reply gives too little voice to judge, and a yes/no answer right after
/// she asked is always let through.
public enum VoiceCheck {
    /// Seconds of audio needed for a fair judgment.
    public static let shortest: Double = 1.2
    /// After a turned-away try within this many seconds, the next is judged against `patientLimit` instead.
    public static let patienceWindow: Double = 60
    public static let patientLimit: Float = 0.70

    public static func applies(seconds: Double, answeringHer: Bool) -> Bool { !answeringHer && seconds >= shortest }
}

/// Where the print lives: Almost Human's own folder, readable only by the owner.
public enum VoicePrintStore {
    public static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Almost Human/voiceprint.json")
    }

    public static func load(from url: URL = url) -> VoicePrint? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(VoicePrint.self, from: data)
    }

    public static func save(_ print: VoicePrint, to url: URL = url) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(print).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func remove(at url: URL = url) { try? FileManager.default.removeItem(at: url) }
}

public extension Array where Element == Float {
    /// The speech in a recording: the quiet before and after taken off (a tenth of a second at a time, anything under
    /// a fifth of the loudest stretch counts as quiet), so the voice summary is of the voice and not the room.
    func trimmedToSpeech(rate: Int = 16_000) -> [Float] {
        let win = Swift.max(1, rate / 10)
        guard count >= win else { return self }
        var levels: [Float] = []
        var i = 0
        while i < count {
            let end = Swift.min(i + win, count)
            var sum: Float = 0
            for k in i..<end { sum += self[k] * self[k] }
            levels.append((sum / Float(end - i)).squareRoot())
            i = end
        }
        guard let peak = levels.max(), peak > 0 else { return self }
        let loud = levels.indices.filter { levels[$0] >= peak * 0.2 }
        guard let first = loud.first, let last = loud.last else { return self }
        return Array(self[(first * win)..<Swift.min((last + 1) * win, count)])
    }
}
