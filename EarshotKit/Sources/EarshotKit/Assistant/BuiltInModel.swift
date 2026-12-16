import Foundation

/// Language models of the built-in assistant (ADR-0021).
public enum BuiltInModel: String, CaseIterable, Identifiable, Sendable {
    case qwen4B = "qwen3.5-4b"
    case qwen2B = "qwen3.5-2b"

    public static let lowMemory = ProcessInfo.processInfo.physicalMemory <= 8 << 30

    /// What a new user gets; both models can be chosen on any Mac.
    public static var recommended: BuiltInModel { lowMemory ? .qwen2B : .qwen4B }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .qwen4B: "Qwen3.5 4B"
        case .qwen2B: "Qwen3.5 2B"
        }
    }

    public var summary: String {
        switch self {
        case .qwen4B where Self.lowMemory:
            localized("More accurate, but takes up to 4 GB of memory while it answers: other apps may slow down on this Mac.")
        case .qwen4B: localized("More accurate. Takes up to 4.5 GB of memory while it answers.")
        case .qwen2B: localized("Smaller and faster, up to 2 GB of memory, but often mixes up who promised what and when.")
        }
    }

    public var downloadMB: Int {
        switch self {
        case .qwen4B: 2741
        case .qwen2B: 1281
        }
    }

    /// 32K tokens hold about 50 minutes of talk in one request; a longer period is condensed first (ADR-0009).
    public var contextTokens: Int { Self.lowMemory || self == .qwen2B ? 16_384 : 32_768 }

    /// Pinned revision and checksum: the file can't change under us.
    private var source: (url: String, sha256: String) {
        switch self {
        case .qwen4B:
            ("unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf",
             "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4")
        case .qwen2B:
            ("unsloth/Qwen3.5-2B-GGUF/resolve/f6d5376be1edb4d416d56da11e5397a961aca8ae/Qwen3.5-2B-Q4_K_M.gguf",
             "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223")
        }
    }

    public func file(in root: URL = EarshotPaths.models) -> URL {
        root.appending(path: "Assistant/\(rawValue).gguf")
    }

    /// The file gets its final name only after the checksum matched.
    public func isDownloaded(in root: URL = EarshotPaths.models) -> Bool {
        FileManager.default.fileExists(atPath: file(in: root).path)
    }

    public func sizeOnDisk(in root: URL = EarshotPaths.models) -> Int64 { file(in: root).allocatedSize }

    public func download(in root: URL = EarshotPaths.models, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        let total = Double(downloadMB) * 1_000_000
        let temporary = try await Download.file(URL(string: "https://huggingface.co/\(source.url)")!) {
            progress?(min(Double($0) / total, 1))
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Download.verify(temporary, sha256: source.sha256)
        let target = file(in: root)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if isDownloaded(in: root) { try FileManager.default.removeItem(at: target) }
        try FileManager.default.moveItem(at: temporary, to: target)
    }

    public func delete(in root: URL = EarshotPaths.models) throws {
        if isDownloaded(in: root) { try FileManager.default.removeItem(at: file(in: root)) }
    }
}
