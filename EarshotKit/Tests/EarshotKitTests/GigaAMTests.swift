import Foundation
import Testing

@testable import EarshotKit

@Suite struct GigaAMTests {
    /// Weights that make the decoder emit `token` in every frame unless the encoder says "blank".
    private func decoder(pieces: [String]) throws -> GigaAMDecoder {
        let h = 320
        let vocabulary = pieces.count + 1
        let shapes = [
            [vocabulary, h], [4 * h, h], [4 * h, h], [4 * h], [4 * h], [h, vocabulary], [h], [h, h], [h],
            [vocabulary, h], [vocabulary],
        ]
        var tensors = shapes.map { [Float](repeating: 0, count: $0.reduce(1, *)) }
        // encoder channel k -> joint unit k -> token k
        for k in 0..<vocabulary {
            tensors[5][k * vocabulary + k] = 1
            tensors[9][k * h + k] = 1
        }
        return try GigaAMDecoder(weights: tensors.flatMap { $0 }, shapes: shapes, pieces: pieces, unknown: 0, unknownText: "?")
    }

    @Test func decodesFramesUntilPadding() throws {
        // Rows are encoder channels, columns are frames: token 1, blank, token 2, then padding that must be ignored.
        let encoded: [Float] = [
            0, 0, 0, 0,
            1, 0, 0, 1,
            0, 0, 1, 0,
            0, 1, 0, 0,
        ]
        let text = try decoder(pieces: ["<unk>", "\u{2581}да", "нет"]).decode(encoded, frames: 3)
        #expect(text == "да да данетнетнет", "at most 3 symbols per frame")
    }

    @Test func rejectsUnknownLayout() {
        #expect(throws: GigaAMError.self) {
            try GigaAMDecoder(weights: [1, 2], shapes: [[2, 1]], pieces: ["a"], unknown: 0, unknownText: "")
        }
    }

    @Test func melCountsFramesAndFindsTone() throws {
        // A filter bank where bin k is spectrum line k (50 Hz apart).
        var filters = [Float](repeating: 0, count: 64 * 161)
        for k in 0..<64 { filters[k * 161 + k] = 1 }
        let mel = try GigaAMMel(window: [Float](repeating: 1, count: 320), filters: filters)
        let tone = (0..<480).map { sin(2 * .pi * 1000 * Float($0) / 16_000) }
        let (features, frames) = mel.logMel(tone)
        #expect(frames == 2)
        #expect((0..<64).max { features[$0 * frames] < features[$1 * frames] } == 20)
        #expect(mel.logMel([0, 0]).frames == 0)
    }

    @Test func downloadsOnlyWhatRecognitionNeeds() throws {
        let paths = ["e2e.f32", "raw.f32", "vad.mlpackage/Manifest.json", "encoder-shared/manifest-long.json", "../x",
            "encoder-shared/stage-00.mlpackage/Manifest.json"]
        let release = GigaAMPackage.Release(files: paths.map { .init(path: $0, size: 1, sha256: "") })
        #expect(release.needed.map(\.path) == ["e2e.f32", "encoder-shared/stage-00.mlpackage/Manifest.json"])
    }

    @Test func preparesAFolderOnceForConcurrentCallers() async throws {
        let runs = Counter()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    try await Preparations.shared.run("test-folder") {
                        await runs.increment()
                        try await Task.sleep(for: .milliseconds(200))
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(await runs.value == 1)
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
