import Testing
@testable import AlmostHumanCore

@Test func fastSeeingModelsComeFirstAndOthersAreLeftOut() {
    let r = BestModel.ranked(["text-embedding-3", "gpt-4o", "whisper-1", "gpt-4o-mini", "gemini-2.5-flash-image", "llama-3-8b"])
    #expect(r.first == "gpt-4o-mini")
    #expect(!r.contains("text-embedding-3") && !r.contains("whisper-1") && !r.contains("gemini-2.5-flash-image"))
}

@Test func freeAndFavouriteModelsAreTriedFirst() {
    #expect(BestModel.ranked(["a/model-mini", "a/model:free"]).first == "a/model:free")
    #expect(BestModel.ranked(["x-flash", "known"], favourites: ["known"]).first == "known")
}

@Test func onlyAModelThatWorksIsChosen() async {
    let works: [String: ProbeResult] = [
        "blind": ProbeResult(streams: true, toolCalls: true, images: false, error: nil),
        "good": ProbeResult(streams: true, toolCalls: true, images: true, error: nil),
    ]
    let c = await BestModel.choose(["paid", "blind", "good"]) { works[$0] ?? ProbeResult(streams: false, toolCalls: false, images: false, error: "no") }
    #expect(c.main == "good" && c.backup == "blind")
    let none = await BestModel.choose(["paid"]) { _ in ProbeResult(streams: false, toolCalls: false, images: false, error: "no") }
    #expect(none.main == nil && none.backup == nil)
}
