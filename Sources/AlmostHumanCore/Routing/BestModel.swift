/// Which of a service's models to use. No service says which are free or good, so the likely ones are put first by name
/// and then really tried: only a model that can use tools (and, if any can, see pictures) is chosen.
public enum BestModel {
    /// Not something that can hold a conversation and act.
    private static let never = ["embed", "tts", "whisper", "transcribe", "audio", "speech", "voice", "realtime", "live",
                                "image-gen", "-image", "dall-e", "imagen", "veo", "lyria", "flux", "diffusion", "rerank",
                                "moderation", "guard", "safety", "reward", "ocr", "parse", "translate", "robotics",
                                "computer-use", "aqa", "instruct-v0", "base", "orpheus"]

    /// The most promising first. `favourites` are models already known to work well with this service.
    public static func ranked(_ ids: [String], favourites: [String] = []) -> [String] {
        func score(_ id: String) -> Int {
            let s = id.lowercased()
            var n = 0
            if let i = favourites.firstIndex(of: id) { n += 1000 - i }
            if s.hasSuffix(":free") { n += 100 }
            // Fast ones: a voice assistant must not leave long pauses, and they are the ones with free allowances.
            if ["flash", "mini", "haiku"].contains(where: s.contains) { n += 40 }
            if ["lite", "nano", "8b", "1b", "3b", "small", "tiny"].contains(where: s.contains) { n -= 15 }
            // Likely to see pictures.
            if ["gemini", "claude", "gpt-4o", "gpt-4.1", "gpt-5", "-vl", "vision", "omni", "multimodal"].contains(where: s.contains) { n += 30 }
            if ["latest"].contains(where: s.contains) { n += 10 }
            if ["preview", "exp", "thinking", "deprecated"].contains(where: s.contains) { n -= 20 }
            return n
        }
        return ids.filter { id in !never.contains { id.lowercased().contains($0) } }
            // Equal scores: the newer name (higher version) first.
            .sorted { (score($0), $0) > (score($1), $1) }
    }

    /// Tries models in order and returns the best one and a second for backup. Stops after `limit` tries.
    public static func choose(_ ranked: [String], limit: Int = 8,
                              isolation: isolated (any Actor)? = #isolation,
                              probe: (String) async -> ProbeResult) async -> (main: String?, backup: String?, probes: [String: ProbeResult]) {
        var full: [String] = [], toolsOnly: [String] = [], probes: [String: ProbeResult] = [:]
        for id in ranked.prefix(limit) {
            var r = await probe(id)
            // A model can fumble one tool call. Try again before passing over it, unless it says it cannot.
            if !r.toolCalls, r.error?.contains("tool_use_failed") == true { r = await probe(id) }
            probes[id] = r
            if r.toolCalls && r.images { full.append(id) } else if r.toolCalls { toolsOnly.append(id) }
            if full.count == 2 { break }
        }
        let good = full + toolsOnly
        return (good.first, good.dropFirst().first, probes)
    }
}
