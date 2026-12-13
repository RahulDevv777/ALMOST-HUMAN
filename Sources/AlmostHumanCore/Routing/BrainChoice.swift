extension RoutingConfig {
    /// The two brains the setup asks for, and the models each starts with.
    public static let starters: [(provider: String, main: String, backup: String?)] = [
        ("gemini", "gemini:gemini-flash-latest", nil),
        ("nvidia", "nvidia:nvidia/nemotron-3.5-super-vl-120b-a12b", "nvidia:minimaxai/minimax-m3.1-flash"),
    ]

    /// A new install has no brain. The first key saved picks one, and a Google or NVIDIA brain whose key is gone
    /// is dropped (owner, 2026-12-13). A brain from another service stays.
    public mutating func settle(keyed: Set<String>) {
        func lost(_ r: ModelRef) -> Bool { !keyed.contains(r.provider) && Self.starters.contains { $0.provider == r.provider } }
        fallbacks.removeAll(where: lost)
        if let main, !lost(main) { return }
        guard let s = Self.starters.first(where: { keyed.contains($0.provider) }) else { main = nil; return }
        main = ModelRef(s.main)
        if let b = s.backup.flatMap({ ModelRef($0) }), !fallbacks.contains(b) { fallbacks.insert(b, at: 0) }
    }
}
