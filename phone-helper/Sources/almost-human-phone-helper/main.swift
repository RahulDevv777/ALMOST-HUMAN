import Foundation
import linphonesw

// Almost Human's phone engine. Reads one JSON command per line on stdin, writes one JSON event per line on stdout.
// Licence: AGPL v3 (it contains Linphone). Almost Human itself never links to this code; it only starts this program.
//
// Commands: start{user,domain,enc} call{to} answer hangup say{wav} listen{maxWaitMs,endSilenceMs} quit
// Events:   registered, state{call,why}, incoming{from}, spoke, heard{wav,ms}, error{msg}, level{db} (when ALMOSTHUMAN_PHONE_DEBUG=1)
// The password for `start` comes only from the environment variable ALMOSTHUMAN_PHONE_PASSWORD.

// Linphone writes its own log lines to stdout. Keep our JSON on a private copy of stdout and send everything else to stderr.
let jsonOut = FileHandle(fileDescriptor: dup(1))
dup2(2, 1)
let debug = ProcessInfo.processInfo.environment["ALMOSTHUMAN_PHONE_DEBUG"] == "1"
let work = NSTemporaryDirectory() + "almost-human-phone/"
try? FileManager.default.removeItem(atPath: work)   // nothing from an earlier run is kept
try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)

func emit(_ o: [String: Any]) {
    guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]), let s = String(data: d, encoding: .utf8) else { return }
    jsonOut.write(Data((s + "\n").utf8))
}
func fail(_ msg: String) { emit(["ev": "error", "msg": msg]) }
func now() -> Double { ProcessInfo.processInfo.systemUptime }

final class Phone {
    var core: Core!
    var account: Account?
    var call: Call?
    var recordPath = ""
    var recStart = 0.0
    var recording = false
    var player: Player?
    var saying = ""
    var playerWired = false
    var domain = "sip.linphone.org"
    var ignored = Set<String>()   // second calls turned away while one is running

