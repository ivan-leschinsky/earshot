import CryptoKit
import Foundation

/// Model files from Hugging Face: big, so a broken connection continues where it stopped.
enum Download {
    /// Downloads to a temporary file the caller moves or deletes. `progress` gets the bytes received so far.
    static func file(_ url: URL, progress: (@Sendable (Int64) -> Void)? = nil) async throws -> URL {
        var resume: Data?
        var attempt = 0
        while true {
            do {
                let delegate = ProgressObserver(report: progress)
                let (file, response) =
                    if let resume { try await URLSession.shared.download(resumeFrom: resume, delegate: delegate) } else {
                        try await URLSession.shared.download(from: url, delegate: delegate)
                    }
                // 206: the rest of a resumed download.
                guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 || status == 206 else {
                    try? FileManager.default.removeItem(at: file)
                    throw DownloadError.failed(url.lastPathComponent)
                }
                return file
            } catch let error as URLError where error.code != .cancelled && attempt < 5 {
                attempt += 1
                resume = error.downloadTaskResumeData
                try await Task.sleep(for: .seconds(attempt * 2))
            }
        }
    }

    static func verify(_ file: URL, sha256: String) throws {
        let digest = try SHA256.hash(data: Data(contentsOf: file, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw DownloadError.corrupted(file.lastPathComponent)
        }
    }
}

enum DownloadError: LocalizedError {
    case failed(String)
    case corrupted(String)

    var errorDescription: String? {
        switch self {
        case .failed(let name): localized("Could not download \(name)")
        case .corrupted(let name): localized("\(name) was damaged during the download, try again")
        }
    }
}

/// Async downloads don't call `didWriteData`, so the byte count is observed on the task itself.
private final class ProgressObserver: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: (@Sendable (Int64) -> Void)?
    private var observation: NSKeyValueObservation?

    init(report: (@Sendable (Int64) -> Void)?) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let report else { return }
        observation = task.observe(\.countOfBytesReceived) { task, _ in report(task.countOfBytesReceived) }
    }
}
