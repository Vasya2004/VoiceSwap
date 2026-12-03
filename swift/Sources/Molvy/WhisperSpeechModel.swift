import MolvyCore
import Foundation
import CryptoKit
import FluidAudio
import WhisperKit

// Вторая локальная модель распознавания: Whisper large-v3-turbo (CoreML, WhisperKit).
//
// Загрузка сделана вручную, а не через WhisperKit.download: штатная загрузка берёт ветку `main`
// и не проверяет файлы. Здесь ревизии репозиториев закреплены коммитами, каждый файл проверяется
// по SHA-256 (манифест в WhisperModelManifest.swift), токенайзер лежит рядом с моделью,
// поэтому при запуске сеть не нужна.

enum WhisperModelPin {
    static let variant = "openai_whisper-large-v3-v20240930_turbo"
    static let modelRepository = "argmaxinc/whisperkit-coreml"
    static let modelRepositoryCommit = "0f63a7800b00dd0226abd051b906c246e1907482"
    static let tokenizerRepository = "openai/whisper-large-v3"
    static let tokenizerRepositoryCommit = "06f233fe06e710322aca913c1bc4249a0d71fce1"
    static let directoryName = "whisperkit-large-v3-turbo"

    /// Файлы токенайзера кладутся в корень папки модели (WhisperKit ищет tokenizer.json там).
    static let tokenizerFiles = ["tokenizer.json", "tokenizer_config.json"]

    /// Общий размер всех файлов манифеста, для оценки прогресса и места на диске.
    static var totalBytes: Int64 { WhisperModelManifest.files.reduce(0) { $0 + $1.size } }

    static func remoteURL(for file: WhisperModelFile) -> URL {
        let base: String
        if tokenizerFiles.contains(file.relativePath) {
            base = "https://huggingface.co/\(tokenizerRepository)/resolve/\(tokenizerRepositoryCommit)/"
        } else {
            base = "https://huggingface.co/\(modelRepository)/resolve/\(modelRepositoryCommit)/\(variant)/"
        }
        return URL(string: base + file.relativePath)!
    }

    /// Папка модели лежит рядом с кэшем FluidAudio, чтобы действовали те же проверки безопасного удаления.
    static func directory() -> URL {
        MLModelConfigurationUtils.defaultModelsDirectory()
            .appendingPathComponent(directoryName, isDirectory: true)
    }
}

struct WhisperModelFile: Sendable {
    let relativePath: String
    let size: Int64
    let sha256: String
}

enum WhisperModelDownloader {
    /// Скачивает недостающие файлы, проверяет каждый по SHA-256 и возвращает папку модели.
    /// Файлы докладываются в `<папка>.partial`, после полной проверки папка переименовывается.
    static func prepare(progressHandler: DownloadUtils.ProgressHandler?) async throws -> URL {
        let finalDirectory = WhisperModelPin.directory()
        let fm = FileManager.default

        if fm.fileExists(atPath: finalDirectory.path) {
            do {
                try verify(directory: finalDirectory)
                return finalDirectory
            } catch {
                log("ASR: Whisper integrity check failed; redownloading: \(error.localizedDescription)")
                try fm.removeItem(at: finalDirectory)
            }
        }

        let partial = finalDirectory.appendingPathExtension("partial")
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        progressHandler?(.init(fractionCompleted: 0, phase: .listing))

        let files = WhisperModelManifest.files
        let total = Double(WhisperModelPin.totalBytes)
        var completedBytes: Int64 = 0
        for (index, file) in files.enumerated() {
            let destination = partial.appendingPathComponent(file.relativePath, isDirectory: false)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let base = completedBytes
            try await download(file, to: destination) { received in
                progressHandler?(.init(fractionCompleted: min(1, Double(base + received) / total),
                                       phase: .downloading(completedFiles: index, totalFiles: files.count)))
            }
            completedBytes += file.size
        }

        try verify(directory: partial)
        try fm.moveItem(at: partial, to: finalDirectory)
        progressHandler?(.init(fractionCompleted: 1, phase: .downloading(completedFiles: files.count, totalFiles: files.count)))
        return finalDirectory
    }

    static func verify(directory: URL) throws {
        let expected = WhisperModelManifest.files.map {
            ModelFileDigest(relativePath: $0.relativePath, sha256: $0.sha256)
        }
        try ModelIntegrity.verifyFiles(root: directory,
                                       expectedFiles: expected,
                                       strictDirectories: WhisperModelManifest.strictDirectories)
        log("ASR: verified \(expected.count) Whisper files from \(WhisperModelPin.modelRepository) @ \(WhisperModelPin.modelRepositoryCommit)")
    }

