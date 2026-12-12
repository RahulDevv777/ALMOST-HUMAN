import AVFoundation
import Foundation
import AlmostHumanCore
import AlmostHumanMac

// almost-human-cli: talk to Almost Human's brain from a terminal, check a model, or list a provider's models.
// Keys come only from the environment (ALMOSTHUMAN_GEMINI_KEY, ALMOSTHUMAN_NVIDIA_KEY) and are never printed.

struct TerminalConfirmer: Confirmer {
    func confirm(_ question: String) async -> Bool {
        print("\n? \(question) [y/n] ", terminator: "")
        let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return answer == "y" || answer == "yes"
    }
}

struct CLI {
    let config: AssistantConfig
    let configURL: URL
    let keys = EnvironmentKeyStore()
    let transport = URLSessionTransport()

    static let usage = """
    usage: almost-human-cli [--config <path>] <command>
      chat                     talk to Almost Human (file tools only)
      ears                     load Whisper the way the app does and time it
      run "<ask>" ["<ask>" …]  run asks in a row with all Mac tools, timed (risky steps answered "no")
      probe <provider:model>   check a model can stream, call tools and see images
      models <provider>        list a provider's models (gemini, nvidia, ollama)
    """

    func client(_ ref: ModelRef) -> ModelClient? { Clients.make(ref, config: config, keys: keys, transport: transport) }

    func models(_ id: String) async {
        guard let p = config.provider(id) else { fail("Which provider? One of: \(config.providers.map(\.id).joined(separator: ", "))") }
        do {
            for m in try await ModelCatalog.list(p, key: keys.key(for: p.id), transport: transport) { print(m) }
        } catch { fail("Couldn't list models: \(error)") }
    }

    func probe(_ spec: String) async {
        guard let ref = ModelRef(spec) else { fail("Give the model as provider:model, e.g. gemini:gemini-flash-latest") }
        guard let c = client(ref) else { fail("No key for \(ref.provider). Set ALMOSTHUMAN_\(ref.provider.uppercased())_KEY, or check the provider name.") }
        print("Checking \(ref)…")
        let r = await ModelProbe.run(c, model: ref.model)
        print("streams \(r.streams ? "yes" : "no"), tools \(r.toolCalls ? "yes" : "no"), images \(r.images ? "yes" : "no")")
        if let e = r.error { print("problem: \(e)") }
        var saved = config
        saved.probes[ref.description] = r
        do { try saved.save(to: configURL) } catch { fail("Couldn't save the result: \(error)") }
    }

    func chat() async {
        var probes: [ModelRef: ProbeResult] = [:]
        for (k, v) in config.probes { if let r = ModelRef(k) { probes[r] = v } }
        for p in config.routing.problems(probes: probes) { print("! \(p)") }

        let factory = (config: config, keys: keys, transport: transport)
        let safety = config.safety
        let loop = AgentLoop(
            router: Router(config: config.routing),
            client: { Clients.make($0, config: factory.config, keys: factory.keys, transport: factory.transport) },
            registry: ToolRegistry(FileTools.make(home: NSHomeDirectory())),
            gate: { SafetyGate(settings: safety) },
            confirmer: TerminalConfirmer(),
            log: try? ActivityLog(url: configURL.deletingLastPathComponent().appendingPathComponent("activity.sqlite")))
        let owner = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        let system = Persona.systemPrompt(config.persona, ownerName: owner,
                                          platform: "This is a Mac. Right now you're running in a terminal test, so you can only read and list files.",
                                          voice: false)
        print("\(config.persona.name) is here. Type a message, or quit.")
        var history: [ChatMessage] = []
        var turn = 0
        while true {
            print("\n> ", terminator: "")
            guard let line = readLine() else { break }
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            if ["quit", "exit"].contains(text.lowercased()) { break }
            turn += 1
            let state = StateBlock.render(now: Date(), timeZone: .current, frontApp: nil, actionsEnabled: safety.actionsEnabled)
            let out = await loop.run(system: system, history: history, user: .user("\(state)\n\(text)"), turn: turn) { e in
                switch e {
                case .text(let t): print(t, terminator: "")
                case .toolStarted(_, let name): print("\n· \(name) …")
                case .toolFinished(_, let name, let status): print("· \(name) \(status.rawValue)")
                case .notice(let n): print("\n(\(n))")
                }
            }
            if out.status != .completed { print("\n\(out.finalText)") }
            history += out.messages
        }
    }
}

