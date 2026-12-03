import MolvyCore
import AppKit
import AVFoundation
import AudioToolbox
import Foundation
import CoreGraphics
import CryptoKit
import Darwin
import ApplicationServices
import FluidAudio
import IOKit
import QuartzCore
import Security
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Transcription worker
//
// Owns the FluidAudio AsrManager. The Apple Neural Engine doesn't
// tolerate concurrent inference calls against the same compiled
// CoreML graph — but the actor alone does NOT keep that contract.
// Actors are reentrant at suspension points: while
// `await asr.transcribe(...)` is suspended, a second transcribe()
// call would enter the actor and start concurrent inference. The
// real guard is MolvyApp.isBusy, which ensures the app never
// issues a second transcribe while one is in flight. The `inFlight`
// flag below is a cheap defensive backstop should that invariant
// ever break: it refuses (and, in DEBUG, asserts on) a re-entrant
// call instead of corrupting ANE state.

enum LoadedSpeechEngine {
    case parakeetV3(AsrManager)
    case whisper(WhisperSpeechEngine)
}

struct TranscriptionWorkerResult: Sendable {
    let text: String
    let workerQueueSeconds: Double
    let decoderPreparationSeconds: Double
    let fluidCallSeconds: Double
    let fluidProcessingSeconds: Double

    func timing(totalSeconds: Double) -> ASRTimingBreakdown {
        ASRTimingBreakdown(
            totalSeconds: totalSeconds,
            workerQueueSeconds: workerQueueSeconds,
            decoderPreparationSeconds: decoderPreparationSeconds,
            fluidCallSeconds: fluidCallSeconds,
            fluidProcessingSeconds: fluidProcessingSeconds
        )
    }
}

struct CompletedTranscriptionWorkerResult: Sendable {
    let transcription: TranscriptionWorkerResult
    let completedAt: TimeInterval
}

