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

enum ControlPanelServiceOperation: String, Sendable {
    case starting
    case restarting
    case stopping
}

enum ControlPanelShortcutKind: Int {
    case dictation = 0
    case alternateCompletion = 1
    case history = 2
    case pasteLast = 3
}

struct ControlPanelSettingsDraft: Equatable {
    var dictationHotkey: HotkeyChoice
    var alternateCompletionHotkey: HotkeyChoice
    var historyHotkey: HotkeyChoice
    var pasteLastHotkey: HotkeyChoice
    var pasteLastEnabled: Bool
    var primaryCompletionBehavior: DictationCompletionBehavior
    var alternateCompletionEnabled: Bool
    var enterDelayMilliseconds: Int
    var aiCleanupEnabled: Bool
    var aiCleanupBaseURL: String
    var aiCleanupModel: String
    var inputDevicePreference: String
    var audioFileTranscriptionOutputDirectory: String
    var removeFinalPeriod: Bool
    var recordingColor: RecordingHUDAccentColor
    var transcribingColor: RecordingHUDAccentColor
    var backgroundStyle: RecordingHUDBackgroundStyle
    var hudSize: RecordingHUDSize
    var hudAnimationStyle: RecordingHUDAnimationStyle
    var playFeedbackSounds: Bool
    var muteWhileRecording: Bool
    var removeFillerWords: Bool
    var showRecordingWaveform: Bool
    var speechModelProfile: SpeechModelProfile

    init(settings: Settings) {
        dictationHotkey = settings.configuredHotkey
        alternateCompletionHotkey = settings.configuredEnterHotkey
        historyHotkey = settings.configuredHistoryHotkey
        pasteLastHotkey = settings.configuredPasteLastHotkey
        pasteLastEnabled = settings.pasteLastHotkeyEnabled
        primaryCompletionBehavior = settings.primaryCompletionBehavior
        alternateCompletionEnabled = settings.alternateCompletionEnabled
        enterDelayMilliseconds = settings.enterDelayMilliseconds
        aiCleanupEnabled = settings.aiCleanupEnabled && AIKeyStore.read() != nil
        aiCleanupBaseURL = settings.aiCleanupBaseURL
        aiCleanupModel = settings.aiCleanupModel
        let savedInput = settings.inputDevice
        inputDevicePreference = audioInputDevice(matching: savedInput)?.uid ?? savedInput
        audioFileTranscriptionOutputDirectory = settings.audioFileTranscriptionOutputDirectory
        removeFinalPeriod = settings.removeFinalPeriod
        recordingColor = settings.recordingHUDRecordingColor
        transcribingColor = settings.recordingHUDTranscribingColor
        backgroundStyle = settings.recordingHUDBackgroundStyle
        hudSize = settings.recordingHUDSize
        hudAnimationStyle = settings.recordingHUDAnimationStyle
        playFeedbackSounds = settings.playFeedbackSounds
        muteWhileRecording = settings.muteWhileRecording
        removeFillerWords = settings.removeFillerWords
        showRecordingWaveform = settings.showRecordingWaveform
        speechModelProfile = settings.speechModelProfile
    }
}

func hotkeysConflict(_ lhs: HotkeyChoice, _ rhs: HotkeyChoice) -> Bool {
    lhs.keycode == rhs.keycode && lhs.requiredModifiers == rhs.requiredModifiers
}

func hotkeyIsModifierPrefix(_ prefix: HotkeyChoice,
                                    of shortcut: HotkeyChoice) -> Bool {
    guard prefix.isModifier,
          prefix.requiredModifiers.isEmpty,
          let prefixMask = prefix.modifierFlag else { return false }
    if shortcut.isModifier {
        return shortcut.requiredModifiers.contains(prefixMask)
    }
    return shortcut.requiredModifiers.contains(prefixMask)
}

enum ControlPanelUpdateState: Equatable, Sendable {
    case checking
    case upToDate(String)
    case available(GitHubRelease)
    case preparing(version: String, phase: String)
    case failed(String)
}

@MainActor
final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}