    // Listening state.
    struct Listen { var began: Double; var maxWait: Double; var endSilence: Double; var speechAt: Double?; var lastLoud = 0.0 }
    var listen: Listen?
    var floor = 0.0, floorSet = false
    // Cutting in: while she speaks, a caller's steady voice stops her and goes straight on to listening.
    var cutInSilence: Double?, loudSince: Double?, cutInFrom = 0.0
    var lastLevelLog = 0.0, lastLevelNote = 0.0
    static let lowestFloor = -58.0
    var levelsLog = true
    func appendLevel(_ line: String) {
        let path = work + "levels.log"
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: URL(fileURLWithPath: path)) }
    }

    func start(user: String, domain: String, enc: String) {
        guard let pw = ProcessInfo.processInfo.environment["ALMOSTHUMAN_PHONE_PASSWORD"], !pw.isEmpty else { return fail("no password") }
        self.domain = domain
        do {
            let f = Factory.Instance
            core = try f.createCore(configPath: "", factoryConfigPath: "", systemContext: nil)
            core.useFiles = true            // never uses the Mac's speaker or microphone
            core.autoIterateEnabled = false
            core.ipv6Enabled = false
            switch enc { case "zrtp": try core.setMediaencryption(newValue: .ZRTP); case "none": try core.setMediaencryption(newValue: .None); default: try core.setMediaencryption(newValue: .SRTP) }
            core.mediaEncryptionMandatory = false
            core.addAuthInfo(info: try f.createAuthInfo(username: user, userid: nil, passwd: pw, ha1: nil, realm: nil, domain: domain))
            let p = try core.createAccountParams()
            try p.setIdentityaddress(newValue: try f.createAddress(addr: "sip:\(user)@\(domain)"))
            let server = try f.createAddress(addr: "sip:\(domain)")
            try server.setTransport(newValue: .Tls)
            try p.setServeraddress(newValue: server)
            p.registerEnabled = true
            let a = try core.createAccount(params: p)
            try core.addAccount(account: a)
            core.defaultAccount = a
            account = a
            core.addDelegate(delegate: CoreDelegateStub(
                onCallStateChanged: { [unowned self] (_: Core, c: Call, s: Call.State, m: String) in self.callState(c, s, m) },
                onAccountRegistrationStateChanged: { (_: Core, _: Account, s: RegistrationState, m: String) in
                    if s == .Ok { emit(["ev": "registered"]) }
                    if s == .Failed { fail("sign-in failed: \(m)") }
                }))
            try core.start()
        } catch { fail("start: \(error)") }
    }

    func callParams(for c: Call?) -> CallParams? {
        guard let p = try? core.createCallParams(call: c) else { return nil }
        recordPath = work + "call-\(Int(Date().timeIntervalSince1970)).wav"
        p.recordFile = recordPath
        return p
    }

    func place(_ to: String) {
        guard core != nil, call == nil else { return fail("not ready for a call") }
        guard let p = callParams(for: nil) else { return fail("call params") }
        let target = to.contains("@") ? to : "\(to)@\(domain)"
        call = core.inviteWithParams(url: target.hasPrefix("sip:") ? target : "sip:" + target, params: p)
        if call == nil { fail("could not start the call") }
    }

    func answer() {
        guard let c = call, let p = callParams(for: c) else { return fail("nothing to answer") }
        do { try c.acceptWithParams(params: p) } catch { fail("answer: \(error)") }
    }

    func hangup() { if let c = call { try? c.terminate() } }

    func callState(_ c: Call, _ s: Call.State, _ msg: String) {
        if let id = c.callLog?.callId, ignored.contains(id) { return }
        stepLog(s, msg)
        switch s {
        case .IncomingReceived:
            if call != nil {   // one call at a time: the second is told we're busy and never touches the first
                if let id = c.callLog?.callId { ignored.insert(id) }
                try? c.decline(reason: .Busy)
                return
            }
            call = c
            emit(["ev": "incoming", "from": c.remoteAddress?.asStringUriOnly() ?? ""])
        case .OutgoingRinging: emit(["ev": "state", "call": "ringing"])
        case .StreamsRunning:
            if !recording { recording = true; recStart = now(); try? FileManager.default.removeItem(atPath: work + "levels.log"); c.startRecording() }
            emit(["ev": "state", "call": "connected"])
        case .End, .Error:
            emit(["ev": "state", "call": "ended", "why": msg])
        case .Released:
            if !recordPath.isEmpty { try? FileManager.default.removeItem(atPath: recordPath); recordPath = "" }   // the call's sound is not kept
            call = nil; recording = false; listen = nil; player = nil; playerWired = false; floorSet = false; cutInSilence = nil; loudSince = nil
        default: break
        }
    }

    /// Each step of a call, with the time and the line's own reason: no numbers, no names, no sound. Kept short.
    func stepLog(_ s: Call.State, _ msg: String) {
        let path = work + "calls.log"
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss.S"
        let reason = String(msg.filter { !$0.isNumber && $0 != "@" && $0 != ":" }.prefix(60))
        var lines = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.append("\(f.string(from: Date())) \(s) \(reason)")
        try? lines.suffix(300).joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }

    func say(_ wav: String, cutInMs: Double? = nil) {
        guard let c = call, recording else { return fail("no call to speak into") }
        guard let pl = c.player else { return fail("no player") }
        player = pl
        if !playerWired {   // one listener per call, so each sentence reports its end once
            playerWired = true
            pl.addDelegate(delegate: PlayerDelegateStub(onEofReached: { [unowned self] _ in self.cutInSilence = nil; emit(["ev": "spoke", "wav": self.saying]) }))
        }
        saying = wav
        cutInSilence = cutInMs.map { $0 / 1000 }; loudSince = nil; cutInFrom = now() + 1.5   // not in her first moments: "Hello?" on picking up isn't a cut-in
        do { try pl.open(filename: wav); try pl.start() } catch { fail("say: \(error)") }
    }

    func startListening(maxWaitMs: Double, endSilenceMs: Double) {
        guard call != nil, recording else { return fail("no call to listen on") }
        listen = Listen(began: now(), maxWait: maxWaitMs / 1000, endSilence: endSilenceMs / 1000)
    }

    /// Called every 50 ms. The caller's level comes from the call's play volume (dB, higher is louder).
    func tick() {
        guard let c = call, recording else { return }
        let db = Double(c.playVolume), t = now()
        if debug, t - lastLevelLog > 0.25 { lastLevelLog = t; emit(["ev": "level", "db": (db * 10).rounded() / 10]) }
        // The line's own hiss reads far below speech. The floor never sits below -58 dB, or ordinary line noise
        // would count as someone talking: she was cut off after two words and then never stopped listening.
        if !floorSet { floor = max(db, Self.lowestFloor); floorSet = true }
        // The floor follows quiet moments down slowly and creeps up, so it settles on the line's own noise
        // (and on any echo of her own voice, which is why cutting in needs a clearly louder voice).
        floor = max(db < floor ? db : floor + (db - floor) * 0.002, Self.lowestFloor)
        if levelsLog, t - lastLevelNote > 0.25 {   // numbers only, never words: lets a bad call be read afterwards
            lastLevelNote = t
            let state = cutInSilence != nil ? "saying" : listen != nil ? "listening" : "idle"
            appendLevel(String(format: "%.2f db=%.1f floor=%.1f %@\n", t - recStart, db, floor, state))
        }
        if let silence = cutInSilence {
            if t >= cutInFrom, db > max(floor + 12, -45) {
                let since = loudSince ?? t
                loudSince = since
                if t - since > 0.4 {   // steady, so a click or a cough doesn't count
                    cutInSilence = nil; loudSince = nil
                    _ = player?.close()
                    listen = Listen(began: since, maxWait: 5, endSilence: silence, speechAt: since, lastLoud: t)
                    emit(["ev": "cutin"])
                }
            } else { loudSince = nil }
            return
        }
        guard var l = listen else { return }
        let loud = db > max(floor + 9, -48)
        if loud { l.lastLoud = t; if l.speechAt == nil { l.speechAt = t } }
        if let s = l.speechAt, t - l.lastLoud > l.endSilence || t - s > 25 {   // 25 s at most, so steady noise can't hold the line open
            listen = nil
            finish(from: s - 0.4, to: l.lastLoud + 0.25)
            return
        }
        if l.speechAt == nil, t - l.began > l.maxWait { listen = nil; emit(["ev": "heard", "wav": NSNull(), "ms": 0]); return }
        listen = l
    }

    /// Cuts the spoken part out of the call recording and writes it as its own WAV.
    func finish(from a: Double, to b: Double) {
        // The recorder writes a little behind real time.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            guard let out = cut(from: max(a - recStart, 0), to: b - recStart) else { return fail("could not read the recording") }
            emit(["ev": "heard", "wav": out.path, "ms": Int((b - a) * 1000), "rate": out.rate])
        }
    }

    func cut(from a: Double, to b: Double) -> (path: String, rate: Int)? {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: recordPath)), d.count > 44 else { return nil }
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        // The recorder labels the file with a placeholder rate until the call ends, so the label cannot be trusted.
        // The real rate follows from how much sound has been written in how much time.
        var o = 12, channels = 1, bits = 16, dataAt = 44
        while o + 8 <= d.count {
            let id = String(decoding: d[o..<o + 4], as: UTF8.self), size = u32(o + 4)
            if id == "fmt " { channels = max(1, u16(o + 10)); bits = u16(o + 22) }
            if id == "data" { dataAt = o + 8; break }
            o += 8 + size
        }
        let frame = channels * bits / 8
        let written = Double(d.count - dataAt) / Double(frame)
        let elapsed = max(now() - recStart - 0.5, 1)   // minus the recorder's lag
        let guess = written / elapsed
        let rate = [8000, 16000, 24000, 32000, 44100, 48000].min { abs(Double($0) - guess) < abs(Double($1) - guess) } ?? 16000
        let from = dataAt + Int(a * Double(rate)) * frame
        let to = min(dataAt + Int(b * Double(rate)) * frame, d.count)
        guard to > from + frame else { return nil }
        // First channel only, as 16-bit numbers.
        var src = [Int16](); src.reserveCapacity((to - from) / frame)
        var i = from
        while i + 1 < to { src.append(Int16(bitPattern: UInt16(d[i]) | UInt16(d[i + 1]) << 8)); i += frame }
        // Down to 16 kHz for speech recognition: average groups when the rate divides evenly, else interpolate.
        var out = [Int16]()
        if rate == 16000 { out = src }
        else if rate % 16000 == 0 {
            let k = rate / 16000
            var j = 0
            while j + k <= src.count { out.append(Int16(src[j..<j + k].reduce(0) { $0 + Int($1) } / k)); j += k }
        } else {
            let step = Double(rate) / 16000
            var x = 0.0
            while Int(x) + 1 < src.count {
                let i0 = Int(x), f = x - Double(i0)
                out.append(Int16(Double(src[i0]) * (1 - f) + Double(src[i0 + 1]) * f)); x += step
            }
        }
        var h = Data()
        func put32(_ v: Int) { h.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24 & 255)]) }
        func put16(_ v: Int) { h.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255)]) }
        let bytes = out.count * 2
        h.append(contentsOf: Array("RIFF".utf8)); put32(36 + bytes); h.append(contentsOf: Array("WAVEfmt ".utf8)); put32(16)
        put16(1); put16(1); put32(16000); put32(32000); put16(2); put16(16)
        h.append(contentsOf: Array("data".utf8)); put32(bytes)
        var pcm = Data(capacity: bytes)
        for v in out { pcm.append(UInt8(UInt16(bitPattern: v) & 255)); pcm.append(UInt8(UInt16(bitPattern: v) >> 8)) }
        let path = work + "heard-\(Int(Date().timeIntervalSince1970 * 1000)).wav"
        do { try (h + pcm).write(to: URL(fileURLWithPath: path)) } catch { return nil }
        return (path, rate)
    }
}

