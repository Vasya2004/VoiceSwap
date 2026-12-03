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

// MARK: - Constants

let SAMPLE_RATE: Double = 16_000
let MAX_RECORDING_SECONDS: TimeInterval = 20 * 60   // auto-release if held longer
let PENDING_DICTATION_FILE_VERSION: UInt32 = 1
let PENDING_DICTATION_HEADER_SIZE = 16
let PENDING_DICTATION_MAX_SECONDS: TimeInterval = 30 * 60
let PENDING_DICTATION_MAX_BYTES = Int(PENDING_DICTATION_MAX_SECONDS * SAMPLE_RATE * 4) + PENDING_DICTATION_HEADER_SIZE
let DEFAULT_HOTKEY_KEYCODE: CGKeyCode = 54  // Right Command
let RIGHT_COMMAND_KEYCODE: CGKeyCode = 54
let LEFT_COMMAND_KEYCODE: CGKeyCode = 55
let RIGHT_OPTION_KEYCODE: CGKeyCode = 61
let LEFT_OPTION_KEYCODE: CGKeyCode = 58
let RIGHT_SHIFT_KEYCODE: CGKeyCode = 60
let FN_KEYCODE: CGKeyCode = 63
let ESCAPE_KEYCODE: CGKeyCode = 53
let RETURN_KEYCODE: CGKeyCode = 36
let MIN_CLIP_SECONDS: Double = 0.25
let UPDATE_CHECK_FIRST_DELAY_SECONDS: TimeInterval = 30
let UPDATE_CHECK_INTERVAL_SECONDS: TimeInterval = 6 * 3600  // 6h
let UPDATE_REMIND_LATER_SECONDS: TimeInterval = 24 * 3600  // 24h
let GITHUB_LATEST_RELEASE_URL = URL(string: "https://api.github.com/repos/Vasya2004/Molvy/releases/latest")!
let GITHUB_REPOSITORY_PAGE = URL(string: "https://github.com/Vasya2004/Molvy")!
let GITHUB_RELEASES_PAGE = URL(string: "https://github.com/Vasya2004/Molvy/releases/latest")!
let UPDATE_ARCHIVE_MAX_BYTES = 64 * 1024 * 1024
let MOLVY_INSTALL_COMMAND = "curl -fsSL https://raw.githubusercontent.com/Vasya2004/Molvy/main/install-molvy.sh | bash"
let INSTALLED_APP_BUNDLE_PATH = Bundle.main.bundleURL.pathExtension == "app"
    ? Bundle.main.bundleURL.path
    : "/Applications/Molvy.app"
let AGENT_ARGUMENT = "--agent"
let AGENT_LABEL = "app.molvy.mac.agent"
let APP_SUPPORT_DIR_NAME = "Molvy"
let AGENT_STATUS_FILE_NAME = "AgentStatus.json"
let CONTROL_PANEL_PID_FILE_NAME = "ControlPanel.pid"
let UPDATE_HELPER_LOG_PATH = (NSHomeDirectory() as NSString)
    .appendingPathComponent("Library/Logs/Molvy-update.log")
let UPDATE_PROGRESS_ARGUMENT = "--update-progress"
let UPDATE_PROGRESS_APP_PREFIX = "Molvy-update-progress-"
let MAX_SKIPPED_UPDATE_VERSIONS = 20
let MAX_CORRECTION_SYNC_PATH_BYTES = 4096
let MAX_INPUT_DEVICE_PREFERENCE_BYTES = 512
let DIAGNOSTICS_LOG_MAX_BYTES = 128 * 1024
let DIAGNOSTICS_LOG_MAX_LINES = 40
let DIAGNOSTICS_LOG_MAX_LINE_CHARACTERS = 4096
let TRANSCRIPT_HISTORY_ARCHIVE_MAX_ENTRIES = 100
let RECORDING_HUD_BASE_SIZE = NSSize(width: 112, height: 38)
let RECORDING_HUD_ANIMATE_IN_SECONDS = HUDMotion.openingSeconds
let RECORDING_HUD_ANIMATE_OUT_SECONDS = HUDMotion.closingSeconds
let RECORDING_HUD_TRANSCRIBING_RESOLVE_SECONDS: TimeInterval = 0.20
let RECORDING_HUD_TRANSCRIBING_MIN_VISIBLE_SECONDS: TimeInterval = 0.24
let RECORDING_HUD_TARGET_CACHE_MAX_AGE: TimeInterval = 10 * 60
let RECORDING_HUD_DISPLAY_LINK_MIN_FPS: Float = 60
let RECORDING_HUD_DISPLAY_LINK_MAX_FPS: Float = 60
let RECORDING_HUD_RECORDING_BASE_PHASE_SPEED: CGFloat = 16.96
let RECORDING_HUD_RECORDING_LEVEL_PHASE_SPEED: CGFloat = 10.08
let RECORDING_HUD_TRANSCRIBING_PHASE_SPEED: CGFloat = 10.2
let HOTKEY_CAPTURE_BEGIN_NOTIFICATION = Notification.Name("app.molvy.mac.hotkey-capture-begin")
let HOTKEY_CAPTURE_END_NOTIFICATION = Notification.Name("app.molvy.mac.hotkey-capture-end")
let SETTINGS_CHANGED_NOTIFICATION = Notification.Name("app.molvy.mac.settings-changed")
let HOTKEY_CAPTURE_FAILSAFE_SECONDS: TimeInterval = 45
let HISTORY_HOTKEY_DEBOUNCE_SECONDS: TimeInterval = 0.25
let DICTATION_ERROR_FLASH_SECONDS: TimeInterval = 1.5  // how long the menu-bar icon flags a dropped dictation before returning to idle
let AUDIO_START_RETRY_DELAYS_SECONDS: [UInt64] = [1, 3, 8]
/// Keep the input open this long after a dictation so the next one starts warm
/// (a cold start can drop the first moments of speech).
let AUDIO_IDLE_STOP_DELAY_SECONDS: TimeInterval = 30
let AUDIO_CONFIGURATION_CHANGE_SUPPRESSION_SECONDS: TimeInterval = 1
let MODEL_DOWNLOAD_HEADROOM_BYTES: Int64 = 500 * 1024 * 1024

let SETTINGS_SUITE = "app.molvy.mac"
let CORRECTIONS_FILE_UTI = "app.molvy.mac.corrections"
let CORRECTIONS_FILE_EXTENSION = "molvy-corrections"
let CORRECTIONS_FILE_NAME = "Molvy Corrections.\(CORRECTIONS_FILE_EXTENSION)"
let MAX_TRANSCRIPT_CORRECTIONS = 512
let MAX_TRANSCRIPT_CORRECTION_SOURCE_BYTES = 512
let MAX_TRANSCRIPT_CORRECTION_REPLACEMENT_BYTES = 4096