extension CLI {
    /// The app's brain without the voice: same tools, same prompt, timings printed.
    func run(_ asks: [String]) async {
        let factory = (config: config, keys: keys, transport: transport)
        let safety = config.safety
        let screen = MacScreen()
        let loop = AgentLoop(
            router: Router(config: config.routing),
            client: { Clients.make($0, config: factory.config, keys: factory.keys, transport: factory.transport) },
            registry: ToolRegistry(MacTools.all(screen: screen)),
            gate: { SafetyGate(settings: safety) }, confirmer: SayNo())
        let owner = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        let system = Persona.systemPrompt(config.persona, ownerName: owner, platform: MacTools.platform, voice: true)
        let brain = AgentBrain(loop: loop, system: system, actionsEnabled: safety.actionsEnabled, screen: screen)
        let t0 = Date()
        @Sendable func stamp() -> String { String(format: "%6.1fs", Date().timeIntervalSince(t0)) }
        for ask in asks {
            print("\n\(stamp()) > \(ask)")
            let started = Date()
            let out = await brain.reply(to: ask, image: nil) { e in
                switch e {
                case .text(let t): print(t, terminator: "")
                case .toolStarted(_, let name): print("\n\(stamp()) · \(name) …")
                case .toolFinished(_, let name, let status): print("\(stamp()) · \(name) \(status.rawValue)")
                case .notice(let n): print("\n\(stamp()) (\(n))")
                }
            }
            print(String(format: "\n%@ = %@ in %.1fs: %@", stamp(), "\(out.status)", Date().timeIntervalSince(started), out.finalText.prefix(200).description))
        }
    }
}

struct SayNo: Confirmer {
    func confirm(_ question: String) async -> Bool { print("\n? \(question) → no"); return false }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

setvbuf(stdout, nil, _IONBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
var configURL = AssistantConfig.defaultURL
if let i = args.firstIndex(of: "--config"), i + 1 < args.count {
    configURL = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
    args.removeSubrange(i...(i + 1))
}
let loaded: AssistantConfig
do { loaded = try AssistantConfig.load(from: configURL) } catch { fail("Couldn't read \(configURL.path): \(error)") }
let cli = CLI(config: loaded, configURL: configURL)

switch (args.first, args.count) {
case ("models", 2): await cli.models(args[1])
case ("probe", 2): await cli.probe(args[1])
case ("chat", 1): await cli.chat()
case ("run", _) where args.count > 1: await cli.run(Array(args.dropFirst()))
case ("ears", 1):
    let t0 = Date(), w = WhisperTranscriber()
    do {
        try await w.prepare()
        let text = try await w.transcribe([Float](repeating: 0, count: 16_000))
        print(String(format: "Whisper ready in %.1fs (offline from %@); silence -> \"%@\"", Date().timeIntervalSince(t0), WhisperTranscriber.defaultBase.path, text))
    } catch { print("Whisper failed: \(error.localizedDescription)"); exit(1) }
case ("voiceid", _) where args.count > 2:
    // Developer check: distances between voices in audio files (16 kHz mono wav is best; others are converted).
    let id = VoiceID()
    var vs: [(String, [Float])] = []
    for path in args.dropFirst() {
        guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
              let src = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)),
              (try? f.read(into: src)) != nil,
              let dst = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: f.processingFormat, to: dst),
              let out = AVAudioPCMBuffer(pcmFormat: dst, frameCapacity: AVAudioFrameCount(Double(f.length) * 16_000 / f.processingFormat.sampleRate) + 64) else { fail("can't read \(path)") }
        nonisolated(unsafe) var fed = false
        conv.convert(to: out, error: nil) { _, st in if fed { st.pointee = .endOfStream; return nil }; fed = true; st.pointee = .haveData; return src }
        let samples = Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
        do { vs.append(((path as NSString).lastPathComponent, try await id.embedding(samples))) } catch { fail("\(path): \(error)") }
        print(String(format: "%@ %.1fs", (path as NSString).lastPathComponent, Double(samples.count) / 16_000))
    }
    print("\ncosine distance (0 same … 2 opposite)")
    for a in vs { print(a.0.padding(toLength: 16, withPad: " ", startingAt: 0) + vs.map { String(format: "%5.2f", VoicePrint.distance(a.1, $0.1)) }.joined(separator: " ")) }
default: print(CLI.usage)
}
