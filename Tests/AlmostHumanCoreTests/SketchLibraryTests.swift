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
