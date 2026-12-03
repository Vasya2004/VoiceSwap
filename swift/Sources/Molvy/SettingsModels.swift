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

enum PasteSuffix: String { case appendSpace = "space", none, appendNewline = "newline" }
let PASTE_SUFFIX_DISPLAY: [PasteSuffix: String] = [
    .appendSpace: "Append space",
    .none: "No suffix",
    .appendNewline: "Append newline",
]

/// User-visible language choice for the v3 decoder script filter. `.auto`
/// passes no hint and lets the decoder pick freely — the right default for
/// almost everyone. Selecting a specific language biases the joint head
/// toward that script (Latin vs Cyrillic), which prevents the occasional
/// Cyrillic-character bleed-through that v3 can emit when transcribing
/// Latin-script speech (FluidAudio v0.14.1 fix). Raw values match
/// FluidAudio's `Language` BCP-47-ish keys so `fluidLanguage` is a direct
/// lookup.
enum DictationLanguage: String, CaseIterable {
    case auto
    case english = "en"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case italian = "it"
    case portuguese = "pt"
    case romanian = "ro"
    case polish = "pl"
    case czech = "cs"
    case slovak = "sk"
    case slovenian = "sl"
    case croatian = "hr"
    case bosnian = "bs"
    case russian = "ru"
    case ukrainian = "uk"
    case belarusian = "be"
    case bulgarian = "bg"
    case serbian = "sr"

    /// Map to FluidAudio's `Language` enum. Returns nil for `.auto` so the
    /// caller passes no hint and the decoder script filter stays off.
    var fluidLanguage: Language? {
        switch self {
        case .auto:        return nil
        case .english:     return .english
        case .spanish:     return .spanish
        case .french:      return .french
        case .german:      return .german
        case .italian:     return .italian
        case .portuguese:  return .portuguese
        case .romanian:    return .romanian
        case .polish:      return .polish
        case .czech:       return .czech
        case .slovak:      return .slovak
        case .slovenian:   return .slovenian
        case .croatian:    return .croatian
        case .bosnian:     return .bosnian
        case .russian:     return .russian
        case .ukrainian:   return .ukrainian
        case .belarusian:  return .belarusian
        case .bulgarian:   return .bulgarian
        case .serbian:     return .serbian
        }
    }
}

let DICTATION_LANGUAGE_DISPLAY: [DictationLanguage: String] = [
    .auto: "Auto-detect",
    .english: "English",
    .spanish: "Spanish",
    .french: "French",
    .german: "German",
    .italian: "Italian",
    .portuguese: "Portuguese",
    .romanian: "Romanian",
    .polish: "Polish",
    .czech: "Czech",
    .slovak: "Slovak",
    .slovenian: "Slovenian",
    .croatian: "Croatian",
    .bosnian: "Bosnian",
    .russian: "Russian",
    .ukrainian: "Ukrainian",
    .belarusian: "Belarusian",
    .bulgarian: "Bulgarian",
    .serbian: "Serbian",
]

enum SpeechModelProfile: String, CaseIterable {
    case multilingualV3 = "multilingual_v3"
    // Deprecated production option. Kept only so old saved preferences
    // can be read and migrated back to the supported v3 model.
    case englishUnified = "english_unified"
    /// Whisper large-v3 turbo (CoreML через WhisperKit) — вторая локальная модель.
    case whisperLargeV3Turbo = "whisper_large_v3_turbo"

    static let productionDefault: SpeechModelProfile = .multilingualV3

    /// Модели, которые пользователь может выбрать в настройках.
    static let selectable: [SpeechModelProfile] = [.multilingualV3, .whisperLargeV3Turbo]

    var isProductionSupported: Bool {
        self != .englishUnified
    }

    var productionProfile: SpeechModelProfile {
        isProductionSupported ? self : Self.productionDefault
    }

    var displayName: String {
        switch self {
        case .multilingualV3:
            return "Multilingual (Parakeet TDT v3)"
        case .englishUnified:
            return "English optimized (Parakeet Unified, deprecated)"
        case .whisperLargeV3Turbo:
            return "Multilingual (Whisper large-v3 turbo)"
        }
    }

    var shortName: String {
        switch self {
        case .multilingualV3:
            return "Parakeet TDT v3"
        case .englishUnified:
            return "Parakeet Unified"
        case .whisperLargeV3Turbo:
            return "Whisper large-v3 turbo"
        }
    }

    var aboutModelText: String {
        switch self {
        case .multilingualV3:
            return "FluidAudio · Parakeet TDT v3 multilingual (CoreML / ANE)"
        case .englishUnified:
            return "FluidAudio · Parakeet Unified English (deprecated)"
        case .whisperLargeV3Turbo:
            return "WhisperKit · Whisper large-v3 turbo (CoreML / ANE)"
        }
    }

    var cacheResetDetail: String {
        switch self {
        case .multilingualV3, .englishUnified:
            return "Molvy will delete the local Parakeet TDT v3 model cache, unload the current speech model, and download a fresh verified copy before dictation is available again."
        case .whisperLargeV3Turbo:
            return "Molvy will delete the local Whisper large-v3 turbo model cache, unload the current speech model, and download a fresh verified copy before dictation is available again."
        }
    }

