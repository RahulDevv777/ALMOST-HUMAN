import CoreGraphics
import Foundation
import Testing
@testable import AlmostHumanCore

private let library: SketchLibrary? = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/sketch-library.json")
    return SketchLibrary(url: url)
}()

// Owner, 2026-12-15: "Why can't it draw real figures, not stick figures?" The board now has thousands of real drawings.
@Test func theLibraryHasThousandsOfRealDrawings() throws {
    let lib = try #require(library)
    #expect(lib.count > 3000)
    #expect(lib.find("bicycle") == "bike")
    #expect(lib.find("teeth") != nil)
    #expect(lib.find("rocket") == "rocket")
    #expect(lib.find("a red fire truck") != nil)
    #expect(lib.find("zzzqqq") == nil)
}

@Test func everyDrawingReadsIntoStrokesInsideItsBox() throws {
    let lib = try #require(library)
    for name in ["bike", "rocket", "heart", "user", "brain", "plant", "coffee", "car"] where lib.has(name) {
        let strokes = try #require(lib.strokes(name), "\(name)")
        #expect(!strokes.isEmpty)
        for s in strokes { for p in s { #expect(p.x > -0.05 && p.x < 1.05 && p.y > -0.05 && p.y < 1.05, "\(name) \(p)") } }
    }
}

@Test func svgPathsWithCurvesArcsAndShortNumbersAreRead() {
    let lines = SVGPath.polylines("M3 10l2 -2v8M9 8h3a1 1 0 0 1 1 1v2c0 1 -1 1 -1 1zM1.5.5L2 2")
    #expect(lines.count == 3)
    #expect(lines[0].first == CGPoint(x: 3, y: 10) && lines[0].last == CGPoint(x: 5, y: 16))
    let arcEnd = lines[1][lines[1].count - 1]
    #expect(abs(arcEnd.x - 9) < 0.01 && abs(arcEnd.y - 8) < 0.01)   // closed back to its start
    #expect(lines[2].first == CGPoint(x: 1.5, y: 0.5))
}

@Test func aSceneUsesTheLibrarysRealDrawings() throws {
    let lib = try #require(library)
    var part = Sketch.Part(label: "Rocket", say: "It lifts off.")
    #expect(Sketch.picture(for: part, library: lib) == "rocket")
    part = Sketch.Part(label: "The bus", say: "")
    #expect(Sketch.picture(for: part, library: lib) == "bus")
    part.prop = "person"
    #expect(Sketch.picture(for: part, library: lib) == "user")
    part.prop = "bicycle"
    #expect(Sketch.picture(for: part, library: lib) == "bike")
    // Without the library, the few drawn in code are still there.
    part.prop = "person"
    #expect(Sketch.picture(for: part, library: nil) == "person")
}

// The image model fills in what the library has no proper drawing of, and never holds a drawing up.
private final class SlowTransport: HTTPTransport, @unchecked Sendable {
    func lines(_ request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
        try await Task.sleep(for: .seconds(5))
        return AsyncThrowingStream { $0.finish() }
    }
}

private func scratch() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("board-pictures-\(UUID().uuidString)")
}

@Test func onlyThingsTheLibraryLacksGoToTheImageModel() throws {
    let lib = try #require(library)
    func part(_ prop: String?) -> Sketch.Part { var p = Sketch.Part(label: "It", say: ""); p.prop = prop; return p }
    #expect(Sketch.wanted(for: part("elephant"), library: lib) == "elephant")      // not in the library
    #expect(Sketch.wanted(for: part("spaceship"), library: lib) == "spaceship")    // only something near it (a UFO)
    #expect(Sketch.wanted(for: part("rocket"), library: lib) == nil)               // the library has that very thing
    #expect(Sketch.wanted(for: part("buses"), library: lib) == nil)
    #expect(Sketch.wanted(for: part("person"), library: lib) == nil)               // one of the built-in pictures
    #expect(Sketch.wanted(for: part(nil), library: lib) == nil)
    #expect(Sketch.wanted(for: part("elephant"), library: nil) == nil)              // no library, no asking
}

@Test func theImageModelIsAskedOnceAndKeptOnDisk() async throws {
    let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
    let fake = FakeTransport(lines: [#"{"artifacts":[{"base64":"\#(png.base64EncodedString())","finishReason":"SUCCESS","seed":7}]}"#])
    let folder = scratch()
    let pics = BoardPictures(transport: fake, key: { "test-key" }, folder: folder)
    #expect(await pics.picture(of: "an elephant") == .picture(png))
    #expect(await pics.picture(of: "an elephant") == .picture(png))
    #expect(fake.requests.count == 1)
    let req = try #require(fake.requests.first)
    #expect(req.url == BoardPictures.endpoint)
    let body = try #require(req.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
    #expect(Set(body.keys) == ["prompt", "steps"])   // the service refused "mode" and "seed" (422, 2026-12-16)
    #expect(BoardPictures.endpoint.absoluteString.hasSuffix("/flux.2-klein-4b"))   // FLUX.1 schnell answers 410 since 2026-12-06
    #expect((body["prompt"] as? String)?.contains("line drawing of an elephant") == true)
    try? FileManager.default.removeItem(at: folder)
}

@Test func theImageModelFailingIsAQuietNo() async {
    let folder = scratch()
    #expect(await BoardPictures(transport: FakeTransport(), key: { nil }, folder: folder).picture(of: "elephant") == .none(why: "no NVIDIA key"))
    let filtered = FakeTransport(lines: [#"{"artifacts":[{"base64":"","finishReason":"CONTENT_FILTERED","seed":1}]}"#])
    #expect(await BoardPictures(transport: filtered, key: { "k" }, folder: folder).picture(of: "elephant") == .none(why: "image model: content_filtered"))
    let busy = FakeTransport(error: .rateLimited(retryAfter: nil))
    #expect(await BoardPictures(transport: busy, key: { "k" }, folder: folder).picture(of: "elephant") == .none(why: "image model: busy"))
    let gone = FakeTransport(error: .badRequest(#"{"type":"about:blank","title":"Gone","status":410,"detail":"This endpoint has reached its end of life"}"#))
    #expect(await BoardPictures(transport: gone, key: { "k" }, folder: folder).picture(of: "elephant") == .none(why: "image model: model retired"))
    let started = Date()
    let slow = await BoardPictures(transport: SlowTransport(), key: { "k" }, folder: folder, wait: 0.3).picture(of: "elephant")
    #expect(slow == .none(why: "image model took over 0 s"))
    #expect(Date().timeIntervalSince(started) < 2)
}

// 2026-12-16: a minute a picture, and a plain elephant filtered: the board doesn't ask for pictures until a model works.
@Test func boardPicturesAreOffUntilAModelWorks() {
    #expect(!BoardPictures.enabled)
}
