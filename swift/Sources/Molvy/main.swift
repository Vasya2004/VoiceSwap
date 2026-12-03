import MolvyCore
// Molvy — push-to-talk dictation for macOS Apple Silicon.
//
// This file only dispatches the launch mode: debug diagnostics, HUD/panel
// renders, the update progress window, the agent (`--agent`, `MolvyApp`) or
// the control panel (`MolvyControlPanelApp`). Where the rest lives:
//   Agent:      MolvyApp.swift (state) + MolvyApp+*.swift (lifecycle, recording,
//               history, menu, menu-bar icon, audio input, corrections, updates)
//   Pipeline:   HotkeyListener, AudioCapture, TranscriptionWorker, TextProcessing,
//               AICleanup, TextInsertion, SafeDictationInsertion, SystemAudioMute
//   State:      Settings, SettingsModels, HistoryStore, HistoryAndUsage, Corrections
//   Window:     ControlPanel*.swift; HUD: RecordingHUD.swift
//   Updates:    UpdateCheck, Updates, UpdateTrust, UpdateProgress
//   Pure logic shared with tests: ../MolvyCore
//
// Architectural invariants the build relies on are documented in
// ../../../AGENTS.md — read that before refactoring concurrency,
// resource loading, or codesigning. In particular:
//   - `AudioCapture` is *not* @MainActor (AVAudioEngine tap fires on
//     an audio thread; main-actor entry would SIGTRAP under Swift 6
//     strict concurrency).
//   - `AVAudioConverter` inputBlock must return .noDataNow, never
//     .endOfStream — the latter puts the converter in a terminal
//     state and every press after the first captures silence.
//   - Resources are loaded via `Bundle.main`, never `Bundle.module`
//     — SwiftPM's auto-generated resource bundle has no Info.plist
//     and breaks `codesign --deep`.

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

// MARK: - Entry point

#if DEBUG
if CommandLine.arguments.count == 5, CommandLine.arguments[1] == "--test-download",
   let url = URL(string: CommandLine.arguments[2]), let limit = Int(CommandLine.arguments[4]) {
    Task {
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            _ = try await MolvyUpdateInstaller.streamDownload(request: request, maxBytes: limit,
                to: URL(fileURLWithPath: CommandLine.arguments[3]))
            print("PASS download")
            exit(0)
        } catch { print("REJECT download: \(error)"); exit(1) }
    }
    RunLoop.main.run()
}
// Консольная диагностика модели: --transcribe-diagnostic <parakeet|whisper> <аудиофайл> [код языка].
// Не запускает приложение и не трогает микрофон, буфер обмена и настройки.
if CommandLine.arguments.count >= 4, CommandLine.arguments[1] == "--transcribe-diagnostic" {
    let profile: SpeechModelProfile = CommandLine.arguments[2] == "whisper" ? .whisperLargeV3Turbo : .multilingualV3
    let fileURL = URL(fileURLWithPath: CommandLine.arguments[3])
    let language = CommandLine.arguments.count > 4 ? Language(rawValue: CommandLine.arguments[4]) : nil
    Task {
        do {
            let worker = TranscriptionWorker()
            let loadStart = Date()
            try await worker.load(profile: profile) { progress in
                print(String(format: "load %.0f%%", progress.fractionCompleted * 100))
            }
            print(String(format: "LOAD %.1f s", Date().timeIntervalSince(loadStart)))
            let started = ProcessInfo.processInfo.systemUptime
            let result = try await worker.transcribe(fileURL: fileURL, language: language, requestedAt: started) { _ in }
            print(String(format: "TRANSCRIBE %.1f s", ProcessInfo.processInfo.systemUptime - started))
            print("TEXT: \(result.text)")
            exit(0)
        } catch { print("FAIL: \(error)"); exit(1) }
    }
    RunLoop.main.run()
}
if let status = MolvySelfTest.run(arguments: Array(CommandLine.arguments.dropFirst())) {
    exit(status)
}
#endif

let app = NSApplication.shared
let launchArguments = Array(CommandLine.arguments.dropFirst())
if let diagnosticResult = runAudioCaptureDiagnostic(arguments: launchArguments) {
    exit(diagnosticResult)
} else if launchArguments.first == RECORDING_HUD_EXPORT_ARGUMENT {
    guard launchArguments.count == 2 else {
        fputs("usage: Molvy --export-hud-animation <frames-directory>\n", stderr)
        exit(EXIT_FAILURE)
    }
    do {
        try exportRecordingHUDAnimationFrames(to: URL(fileURLWithPath: launchArguments[1],
                                                       isDirectory: true))
        exit(EXIT_SUCCESS)
    } catch {
        fputs("HUD export failed: \(error.localizedDescription)\n", stderr)
        exit(EXIT_FAILURE)
    }
} else if launchArguments.first == RECORDING_HUD_STILL_ARGUMENT {
    do {
        try renderRecordingHUDStill(arguments: Array(launchArguments.dropFirst()))
        exit(EXIT_SUCCESS)
    } catch {
        fputs("HUD still failed: \(error.localizedDescription)\n", stderr)
        exit(EXIT_FAILURE)
    }
} else if launchArguments.first == CONTROL_PANEL_STILL_ARGUMENT {
    do {
        try renderControlPanelStill(arguments: Array(launchArguments.dropFirst()))
        exit(EXIT_SUCCESS)
    } catch {
        fputs("Control panel still failed: \(error.localizedDescription)\n", stderr)
        exit(EXIT_FAILURE)
    }
} else if let launch = UpdateProgressLaunch(arguments: launchArguments) {
    let delegate = UpdateProgressAppDelegate(launch: launch)
    app.delegate = delegate
    app.run()
} else if launchArguments.contains(AGENT_ARGUMENT) {
    LegacyVoiceSwapMigration.runIfNeeded()
    Logger.trimLaunchdLog(at: (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/Molvy-agent.launchd.log"))
    app.setActivationPolicy(.accessory)
    let delegate = MolvyApp()
    app.delegate = delegate
    // Refuse to start under a tampered launch environment that would
    // redirect FluidAudio's model download to an attacker-controlled host.
    // Runs after NSApplication.shared is initialised so NSAlert.runModal
    // has its event loop.
    refuseHostileRegistryEnvironmentAndExit()
    app.run()
} else {
    LegacyVoiceSwapMigration.runIfNeeded()
    let delegate = MolvyControlPanelApp()
    app.delegate = delegate
    app.run()
}