    var estimatedDownloadBytes: Int64 {
        switch self {
        case .multilingualV3, .englishUnified:
            return 700 * 1024 * 1024
        case .whisperLargeV3Turbo:
            return 1_800 * 1024 * 1024
        }
    }

    /// Byte total of the files in the pinned production model revision.
    /// FluidAudio reports byte-weighted progress but not the total itself.
    var expectedTransferBytes: Int64 {
        switch self {
        case .multilingualV3, .englishUnified:
            return 483_256_769
        case .whisperLargeV3Turbo:
            return WhisperModelPin.totalBytes
        }
    }

    func localizedDownloadSize(language: InterfaceLanguage) -> String {
        switch self {
        case .multilingualV3, .englishUnified:
            return localizedText("около 500–700 МБ", "about 500–700 MB", language: language)
        case .whisperLargeV3Turbo:
            return localizedText("около 1,7 ГБ", "about 1.7 GB", language: language)
        }
    }

    var downloadSizeText: String {
        switch self {
        case .multilingualV3, .englishUnified:
            return "about 500-700 MB"
        case .whisperLargeV3Turbo:
            return "about 1.7 GB"
        }
    }
}

func productionSpeechModelProfile(rawValue: String?) -> SpeechModelProfile {
    guard let rawValue,
          let profile = SpeechModelProfile(rawValue: rawValue),
          profile.isProductionSupported else {
        return .productionDefault
    }
    return profile
}

enum RecentTranscriptLimit: String, CaseIterable {
    case off
    case last1 = "1"
    case last5 = "5"
    case last10 = "10"

    var count: Int {
        switch self {
        case .off: return 0
        case .last1: return 1
        case .last5: return 5
        case .last10: return 10
        }
    }
}

let DEFAULT_RECENT_TRANSCRIPT_LIMIT = RecentTranscriptLimit.last10
let RECENT_TRANSCRIPT_LIMIT_DISPLAY: [RecentTranscriptLimit: String] = [
    .off: "Off",
    .last1: "Last 1",
    .last5: "Last 5",
    .last10: "Last 10",
]

enum RecordingHUDAccentColor: String, CaseIterable {
    case molvy
    case peach
    case red
    case orange
    case pink
    case purple
    case blue
    case cyan
    case green
    case white

    var displayName: String {
        switch self {
        case .molvy: return "Molvy Orange"
        case .peach: return "Peach"
        case .red: return "Red"
        case .orange: return "Orange"
        case .pink: return "Pink"
        case .purple: return "Purple"
        case .blue: return "Blue"
        case .cyan: return "Cyan"
        case .green: return "Green"
        case .white: return "White"
        }
    }

    var nsColor: NSColor {
        switch self {
        case .molvy: return MolvyBrand.accent
        case .peach: return MolvyBrand.accentCore
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .pink: return .systemPink
        case .purple: return .systemPurple
        case .blue: return NSColor(calibratedRed: 0.0, green: 0.44, blue: 1.0, alpha: 1)
        case .cyan: return .systemCyan
        case .green: return .systemGreen
        case .white: return .white
        }
    }
}

enum RecordingHUDSize: String, CaseIterable {
    case compact
    case standard
    case large

    var displayName: String {
        switch self {
        case .compact: return "Compact"
        case .standard: return "Standard"
        case .large: return "Large"
        }
    }

    var visualScale: CGFloat {
        switch self {
        case .compact: return 1.15
        case .standard: return 1.5
        case .large: return 1.85
        }
    }

    func expandedSize(for style: RecordingHUDAnimationStyle) -> NSSize {
        NSSize(width: style.baseSize.width * visualScale,
               height: style.baseSize.height * visualScale)
    }

    var expandedSize: NSSize {
        NSSize(width: RECORDING_HUD_BASE_SIZE.width * visualScale,
               height: RECORDING_HUD_BASE_SIZE.height * visualScale)
    }
}

/// Стиль индикатора записи. Неактивный индикатор не показывается ни в одном стиле.
enum RecordingHUDAnimationStyle: String, CaseIterable {
    /// Тёмная стеклянная капсула со светящимся оранжевым шаром и столбиками; в покое — «пипка».
    case molvy
    /// Капсула с колеблющимися столбиками (исходный вид).
    case bars
    /// Светящиеся переплетающиеся волны без плашки.
    case glow
    /// Строка «Слушаю…» с микрофоном, точечным эквалайзером и кнопкой остановки.
    case listening

    /// Базовый размер при масштабе 1.0 (умножается на `visualScale`).
    var baseSize: NSSize {
        switch self {
        case .molvy: return NSSize(width: 128, height: 40)
        case .bars: return RECORDING_HUD_BASE_SIZE
        case .glow: return NSSize(width: 200, height: 60)
        case .listening: return NSSize(width: 196, height: 34)
        }
    }
}

enum RecordingHUDBackgroundStyle: String, CaseIterable {
    case system
    case dark
    case light

    var displayName: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

func parseRecentTranscriptLimit(storedValue value: Any?) -> RecentTranscriptLimit? {
    if let raw = value as? String {
        return RecentTranscriptLimit(rawValue: raw)
    }
    if let number = value as? NSNumber {
        return RecentTranscriptLimit(rawValue: number.stringValue)
    }
    return nil
}