let phone = Phone()

func handle(_ line: String) {
    guard let d = line.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let cmd = o["cmd"] as? String else { return fail("bad command") }
    switch cmd {
    case "start": phone.start(user: o["user"] as? String ?? "", domain: o["domain"] as? String ?? "sip.linphone.org", enc: o["enc"] as? String ?? "srtp")
    case "call": phone.place(o["to"] as? String ?? "")
    case "answer": phone.answer()
    case "hangup": phone.hangup()
    case "say": phone.say(o["wav"] as? String ?? "", cutInMs: o["cutIn"] as? Double)
    case "listen": phone.startListening(maxWaitMs: o["maxWaitMs"] as? Double ?? 8000, endSilenceMs: o["endSilenceMs"] as? Double ?? 1000)
    case "quit": phone.hangup(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { _exit(0) }
    default: fail("unknown command \(cmd)")
    }
}

Thread.detachNewThread {
    while let line = readLine() { DispatchQueue.main.async { handle(line) } }
    DispatchQueue.main.async { phone.hangup(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { _exit(0) } }   // Almost Human went away: hang up and leave
}
var n = 0
Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
    if phone.core != nil { phone.core.iterate() }
    n += 1
    if n % 3 == 0 { phone.tick() }
}
emit(["ev": "ready"])
RunLoop.main.run()
