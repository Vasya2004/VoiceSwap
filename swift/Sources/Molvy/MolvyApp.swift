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

// MARK: - App
//
// Single class that owns the lifecycle and the AppKit menu-bar UI.
// All UI state lives here; subsystems (HotkeyListener, AudioCapture,
// TranscriptionWorker, UpdateCheck, …) hold their own state but
// call back into `MolvyApp` for anything that touches the menu.

enum DictationReleaseShortcut: Equatable {
    case standard
    case alternate
}

func shouldPressEnterAfterDictation(
    shortcut: DictationReleaseShortcut,
    primaryBehavior: DictationCompletionBehavior
) -> Bool {
    let behavior = shortcut == .standard ? primaryBehavior : primaryBehavior.opposite
    return behavior.pressesEnter
}

@MainActor
final class MolvyApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    struct LastExternalClick {
        let applicationPID: pid_t
        let point: NSPoint
        let capturedAt: TimeInterval
    }

    var statusItem: NSStatusItem!
    /// The status menu is rebuilt only when it opens (or while it is open), not on every state change.
    let statusMenu = NSMenu()
    var statusMenuIsOpen = false
    var lastPublishedAgentState: AgentRuntimeState?
    var templateImage: NSImage?
    var recordingImage: NSImage?
    var errorImage: NSImage?
    let audio = AudioCapture()
    let hotkey = HotkeyListener()
    let asr = TranscriptionWorker()
    let settings = Settings.shared

    var session = DictationSession()
    var insertionTarget: DictationInsertionTarget?
    var pendingResults: [NSWindowController] = []
    var isRecording: Bool {
        get { session.recording }
        set { session.recording = newValue }
    }
    var isBusy: Bool {
        get { session.busy }
        set { session.busy = newValue }
    }
    var isReady: Bool {
        get { session.ready }
        set { session.ready = newValue }
    }
    var isCoreRuntimeReady = false
    var isSpeechModelReady = false
    var isTerminating = false
    var isResettingSpeechModelCache = false
    var isSwitchingSpeechModel = false
    /// Модель, которая сейчас загружена и готова; нужна, чтобы заметить смену выбора в настройках.
    var activeSpeechModelProfile: SpeechModelProfile?
    var fallbackSpeechModelProfileAfterStartupFailure: SpeechModelProfile?
    var startupTask: Task<Void, Never>?
    var updateCheckLoopTask: Task<Void, Never>?
    var manualUpdateCheckTask: Task<Void, Never>?
    var settingsReloadRetryWorkItem: DispatchWorkItem?
    var startupStatusTitle = "Loading speech model…"
    var speechModelStartupProgressFraction: Double?
    var speechModelDownloadPhase: String?
    var speechModelDownloadMetrics: SpeechModelDownloadMetrics?
    var speechModelDownloadProgressUpdatedAt: TimeInterval?
    var startupFailure: StartupFailure?
    var didTouchAudioEngine = false
    var permissionReadinessTimer: Timer?
    var lastPermissionReadinessMissingKey: String?
    /// Recording-time system-audio mute state machine. Main-actor
    /// only; transitions are driven by muteIfNeededForRecording /
    /// unmuteIfWeMuted and the SystemAudio.*Async completions. The
    /// pure decision logic lives in systemAudioMuteProbeDecision /
    /// systemAudioMuteCommandDecision / systemAudioUnmuteRequestDecision.
    var systemAudioMutePhase: SystemAudioMutePhase = .idle
    /// Set when the recording ends while the probe or mute command is
    /// still in flight; the in-flight completion honours it.
    var systemAudioUnmuteRequested = false
    var maxDurationWorkItem: DispatchWorkItem?
    var audioIdleStopWorkItem: DispatchWorkItem?
    var isRestartingAudioInput = false
    var audioInputPreferenceAtLastEngineStart = ""
    var audioConfigurationRecoveryWorkItem: DispatchWorkItem?
    var pendingAudioRouteRefresh = false
    var audioConfigurationChangeSuppressedUntil: TimeInterval?
    var workspacePowerObservers: [NSObjectProtocol] = []
    var hotkeyPausedForExternalCapture = false
    var hotkeyCaptureFailsafeTimer: Timer?
    var hotkeyRecorder: HotkeyRecorderController?
    var shouldResumeRuntimeAfterWake = false
    var didLogDeferredWakeRecovery = false
    var recordingLevelTimer: Timer?
    var recordingVisualLevel: Float = 0
    var recordingHUDPhase: CGFloat = 0
    var lastRecordingLevelSequence: UInt64 = 0
    var staleRecordingLevelTicks = 0
    var recordingHUDPanel: NSPanel?
    var recordingHUDView: RecordingHUDView?
    var recordingHUDTranscribingStartedAt: TimeInterval?
    var recordingHUDAnimationToken = 0
    var recordingHUDDisplayLink: CADisplayLink?
    var lastRecordingHUDMotionAt: TimeInterval?
    var recordingHUDRevealStartedAt: TimeInterval?
    var recordingHUDRevealFrom: CGFloat = 0
    var recordingHUDRevealTo: CGFloat = 1
    var recordingHUDRevealDuration: TimeInterval = RECORDING_HUD_ANIMATE_IN_SECONDS
    var recordingHUDRevealCompletion: (() -> Void)?
    var recordingHUDRetargetWorkItem: DispatchWorkItem?
    var recordingHUDInsertionTargetFrame: NSRect?
    var recordingHUDInsertionTargetVisualFrame: NSRect?
    var recordingHUDFallbackWindowFrame: NSRect?
    var recordingHUDTargetStabilizer = RecordingHUDTargetStabilizer()
    var recordingHUDTargetQueryInFlight = false
    var recordingHUDTargetSessionToken = 0
    var recordingHUDWaitingForInitialTarget = false
    var globalMouseDownMonitor: Any?
    var lastExternalClick: LastExternalClick?
    var errorFlashWorkItem: DispatchWorkItem?
    var systemAudioMuteWatchdog: Process?
    var historyOverlayWindow: HistoryOverlayPanel?
    var historyOverlayAnimationToken = 0
    var historyOverlayPresented = false
    var historyOverlayGlobalDismissMonitor: Any?
    var historyOverlayLocalDismissMonitor: Any?
    var historyHotkeyGate = RepeatedTriggerGate()
    var historyOverlayRows: [HistoryTranscriptItemView] = []
    var historyOverlayPage = 0
    let historyOverlayPageSize = 5
    var audioFileTranscriptionTask: Task<Void, Never>?
    var audioFileTranscriptionState: AudioFileTranscriptionProgressState?
    var audioFileTranscriptionGeneration = 0
    weak var audioFileTranscriptionProgressIndicator: NSProgressIndicator?
    weak var audioFileTranscriptionTitleLabel: NSTextField?
    weak var audioFileTranscriptionDetailLabel: NSTextField?
    var statisticsOverlayWindow: HistoryOverlayPanel?
    var statisticsOverlayAnimationToken = 0
    var statisticsOverlayPresented = false
    var statisticsOverlayGlobalDismissMonitor: Any?
    var statisticsOverlayLocalDismissMonitor: Any?
    var controlPanelLaunchInProgress = false
    var controlPanelProcess: Process?

    /// Local transcript archive, newest first. UI applies the user's visible limit.
    var history: [TranscriptHistoryEntry] = []

    var visibleHistory: [TranscriptHistoryEntry] {
        limitedRecentTranscriptEntries(history, limit: settings.recentTranscriptLimit)
    }

    var historyOverlayPageCount: Int {
        max(1, (history.count + historyOverlayPageSize - 1) / historyOverlayPageSize)
    }

    var historyOverlayPageEntries: [(archiveIndex: Int, entry: TranscriptHistoryEntry)] {
        transcriptHistoryPageRange(itemCount: history.count,
                                   requestedPage: historyOverlayPage,
                                   pageSize: historyOverlayPageSize).map {
            (archiveIndex: $0, entry: history[$0])
        }
    }

    func clampHistoryOverlayPage() {
        historyOverlayPage = min(max(0, historyOverlayPage), historyOverlayPageCount - 1)
    }

    /// In-session click counter per permission. The first click asks
    /// macOS; later clicks open the matching System Settings pane.
    var permClickCount: [Permission: Int] = [:]

    /// Latest release detected by the periodic check. nil = no update,
    /// or user has skipped it.
    var pendingUpdate: GitHubRelease?
    var isCheckingForUpdates = false
    /// True while the async brew-install preflight for "Update now"
    /// is running; guards against a second click spawning a second
    /// update helper.
    var reminderPausedUpdateVersion: String?
    var reminderPausedUntil: Date?

    struct CorrectionImportSummary {
        let total: Int
        let newCount: Int
        let updatedCount: Int
        let unchangedCount: Int
    }

    enum CorrectionImportChoice {
        case merge
        case replace
    }

    var correctionSyncTimer: Timer?
    var correctionSyncFileFingerprint: CorrectionSyncFileFingerprint?
    var correctionSyncBaselineCorrections: [TranscriptCorrection] = []
    var isApplyingCorrectionSyncFile = false
    /// Serial queue for the periodic sync-file scan (validate + hash
    /// + read). The UI recommends putting the sync file in iCloud
    /// Drive, where open(2) on a dataless file can block for seconds
    /// while the content downloads — far too long for the main
    /// thread, which also services the session-wide hotkey event tap.
    /// `correctionSyncScanInFlight` (main-actor) guarantees scans
    /// never overlap; results hop back to the main actor, where the
    /// existing merge/apply logic runs unchanged.
    static let correctionSyncScanQueue = DispatchQueue(label: "MolvyCorrectionSyncScan",
                                                               qos: .utility)
    var correctionSyncScanInFlight = false
    /// Scan request that arrived while a scan was in flight; re-issued
    /// (with the strongest flags seen) when the in-flight scan lands.
    var pendingCorrectionSyncScan: (force: Bool, presentErrors: Bool)?
    var correctionSharePicker: NSSharingServicePicker?
    var correctionShareCleanupDelegate: CorrectionShareCleanupDelegate?
    var pendingSharedCorrectionsURL: URL?
}