actor TranscriptionWorker {
    private var engine: LoadedSpeechEngine?
    private var loadedProfile: SpeechModelProfile?
    private(set) var ready = false
    /// Reentrancy backstop — see the comment above. True for the full
    /// duration of transcribe(), including across its await.
    private var inFlight = false

    func load(profile requestedProfile: SpeechModelProfile,
              progressHandler: DownloadUtils.ProgressHandler? = nil) async throws {
        let profile = requestedProfile.productionProfile
        if requestedProfile != profile {
            log("ASR: ignoring unsupported speech model \(requestedProfile.shortName); using \(profile.shortName)")
        }
        if ready, engine != nil, loadedProfile == profile {
            log("ASR: \(profile.shortName) already ready")
            return
        }

        if engine != nil {
            await unload()
        }

        if speechModelCacheExists(for: profile) {
            log("ASR: verifying + loading cached \(profile.shortName) CoreML weights…")
        } else {
            log("ASR: downloading + verifying + loading \(profile.shortName) CoreML weights…")
        }
        let t0 = Date()
        switch profile {
        case .whisperLargeV3Turbo:
            if !speechModelCacheExists(for: profile) {
                try assertSufficientDiskSpaceForSpeechModelDownload(profile: profile)
            }
            engine = .whisper(try await WhisperSpeechEngine.load(progressHandler: progressHandler))
        case .multilingualV3, .englishUnified:
            engine = .parakeetV3(try await loadParakeetV3(progressHandler: progressHandler))
        }
        loadedProfile = profile
        ready = true
        log("ASR: \(profile.shortName) ready in \(String(format: "%.2f", Date().timeIntervalSince(t0))) s")
    }

    private func loadParakeetV3(progressHandler: DownloadUtils.ProgressHandler?) async throws -> AsrManager {
        if !speechModelCacheExists(for: .multilingualV3) {
            try assertSufficientDiskSpaceForSpeechModelDownload(profile: .multilingualV3)
        }
        var modelDirectory = try await AsrModels.download(version: .v3,
                                                          progressHandler: progressHandler)
        do {
            try ModelIntegrity.verifyParakeetV3Model(at: modelDirectory)
        } catch {
            log("ASR: model integrity check failed; redownloading once: \(error.localizedDescription)")
            try assertSufficientDiskSpaceForSpeechModelDownload(profile: .multilingualV3)
            modelDirectory = try await AsrModels.download(force: true,
                                                          version: .v3,
                                                          progressHandler: progressHandler)
            try ModelIntegrity.verifyParakeetV3Model(at: modelDirectory)
        }
        let models = try await AsrModels.load(from: modelDirectory,
                                              version: .v3,
                                              progressHandler: progressHandler)
        return AsrManager(config: .default, models: models)
    }

    func transcribe(samples: [Float],
                               language: Language? = nil,
                               requestedAt: TimeInterval) async throws -> TranscriptionWorkerResult {
        let workerEnteredAt = ProcessInfo.processInfo.systemUptime
        guard let engine else { throw NSError(domain: "Molvy", code: -2) }
        guard !inFlight else {
            log("ASR: transcribe re-entered while another transcription is in flight — refusing (MolvyApp.isBusy should make this impossible)")
            assertionFailure("TranscriptionWorker.transcribe re-entered across a suspension point")
            throw NSError(domain: "Molvy", code: -3)
        }
        inFlight = true
        defer { inFlight = false }
        switch engine {
        case .whisper(let whisper):
            let callStartedAt = ProcessInfo.processInfo.systemUptime
            let text = try await whisper.transcribe(samples: samples, language: language)
            let callCompletedAt = ProcessInfo.processInfo.systemUptime
            return TranscriptionWorkerResult(
                text: text,
                workerQueueSeconds: workerEnteredAt - requestedAt,
                decoderPreparationSeconds: 0,
                fluidCallSeconds: callCompletedAt - callStartedAt,
                fluidProcessingSeconds: callCompletedAt - callStartedAt
            )
        case .parakeetV3(let asr):
            let decoderPreparationStartedAt = ProcessInfo.processInfo.systemUptime
            var state = try TdtDecoderState()
            let fluidCallStartedAt = ProcessInfo.processInfo.systemUptime
            let result = try await asr.transcribe(samples, decoderState: &state, language: language)
            let fluidCallCompletedAt = ProcessInfo.processInfo.systemUptime
            return TranscriptionWorkerResult(
                text: result.text,
                workerQueueSeconds: workerEnteredAt - requestedAt,
                decoderPreparationSeconds: fluidCallStartedAt - decoderPreparationStartedAt,
                fluidCallSeconds: fluidCallCompletedAt - fluidCallStartedAt,
                fluidProcessingSeconds: result.processingTime
            )
        }
    }

    func transcribe(fileURL: URL,
                                language: Language? = nil,
                                requestedAt: TimeInterval,
                                progressHandler: @escaping @Sendable (Double) -> Void) async throws -> TranscriptionWorkerResult {
        let workerEnteredAt = ProcessInfo.processInfo.systemUptime
        guard let engine else { throw NSError(domain: "Molvy", code: -2) }
        guard !inFlight else {
            log("ASR: file transcription re-entered while inference is in flight — refusing")
            assertionFailure("TranscriptionWorker.transcribe(fileURL:) re-entered across a suspension point")
            throw NSError(domain: "Molvy", code: -3)
        }
        inFlight = true
        defer { inFlight = false }

        switch engine {
        case .whisper(let whisper):
            let callStartedAt = ProcessInfo.processInfo.systemUptime
            let text = try await whisper.transcribe(fileURL: fileURL, language: language)
            let callCompletedAt = ProcessInfo.processInfo.systemUptime
            progressHandler(1)
            return TranscriptionWorkerResult(
                text: text,
                workerQueueSeconds: workerEnteredAt - requestedAt,
                decoderPreparationSeconds: 0,
                fluidCallSeconds: callCompletedAt - callStartedAt,
                fluidProcessingSeconds: callCompletedAt - callStartedAt
            )
        case .parakeetV3(let asr):
            let audioFile = try AVAudioFile(forReading: fileURL)
            let duration = audioFile.processingFormat.sampleRate > 0
                ? Double(audioFile.length) / audioFile.processingFormat.sampleRate
                : 0
            let progressTask: Task<Void, Never>?
            if duration > 15 {
                let stream = await asr.transcriptionProgressStream
                progressTask = Task {
                    do {
                        for try await progress in stream {
                            if Task.isCancelled { return }
                            progressHandler(progress)
                        }
                    } catch {
                        // The transcription call reports the authoritative error.
                    }
                }
            } else {
                progressTask = nil
            }
            defer { progressTask?.cancel() }

            let decoderPreparationStartedAt = ProcessInfo.processInfo.systemUptime
            var state = try TdtDecoderState()
            let fluidCallStartedAt = ProcessInfo.processInfo.systemUptime
            let result = try await asr.transcribe(fileURL, decoderState: &state, language: language)
            let fluidCallCompletedAt = ProcessInfo.processInfo.systemUptime
            progressHandler(1)
            return TranscriptionWorkerResult(
                text: result.text,
                workerQueueSeconds: workerEnteredAt - requestedAt,
                decoderPreparationSeconds: fluidCallStartedAt - decoderPreparationStartedAt,
                fluidCallSeconds: fluidCallCompletedAt - fluidCallStartedAt,
                fluidProcessingSeconds: result.processingTime
            )
        }
    }

    func warmUp() async throws -> ASRTimingBreakdown {
        let samples = [Float](repeating: 0, count: Int(SAMPLE_RATE * 0.4))
        let requestedAt = ProcessInfo.processInfo.systemUptime
        let transcription = try await transcribe(
            samples: samples,
            language: nil,
            requestedAt: requestedAt
        )
        let completedAt = ProcessInfo.processInfo.systemUptime
        return transcription.timing(totalSeconds: completedAt - requestedAt)
    }

    func unload() async {
        engine = nil
        loadedProfile = nil
        ready = false
        log("ASR: unloaded")
    }
}
