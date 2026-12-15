import Foundation

/// A drawing of something the board's library has no proper picture of ("an elephant", "a kidney"), made by an image
/// model: FLUX.2 klein 4B on NVIDIA, with the owner's NVIDIA key (FLUX.1 schnell was retired on 2026-12-06). Asked for as a plain black line drawing on white, so it
/// sits on the white board like the rest. Owner, 2026-12-15: real drawings, library first, then an image model.
///
/// It never holds up a drawing: the board draws at once and the picture fades in when it comes. One try, at most
/// `wait` seconds; anything else (no key, busy, filtered, refused) is a quiet no with a reason for the log. Each
/// picture is kept on disk by what it shows, so the same thing is never asked for twice.
public actor BoardPictures {
    /// Off (owner, 2026-12-16): the only image model on NVIDIA's free tier for this key, FLUX.2 klein 4B, took 33 to
    /// 67 s a picture and filtered even a plain elephant line drawing, and each try spends the allowance the brain
    /// needs. The board uses its drawing library only. Turn on again only for a model measured fast and working.
    public static let enabled = false

    public static let endpoint = URL(string: "https://ai.api.nvidia.com/v1/genai/black-forest-labs/flux.2-klein-4b")!

    public enum Outcome: Equatable, Sendable {
        case picture(Data)
        case none(why: String)
    }

    private let transport: HTTPTransport
    private let key: @Sendable () -> String?
    private let folder: URL
    private let wait: Double
    private var inFlight: [String: Task<Outcome, Never>] = [:]

    public init(transport: HTTPTransport, key: @escaping @Sendable () -> String?, folder: URL, wait: Double = 8) {
        self.transport = transport
        self.key = key
        self.folder = folder
        self.wait = wait
    }

    /// The file name for a subject: letters, digits and dashes only.
    static func fileName(_ subject: String) -> String {
        let plain = SketchLibrary.plain(subject).replacingOccurrences(of: " ", with: "-")
        return String(plain.prefix(60)) + ".jpg"
    }

    static func prompt(_ subject: String) -> String {
        "A simple black ink line drawing of \(subject), clean outline sketch, thin even lines, on a plain white background, "
            + "no shading, no colour, no text, centred, like a teacher's drawing on a whiteboard"
    }

    public func picture(of subject: String) async -> Outcome {
        let name = Self.fileName(subject)
        guard name != ".jpg" else { return .none(why: "nothing to draw") }
        let file = folder.appendingPathComponent(name)
        if let saved = try? Data(contentsOf: file), !saved.isEmpty { return .picture(saved) }
        if let running = inFlight[name] { return await running.value }
        guard let key = key(), !key.isEmpty else { return .none(why: "no NVIDIA key") }
        let task = Task { [transport, wait] in await Self.fetch(subject, key: key, transport: transport, wait: wait) }
        inFlight[name] = task
        let out = await task.value
        inFlight[name] = nil
        if case .picture(let data) = out {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return out
    }

    static func fetch(_ subject: String, key: String, transport: HTTPTransport, wait: Double) async -> Outcome {
        var req = URLRequest(url: endpoint, timeoutInterval: wait)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Only fields the service accepts: it refused "mode" and "seed" (422, 2026-12-16), whatever its docs say.
        let body: [String: Any] = ["prompt": prompt(subject), "steps": 4]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let request = req
        return await withTaskGroup(of: Outcome.self) { group in
            group.addTask {
                do {
                    var text = ""
                    for try await line in try await transport.lines(request) { text += line + "\n" }
                    return read(Data(text.utf8))
                } catch let e as ProviderError {
                    return .none(why: "image model: \(short(e))")
                } catch {
                    return .none(why: "image model: \(type(of: error))")
                }
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(wait))
                return .none(why: "image model took over \(Int(wait)) s")
            }
            let first = await group.next() ?? .none(why: "image model: no answer")
            group.cancelAll()
            return first
        }
    }

    /// A reason for the log, without the service's own words.
    static func short(_ e: ProviderError) -> String {
        switch e {
        case .rateLimited: "busy"
        case .auth: "key refused"
        case .unavailable: "unavailable"
        case .badRequest(let m) where retired(m): "model retired"
        case .badRequest: "request refused"
        case .network: "network problem"
        case .malformed: "unreadable answer"
        default: "failed"
        }
    }

    /// The service has taken the model away (410 Gone, "end of life"): plain in the log, so the next one is found at once.
    static func retired(_ message: String) -> Bool {
        let m = message.lowercased()
        return m.contains("\"status\":410") || m.contains("end of life") || m.contains("no longer available")
    }

    /// The picture in the service's answer: `artifacts[0].base64` when `finishReason` is SUCCESS.
    static func read(_ data: Data) -> Outcome {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let art = (json["artifacts"] as? [[String: Any]])?.first else { return .none(why: "image model: unreadable answer") }
        let finish = art["finishReason"] as? String ?? ""
        guard finish == "SUCCESS" else { return .none(why: "image model: \(finish.isEmpty ? "no result" : finish.lowercased())") }
        guard let b64 = art["base64"] as? String, let bytes = Data(base64Encoded: b64), !bytes.isEmpty else {
            return .none(why: "image model: empty picture")
        }
        return .picture(bytes)
    }
}
