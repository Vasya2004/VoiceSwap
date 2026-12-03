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

// Dictation text post-processing lives in MolvyCore (TextPipeline.swift);
// these wrappers map app settings onto it.

enum SpeechModelTextRepair {
    /// Russian and auto-detect (the app's default audience) turn `<unk>` into "ё";
    /// other languages drop it.
    static func apply(to text: String, language: DictationLanguage = .auto) -> String {
        UnknownTokenRepair.apply(to: text, replaceWithYo: language.repairsUnknownTokenAsYo)
    }
}

extension DictationLanguage {
    var repairsUnknownTokenAsYo: Bool {
        switch self {
        case .auto, .russian: return true
        default: return false
        }
    }
}

// MARK: - Recording lifecycle decisions

enum RecordingReleaseAction: Equatable {
    case discardTooShort(duration: Double)
    case transcribe(duration: Double)
}

func recordingReleaseAction(capturedSampleCount: Int,
                                    sampleRate: Double = SAMPLE_RATE,
                                    minimumClipSeconds: Double = MIN_CLIP_SECONDS) -> RecordingReleaseAction {
    let duration = sampleRate > 0 ? Double(max(0, capturedSampleCount)) / sampleRate : 0
    return duration < minimumClipSeconds
        ? .discardTooShort(duration: duration)
        : .transcribe(duration: duration)
}

func processedDictationText(rawTranscript: String,
                            corrections: [TranscriptCorrection],
                            removeFillerWords: Bool,
                            removeFinalPeriod: Bool = false,
                            language: DictationLanguage = .auto) -> DictationTextProcessingResult {
    processedDictationText(rawTranscript: rawTranscript,
                           corrections: corrections,
                           removeFillerWords: removeFillerWords,
                           removeFinalPeriod: removeFinalPeriod,
                           replaceUnknownWithYo: language.repairsUnknownTokenAsYo)
}