    /// Скачивает один файл с докачкой; готовый файл проверяется по размеру и SHA-256.
    private static func download(_ file: WhisperModelFile,
                                 to destination: URL,
                                 onBytes: @escaping @Sendable (Int64) -> Void) async throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path),
           (try? ModelIntegrity.sha256Hex(of: destination, relativePath: file.relativePath)) == file.sha256 {
            onBytes(file.size)
            return
        }

        var lastError: Error?
        for attempt in 1...4 {
            do {
                try await downloadOnce(file, to: destination, onBytes: onBytes)
                let actual = try ModelIntegrity.sha256Hex(of: destination, relativePath: file.relativePath)
                guard actual == file.sha256 else {
                    try? fm.removeItem(at: destination)
                    throw ModelIntegrityError.digestMismatch(path: file.relativePath,
                                                             expected: file.sha256,
                                                             actual: actual)
                }
                return
            } catch {
                lastError = error
                log("ASR: Whisper download of \(file.relativePath) failed (attempt \(attempt)): \(error.localizedDescription)")
                if error is ModelIntegrityError { break }
                try await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
            }
        }
        throw lastError ?? URLError(.unknown)
    }

    private static func downloadOnce(_ file: WhisperModelFile,
                                     to destination: URL,
                                     onBytes: @escaping @Sendable (Int64) -> Void) async throws {
        let fm = FileManager.default
        var request = URLRequest(url: WhisperModelPin.remoteURL(for: file))
        request.timeoutInterval = 60
        let existing = (try? fm.attributesOfItem(atPath: destination.path)[.size] as? Int64) ?? 0
        let resume = existing > 0 && existing < file.size
        if resume {
            request.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range")
        } else if existing > 0 {
            try fm.removeItem(at: destination)
        }

        let downloader = ChunkedFileDownload(destination: destination,
                                             resumeOffset: resume ? existing : 0,
                                             expectedSize: file.size,
                                             onBytes: onBytes)
        try await downloader.run(request)
    }
}

/// Потоковая запись ответа в файл крупными блоками (с поддержкой докачки через Range).
private final class ChunkedFileDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let destination: URL
    private let resumeOffset: Int64
    private let expectedSize: Int64
    private let onBytes: @Sendable (Int64) -> Void
    private var handle: FileHandle?
    private var received: Int64
    private var continuation: CheckedContinuation<Void, Error>?
    private var failure: Error?
    private var session: URLSession?

    init(destination: URL, resumeOffset: Int64, expectedSize: Int64, onBytes: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination
        self.resumeOffset = resumeOffset
        self.expectedSize = expectedSize
        self.onBytes = onBytes
        self.received = resumeOffset
    }

    func run(_ request: URLRequest) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        self.session = session
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                self.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            failure = URLError(.badServerResponse); completionHandler(.cancel); return
        }
        let appending = resumeOffset > 0 && http.statusCode == 206
        guard http.statusCode == 200 || appending else {
            failure = URLError(.badServerResponse); completionHandler(.cancel); return
        }
        do {
            // Если сервер проигнорировал Range и отдаёт файл целиком, пишем заново с нуля.
            if !appending {
                FileManager.default.createFile(atPath: destination.path, contents: nil)
                received = 0
            }
            let handle = try FileHandle(forWritingTo: destination)
            if appending { try handle.seekToEnd() }
            self.handle = handle
            completionHandler(.allow)
        } catch {
            failure = error; completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try handle?.write(contentsOf: data)
            received += Int64(data.count)
            onBytes(received)
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        handle = nil
        let continuation = self.continuation
        self.continuation = nil
        if let failure {
            continuation?.resume(throwing: failure)
        } else if let error {
            continuation?.resume(throwing: error)
        } else if received != expectedSize {
            continuation?.resume(throwing: URLError(.networkConnectionLost))
        } else {
            continuation?.resume()
        }
    }
}

/// Обёртка над WhisperKit: загрузка из проверенной папки и распознавание.
final class WhisperSpeechEngine: @unchecked Sendable {
    private let pipe: WhisperKit

    private init(pipe: WhisperKit) { self.pipe = pipe }

    static func load(progressHandler: DownloadUtils.ProgressHandler?) async throws -> WhisperSpeechEngine {
        let directory = try await WhisperModelDownloader.prepare(progressHandler: progressHandler)
        progressHandler?(.init(fractionCompleted: 1, phase: .compiling(modelName: "Whisper large-v3 turbo")))
        let config = WhisperKitConfig(modelFolder: directory.path,
                                      tokenizerFolder: directory,
                                      verbose: false,
                                      logLevel: .none,
                                      prewarm: true,
                                      load: true,
                                      download: false)
        return WhisperSpeechEngine(pipe: try await WhisperKit(config))
    }

    private func options(language: Language?, withTimestamps: Bool) -> DecodingOptions {
        DecodingOptions(task: .transcribe,
                        language: language?.rawValue,
                        temperature: 0,
                        usePrefillPrompt: true,
                        detectLanguage: language == nil,
                        skipSpecialTokens: true,
                        withoutTimestamps: !withTimestamps)
    }

    private func joined(_ results: [TranscriptionResult]) -> String {
        results.map(\.text).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func transcribe(samples: [Float], language: Language?) async throws -> String {
        joined(try await pipe.transcribe(audioArray: samples,
                                         decodeOptions: options(language: language, withTimestamps: false)))
    }

    func transcribe(fileURL: URL, language: Language?) async throws -> String {
        joined(try await pipe.transcribe(audioPath: fileURL.path,
                                         decodeOptions: options(language: language, withTimestamps: true)))
    }
}
